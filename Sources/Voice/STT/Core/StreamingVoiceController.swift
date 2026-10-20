import Foundation

/// Live recognizer session owner. A press opens exactly one microphone and one
/// provider stream. UI state stays on MainActor; ordered, bounded PCM delivery
/// bridges capture with network or local inference latency.
@MainActor
final class StreamingVoiceController: VoiceInteractionHandling {
    private var trace: InteractionTraceSession?
    private var loggedFirstFrames = false
    private var loggedFirstSignal = false
    private var loggedFirstInterim = false
    private var loggedFirstFinal = false
    private let recorder: any VoiceCapturing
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
    private var hasSignal = false
    private var channel: (any LiveTranscriptionChannel)?
    private var transcriptRevision: UInt64 = 0
    private var pending = [Data]()
    private var pendingBytes = 0
    private var queuedAudioBytes = 0
    private var sentAudioBytes = 0
    private let maxPendingBytes = 9 * 16_000 * 2
    private var connectTask: Task<(any LiveTranscriptionChannel)?, Never>?
    private var senderTask: Task<Void, Never>?
    private var finishingTask: Task<Void, Never>?

    init(
        recorder: any VoiceCapturing,
        provider: any LiveTranscriptionProvider,
        publish: @escaping @MainActor (VoiceDisplay) -> Void,
        onFinalTranscript: @escaping @MainActor (String, UUID) -> Void = { _, _ in }
    ) {
        self.recorder = recorder
        self.capture = VoiceCaptureLifecycle(recorder: recorder)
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
        let id = capture.begin()
        display = VoiceDisplay(
            phase: .preparing,
            warning: provider.presentation.preparing,
            streaming: true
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
                if capture.hasFrames, hasSignal || provider.presentation.local, held {
                    display.phase = .listening
                }
                display.warning = nil
                beginSending(id: id)
                return opened
            } catch {
                guard sessionID == id, !Task.isCancelled else { return nil }
                let issue = (error as? TranscriptionError) ?? provider.presentation.unexpectedFailure
                fail(id, issue.userMessage, reason: issue.traceFailure)
                return nil
            }
        }
    }

    func release() {
        guard held, let id = sessionID else { return }
        trace?.event(.transcriptionFinalizing)
        guard capture.release(id: id) else {
            cancelEmptyCapture()
            return
        }
        display.microphoneActive = false
        display.phase = .finalizing
        display.warning = "Finishing live transcription…"
        finishingTask = Task { [weak self] in
            guard let self else { return }
            let recording = await recorder.stop(sessionID: id)
            guard sessionID == id, !Task.isCancelled else { return }
            guard let recording, recording.frameCount > 0 else {
                cancelEmptyCapture()
                return
            }
            guard provider.presentation.local || recording.isUsable else {
                let hasNoSignal = recording.rms <= 0.00002
                fail(id, hasNoSignal ? MicrophoneError.noSignal.message
                     : "Recording was too short. Hold the shortcut longer.",
                     reason: hasNoSignal ? .microphoneNoSignal : .microphoneNoSamples)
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
                let error = provider.presentation.unexpectedFailure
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
                guard case .transcript(let finalText) = result else {
                    trace?.event(.transcriptionNoSpeech)
                    cancelCurrent()
                    display = VoiceDisplay()
                    return
                }
                let text = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw TranscriptionError.empty }
                publishFinal(text, id: id)
                await open.cancel()
            } catch is CancellationError {
                return
            } catch {
                guard sessionID == id, !Task.isCancelled else { return }
                let failure = (error as? TranscriptionError ?? provider.presentation.unexpectedFailure)
                fail(id, failure.userMessage, reason: failure.traceFailure)
            }
        }
    }

    func cancel() {
        if held { trace?.event(.interactionCancelled, failure: .userCancelled) }
        cancelCurrent()
        display = VoiceDisplay()
    }

    private func cancelEmptyCapture() {
        trace?.event(.interactionCancelled, failure: .userCancelled)
        cancel()
    }

    private func publishFinal(_ text: String, id: UUID) {
        guard sessionID == id else { return }
        display.transcript = text
        display.provisional = false
        display.warning = nil
        display.phase = .ready
        trace?.event(.transcriptionCompleted)
        trace?.captureText(text, kind: .transcript)
        onFinalTranscript(text, id)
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
            if channel != nil, hasSignal || provider.presentation.local {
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
            let error: TranscriptionError = provider.presentation.local ? .localBacklog : .serviceUnavailable
            fail(id, provider.presentation.local ? error.userMessage : "Gemini connection is too slow to accept audio. Recording stopped.",
                 reason: error.traceFailure)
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
                        let failure = (error as? TranscriptionError ?? provider.presentation.unexpectedFailure)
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
        transcriptRevision = 0
    }
}
