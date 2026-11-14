import Foundation

/// One capture transfers once into the existing attachment lifetime.
@MainActor
final class InvocationContextLease {
    let id = UUID()
    private enum State { case owned, transferred, discarded }
    private var state = State.owned
    private let task: Task<CodexAttachment?, Never>
    private let store: any AttachmentStoring

    init(source: WindowContextSource?, invokedAt: Date = Date(), store: any AttachmentStoring,
         capturer: any WindowContextCapturing = NativeWindowContext(),
         onReady: @escaping @MainActor (CodexAttachment?, String?) -> Void = { _, _ in },
         onComposer: @escaping @MainActor (ComposerTarget?, _ skipped: String?) -> Void = { _, _ in }) {
        self.store = store
        let composer = ComposerTargetBox()
        let capturer = ComposerRecordingCapturer(base: capturer, composer: composer)
        task = Task {
            var attachment: CodexAttachment?, failure: String?
            do { attachment = try await store.stageContext(source, invokedAt: invokedAt, capturer: capturer) }
            catch { failure = error.localizedDescription }
            // The composer is reported even when the request was dropped: a capture that
            // finished stays usable, and one that did not says why.
            let cancelled = Task.isCancelled, target = composer.value
            onComposer(target, target == nil ? composer.skipped ?? (cancelled ? "captureCancelled" : "captureFailed") : nil)
            if !cancelled { onReady(attachment, failure) }
            return attachment
        }
    }
    func take() async -> AttachmentLease? {
        let result = await withTaskCancellationHandler { await task.value } onCancel: {
            Task { @MainActor [weak self] in self?.discard() }
        }
        guard !Task.isCancelled, state == .owned else { return nil }
        state = .transferred
        return result.map { AttachmentLease(attachment: $0, store: store) }
    }
    func discard() {
        guard state == .owned else { return }
        state = .discarded; task.cancel()
        let task = task, store = store
        Task { if let attachment = await task.value { await store.discard(attachment.id) } }
    }
    deinit {
        guard state == .owned else { return }
        task.cancel()
        let task = task, store = store
        Task { if let attachment = await task.value { await store.discard(attachment.id) } }
    }
}

/// Carries the composer handle past the attachment store, which keeps only files.
private final class ComposerTargetBox: @unchecked Sendable {
    private let lock = NSLock()
    private var target: ComposerTarget?, reason: String?
    var value: ComposerTarget? { lock.withLock { target } }
    var skipped: String? { lock.withLock { reason } }
    func set(_ target: ComposerTarget?, skipped: String?) { lock.withLock { self.target = target; reason = skipped } }
}

private struct ComposerRecordingCapturer: WindowContextCapturing {
    let base: any WindowContextCapturing
    let composer: ComposerTargetBox
    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        let capture = try await base.capture(source, invokedAt: invokedAt)
        composer.set(capture.composer, skipped: capture.composerSkip)
        return capture
    }
}

@MainActor
final class RecordingContextBinding {
    enum Destination: Equatable {
        case submit
        case composerDraft(UUID)
    }
    struct Request {
        let recordingID: UUID
        let invocationID: UUID
        let context: InvocationContextLease?
        let trace: InteractionTraceSession?
        let instructions: ResponseStyleContext
        let destination: Destination
    }
    private var request: Request?
    func bind(_ recordingID: UUID, invocationID: UUID, context: InvocationContextLease?, trace: InteractionTraceSession?,
              instructions: ResponseStyleContext = .init(), destination: Destination = .submit) {
        cancel(); request = .init(recordingID: recordingID, invocationID: invocationID, context: context, trace: trace, instructions: instructions, destination: destination)
    }
    func take(_ recordingID: UUID) -> Request? {
        guard request?.recordingID == recordingID else { return nil }
        defer { request = nil }
        return request
    }
    func cancel() { request?.context?.discard(); request = nil }
}
