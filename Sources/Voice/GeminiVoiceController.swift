import Foundation

/// Live recognizer session owner. A press opens exactly one microphone and one
/// socket. All UI state changes occur on MainActor. The capture-side events are
/// ordered; a bounded PCM queue bridges the UI actor and socket latency.
@MainActor
final class GeminiVoiceController: VoiceInteractionHandling {
    private var trace: InteractionTraceSession?
    private var loggedFirstFrames = false
    private var loggedFirstSignal = false
    private var loggedFirstInterim = false
    private var loggedFirstFinal = false
    private let recorder: any VoiceCapturing
    private let capture: VoiceCaptureLifecycle
    private let provider: any LiveTranscriptionProvider
    private let fallback: (any TranscriptionProvider)?
    private let publish: @MainActor (VoiceDisplay) -> Void
    private let onFinalTranscript: @MainActor (String) -> Void
    private(set) var display = VoiceDisplay() {
        didSet { publish(display) }
    }
    var sessionID: UUID? { capture.sessionID }
    private var held: Bool { capture.isHeld }
    private var hasSignal = false
    private var channel: (any LiveTranscriptionChannel)?
    private var transcript = LiveTranscriptAccumulator()
    private var pending = [Data]()
    private var pendingBytes = 0
    private var queuedAudioBytes = 0
    private var sentAudioBytes = 0
    private var fallbackOnly = false
    private var liveFailure: TranscriptionError?
    private var fallbackAttempted = false
    private var fallbackFailure: TranscriptionError?
    private let maxPendingBytes = 9 * 16_000 * 2
    private var connectTask: Task<(any LiveTranscriptionChannel)?, Never>?
    private var senderTask: Task<Void, Never>?
    private var finishingTask: Task<Void, Never>?

    init(
        recorder: any VoiceCapturing,
        provider: any LiveTranscriptionProvider,
        fallback: (any TranscriptionProvider)? = nil,
        publish: @escaping @MainActor (VoiceDisplay) -> Void,
        onFinalTranscript: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.recorder = recorder
        self.capture = VoiceCaptureLifecycle(recorder: recorder)
        self.provider = provider
        self.fallback = fallback
        self.publish = publish
        self.onFinalTranscript = onFinalTranscript
    }

    func setTrace(_ trace: InteractionTraceSession?) {
        self.trace = trace
        recorder.attachTrace(trace)
    }

    func press() {
        guard !held else { return }
        cancelCurrent()
        fallbackOnly = false
        liveFailure = nil
        fallbackAttempted = false
        fallbackFailure = nil
        loggedFirstFrames = false
        loggedFirstSignal = false
        loggedFirstInterim = false
        loggedFirstFinal = false
        trace?.event(.voicePreparing)
        trace?.event(.transcriptionConnecting)
        let id = capture.begin()
        display = VoiceDisplay(
            phase: .preparing,
            warning: "Connecting to Gemini Live…",
            streaming: true
        )
        if let problem = provider.configurationIssue {
            fail(id, problem.userMessage, reason: problem.traceFailure)
            return
        }
        capture.start(id: id, onEvent: { [weak self] event in
            self?.receiveAudio(event, id: id)
        }, onReady: { [weak self] in
            self?.display.microphoneActive = true
        }, onFailure: { [weak self] error in
            self?.fail(id, error.message, reason: error.traceFailure)
        })
        connectTask = Task { [weak self] in
            guard let self else { return nil }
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
                if capture.hasFrames, hasSignal, held {
                    display.phase = .listening
                }
                display.warning = nil
                beginSending(id: id)
                return opened
            } catch {
                guard sessionID == id, !Task.isCancelled else { return nil }
                let issue = (error as? TranscriptionError) ?? .network
                if held, issue.allowsFinalFallback, fallback != nil,
                   fallback?.configurationIssue == nil {
                    fallbackOnly = true
                    liveFailure = issue
                    pending.removeAll()
                    pendingBytes = 0
                    display.warning = "Live transcription unavailable; recording continues."
                } else if held {
                    fail(id, issue.userMessage, reason: issue.traceFailure)
                }
                return nil
            }
        }
    }

    func release() {
        guard held, let id = sessionID else { return }
        trace?.event(.transcriptionFinalizing)
        guard capture.release(id: id) else {
            fail(id, "Released before microphone became ready. Try again.",
                 reason: .microphoneStartupFailed)
            return
        }
        display.microphoneActive = false
        display.phase = .finalizing
        display.warning = "Finishing live transcription…"
        finishingTask = Task { [weak self] in
            guard let self else { return }
            let recording = await recorder.stop(sessionID: id)
            guard sessionID == id, !Task.isCancelled else { return }
            guard let recording, recording.isUsable else {
                let hasNoSamples = recording?.frameCount == 0 || recording == nil
                fail(id, hasNoSamples ? MicrophoneError.noSamples.message
                     : MicrophoneError.noSignal.message,
                     reason: hasNoSamples ? .microphoneNoSamples : .microphoneNoSignal)
                return
            }
            if fallbackOnly {
                if await tryFallback(recording, id: id) { return }
                let issue = liveFailure ?? .network
                fail(id, issue.userMessage, reason: issue.traceFailure)
                return
            }
            // Short PTT holds rarely produce a timely Gemini final. Use the
            // captured WAV with Whisper first when configured; if it fails,
            // the existing Gemini session is still available.
            if recording.duration < 2, await tryFallback(recording, id: id) { return }
            // Include resampler tail and any callbacks delivered after key-up.
            let raw = recording.wav.dropFirst(44)
            if queuedAudioBytes < raw.count {
                enqueue(Data(raw.dropFirst(queuedAudioBytes)), id: id)
            }
            // Connection can still be establishing when the user releases.
            let opened = await connectTask?.value
            guard sessionID == id, !Task.isCancelled else { return }
            guard let open = opened else {
                if await tryFallback(recording, id: id) { return }
                let issue = liveFailure ?? .network
                fail(id, issue.userMessage, reason: issue.traceFailure)
                return
            }
            beginSending(id: id)
            await senderTask?.value
            guard sessionID == id, !Task.isCancelled else { return }
            if sentAudioBytes > 0 { trace?.event(.transcriptionBufferedAudioFlushed) }
            do {
                let finalText = try await open.finish()
                guard sessionID == id, !Task.isCancelled else { return }
                let text = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw TranscriptionError.empty }
                publishFinal(text, id: id)
                await open.cancel()
            } catch is CancellationError {
                return
            } catch {
                guard sessionID == id, !Task.isCancelled else { return }
                let failure = (error as? TranscriptionError ?? .network)
                if failure.allowsFinalFallback, await tryFallback(recording, id: id) { return }
                // A recognizer explicitly reporting no recognizable speech is
                // more useful than a secondary live-provider timeout.
                let terminal: TranscriptionError = fallbackFailure == .empty ? .empty : failure
                fail(id, terminal.userMessage, reason: terminal.traceFailure)
            }
        }
    }

    func cancel() {
        if held { trace?.event(.interactionCancelled, failure: .userCancelled) }
        cancelCurrent()
        display = VoiceDisplay()
    }

    private func tryFallback(_ recording: AudioClip, id: UUID) async -> Bool {
        guard sessionID == id, !Task.isCancelled,
              !fallbackAttempted,
              let fallback, fallback.configurationIssue == nil else { return false }
        fallbackAttempted = true
        trace?.event(.transcriptionFallbackStarted)
        display.warning = "Finishing transcription…"
        do {
            let raw = try await fallback.transcribe(recording, purpose: .final, language: nil)
            guard sessionID == id, !Task.isCancelled else { return true }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw TranscriptionError.empty }
            trace?.event(.transcriptionFallbackSucceeded)
            publishFinal(text, id: id)
            cancelProviderTasks()
            return true
        } catch is CancellationError {
            return true
        } catch {
            guard sessionID == id, !Task.isCancelled else { return true }
            fallbackFailure = error as? TranscriptionError ?? .network
            trace?.event(.transcriptionFallbackFailed)
            return false
        }
    }

    private func publishFinal(_ text: String, id: UUID) {
        guard sessionID == id else { return }
        display.transcript = text
        display.provisional = false
        display.warning = nil
        display.phase = .ready
        trace?.event(.transcriptionCompleted)
        onFinalTranscript(text)
        scheduleDismissal(id, seconds: 9)
    }

    func interruptForLimit() {
        guard held, let id = sessionID else { return }
        fail(id, MicrophoneError.tooLong.message, reason: .recordingLimit)
    }

    private func receiveAudio(_ event: MicrophoneEvent, id: UUID) {
        guard capture.acceptsInput(id) else { return }
        switch event {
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
            hasSignal = hasSignal || signal
            display.elapsed = duration
            display.signalLevel = rms
            display.microphoneActive = true
            if (channel != nil || fallbackOnly), hasSignal {
                display.phase = .listening
                if !fallbackOnly { display.warning = nil }
            }
            if !fallbackOnly { enqueue(pcm, id: id) }
            if duration >= 120 {
                fail(id, MicrophoneError.tooLong.message, reason: .recordingLimit)
            }
        }
    }

    private func receiveTranscript(_ event: LiveTranscriptEvent, id: UUID) {
        guard sessionID == id,
              !fallbackOnly,
              display.phase != .ready,
              display.phase != .failed,
              display.phase != .idle else { return }
        switch event {
        case .failure(let error):
            if error.allowsFinalFallback, fallback != nil,
               fallback?.configurationIssue == nil {
                if held {
                    fallbackOnly = true
                    liveFailure = error
                    display.warning = "Live transcription unavailable; recording continues."
                    senderTask?.cancel()
                    senderTask = nil
                    if let channel { Task { await channel.cancel() } }
                    channel = nil
                    pending.removeAll()
                    pendingBytes = 0
                }
                // During finalization the finishing task will see the socket
                // error and either finish or run the single Groq fallback.
            } else {
                fail(id, error.userMessage, reason: error.traceFailure)
            }
        case .interim, .final:
            if case .interim = event, !loggedFirstInterim {
                loggedFirstInterim = true
                trace?.event(.transcriptionFirstInterim)
            }
            if case .final = event, !loggedFirstFinal {
                loggedFirstFinal = true
                trace?.event(.transcriptionFirstFinal)
            }
            transcript.apply(event)
            display.transcript = transcript.displayText
            display.provisional = !transcript.interim.isEmpty
            if display.phase == .listening { display.warning = nil }
        }
    }

    private func enqueue(_ pcm: Data, id: UUID) {
        guard sessionID == id, !pcm.isEmpty else { return }
        queuedAudioBytes += pcm.count
        pendingBytes += pcm.count
        guard pendingBytes <= maxPendingBytes else {
            fail(id, "Gemini connection is too slow to accept audio. Recording stopped.",
                 reason: .providerUnavailable)
            return
        }
        pending.append(pcm)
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
                    guard sessionID == id, !Task.isCancelled, !fallbackOnly else { break }
                    if sentAudioBytes == 0 { trace?.event(.transcriptionFirstAudioSent) }
                    sentAudioBytes += pcm.count
                }
                catch {
                    if sessionID == id, !Task.isCancelled, !fallbackOnly {
                        let failure = (error as? TranscriptionError ?? .network)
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
        capture.cancel()
        cancelProviderTasks()
    }

    private func cancelProviderTasks() {
        hasSignal = false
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
        fallbackOnly = false
        liveFailure = nil
        fallbackAttempted = false
        fallbackFailure = nil
        transcript = LiveTranscriptAccumulator()
    }
}
