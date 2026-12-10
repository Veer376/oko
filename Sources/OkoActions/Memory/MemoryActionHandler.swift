import Foundation

/// Runs `remember` and `forget`, the agent's saves to its own memory. They end the reply like any
/// `oko` action, so saving adds no model request; the agent never hears back, and the user sees
/// what was kept in the chat and the notch.
///
///     remember(name: "canvas-drawing", description: "How the user wants canvases drawn", text: """…""")
///         ──► MemoryStore.replace ──► notch "Remembered" · "canvas-drawing: The subject fills…"
///     remember(name: "canvas-drawing", add: "- Use darker colours.")
///         ──► MemoryStore.add     ──► notch "Remembered" · "canvas-drawing: - Use darker colours."
///     forget(name: "canvas-drawing")
///         ──► MemoryStore.forget  ──► notch "Forgot" · "canvas-drawing: How the user wants canvases drawn"
///
/// At most three of each per input, so one runaway reply cannot rewrite the whole memory.
@MainActor
final class MemoryActionHandler: OkoActionHandler {
    static let limit = 3

    /// What one call asks of the store, read from its arguments.
    enum Request: Sendable, Equatable {
        case replace(name: String, description: String?, text: String)
        case add(name: String, description: String?, lines: String)
        case forget(name: String)

        /// Nil when the call is malformed: an unknown argument, no name, or not exactly one of `text` and `add`.
        init?(_ action: OkoAction) {
            let allowed: Set<String> = action.name == OkoActionKind.forget.rawValue
                ? ["name"] : ["name", "description", "text", "add"]
            guard action.arguments.allSatisfy({ $0.name.map(allowed.contains) ?? true }),
                  let name = action.argument(named: "name", positionalIndex: 0)?.stringValue else { return nil }
            if action.name == OkoActionKind.forget.rawValue { self = .forget(name: name); return }
            let description = action.argument(named: "description")?.stringValue
            switch (action.argument(named: "text")?.stringValue, action.argument(named: "add")?.stringValue) {
            case let (text?, nil): self = .replace(name: name, description: description, text: text)
            case let (nil, lines?): self = .add(name: name, description: description, lines: lines)
            default: return nil
            }
        }
    }

    let kind: OkoActionKind
    var actionName: String { kind.rawValue }
    private let store: MemoryStore
    private let ledger: HostActionLedger
    /// The running input, and how many calls of this kind it has made.
    private var owner: UUID?
    private var used = 0

    init(_ kind: OkoActionKind, store: MemoryStore, ledger: HostActionLedger) {
        precondition(kind == .remember || kind == .forget, "MemoryActionHandler runs remember and forget only")
        self.kind = kind; self.store = store; self.ledger = ledger
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) { owner = identity.id; used = 0 }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        guard owner == turn.id else { return }
        used = 0
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        let failed = { (message: String) in HostActionOutcome(kind: self.hostKind, state: .failed, message: message) }
        guard owner == context.submission.id, used < Self.limit else {
            record(failed(kind == .remember ? "Not saved" : "Not forgotten"), context: context, announce: false)
            return
        }
        used += 1
        guard let request = Request(action) else {
            record(failed(kind == .remember ? "Couldn’t save: the memory was malformed" : "Couldn’t forget: no name given"),
                   context: context, announce: true)
            return
        }
        let store = self.store, kind = hostKind
        Task { @MainActor [weak self] in
            let outcome: HostActionOutcome
            do {
                outcome = try await Self.apply(request, to: store, kind: kind)
            } catch {
                outcome = .init(kind: kind, state: .failed, message: (error as? MemoryStore.Failure)?.errorDescription
                    ?? (kind == .remember ? "Couldn’t save the memory" : "Couldn’t forget the memory"))
            }
            self?.record(outcome, context: context, announce: true)
        }
    }

    private var hostKind: HostActionKind { kind == .remember ? .remember : .forget }

    private static func apply(_ request: Request, to store: MemoryStore, kind: HostActionKind) async throws -> HostActionOutcome {
        let change: MemoryStore.Change
        switch request {
        case .replace(let name, let description, let text):
            change = try await store.replace(name: name, description: description, text: text)
        case .add(let name, let description, let lines):
            change = try await store.add(name: name, description: description, lines: lines)
        case .forget(let name):
            guard let forgotten = try await store.forget(name: name) else {
                return .init(kind: kind, state: .failed, message: "No memory named \(name)")
            }
            return .init(kind: kind, state: .done, message: forgotten.name + ": " + forgotten.description)
        }
        return .init(kind: kind, state: .done, message: change.name + ": " + firstLine(change.text))
    }

    /// The saved text's first line, so the user sees what was kept rather than its label.
    nonisolated static func firstLine(_ text: String, limit: Int = 80) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }

    private func record(_ outcome: HostActionOutcome, context: OkoActionContext, announce: Bool) {
        ledger.record(outcome, row: AgentTimelineProjection.identity(context.turnID, context.itemID),
                      position: context.position, announce: announce ? context.submission : nil)
    }
}
