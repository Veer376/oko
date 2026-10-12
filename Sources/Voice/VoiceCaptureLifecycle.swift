import Foundation

/// Owns the microphone portion of a push-to-talk session for either provider.
/// Transcription and network tasks deliberately remain provider-specific.
/// All state transitions and callbacks are confined to the main actor.
@MainActor
final class VoiceCaptureLifecycle {
    private let recorder: any VoiceCapturing

    private(set) var sessionID: UUID?
    private(set) var isHeld = false
    private(set) var isReady = false
    private(set) var hasFrames = false
    private var failed = false

    private var startTask: Task<Void, Never>?
    private var firstFramesTask: Task<Void, Never>?
    private var dismissalTask: Task<Void, Never>?

    init(recorder: any VoiceCapturing) {
        self.recorder = recorder
    }

    /// Starting another session invalidates the old one's permission, tap and timer callbacks.
    func begin() -> UUID {
        cancel()
        let id = UUID()
        sessionID = id
        isHeld = true
        return id
    }

    func acceptsInput(_ id: UUID) -> Bool {
        sessionID == id && isHeld && !failed
    }

    func start(
        id: UUID,
        onEvent: @escaping @MainActor (MicrophoneEvent) -> Void,
        onReady: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (MicrophoneError) -> Void
    ) {
        guard acceptsInput(id) else { return }
        startTask = Task { [weak self] in
            guard let self else { return }
            // Key-up/new press may precede this scheduled task's first execution.
            guard acceptsInput(id), !Task.isCancelled else { return }
            do {
                try await recorder.start(sessionID: id) { [weak self] event in
                    guard let self, self.acceptsInput(id) else { return }
                    onEvent(event)
                }
                guard acceptsInput(id), !Task.isCancelled else {
                    recorder.abort(sessionID: id)
                    return
                }
                isReady = true
                onReady()
                armFirstFramesWatchdog(id: id, onFailure: onFailure)
            } catch is CancellationError {
                // Key-up or a newer session superseded microphone startup.
            } catch let error as MicrophoneError {
                guard acceptsInput(id), !Task.isCancelled else { return }
                onFailure(error)
            } catch {
                guard acceptsInput(id), !Task.isCancelled else { return }
                onFailure(.startFailed)
            }
        }
    }

    /// Device reconfiguration suspends input; the no-frames watchdog must
    /// measure the new engine, not the original engine's startup deadline.
    func recoverStarted(id: UUID, onFailure: @escaping @MainActor (MicrophoneError) -> Void) {
        guard acceptsInput(id) else { return }
        hasFrames = false
        armFirstFramesWatchdog(id: id, onFailure: onFailure)
    }

    private func armFirstFramesWatchdog(
        id: UUID, onFailure: @escaping @MainActor (MicrophoneError) -> Void
    ) {
        firstFramesTask?.cancel()
        firstFramesTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) }
            catch { return }
            guard let self, self.acceptsInput(id), !self.hasFrames else { return }
            onFailure(.noSamples)
        }
    }

    @discardableResult
    func markFrames(id: UUID) -> Bool {
        guard acceptsInput(id) else { return false }
        hasFrames = true
        firstFramesTask?.cancel()
        firstFramesTask = nil
        return true
    }

    /// Stops hardware synchronously, before either provider begins asynchronous finalization.
    /// Returns false if release cancelled startup, so the caller can finish neutrally.
    @discardableResult
    func release(id: UUID) -> Bool {
        guard acceptsInput(id) else { return false }
        isHeld = false
        startTask?.cancel()
        firstFramesTask?.cancel()
        startTask = nil
        firstFramesTask = nil
        if isReady { recorder.halt(sessionID: id) }
        else { recorder.abort(sessionID: id) }
        return isReady
    }

    /// Terminal errors retain session identity for an error-dismissal timer,
    /// but prevent later audio callbacks from reviving the failed session.
    @discardableResult
    func fail(id: UUID) -> Bool {
        guard sessionID == id, !failed else { return false }
        failed = true
        isHeld = false
        isReady = false
        startTask?.cancel()
        firstFramesTask?.cancel()
        startTask = nil
        firstFramesTask = nil
        recorder.abort(sessionID: id)
        return true
    }

    func dismiss(after seconds: Double, id: UUID, action: @escaping @MainActor () -> Void) {
        dismissalTask?.cancel()
        dismissalTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return }
            guard let self, self.sessionID == id, !self.isHeld else { return }
            action()
        }
    }

    func cancel() {
        let previous = sessionID
        sessionID = nil
        isHeld = false
        isReady = false
        hasFrames = false
        failed = false
        startTask?.cancel()
        firstFramesTask?.cancel()
        dismissalTask?.cancel()
        startTask = nil
        firstFramesTask = nil
        dismissalTask = nil
        if let previous { recorder.abort(sessionID: previous) }
    }
}
