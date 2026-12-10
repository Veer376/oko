import Foundation

///     result in selected chat + quiet → timer → recheck chat, quiet and unread jobs
///     busy or chat switch → cancel timer       accepted submission → mark that batch reported
@MainActor
final class BackgroundCommandWakeups {
    private let source: BackgroundCommands
    private let quietPeriod: Duration
    private let isQuiet: () -> Bool
    private let currentConversation: () -> UUID
    private let submit: (HostEventEnvelope) -> Bool
    private var waitingFor: UUID?
    private var timer: Task<Void, Never>?

    init(source: BackgroundCommands, quietPeriod: Duration, isQuiet: @escaping () -> Bool,
         currentConversation: @escaping () -> UUID, submit: @escaping (HostEventEnvelope) -> Bool) {
        self.source = source
        self.quietPeriod = quietPeriod
        self.isQuiet = isQuiet
        self.currentConversation = currentConversation
        self.submit = submit
    }

    /// Invalidate on the busy/chat edge itself. Defer arming so a submission's UI refresh cannot re-enter delivery.
    func poke() {
        let chat = currentConversation()
        let quiet = isQuiet()
        if let pending = waitingFor, !quiet || pending != chat {
            timer?.cancel()
            timer = nil
            waitingFor = nil
        }
        guard quiet, waitingFor == nil else { return }
        Task { [weak self] in self?.arm(for: chat) }
    }

    private func arm(for chat: UUID) {
        guard waitingFor == nil, isQuiet(), currentConversation() == chat, !source.unreported(in: chat).isEmpty else { return }
        waitingFor = chat
        timer = Task { [weak self, quietPeriod] in
            do { try await Task.sleep(for: quietPeriod) } catch { return }
            guard let self, !Task.isCancelled else { return }
            timer = nil
            waitingFor = nil
            guard isQuiet(), currentConversation() == chat else { return }
            let batch = source.unreported(in: chat)
            if let envelope = HostEventEnvelope.commandFinished(batch), submit(envelope) {
                source.markReported(batch.map(\.id))
            }
        }
    }
}
