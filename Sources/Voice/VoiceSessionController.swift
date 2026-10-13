import Foundation

enum VoicePhase: Equatable, Sendable {
    case idle
    case demo
    case preparing
    case listening
    case finalizing
    case ready
    case failed
}

enum VoiceFailureCategory: Equatable, Sendable {
    case microphonePermission, microphoneInput, transcription

    var guidance: String {
        switch self {
        case .microphonePermission: "Allow microphone access in System Settings"
        case .microphoneInput: "Check the selected input device and try again"
        case .transcription: "Check your connection or retry transcription"
        }
    }

    static func forFailure(_ reason: TraceFailure) -> Self {
        switch reason {
        case .microphoneDenied: .microphonePermission
        case .microphoneUnavailable, .microphoneNoSamples, .microphoneNoSignal,
             .microphoneInterrupted, .microphoneOverloaded, .microphoneTimeout,
             .microphoneStartupFailed, .recordingLimit: .microphoneInput
        default: .transcription
        }
    }
}

struct VoiceDisplay: Equatable, Sendable {
    var phase: VoicePhase = .idle
    var transcript = ""
    var warning: String?
    var failureCategory: VoiceFailureCategory?
    var elapsed: TimeInterval = 0
    var provisional = false
    var signalLevel: Float = 0
    var microphoneActive = false
    var streaming = false

    var title: String {
        switch phase {
        case .idle: "Ready"
        case .demo: "Pill preview"
        case .preparing: "Preparing mic"
        case .listening: "Listening"
        case .finalizing: "Transcribing"
        case .ready: "Transcript ready"
        case .failed: "Voice unavailable"
        }
    }

    var subtitle: String {
        switch phase {
        case .idle: "Hold shortcut to speak"
        case .demo: "No microphone active"
        case .preparing: "Checking microphone input"
        case .listening: "Release to finish"
        case .finalizing: "Microphone is off"
        case .ready: "Microphone is off"
        case .failed: "Microphone is off"
        }
    }

    var isVisible: Bool { phase != .idle }
}

/// Main-actor state owner. All external callbacks must match the session ID;
/// Capture and provider never touch the pill themselves.
@MainActor
final class VoiceSessionController: VoiceInteractionHandling {
    private var trace: InteractionTraceSession?
    private var loggedFirstFrames = false
    private var loggedFirstSignal = false
    private let recorder: any VoiceCapturing
    private let capture: VoiceCaptureLifecycle
    private let provider: any TranscriptionProvider
    private let publish: @MainActor (VoiceDisplay) -> Void
    private let onFinalTranscript: @MainActor (String, UUID) -> Void

    private(set) var display = VoiceDisplay() {
        didSet {
            publish(display)
            let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: display.phase)), running: display.microphoneActive)
            trace?.diagnosticStore?.observe("transcriptionState", subsystem: .transcription, context: trace?.diagnosticContext, details: details)
            if oldValue.phase != display.phase { trace?.diagnosticStore?.emit("voicePhase", subsystem: .transcription, context: trace?.diagnosticContext, details: details) }
        }
    }
    var currentSession: UUID? { capture.sessionID }
    var recordingID: UUID? { currentSession }
    private var held: Bool { capture.isHeld }
    private var assembler = TranscriptAssembler()
    private var policy = PreviewPolicy()
    private var previewInFlight = false
    private var previewTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?

    init(
        recorder: any VoiceCapturing,
        provider: any TranscriptionProvider,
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
        trace?.event(.voicePreparing)
        let id = capture.begin()
        assembler = TranscriptAssembler()
        policy = PreviewPolicy()
        previewInFlight = false
        display = VoiceDisplay(phase: .preparing)
        if let issue = provider.configurationIssue {
            fail(id: id, message: issue.userMessage, reason: issue.traceFailure)
            return
        }

        capture.start(id: id, onEvent: { [weak self] event in
            self?.handle(event, for: id)
        }, onReady: {
            // Real frame events establish microphone activity, not engine.start().
        }, onFailure: { [weak self] error in
            self?.fail(id: id, message: error.message, reason: error.traceFailure)
        })
    }

    func release() {
        guard held, let id = currentSession else { return }
        trace?.event(.transcriptionFinalizing)
        previewTask?.cancel()
        previewInFlight = false
        if !capture.release(id: id) {
            cancelEmptyCapture()
            return
        }
        display.microphoneActive = false
        display.phase = .finalizing
        display.warning = nil // preview warnings cannot outlive the recording
        display.provisional = !assembler.previewText.isEmpty
        finishTask = Task { [weak self] in
            guard let self else { return }
            let clip = await recorder.stop(sessionID: id)
            guard currentSession == id, !Task.isCancelled else { return }
            guard let clip, clip.frameCount > 0 else {
                cancelEmptyCapture()
                return
            }
            guard clip.isUsable else {
                fail(id: id, message: clip.rms <= 0.00002
                     ? MicrophoneError.noSignal.message
                     : "Recording was too short. Hold the shortcut longer.",
                     reason: clip.rms <= 0.00002 ? .microphoneNoSignal : .microphoneNoSamples)
                return
            }
            do {
                trace?.diagnosticStore?.emit("transcriptionClipSubmitted", subsystem: .transcription, context: trace?.diagnosticContext,
                                            details: .init(byteCount: clip.wav.count, frameCount: clip.frameCount))
                let text = try await provider.transcribe(clip, purpose: .final, language: nil)
                guard currentSession == id, !Task.isCancelled else { return }
                assembler.acceptFinal(text)
                trace?.captureText(text, kind: .transcript)
                display.transcript = assembler.previewText
                display.provisional = false
                display.warning = nil
                display.phase = .ready
                trace?.event(.transcriptionCompleted)
                onFinalTranscript(text, id)
                scheduleDismissal(id: id, after: 8)
            } catch is CancellationError {
                // Re-press or explicit cancel.
            } catch let error as TranscriptionError {
                guard currentSession == id, !Task.isCancelled else { return }
                fail(id: id, message: error.userMessage, reason: error.traceFailure)
            } catch {
                guard currentSession == id, !Task.isCancelled else { return }
                fail(id: id, message: TranscriptionError.network.userMessage,
                     reason: .providerNetwork)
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

    private func handle(_ event: MicrophoneEvent, for id: UUID) {
        guard capture.acceptsInput(id) else { return }
        switch event {
        case .recovering:
            capture.recoverStarted(id: id) { [weak self] error in
                self?.fail(id: id, message: error.message, reason: error.traceFailure)
            }
            display.microphoneActive = false
            display.warning = "Reconnecting microphone…"
        case .failure(let error):
            trace?.event(.microphoneInterrupted, failure: error.traceFailure)
            fail(id: id, message: error.message, reason: error.traceFailure)
        case .frames(let duration, let rms, let hasSignal, _):
            guard duration >= display.elapsed else { return }
            if !loggedFirstFrames {
                loggedFirstFrames = true
                trace?.event(.microphoneFirstFrames)
            }
            if hasSignal && !loggedFirstSignal {
                loggedFirstSignal = true
                trace?.event(.microphoneFirstSignal)
            }
            capture.markFrames(id: id)
            var next = display
            next.elapsed = duration
            next.signalLevel = rms
            next.microphoneActive = true
            if hasSignal {
                next.phase = .listening
            } else {
                // Real frames arrive, but digital silence is not evidence of speech.
                next.warning = duration > 2 ? "No audio signal yet. Check microphone mute." : nil
            }
            // One view publication per audio-health event, rather than several
            // SwiftUI root replacements for every elapsed/rms/status field.
            display = next
            if hasSignal { requestPreviewIfNeeded(id: id, duration: duration) }
            if duration >= PreviewPolicy.maximumDuration {
                fail(id: id, message: MicrophoneError.tooLong.message,
                     reason: .recordingLimit)
            }
        }
    }

    private func requestPreviewIfNeeded(id: UUID, duration: TimeInterval) {
        guard policy.canSend(at: duration, isBusy: previewInFlight) else { return }
        trace?.event(.transcriptionPreviewRequested)
        previewInFlight = true
        previewTask = Task { [weak self] in
            guard let self else { return }
            let clip = await recorder.snapshot(lastSeconds: PreviewPolicy.window)
            guard currentSession == id, held, !Task.isCancelled else { return }
            guard let clip, clip.isUsable else {
                previewInFlight = false
                return
            }
            do {
                trace?.diagnosticStore?.emit("transcriptionPreviewSubmitted", subsystem: .transcription, context: trace?.diagnosticContext,
                                            details: .init(byteCount: clip.wav.count, frameCount: clip.frameCount))
                let text = try await provider.transcribe(clip, purpose: .preview, language: nil)
                guard currentSession == id, held, !Task.isCancelled else { return }
                assembler.acceptPreview(text)
                trace?.captureText(text, kind: .transcript)
                display.transcript = assembler.previewText
                display.provisional = true
                display.warning = nil
                trace?.event(.transcriptionPreviewCompleted)
            } catch is CancellationError {
                // Superseded by release or another session.
            } catch let error as TranscriptionError {
                guard currentSession == id, held, !Task.isCancelled else { return }
                trace?.event(.transcriptionPreviewFailed, failure: error.traceFailure)
                // Silence/no recognized words is expected during a preview;
                // it is not a warning while the microphone remains live.
                display.warning = error == .empty ? nil : error.previewMessage
                switch error {
                case .rateLimited(let seconds):
                    policy.backOff(from: duration, retryAfter: seconds)
                case .unauthorized, .notConfigured, .unsupportedAudio:
                    policy.disable()
                case .serviceUnavailable, .network, .timeout:
                    policy.backOff(from: duration, retryAfter: nil)
                default: break
                }
            } catch {
                guard currentSession == id, held, !Task.isCancelled else { return }
                trace?.event(.transcriptionPreviewFailed, failure: .providerNetwork)
                display.warning = TranscriptionError.network.previewMessage
            }
            if currentSession == id { previewInFlight = false }
        }
    }

    func interruptForLimit() {
        guard held, let id = currentSession else { return }
        fail(id: id, message: MicrophoneError.tooLong.message,
             reason: .recordingLimit)
    }

    private func fail(id: UUID, message: String, reason: TraceFailure = .unknown) {
        guard capture.fail(id: id) else { return }
        trace?.event(.interactionFailed, failure: reason)
        previewTask?.cancel()
        finishTask?.cancel()
        display.microphoneActive = false
        display.provisional = !display.transcript.isEmpty
        display.phase = .failed
        display.warning = message
        display.failureCategory = .forFailure(reason)
        scheduleDismissal(id: id, after: 12)
    }

    private func scheduleDismissal(id: UUID, after seconds: Double) {
        capture.dismiss(after: seconds, id: id) { [weak self] in
            guard let self else { return }
            // Keep transcript/error in the menu through AppCoordinator; only hide the overlay.
            var next = display
            next.phase = .idle
            display = next
        }
    }

    private func cancelCurrent() {
        previewTask?.cancel()
        finishTask?.cancel()
        previewTask = nil
        finishTask = nil
        capture.cancel()
    }
}
