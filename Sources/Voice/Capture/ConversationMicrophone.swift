import Foundation

/// What a hands-free conversation listens with while Oko answers.
@MainActor
protocol SpeechInterruptionListening: AnyObject {
    /// Opens the microphone and, with each chunk for as long as someone is talking, calls
    /// `onSpeech` with the audio since the talking began (16 kHz mono PCM16, lead-in included).
    /// It ends at `standDown`, or when the next recording starts and takes that microphone over.
    func standBy(onSpeech: @escaping @MainActor (Data) -> Void)
    func standDown()
}

/// The microphone of a hands-free conversation: it stays open while Oko answers, so a
/// person can talk over the answer and lose none of their words.
///
///   push-to-talk, and a conversation's first turn:
///     start ─► plain microphone ─► stop                     (passes straight through)
///
///   from that turn's send, until the conversation ends:
///     standBy ─► echo-cancelled microphone opens ─► Oko answers
///                  └─ talking over the answer ─► onSpeech(its audio so far), with each chunk
///     start   ─► the open microphone becomes the recording. Its first audio is what was
///                heard from 0.6 s before the talking was confirmed, or the last 0.3 s
///                when nobody cut in.
///     stop    ─► that recording's audio alone; a standBy asked for meanwhile opens now
///
/// One microphone carries the answer and the turn after it because closing one and opening
/// another takes 0.1–0.3 s, which is a person's first word.
@MainActor
final class ConversationMicrophone: VoiceCapturing, SpeechInterruptionListening {
    /// Audio kept from before talking is confirmed: the detector's 0.3 s and as much again.
    nonisolated static let leadIn = SpeechOnset.confirmation * 2
    /// Audio carried into a recording that follows an answer nobody interrupted.
    nonisolated static let tail = 0.3
    /// How much standby audio is kept. Talking that began earlier loses its start.
    nonisolated static let remembered = 30.0
    /// Quiet after which talking is over, and the next talking is a new start.
    nonisolated static let settled = 1.0

    private struct Standby {
        let capture: UUID
        var onSpeech: @MainActor (Data) -> Void
        var onset = SpeechOnset()
        /// The last `remembered` seconds this capture delivered.
        var audio = Data()
        /// Everything this capture delivered, in bytes; positions below count from its start.
        var heard = 0
        var talkingFrom: Int?
        var quiet = 0

        /// Returns true while a person is talking.
        mutating func hear(_ pcm: Data) -> Bool {
            let chunkStart = heard
            heard += pcm.count
            audio.append(pcm)
            let limit = ConversationMicrophone.bytes(ConversationMicrophone.remembered)
            if audio.count > limit { audio.removeFirst(audio.count - limit) }
            if onset.append(pcm) {
                quiet = 0
                if talkingFrom == nil { talkingFrom = max(0, chunkStart - ConversationMicrophone.bytes(ConversationMicrophone.leadIn)) }
                return true
            }
            quiet += pcm.count
            if quiet >= ConversationMicrophone.bytes(ConversationMicrophone.settled) { talkingFrom = nil }
            return false
        }

        /// What a recording that starts now begins with.
        var opening: Data {
            let from = talkingFrom ?? heard - ConversationMicrophone.bytes(ConversationMicrophone.tail)
            return Data(audio.suffix(max(0, min(audio.count, heard - from))))
        }
    }

    private struct Recording {
        let session: UUID
        let capture: UUID
        let onEvent: @MainActor @Sendable (MicrophoneEvent) -> Void
        /// Everything delivered to the session.
        var audio: Data
        /// Everything the capture delivered, standby included.
        var heard: Int
    }

    private enum EchoCancelled {
        case closed
        case standingBy(Standby)
        case recording(Recording)
    }

    private let plain: any VoiceCapturing
    private let echoCancelled: any VoiceCapturing
    private var state = EchoCancelled.closed
    /// A standby asked for while a recording still held the echo-cancelled microphone.
    private var requested: (@MainActor (Data) -> Void)?

    init(plain: any VoiceCapturing, echoCancelled: any VoiceCapturing) {
        self.plain = plain
        self.echoCancelled = echoCancelled
    }

    // MARK: Standing by

    func standBy(onSpeech: @escaping @MainActor (Data) -> Void) {
        switch state {
        case .closed: open(onSpeech)
        case .standingBy(var standby):
            standby.onSpeech = onSpeech
            state = .standingBy(standby)
        case .recording: requested = onSpeech
        }
    }

    func standDown() {
        requested = nil
        guard case .standingBy(let standby) = state else { return }
        state = .closed
        echoCancelled.abort(sessionID: standby.capture)
    }

    private func open(_ onSpeech: @escaping @MainActor (Data) -> Void) {
        let capture = UUID()
        state = .standingBy(Standby(capture: capture, onSpeech: onSpeech))
        Task { [weak self, echoCancelled] in
            do {
                try await echoCancelled.start(sessionID: capture) { [weak self] event in
                    self?.receive(event, capture: capture)
                }
            } catch {
                // Without it the conversation still takes turns; it only cannot be talked over.
                self?.closeStandby(capture)
            }
        }
    }

    private func closeStandby(_ capture: UUID) {
        guard case .standingBy(let standby) = state, standby.capture == capture else { return }
        state = .closed
        echoCancelled.abort(sessionID: capture)
    }

    private func receive(_ event: MicrophoneEvent, capture: UUID) {
        switch state {
        case .standingBy(var standby) where standby.capture == capture:
            switch event {
            case .frames(_, _, _, let pcm):
                let talking = standby.hear(pcm)
                state = .standingBy(standby)
                if talking { standby.onSpeech(standby.opening) }
            case .failure: closeStandby(capture)
            case .captureStarted, .recovering: break
            }
        case .recording(var recording) where recording.capture == capture:
            switch event {
            case .frames(_, let rms, let hasSignal, let pcm):
                recording.audio.append(pcm)
                recording.heard += pcm.count
                state = .recording(recording)
                recording.onEvent(.frames(duration: Self.seconds(recording.audio.count), rms: rms, hasSignal: hasSignal, pcm: pcm))
            case .recovering, .failure: recording.onEvent(event)
            case .captureStarted: break
            }
        default: break
        }
    }

    // MARK: Recording

    func attachTrace(_ trace: InteractionTraceSession?) { plain.attachTrace(trace) }

    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        guard case .standingBy(let standby) = state, standby.heard > 0 else {
            // Nothing is open yet that could become this recording, and two microphones
            // must not run at once: the echo-cancelled one quiets the plain one.
            standDown()
            try await plain.start(sessionID: sessionID, onEvent: onEvent)
            return
        }
        let opening = standby.opening
        state = .recording(Recording(session: sessionID, capture: standby.capture, onEvent: onEvent,
                                     audio: opening, heard: standby.heard))
        onEvent(.captureStarted(frameCount: max(1, opening.count / 2)))
        guard !opening.isEmpty else { return }
        onEvent(.frames(duration: Self.seconds(opening.count), rms: Self.rms(opening), hasSignal: true, pcm: opening))
    }

    func snapshot(lastSeconds: Double?) async -> AudioClip? {
        guard case .recording(let recording) = state else { return await plain.snapshot(lastSeconds: lastSeconds) }
        let audio = lastSeconds.map { recording.audio.suffix(Self.bytes($0)) } ?? recording.audio[...]
        return audio.isEmpty ? nil : Self.clip(Data(audio))
    }

    func halt(sessionID: UUID) {
        guard case .recording(let recording) = state, recording.session == sessionID else {
            plain.halt(sessionID: sessionID)
            return
        }
        echoCancelled.halt(sessionID: recording.capture)
    }

    func stop(sessionID: UUID) async -> AudioClip? {
        guard case .recording(let recording) = state, recording.session == sessionID else {
            return await plain.stop(sessionID: sessionID)
        }
        state = .closed
        // The capture's own clip runs from the standby's start. Only its end is new here:
        // the last audio it had not yet delivered as frames.
        let whole = await echoCancelled.stop(sessionID: recording.capture)
        var audio = recording.audio
        if let captured = whole?.wav.dropFirst(44), captured.count > recording.heard {
            audio.append(captured.dropFirst(recording.heard))
        }
        openRequested()
        return audio.isEmpty ? nil : Self.clip(audio)
    }

    func abort(sessionID: UUID) {
        guard case .recording(let recording) = state, recording.session == sessionID else {
            plain.abort(sessionID: sessionID)
            return
        }
        state = .closed
        echoCancelled.abort(sessionID: recording.capture)
        openRequested()
    }

    private func openRequested() {
        guard let onSpeech = requested, case .closed = state else { return }
        requested = nil
        open(onSpeech)
    }

    // MARK: PCM16 at 16 kHz

    private nonisolated static func bytes(_ seconds: TimeInterval) -> Int { Int(seconds * Double(WAVEncoding.rate)) * 2 }
    private nonisolated static func seconds(_ bytes: Int) -> TimeInterval { Double(bytes / 2) / Double(WAVEncoding.rate) }

    private nonisolated static func rms(_ pcm: Data) -> Float {
        guard pcm.count >= 2 else { return 0 }
        let energy = pcm.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count - 1, by: 2).reduce(0.0) { sum, index in
                let sample = Double(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index, as: Int16.self))) / 32_768
                return sum + sample * sample
            }
        }
        return Float(sqrt(energy / Double(pcm.count / 2)))
    }

    private nonisolated static func clip(_ pcm: Data) -> AudioClip {
        AudioClip(wav: pcm.withUnsafeBytes(WAVEncoding.wrapPCM16), duration: seconds(pcm.count),
                  rms: rms(pcm), frameCount: pcm.count / 2)
    }
}
