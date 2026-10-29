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
         onReady: @escaping @MainActor (CodexAttachment?, String?) -> Void = { _, _ in }) {
        self.store = store
        task = Task {
            do {
                let attachment = try await store.stageContext(source, invokedAt: invokedAt, capturer: capturer)
                if !Task.isCancelled { onReady(attachment, nil) }
                return attachment
            } catch {
                if !Task.isCancelled { onReady(nil, error.localizedDescription) }
                return nil
            }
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
        let instructions: CompanionInstructionContext
        let destination: Destination
    }
    private var request: Request?
    func bind(_ recordingID: UUID, invocationID: UUID, context: InvocationContextLease?, trace: InteractionTraceSession?,
              instructions: CompanionInstructionContext = .init(), destination: Destination = .submit) {
        cancel(); request = .init(recordingID: recordingID, invocationID: invocationID, context: context, trace: trace, instructions: instructions, destination: destination)
    }
    func take(_ recordingID: UUID) -> Request? {
        guard request?.recordingID == recordingID else { return nil }
        defer { request = nil }
        return request
    }
    func cancel() { request?.context?.discard(); request = nil }
}
