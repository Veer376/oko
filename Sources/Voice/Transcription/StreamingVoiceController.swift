import Foundation

/// Live recognizer session owner. A press opens exactly one microphone and one
/// provider stream. UI state stays on MainActor; ordered, bounded PCM delivery
/// bridges capture with local inference latency.
@MainActor
final class StreamingVoiceController: VoiceInteractionHandling {
    private var trace: InteractionTraceSession?
    private var loggedFirstFrames = false
    private var loggedFirstSignal = false
    private var loggedFirstInterim = false
    private var loggedFirstFinal = false
    private let recorder: any VoiceCapturing
    private let interruptions: (any SpeechInterruptionListening)?
    private let capture: VoiceCaptureLifecycle
    private let provider: any LiveTranscriptionProvider
    private let publish: @MainActor (VoiceDisplay) -> Void
    private let onFinalTranscript: @MainActor (String, UUID) -> Void
    private(set) var display = VoiceDisplay() {
        didSet {
            publish(display)
            let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: display.phase)),
                queueCount: pending.count, byteCount: sentAudioBytes, running: display.microphoneActive)
            trace?.diagnosticStore?.observe("transcriptionState", subsystem: .transcription, context: trace?.diagnosticContext, details: details)
            if oldValue.phase != display.phase { trace?.diagnosticStore?.emit("voicePhase", subsystem: .transcription, context: trace?.diagnosticContext, details: details) }
        }
    }
    var sessionID: UUID? { capture.sessionID }
    var recordingID: UUID? { sessionID }
    private var held: Bool { capture.isHeld }
    private var channel: (any LiveTranscriptionChannel)?
    private var transcriptRevision: UInt64 = 0
    private var pending = [Data]()
    private var pendingBytes = 0
    private var queuedAudioBytes = 0
    private var sentAudioBytes = 0
    private let maxPendingBytes: Int
    private var connectTask: Task<(any LiveTranscriptionChannel)?, Never>?
    private var senderTask: Task<Void, Never>?
    private var finishingTask: Task<Void, Never>?
    private let turnJudge: any TurnJudging
    private let turnTiming: LiveTurnDetector.Timing
    /// Present while the current recording continues hands-free.
    private var handsFree: LiveTurnDetector?
    /// Present while Oko answers in a conversation: what it is saying, and who to tell.
    private var talkOver: (saying: @MainActor () -> String, onHeard: @MainActor (TalkOver) -> Void)?
    /// The running check of talking over the answer, and the newer audio waiting for it.
    private var talkOverCheck: Task<Void, Never>?
    private var talkOverWaiting: Data?
    /// The most talking a check transcribes: the latest 4 s.
    private static let checkedBytes = 4 * WAVEncoding.rate * 2

    init(
        recorder: any VoiceCapturing,
        interruptions: (any SpeechInterruptionListening)? = nil,
        provider: any LiveTranscriptionProvider,
        maxPendingBytes: Int = 120 * 16_000 * 2,
        turnJudge: any TurnJudging = AppleTurnJudge(),
        turnTiming: LiveTurnDetector.Timing = .init(),
        publish: @escaping @MainActor (VoiceDisplay) -> Void,
        onFinalTranscript: @escaping @MainActor (String, UUID) -> Void = { _, _ in }
    ) {
        self.recorder = recorder
        self.interruptions = interruptions
        self.capture = VoiceCaptureLifecycle(recorder: recorder)
        self.provider = provider
        self.maxPendingBytes = maxPendingBytes
        self.turnJudge = turnJudge
        self.turnTiming = turnTiming
        self.publish = publish
        self.onFinalTranscript = onFinalTranscript
    }

    /// Hands-free: the recording goes on after the keys are released, and the detector
    /// decides when the person has finished. Its transcript at each pause comes from the
    /// same channel, after the audio queued so far has reached it.
    ///
    ///   frames ─► enqueue ─► channel            (as when the keys are held)
    ///          └► detector ─ pause ─► transcriptSoFar ─► judge ─► onTurnEnd
    func listenHandsFree(onTurnEnd: @escaping @MainActor (LiveTurnEnd) -> Void) -> Bool {
        guard held, let id = sessionID, display.phase != .failed, handsFree == nil else { return false }
        handsFree = LiveTurnDetector(timing: turnTiming, judge: turnJudge, transcribe: { [weak self] in
            guard let self, sessionID == id, let open = channel else { throw TranscriptionError.localInference }
            await senderTask?.value
            guard sessionID == id else { throw CancellationError() }
            return try await open.transcriptSoFar()
        }, onEnd: { [weak self] end in
            guard let self, sessionID == id else { return }
            handsFree = nil
            onTurnEnd(end)
        })
        return true
    }

    /// While Oko answers: reports talking over it once its words show whose it is. Oko's voice
    /// can get past echo cancellation, and only a person's words should stop the answer.
    ///
    ///   talking ─► its audio so far (latest 4 s) ─► Parakeet, between recordings ─► words
    ///        fewer than two words ───────────► wait for the next chunk
    ///        a stretch of what Oko is saying ─► .ownVoice, keep standing by
    ///        anything else ──────────────────► .person, once
    ///
    /// Parakeet serves one session at a time, so a check waits for the last recording's final
    /// transcript, and the next recording waits for a running check (about 0.1 s).
    func standBy(saying: @escaping @MainActor () -> String, onHeard: @escaping @MainActor (TalkOver) -> Void) {
        talkOver = (saying, onHeard)
        interruptions?.standBy(onSpeech: { [weak self] heard in self?.checkTalkOver(heard) })
    }

    func standDown() {
        talkOver = nil
        talkOverWaiting = nil
        interruptions?.standDown()
    }

    private func checkTalkOver(_ heard: Data) {
        guard talkOver != nil else { return }
        guard talkOverCheck == nil else { talkOverWaiting = heard; return }
        let audio = heard.count > Self.checkedBytes ? Data(heard.suffix(Self.checkedBytes)) : heard
        let finishing = finishingTask
        talkOverCheck = Task { [weak self, provider] in
            await finishing?.value
            let words = await Self.transcribe(audio, with: provider)
            guard let self else { return }
            talkOverCheck = nil
            guard let talkOver else { return }
            switch OwnVoice.verdict(heard: words, saying: talkOver.saying()) {
            case .person:
                self.talkOver = nil
                talkOverWaiting = nil
                talkOver.onHeard(.person)
                return
            case .ownVoice: talkOver.onHeard(.ownVoice(words))
            case .unclear: break
            }
            if let waiting = talkOverWaiting {
                talkOverWaiting = nil
                checkTalkOver(waiting)
            }
        }
    }

    /// The words in a short stretch of audio, from a Parakeet session of their own. It is never
    /// cancelled: a cancelled session stops the worker, and the next recording would wait for it.
    private static func transcribe(_ audio: Data, with provider: any LiveTranscriptionProvider) async -> String {
        guard provider.configurationIssue == nil, !audio.isEmpty,
              let channel = try? await provider.connect(sessionID: UUID(), onEvent: { _ in }) else { return "" }
        do {
            try await channel.sendPCM(audio)
            if case .transcript(let text) = try await channel.finish() { return text }
        } catch {
            await channel.cancel()
        }
        return ""
    }

    func setTrace(_ trace: InteractionTraceSession?) {
        self.trace = trace
        recorder.attachTrace(trace)
    }

    func press() {
        guard !held else { return }
        talkOver = nil
        talkOverWaiting = nil
        let check = talkOverCheck
        cancelCurrent()
        loggedFirstFrames = false
        loggedFirstSignal = false
        loggedFirstInterim = false
        loggedFirstFinal = false
        trace?.event(.voicePreparing)
        trace?.event(.transcriptionConnecting)
        let id = capture.begin()
        display = VoiceDisplay(
            phase: .preparing,
            warning: "Loading local transcription…"
        )
        if let problem = provider.configurationIssue {
            fail(id, problem.userMessage, reason: problem.traceFailure)
            return
        }
        capture.start(id: id, onEvent: { [weak self] event in
            self?.receiveAudio(event, id: id)
        }, onReady: {
            // Real frame events establish microphone activity, not engine.start().
        }, onFailure: { [weak self] error in
            self?.fail(id, error.message, reason: error.traceFailure)
        })
        connectTask = Task { [weak self] in
            guard let self else { return nil }
            await check?.value // Parakeet serves one session at a time.
            do {
                let opened = try await provider.connect(sessionID: id) { [weak self] event in
                    Task { @MainActor [weak self] in self?.receiveTranscript(event, id: id) }
                }
                guard sessionID == id, !Task.isCancelled else {
                    await opened.cancel()
                    return nil
                }
                channel = opened
                trace?.event(.transcriptionConnected)
                if capture.hasFrames, held {
                    display.phase = .listening
                }
                display.warning = nil
                beginSending(id: id)
                return opened
            } catch {
                guard sessionID == id, !Task.isCancelled else { return nil }
                let issue = (error as? TranscriptionError) ?? .localInference
                fail(id, issue.userMessage, reason: issue.traceFailure)
                return nil
            }
        }
    }

    func release() {
        guard held, let id = sessionID else { return }
        stopHandsFree()
        trace?.event(.transcriptionFinalizing)
        guard capture.release(id: id) else {
            endWithoutTranscript(.transcriptionNoAudio, frameCount: 0)
            return
        }
        var next = display
        next.microphoneActive = false
        next.phase = .finalizing
        next.warning = nil
        display = next
        finishingTask = Task { [weak self] in
            guard let self else { return }
            let recording = await recorder.stop(sessionID: id)
            guard sessionID == id, !Task.isCancelled else { return }
            guard let recording, recording.frameCount > 0 else {
                endWithoutTranscript(.transcriptionNoAudio, frameCount: 0)
                return
            }
            if let minimum = provider.minimumFinalAudioFrames, recording.frameCount < minimum {
                endWithoutTranscript(.transcriptionTooShort, frameCount: recording.frameCount)
                return
            }
            // Include resampler tail and any callbacks delivered after key-up.
            let raw = recording.wav.dropFirst(44)
            if queuedAudioBytes < raw.count {
                enqueue(Data(raw.dropFirst(queuedAudioBytes)), id: id)
            }
            // Connection can still be establishing when the user releases.
            let opened = await connectTask?.value
            guard sessionID == id, !Task.isCancelled else { return }
            guard let open = opened else {
                let error = TranscriptionError.localInference
                fail(id, error.userMessage, reason: error.traceFailure)
                return
            }
            beginSending(id: id)
            await senderTask?.value
            guard sessionID == id, !Task.isCancelled else { return }
            if sentAudioBytes > 0 { trace?.event(.transcriptionBufferedAudioFlushed) }
            do {
                let result = try await open.finish()
                guard sessionID == id, !Task.isCancelled else { return }
                let text = switch result {
                case .transcript(let finalText): finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                case .noSpeech: ""
                }
                guard !text.isEmpty else {
                    endWithoutTranscript(.transcriptionNoSpeech, frameCount: recording.frameCount)
                    return
                }
                publishFinal(text, id: id)
                await open.cancel()
            } catch {
                guard sessionID == id, !Task.isCancelled else { return }
                let failure = (error as? TranscriptionError ?? .localInference)
                fail(id, failure.userMessage, reason: failure.traceFailure)
            }
        }
    }

    func cancel() {
        if held { trace?.event(.interactionCancelled, failure: .userCancelled) }
        cancelCurrent()
        display = VoiceDisplay()
    }

    private func endWithoutTranscript(_ event: TraceEvent, frameCount: Int) {
        trace?.event(event, frameCount: frameCount)
        cancelCurrent()
        display = VoiceDisplay()
    }

    private func publishFinal(_ text: String, id: UUID) {
        guard sessionID == id else { return }
        trace?.event(.transcriptionCompleted)
        trace?.captureText(text, kind: .transcript)
        // Notify the coordinator before transitioning voice.phase to .ready so
        // voiceSubmissionTask is already armed when the island projects the
        // new snapshot, preventing a single-frame liveActivity -> nil collapse.
        onFinalTranscript(text, id)
        guard sessionID == id else { return }
        var next = display
        next.transcript = text
        next.provisional = false
        next.warning = nil
        next.phase = .ready
        display = next
        scheduleDismissal(id, seconds: 9)
    }

    private func receiveAudio(_ event: MicrophoneEvent, id: UUID) {
        guard capture.acceptsInput(id) else { return }
        switch event {
        case .captureStarted(let count):
            guard count > 0, capture.markFrames(id: id) else { return }
            display.microphoneActive = true
        case .recovering:
            capture.recoverStarted(id: id) { [weak self] error in
                self?.fail(id, error.message, reason: error.traceFailure)
            }
            display.microphoneActive = false
            display.warning = "Reconnecting microphone…"
        case .failure(let error):
            trace?.event(.microphoneInterrupted, failure: error.traceFailure)
            fail(id, error.message, reason: error.traceFailure)
        case .frames(let duration, let rms, let signal, let pcm):
            guard duration >= display.elapsed else { return }
            if display.warning == "Reconnecting microphone…" { display.warning = nil }
            if !loggedFirstFrames {
                loggedFirstFrames = true
                trace?.event(.microphoneFirstFrames)
            }
            if signal && !loggedFirstSignal {
                loggedFirstSignal = true
                trace?.event(.microphoneFirstSignal)
            }
            capture.markFrames(id: id)
            display.elapsed = duration
            display.signalLevel = rms
            display.microphoneActive = true
            if channel != nil {
                display.phase = .listening
                display.warning = nil
            }
            enqueue(pcm, id: id)
            handsFree?.receive(pcm)
        }
    }

    private func receiveTranscript(_ event: LiveTranscriptEvent, id: UUID) {
        guard sessionID == id,
              display.phase != .ready,
              display.phase != .failed,
              display.phase != .idle else { return }
        switch event {
        case .failure(let error):
            fail(id, error.userMessage, reason: error.traceFailure)
        case .snapshot(let snapshot):
            guard snapshot.revision > transcriptRevision else { return }
            transcriptRevision = snapshot.revision
            if snapshot.provisional, !snapshot.text.isEmpty, !loggedFirstInterim {
                loggedFirstInterim = true
                trace?.event(.transcriptionFirstInterim)
            }
            if !snapshot.provisional, !snapshot.text.isEmpty, !loggedFirstFinal {
                loggedFirstFinal = true
                trace?.event(.transcriptionFirstFinal)
            }
            trace?.captureText(snapshot.text, kind: .transcript)
            display.transcript = snapshot.text
            display.provisional = snapshot.provisional
            if display.phase == .listening { display.warning = nil }
        }
    }

    private func enqueue(_ pcm: Data, id: UUID) {
        guard sessionID == id, !pcm.isEmpty else { return }
        queuedAudioBytes += pcm.count
        pendingBytes += pcm.count
        guard pendingBytes <= maxPendingBytes else {
            let error = TranscriptionError.localBacklog
            fail(id, error.userMessage, reason: error.traceFailure)
            return
        }
        pending.append(pcm)
        trace?.diagnosticStore?.observe("audioQueued", subsystem: .transcription, context: trace?.diagnosticContext,
            details: .init(phase: DiagnosticPhase(rawValue: String(describing: display.phase)), queueCount: pending.count,
                           byteCount: queuedAudioBytes, running: display.microphoneActive))
        beginSending(id: id)
    }

    private func beginSending(id: UUID) {
        guard let open = channel, senderTask == nil, !pending.isEmpty else { return }
        senderTask = Task { [weak self] in
            guard let self else { return }
            while sessionID == id, !Task.isCancelled, !pending.isEmpty {
                let pcm = pending.removeFirst()
                pendingBytes -= pcm.count
                do {
                    try await open.sendPCM(pcm)
                    guard sessionID == id, !Task.isCancelled else { break }
                    if sentAudioBytes == 0 { trace?.event(.transcriptionFirstAudioSent) }
                    sentAudioBytes += pcm.count
                    trace?.diagnosticStore?.emit("audioSent", subsystem: .transcription, context: trace?.diagnosticContext,
                        details: .init(queueCount: pending.count, byteCount: sentAudioBytes))
                }
                catch {
                    if sessionID == id, !Task.isCancelled {
                        let failure = (error as? TranscriptionError ?? .localInference)
                        fail(id, failure.userMessage, reason: failure.traceFailure)
                    }
                    break
                }
            }
            if sessionID == id { senderTask = nil }
        }
    }

    private func scheduleDismissal(_ id: UUID, seconds: Double) {
        capture.dismiss(after: seconds, id: id) { [weak self] in
            self?.display.phase = .idle
        }
    }

    private func fail(_ id: UUID, _ message: String, reason: TraceFailure = .unknown) {
        guard capture.fail(id: id) else { return }
        stopHandsFree()
        trace?.event(.interactionFailed, failure: reason)
        cancelProviderTasks()
        display.phase = .failed
        display.microphoneActive = false
        display.provisional = !display.transcript.isEmpty
        display.warning = message
        display.failureCategory = .forFailure(reason)
        // Capture lifecycle retains failure identity for dismissal and rejects stale events.
        scheduleDismissal(id, seconds: 12)
    }

    private func cancelCurrent() {
        stopHandsFree()
        capture.cancel()
        cancelProviderTasks()
    }

    private func stopHandsFree() {
        handsFree?.cancel()
        handsFree = nil
    }

    private func cancelProviderTasks() {
        connectTask?.cancel()
        senderTask?.cancel()
        finishingTask?.cancel()
        if let channel { Task { await channel.cancel() } }
        channel = nil
        connectTask = nil
        senderTask = nil
        finishingTask = nil
        pending.removeAll()
        pendingBytes = 0
        queuedAudioBytes = 0
        sentAudioBytes = 0
        transcriptRevision = 0
    }
}
