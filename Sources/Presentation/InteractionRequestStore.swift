import Foundation
import Combine

struct InteractionQuestion: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let options: [String]
    let descriptions: [String]
    let allowsText: Bool
    let secret: Bool
}

struct InteractionPrompt: Identifiable, Equatable, Sendable {
    let id: UUID
    let conversationID: UUID
    let blocking: Bool
    let title: String
    let questions: [InteractionQuestion]
    var permission: PendingResourcePermission?
    var answers: [String: String] = [:]
    var context: ResourcePermissionContext?
}

struct InteractionReceipt: Equatable, Sendable {
    let id: UUID
    let context: ResourcePermissionContext
    let title: String
}

/// Owns presentation order and drafts. Permission authority stays in the grant
/// store; RPC authority stays in CodexClient's generation-fenced server tasks.
@MainActor
final class InteractionRequestStore: ObservableObject {
    @Published private(set) var pending: [InteractionPrompt] = []
    private(set) var receipt: InteractionReceipt?
    var onChange: (() -> Void)?
    var isCurrent: ((ResourcePermissionContext) -> Bool)?
    private var waiters: [UUID: CheckedContinuation<CodexJSON, Never>] = [:]
    var latest: InteractionPrompt? { pending.last }
    var hasBlocking: Bool { pending.contains { $0.blocking } }

    func syncPermissions(_ permissions: [PendingResourcePermission]) {
        let ids = Set(permissions.map(\.id))
        let old = pending
        pending.removeAll { $0.permission != nil && !ids.contains($0.id) }
        for permission in permissions where !pending.contains(where: { $0.id == permission.id }) {
            receipt = nil
            pending.append(.init(id: permission.id, conversationID: permission.context.conversationID,
                blocking: true, title: "Access needed", questions: [], permission: permission))
        }
        if pending != old { onChange?() }
    }

    nonisolated static func questions(_ params: CodexJSON) throws -> [InteractionQuestion] {
        guard case .array(let values) = params["questions"], !values.isEmpty else { throw CodexAgentError.invalidResponse }
        var ids = Set<String>()
        return try values.map { value in
            guard let id = value["id"].string, !id.isEmpty,
                  ids.insert(id).inserted, let title = value["question"].string,
                  !title.isEmpty else { throw CodexAgentError.invalidResponse }
            let options = value["options"].array
            let labels = options.compactMap { $0.string ?? $0["label"].string }
            guard labels.count == options.count else { throw CodexAgentError.invalidResponse }
            return .init(id: id, title: title, options: labels,
                descriptions: options.map { $0["description"].string ?? "" },
                allowsText: labels.isEmpty || value["isOther"] == .bool(true),
                secret: value["isSecret"] == .bool(true))
        }
    }

    func request(_ params: CodexJSON, context: ResourcePermissionContext) async -> CodexJSON {
        let empty = CodexJSON.object(["answers": .object([:])])
        guard !Task.isCancelled, isCurrent?(context) != false,
              let questions = try? Self.questions(params),
              params["questions"].array.count <= 3,
              params["questions"].array.allSatisfy({ $0["id"].string?.isEmpty == false && $0["question"].string != nil }) else { return empty }
        let id = UUID()
        // Native Codex derives isBlocking from collaboration mode. Companion
        // deliberately holds every native question RPC until explicit input;
        // mode flags and legacy auto-resolution deadlines cannot dismiss it.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: empty); return }
                waiters[id] = continuation
                receipt = nil
                pending.append(.init(id: id, conversationID: context.conversationID, blocking: true,
                    title: "Answer needed", questions: questions, context: context))
                onChange?()
            }
        } onCancel: { Task { @MainActor [weak self] in self?.finish(id, response: empty) } }
    }

    func update(_ id: UUID, question: String, answer: String) {
        guard let i = pending.firstIndex(where: { $0.id == id }),
              pending[i].questions.contains(where: { $0.id == question }) else { return }
        pending[i].answers[question] = answer
    }
    func canSubmit(_ prompt: InteractionPrompt) -> Bool {
        prompt.questions.allSatisfy { !(prompt.answers[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    func submit(_ id: UUID) {
        guard latest?.id == id, let prompt = pending.first(where: { $0.id == id }),
              waiters[id] != nil, canSubmit(prompt) else { return }
        let answers = prompt.answers.mapValues { CodexJSON.object(["answers": .array([.string($0)])]) }
        finish(id, response: .object(["answers": .object(answers)]), receipt: "Answer submitted")
    }
    func skipDisplayed(_ id: UUID) {
        guard latest?.id == id else { return }
        finish(id, receipt: "Skipped")
    }
    /// Receipts confirm explicit decisions only. Cancellation and expiry never
    /// look like consent; answer contents (especially secrets) are not retained.
    func recordReceipt(_ id: UUID, title: String) {
        guard let prompt = pending.first(where: { $0.id == id }),
              let context = prompt.permission?.context ?? prompt.context else { return }
        receipt = .init(id: id, context: context, title: title)
    }
    var currentReceipt: InteractionReceipt? {
        guard pending.isEmpty, let receipt, isCurrent?(receipt.context) != false else { return nil }
        return receipt
    }
    func finish(_ id: UUID, response: CodexJSON = .object(["answers": .object([:])]), receipt: String? = nil) {
        if let receipt { recordReceipt(id, title: receipt) }
        pending.removeAll { $0.id == id }
        waiters.removeValue(forKey: id)?.resume(returning: response)
        onChange?()
    }
    func cancelQuestions() {
        for id in pending.filter({ $0.permission == nil }).map(\.id) { finish(id) }
    }
}
