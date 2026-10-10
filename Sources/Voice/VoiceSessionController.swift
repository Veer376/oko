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

struct VoiceDisplay: Equatable, Sendable {
    var phase: VoicePhase = .idle
    var transcript = ""
    var warning: String?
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
    private let provider: any TranscriptionProvider
    private let publish: @MainActor (VoiceDisplay) -> Void
    private let onFinalTranscript: @MainActor (String) -> Void

    private(set) var display = VoiceDisplay() {
        didSet { publish(display) }
    }
    private(set) var currentSession: UUID?
    private var held = false
    private var engineStarted = false
    private var framesReceived = false
    private var assembler = TranscriptAssembler()
    private var policy = PreviewPolicy()
    private var previewInFlight = false
    private var startTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var dismissalTask: Task<Void, Never>?

    init(
        recorder: any VoiceCapturing,
        provider: any TranscriptionProvider,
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
        trace?.event(.voicePreparing)
        let id = UUID()
        currentSession = id
        held = true
        assembler = TranscriptAssembler()
        policy = PreviewPolicy()
        previewInFlight = false
        framesReceived = false
        engineStarted = false
        display = VoiceDisplay(phase: .preparing)
        if let issue = provider.configurationIssue {
            fail(id: id, message: issue.userMessage, reason: issue.traceFailure)
            return
        }

        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await recorder.start(sessionID: id) { [weak self] event in
                    self?.handle(event, for: id)
                }
                guard currentSession == id, held, !Task.isCancelled else {
                    recorder.abort(sessionID: id)
                    return
                }
                engineStarted = true
                display.microphoneActive = true
                watchdogTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2.5))
                    guard !Task.isCancelled else { return }
                    self?.checkMicrophoneStartup(id: id)
                }
            } catch is CancellationError {
                // Expected when the user releases before permission/start completes.
            } catch let error as MicrophoneError {
                guard currentSession == id, held else { return }
                fail(id: id, message: error.message, reason: error.traceFailure)
            } catch {
                guard currentSession == id, held else { return }
                fail(id: id, message: MicrophoneError.startFailed.message,
                     reason: .microphoneStartupFailed)
            }
        }
    }

    func release() {
        guard held, let id = currentSession else { return }
        trace?.event(.transcriptionFinalizing)
        held = false
        startTask?.cancel()
        watchdogTask?.cancel()
        previewTask?.cancel()
        previewInFlight = false
        if !engineStarted {
            recorder.abort(sessionID: id)
            display.microphoneActive = false
            display.phase = .failed
            display.warning = "Released before microphone became ready. Try again."
            scheduleDismissal(id: id, after: 8)
            return
        }
        // Must release hardware immediately, before file serialization or any network await.
        recorder.halt(sessionID: id)
        display.microphoneActive = false
        display.phase = .finalizing
        display.provisional = !assembler.previewText.isEmpty
        finishTask = Task { [weak self] in
            guard let self else { return }
            let clip = await recorder.stop(sessionID: id)
            guard currentSession == id, !Task.isCancelled else { return }
            guard let clip, clip.frameCount > 0 else {
                fail(id: id, message: MicrophoneError.noSamples.message,
                     reason: .microphoneNoSamples)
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
                let text = try await provider.transcribe(clip, purpose: .final, language: nil)
                guard currentSession == id, !Task.isCancelled else { return }
                assembler.acceptFinal(text)
                display.transcript = assembler.previewText
                display.provisional = false
                display.warning = nil
                display.phase = .ready
                trace?.event(.transcriptionCompleted)
                onFinalTranscript(text)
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

    /// Non-microphone menu preview, safe even without permission.
    func previewUI() {
        cancelCurrent()
        let id = UUID()
        currentSession = id
        display = VoiceDisplay(
            phase: .demo,
            transcript: "Live text will appear here as you speak.",
            elapsed: 4,
            provisional: true,
            microphoneActive: false
        )
        scheduleDismissal(id: id, after: 3)
    }

    private func handle(_ event: MicrophoneEvent, for id: UUID) {
        guard currentSession == id, held else { return }
        switch event {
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
            framesReceived = true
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
                let text = try await provider.transcribe(clip, purpose: .preview, language: nil)
                guard currentSession == id, held, !Task.isCancelled else { return }
                assembler.acceptPreview(text)
                display.transcript = assembler.previewText
                display.provisional = true
                display.warning = nil
                trace?.event(.transcriptionPreviewCompleted)
            } catch is CancellationError {
                // Superseded by release or another session.
            } catch let error as TranscriptionError {
                guard currentSession == id, held, !Task.isCancelled else { return }
                trace?.event(.transcriptionPreviewFailed, failure: error.traceFailure)
                display.warning = error.userMessage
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
                display.warning = TranscriptionError.network.userMessage
            }
            if currentSession == id { previewInFlight = false }
        }
    }

    private func checkMicrophoneStartup(id: UUID) {
        guard currentSession == id, held, !framesReceived else { return }
        fail(id: id, message: MicrophoneError.noSamples.message,
             reason: .microphoneNoSamples)
    }

    func interruptForLimit() {
        guard held, let id = currentSession else { return }
        fail(id: id, message: MicrophoneError.tooLong.message,
             reason: .recordingLimit)
    }

    private func fail(id: UUID, message: String, reason: TraceFailure = .unknown) {
        guard currentSession == id else { return }
        trace?.event(.interactionFailed, failure: reason)
        held = false
        startTask?.cancel()
        previewTask?.cancel()
        finishTask?.cancel()
        watchdogTask?.cancel()
        recorder.abort(sessionID: id)
        engineStarted = false
        display.microphoneActive = false
        display.provisional = !display.transcript.isEmpty
        display.phase = .failed
        display.warning = message
        scheduleDismissal(id: id, after: 12)
    }

    private func scheduleDismissal(id: UUID, after seconds: Double) {
        dismissalTask?.cancel()
        dismissalTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, currentSession == id, !held else { return }
            // Keep transcript/error in the menu through AppCoordinator; only hide the overlay.
            var next = display
            next.phase = .idle
            display = next
        }
    }

    private func cancelCurrent() {
        let oldSession = currentSession
        startTask?.cancel()
        previewTask?.cancel()
        finishTask?.cancel()
        watchdogTask?.cancel()
        dismissalTask?.cancel()
        startTask = nil
        previewTask = nil
        finishTask = nil
        watchdogTask = nil
        dismissalTask = nil
        held = false
        engineStarted = false
        if let oldSession { recorder.abort(sessionID: oldSession) }
        currentSession = nil
    }
}
