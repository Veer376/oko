import Foundation

/// Where an allowed block came from.
struct AgentBlockContext: Equatable, Sendable {
    var submission: CodexSubmissionIdentity
    var turnID: String
    var itemID: String
    /// The block's index among the blocks of its message.
    var position: Int
    var diagnosticContext: DiagnosticContext? = nil
}

/// What one kind of block does. A handler validates its own options and owns its own rules,
/// such as running only the first block of its kind in a turn.
@MainActor
protocol AgentBlockHandler: AnyObject {
    var kind: String { get }
    /// A turn started from this input. Rules that count blocks per turn start over.
    func turnStarted(_ identity: CodexSubmissionIdentity)
    /// The running turn took in a later input, which may be answered with new blocks.
    func turnSteered(_ turn: CodexSubmissionIdentity, by input: CodexSubmissionIdentity)
    /// Called once, for a closed block in a live answer of the running turn.
    func run(_ block: AgentBlock, context: AgentBlockContext)
}

extension AgentBlockHandler {
    func turnStarted(_ identity: CodexSubmissionIdentity) {}
    func turnSteered(_ turn: CodexSubmissionIdentity, by input: CodexSubmissionIdentity) {}
}

/// Hands each allowed block to the handler registered for its kind. A kind with no handler is
/// ignored, so kinds can be added one at a time.
@MainActor
final class AgentBlockRouter {
    private var handlers: [String: any AgentBlockHandler] = [:]
    private let diagnostics: DiagnosticStore?
    private var diagnosticContext: DiagnosticContext?

    init(diagnostics: DiagnosticStore? = .shared) { self.diagnostics = diagnostics }

    func register(_ handler: any AgentBlockHandler) { handlers[handler.kind] = handler }

    /// Every handler hears about each turn, whether or not its kind appears in it.
    func turnStarted(_ identity: CodexSubmissionIdentity, context: DiagnosticContext? = nil) {
        diagnosticContext = context
        for handler in handlers.values { handler.turnStarted(identity) }
    }

    func turnSteered(_ turn: CodexSubmissionIdentity, by input: CodexSubmissionIdentity, context: DiagnosticContext? = nil) {
        if let context { diagnosticContext = context }
        for handler in handlers.values { handler.turnSteered(turn, by: input) }
    }

    func dispatch(_ event: AgentBlockEvent, identity: CodexSubmissionIdentity) {
        // The opening of a block is announced, but no handler reacts to it yet.
        guard event.stage == .finished else { return }
        guard let handler = handlers[event.block.kind] else {
            var details = DiagnosticDetails()
            details.agentBlock = .init(event.block, position: event.position, disposition: .unknownKind)
            diagnostics?.emit("agentBlockUnhandled", subsystem: .codex, context: diagnosticContext, details: details)
            return
        }
        handler.run(event.block, context: .init(submission: identity, turnID: event.turnID,
                                                itemID: event.itemID, position: event.position,
                                                diagnosticContext: diagnosticContext))
    }
}
