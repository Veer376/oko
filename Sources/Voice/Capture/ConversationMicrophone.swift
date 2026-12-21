import Foundation

/// What a hands-free conversation listens with between its recordings.
@MainActor
protocol ConversationListening: AnyObject {
    /// Keeps the microphone open while Oko answers and hands on what it hears, in chunks of
    /// 16 kHz mono PCM16. It ends at `standDown`, or when the next recording starts and takes
    /// the microphone over.
    func standBy(onAudio: @escaping @MainActor (Data) -> Void)
    func standDown()
    /// Whether the microphone standing by has Oko's own voice removed. Without that it is
    /// expected not to hear it, as on headphones.
    var cancelsEcho: Bool { get }
    /// It does hear it: what looked like headphones is a speaker, until the output changes.
    func hearsOko()
    /// The next recording begins with the audio from this many seconds ago, so words spoken
    /// before it started are part of it.
    func nextRecording(beginsAgo seconds: TimeInterval)
}

/// The microphone of a hands-free conversation: one stream that stays open from the first
/// turn's send until the conversation ends, so a person can talk over an answer and lose none
/// of their words.
///
///   push-to-talk, and a conversation's first turn:
///     start ─► plain microphone ─► stop                      (passes straight through)
///
///   from that turn's send, until the conversation ends:
///     standBy ─► the stream opens ─► Oko answers: every chunk ─► onAudio
///     start   ─► the same stream becomes the recording, from `beginsAgo` on
///     stop    ─► that recording's audio; the stream goes on, for the standBy that follows
///
/// Opening the stream takes about a second, in which Oko is still thinking; it happens once,
/// not at every turn. A recording that starts sooner gets its first audio when the stream opens.
@MainActor
final class ConversationMicrophone: VoiceCapturing, ConversationListening {
    /// How much audio is kept while standing by. A recording cannot begin earlier.
    nonisolated static let remembered = 30.0
    /// How long an unused stream stays open. A recording that starts within it carries on with
    /// this microphone instead of waiting for it to close.
    nonisolated static let linger = 0.3

    private struct Recording {
        let session: UUID
        let onEvent: @MainActor @Sendable (MicrophoneEvent) -> Void
        var audio = Data()
        /// Shows the voice as loud as push-to-talk does, which boosts what it records.
        var shown = AudioInputGainNormalizer()
    }

    private let plain: any VoiceCapturing
    private let stream: any ConversationAudioStreaming
    /// A recording on the stream began or ended.
    private let onNativeCapture: @MainActor (UUID, Bool) -> Void
    private let onEchoCancellation: @MainActor (Bool) -> Void

    /// The devices the open stream uses; nil while it is closed.
    private var route: ConversationAudioRoute?
    /// A private output the plain microphone turned out to hear, such as a Bluetooth speaker.
    private var audibleOutput: UInt32?
    private var onAudio: (@MainActor (Data) -> Void)?
    private var recording: Recording?
    /// Halted recordings whose audio has not been collected yet.
    private var finished: [UUID: Data] = [:]
    /// The last `remembered` seconds heard since the last recording ended.
    private var recent = Data()
    /// How much of the end of `recent` the next recording begins with, in bytes.
    private var opening = 0
    private var closing: Task<Void, Never>?

    init(plain: any VoiceCapturing, stream: any ConversationAudioStreaming,
         onNativeCapture: @escaping @MainActor (UUID, Bool) -> Void = { _, _ in },
         onEchoCancellation: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.plain = plain
        self.stream = stream
        self.onNativeCapture = onNativeCapture
        self.onEchoCancellation = onEchoCancellation
    }

    // MARK: Standing by

    func standBy(onAudio: @escaping @MainActor (Data) -> Void) {
        self.onAudio = onAudio
        closing?.cancel()
        closing = nil
        // Headphones may have been connected or taken off since it opened.
        var current = stream.route
        if let audibleOutput, current.output == audibleOutput { current.echoCancelled = true }
        guard route != current, recording == nil else { return }
        route = current
        recent = Data()
        opening = 0
        onEchoCancellation(current.echoCancelled)
        stream.open(current, onAudio: { [weak self] in self?.hear($0) }, onFailure: { [weak self] in self?.lost() })
    }

    func standDown() {
        onAudio = nil
        closeUnlessUsed()
    }

    var cancelsEcho: Bool { route?.echoCancelled ?? true }

    func hearsOko() { audibleOutput = route?.output }

    func nextRecording(beginsAgo seconds: TimeInterval) {
        opening = min(recent.count, Self.bytes(seconds))
    }

    private func hear(_ pcm: Data) {
        if recording != nil {
            deliver(pcm)
            return
        }
        recent.append(pcm)
        if opening > 0 { opening += pcm.count }
        let extra = recent.count - Self.bytes(Self.remembered)
        if extra > 0 { recent.removeFirst(extra) }
        opening = min(opening, recent.count)
        onAudio?(pcm)
    }

    private func deliver(_ pcm: Data) {
        guard !pcm.isEmpty, var recording else { return }
        let first = recording.audio.isEmpty, level = Self.rms(pcm)
        recording.audio.append(pcm)
        recording.shown.follow(level)
        self.recording = recording
        if first { recording.onEvent(.captureStarted(frameCount: pcm.count / 2)) }
        recording.onEvent(.frames(duration: Self.seconds(recording.audio.count), rms: min(1, level * recording.shown.currentGain),
                                  hasSignal: true, pcm: pcm))
    }

    /// The stream ended by itself. The conversation can still take turns with the plain
    /// microphone, but words of a recording in progress are missing from here on.
    private func lost() {
        let interrupted = recording
        recording = nil
        forgetStream()
        guard let interrupted else { return }
        onNativeCapture(interrupted.session, false)
        interrupted.onEvent(.failure(.interrupted))
    }

    private func closeUnlessUsed() {
        guard route != nil, recording == nil, onAudio == nil, closing == nil else { return }
        closing = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Self.linger)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            stream.close()
            forgetStream()
        }
    }

    private func forgetStream() {
        closing?.cancel()
        closing = nil
        onAudio = nil
        recent = Data()
        opening = 0
        guard route?.echoCancelled == true else { route = nil; return }
        route = nil
        onEchoCancellation(false)
    }

    // MARK: Recording

    func attachTrace(_ trace: InteractionTraceSession?) { plain.attachTrace(trace) }

    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        guard route != nil else {
            // An echo-cancelled microphone that is still closing would quiet the plain one.
            await stream.closed()
            try await plain.start(sessionID: sessionID, onEvent: onEvent)
            return
        }
        guard recording == nil else { throw MicrophoneError.startFailed }
        closing?.cancel()
        closing = nil
        onAudio = nil
        let heard = Data(recent.suffix(opening))
        recent = Data()
        opening = 0
        recording = Recording(session: sessionID, onEvent: onEvent)
        onNativeCapture(sessionID, true)
        deliver(heard)
    }

    func snapshot(lastSeconds: Double?) async -> AudioClip? {
        guard let recording else { return await plain.snapshot(lastSeconds: lastSeconds) }
        let audio = lastSeconds.map { recording.audio.suffix(Self.bytes($0)) } ?? recording.audio[...]
        return audio.isEmpty ? nil : Self.clip(Data(audio))
    }

    func halt(sessionID: UUID) {
        guard let recording, recording.session == sessionID else {
            plain.halt(sessionID: sessionID)
            return
        }
        self.recording = nil
        finished[sessionID] = recording.audio
        onNativeCapture(sessionID, false)
        closeUnlessUsed()
    }

    func stop(sessionID: UUID) async -> AudioClip? {
        if recording?.session == sessionID { halt(sessionID: sessionID) }
        guard let audio = finished.removeValue(forKey: sessionID) else { return await plain.stop(sessionID: sessionID) }
        return audio.isEmpty ? nil : Self.clip(audio)
    }

    func abort(sessionID: UUID) {
        if recording?.session == sessionID { halt(sessionID: sessionID) }
        guard finished.removeValue(forKey: sessionID) == nil else { return }
        plain.abort(sessionID: sessionID)
    }

    // MARK: PCM16 at 16 kHz

    private nonisolated static func bytes(_ seconds: TimeInterval) -> Int { Int((seconds * Double(WAVEncoding.rate)).rounded()) * 2 }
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
