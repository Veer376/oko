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
    private let provider: any LiveTranscriptionProvider
    private let publish: @MainActor (VoiceDisplay) -> Void
    private let onFinalTranscript: @MainActor (String) -> Void
    private(set) var display = VoiceDisplay() {
        didSet { publish(display) }
    }
    private(set) var sessionID: UUID?
    private var held = false
    private var captureReady = false
    private var audioDelivered = false
    private var hasSignal = false
    private var channel: (any LiveTranscriptionChannel)?
    private var transcript = LiveTranscriptAccumulator()
    private var pending = [Data]()
    private var pendingBytes = 0
    private var queuedAudioBytes = 0
    private let maxPendingBytes = 9 * 16_000 * 2
    private var recorderTask: Task<Void, Never>?
    private var connectTask: Task<(any LiveTranscriptionChannel)?, Never>?
    private var senderTask: Task<Void, Never>?
    private var finishingTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var dismissal: Task<Void, Never>?

    init(
        recorder: any VoiceCapturing,
        provider: any LiveTranscriptionProvider,
        publish: @escaping @MainActor (VoiceDisplay) -> Void,
        onFinalTranscript: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.recorder = recorder
        self.provider = provider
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
        loggedFirstFrames = false
        loggedFirstSignal = false
        loggedFirstInterim = false
        loggedFirstFinal = false
        trace?.event(.voicePreparing)
        trace?.event(.transcriptionConnecting)
        let id = UUID()
        sessionID = id
        held = true
        display = VoiceDisplay(
            phase: .preparing,
            warning: "Connecting to Gemini Live…",
            streaming: true
        )
        if let problem = provider.configurationIssue {
            fail(id, problem.userMessage, reason: problem.traceFailure)
            return
        }
        recorderTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await recorder.start(sessionID: id) { [weak self] event in
                    self?.receiveAudio(event, id: id)
                }
                guard sessionID == id, held, !Task.isCancelled else {
                    recorder.abort(sessionID: id)
                    return
                }
                captureReady = true
                display.microphoneActive = true
                watchdog = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2.5))
                    guard !Task.isCancelled else { return }
                    self?.checkFirstFrames(id)
                }
            } catch is CancellationError {
                return
            } catch let error as MicrophoneError {
                guard sessionID == id, held else { return }
                fail(id, error.message, reason: error.traceFailure)
            } catch {
                guard sessionID == id, held else { return }
                fail(id, MicrophoneError.startFailed.message, reason: .microphoneStartupFailed)
            }
        }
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
                if audioDelivered, hasSignal, held {
                    display.phase = .listening
                }
                display.warning = nil
                beginSending(id: id)
                return opened
            } catch {
                guard sessionID == id, !Task.isCancelled else { return nil }
                let issue = (error as? TranscriptionError) ?? .network
                fail(id, issue.userMessage, reason: issue.traceFailure)
                return nil
            }
        }
    }

    func release() {
        guard held, let id = sessionID else { return }
        trace?.event(.transcriptionFinalizing)
        held = false
        watchdog?.cancel()
        recorderTask?.cancel()
        guard captureReady else {
            fail(id, "Released before microphone became ready. Try again.",
                 reason: .microphoneStartupFailed)
            return
        }
        // Hardware stops synchronously at key-up, never after a WebSocket call.
        recorder.halt(sessionID: id)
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
            // Include resampler tail and any callbacks delivered after key-up.
            let raw = recording.wav.dropFirst(44)
            if queuedAudioBytes < raw.count {
                enqueue(Data(raw.dropFirst(queuedAudioBytes)), id: id)
            }
            // Connection can still be establishing when the user releases.
            guard let open = await connectTask?.value, sessionID == id,
                  !Task.isCancelled else { return }
            beginSending(id: id)
            await senderTask?.value
            guard sessionID == id, !Task.isCancelled else { return }
            do {
                let finalText = try await open.finish()
                guard sessionID == id, !Task.isCancelled else { return }
                let text = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw TranscriptionError.empty }
                display.transcript = text
                display.provisional = false
                display.warning = nil
                display.phase = .ready
                trace?.event(.transcriptionCompleted)
                onFinalTranscript(text)
                scheduleDismissal(id, seconds: 9)
                await open.cancel()
            } catch is CancellationError {
                return
            } catch {
                guard sessionID == id, !Task.isCancelled else { return }
                let failure = (error as? TranscriptionError ?? .network)
                fail(id, failure.userMessage, reason: failure.traceFailure)
            }
        }
    }

    func cancel() {
        if held { trace?.event(.interactionCancelled, failure: .userCancelled) }
        cancelCurrent()
        display = VoiceDisplay()
    }

    func previewUI() {
        cancelCurrent()
        let id = UUID()
        sessionID = id
        display = VoiceDisplay(
            phase: .demo,
            transcript: "Gemini streaming transcript will appear here.",
            elapsed: 3, provisional: true, streaming: true
        )
        scheduleDismissal(id, seconds: 3)
    }

    func interruptForLimit() {
        guard held, let id = sessionID else { return }
        fail(id, MicrophoneError.tooLong.message, reason: .recordingLimit)
    }

    private func receiveAudio(_ event: MicrophoneEvent, id: UUID) {
        guard sessionID == id, held else { return }
        switch event {
        case .failure(let error):
            trace?.event(.microphoneInterrupted, failure: error.traceFailure)
            fail(id, error.message, reason: error.traceFailure)
        case .frames(let duration, let rms, let signal, let pcm):
            guard duration >= display.elapsed else { return }
            if !loggedFirstFrames {
                loggedFirstFrames = true
                trace?.event(.microphoneFirstFrames)
            }
            if signal && !loggedFirstSignal {
                loggedFirstSignal = true
                trace?.event(.microphoneFirstSignal)
            }
            audioDelivered = true
            hasSignal = hasSignal || signal
            display.elapsed = duration
            display.signalLevel = rms
            display.microphoneActive = true
            if channel != nil, hasSignal {
                display.phase = .listening
                display.warning = nil
            }
            enqueue(pcm, id: id)
            if duration >= 120 {
                fail(id, MicrophoneError.tooLong.message, reason: .recordingLimit)
            }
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
                do { try await open.sendPCM(pcm) }
                catch {
                    if sessionID == id {
                        let failure = (error as? TranscriptionError ?? .network)
                        fail(id, failure.userMessage, reason: failure.traceFailure)
                    }
                    break
                }
            }
            if sessionID == id { senderTask = nil }
        }
    }

    private func checkFirstFrames(_ id: UUID) {
        guard sessionID == id, held, !audioDelivered else { return }
        fail(id, MicrophoneError.noSamples.message, reason: .microphoneNoSamples)
    }

    private func scheduleDismissal(_ id: UUID, seconds: Double) {
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, sessionID == id, !held else { return }
            display.phase = .idle
        }
    }

    private func fail(_ id: UUID, _ message: String, reason: TraceFailure = .unknown) {
        guard sessionID == id else { return }
        trace?.event(.interactionFailed, failure: reason)
        cancelCurrent()
        display.phase = .failed
        display.microphoneActive = false
        display.provisional = !display.transcript.isEmpty
        display.warning = message
        // Retain the failure status long enough for the user to read it.
        sessionID = id
        scheduleDismissal(id, seconds: 12)
    }

    private func cancelCurrent() {
        let previous = sessionID
        sessionID = nil
        held = false
        captureReady = false
        audioDelivered = false
        hasSignal = false
        recorderTask?.cancel()
        connectTask?.cancel()
        senderTask?.cancel()
        finishingTask?.cancel()
        watchdog?.cancel()
        dismissal?.cancel()
        if let previous { recorder.abort(sessionID: previous) }
        if let channel { Task { await channel.cancel() } }
        channel = nil
        recorderTask = nil
        connectTask = nil
        senderTask = nil
        finishingTask = nil
        pending.removeAll()
        pendingBytes = 0
        queuedAudioBytes = 0
        transcript = LiveTranscriptAccumulator()
    }
}
