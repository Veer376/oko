import Foundation

/// One capture transfers once into the existing attachment lifetime.
@MainActor
final class InvocationContextLease {
    let id: UUID
    let invokedAt: Date
    private enum State { case owned, transferred, discarded }
    private var state = State.owned
    private let task: Task<AgentAttachment?, Never>
    private let store: any AttachmentStoring
    /// `take(within:)` waiting for the capture.
    private var waiter: CheckedContinuation<AgentAttachment?, Never>?

    init(id: UUID = UUID(), source: WindowContextSource?, invokedAt: Date = Date(), store: any AttachmentStoring,
         capturer: any WindowContextCapturing = NativeWindowContext(),
         onReady: @escaping @MainActor (AgentAttachment?, String?) -> Void = { _, _ in },
         onComposer: @escaping @MainActor (ComposerTarget?, _ skipped: String?) -> Void = { _, _ in },
         onDisplaySnapshot: @escaping @MainActor (DisplaySnapshot?) -> Void = { _ in }) {
        self.id = id
        self.invokedAt = invokedAt
        self.store = store
        let composer = ComposerTargetBox()
        let displayBox = DisplaySnapshotBox()
        let capturer = ComposerRecordingCapturer(base: capturer, composer: composer, displayBox: displayBox)
        task = Task {
            var attachment: AgentAttachment?, failure: String?
            do { attachment = try await store.stageContext(source, invokedAt: invokedAt, capturer: capturer) }
            catch { failure = error.localizedDescription }
            // The composer is reported even when the request was dropped: a capture that
            // finished stays usable, and one that did not says why.
            let cancelled = Task.isCancelled, target = composer.value
            onComposer(target, target == nil ? composer.skipped ?? (cancelled ? "captureCancelled" : "captureFailed") : nil)
            if !cancelled {
                var snapshot = displayBox.value
                if let existing = snapshot,
                   existing.imagePath.isEmpty,
                   let path = attachment?.context?.screenshotPath,
                   !path.isEmpty {
                    snapshot = DisplaySnapshot(
                        id: existing.id,
                        invokedAt: existing.invokedAt,
                        capturedAt: existing.capturedAt,
                        signature: existing.signature,
                        encodedWidth: existing.encodedWidth,
                        encodedHeight: existing.encodedHeight,
                        imagePath: path
                    )
                }
                onDisplaySnapshot(snapshot)
                onReady(attachment, failure)
            }
            return attachment
        }
    }
    /// The capture once it is ready. One that takes longer than `limit` is given up and deleted.
    func take(within limit: Duration? = nil) async -> AttachmentLease? {
        guard waiter == nil else { return nil }
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { waiter in
                self.waiter = waiter
                Task { self.resume(with: await self.task.value) }
                guard let limit else { return }
                Task {
                    try? await Task.sleep(for: limit)
                    guard self.waiter != nil else { return }
                    self.discard()
                    self.resume(with: nil)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.discard() }
        }
        guard !Task.isCancelled, state == .owned else { return nil }
        state = .transferred
        return result.map { AttachmentLease(attachment: $0, store: store) }
    }
    private func resume(with attachment: AgentAttachment?) {
        waiter?.resume(returning: attachment)
        waiter = nil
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

private final class DisplaySnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: DisplaySnapshot?
    var value: DisplaySnapshot? { lock.withLock { snapshot } }
    func set(_ snapshot: DisplaySnapshot?) { lock.withLock { self.snapshot = snapshot } }
}

private struct ComposerRecordingCapturer: WindowContextCapturing {
    let base: any WindowContextCapturing
    let composer: ComposerTargetBox
    let displayBox: DisplaySnapshotBox
    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        let capture = try await base.capture(source, invokedAt: invokedAt)
        composer.set(capture.composer, skipped: capture.composerSkip)
        displayBox.set(capture.displaySnapshot)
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
        var context: InvocationContextLease?
        var extraAttachments: [AttachmentLease]
        let trace: InteractionTraceSession?
        let destination: Destination
    }
    private var request: Request?
    /// The newest capture, sent already or not. An older one that finishes late counts for nothing.
    private(set) var latestContext: UUID?
    /// When the recording's present capture was started.
    var capturedAt: Date? { request?.context?.invokedAt }
    func bind(_ recordingID: UUID, invocationID: UUID, context: InvocationContextLease?,
              extraAttachments: [AttachmentLease] = [], trace: InteractionTraceSession?,
              destination: Destination = .submit) {
        cancel()
        request = .init(recordingID: recordingID, invocationID: invocationID, context: context,
                        extraAttachments: extraAttachments, trace: trace, destination: destination)
        latestContext = context?.id
    }
    func replaceExtraAttachments(_ attachments: [AttachmentLease]) -> Bool {
        guard var current = request else { return false }
        current.extraAttachments.forEach { $0.discard() }
        current.extraAttachments = attachments
        request = current
        return true
    }
    /// The recording goes on with a newer look at the screen; the earlier one is deleted.
    func replaceContext(_ context: InvocationContextLease) {
        guard request != nil else { context.discard(); return }
        request?.context?.discard()
        request?.context = context
        latestContext = context.id
    }
    func take(_ recordingID: UUID) -> Request? {
        guard request?.recordingID == recordingID else { return nil }
        defer { request = nil }
        return request
    }
    func cancel() {
        request?.context?.discard()
        request?.extraAttachments.forEach { $0.discard() }
        request = nil
    }
}
