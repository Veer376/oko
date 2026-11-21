import Foundation

extension HostActionOutcome {
    static let couldNotInsert = HostActionOutcome(kind: .insertHere, state: .failed, message: "Couldn't insert")
    /// A later call of a turn whose first call already ran.
    static let notInserted = HostActionOutcome(kind: .insertHere, state: .failed, message: "Not inserted")
}

/// One record per `insert_here` call that reached the handler. Never text.
struct InsertHereDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Handed to the inserter. The `composerInsert` event records what happened.
        case ran
        /// Not the first call since the turn's latest input.
        case duplicate
        case emptyText
        /// The turn has no composer: it was typed, or its invocation kept none.
        case noComposer
        /// A newer invocation replaced the composer before the call ran.
        case superseded
    }
    var disposition: Disposition
    var replaceAll: Bool
    var unknownOptions: Int
}

/// Runs `insert_here(text:, replace?:)`: puts text into the composer the user invoked Oko on.
///
/// The call names no target. The target is the composer captured for the voice invocation
/// that the running turn last took in, and nothing else. A typed request has none.
@MainActor
final class InsertHereHandler: OkoCallActionHandler {
    var callName: String { HostActionKind.insertHere.rawValue }

    private let targets: ComposerTargetStore
    private let ledger: HostActionLedger
    private let diagnostics: DiagnosticStore?
    /// The running turn and the invocation whose composer it may write to.
    private var owner: (submission: UUID, invocation: UUID?)?
    /// The call that has run since the turn's latest input: its turn and its timeline row.
    private var ran: (turn: String, row: String, attempt: UUID)?

    init(targets: ComposerTargetStore, ledger: HostActionLedger, diagnostics: DiagnosticStore? = .shared) {
        self.targets = targets; self.ledger = ledger; self.diagnostics = diagnostics
    }

    /// A turn started from this input. Only a voice invocation captures a composer.
    func turnStarted(_ identity: AgentSubmissionIdentity) {
        var invocation: UUID?
        if case .voice(let id) = identity.origin { invocation = id }
        owner = (identity.id, invocation); ran = nil
    }

    /// The running turn took in a later input. A spoken one brings the composer it was
    /// invoked on. Either kind may be answered with a new draft, so a call may run again.
    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        guard owner?.submission == turn.id else { return }
        if case .voice(let id) = input.origin { owner?.invocation = id }
        ran = nil
    }

    func run(_ call: OkoCall, context: AgentBlockContext) {
        let row = AgentTimelineProjection.identity(context.turnID, context.itemID)
        let text = call.argument(named: "text", positionalIndex: 0)?.stringValue ?? ""
        let replaceArg = call.argument(named: "replace")
        let replaceAll = replaceArg?.stringValue == "all" || replaceArg?.boolValue == true
        let unknownOptions = call.arguments.filter { arg in
            guard let name = arg.name else { return false }
            if name == "text" { return false }
            if name == "replace" { return !replaceAll }
            return true
        }.count
        func finish(_ disposition: InsertHereDiagnostic.Disposition, _ outcome: HostActionOutcome?) {
            var details = DiagnosticDetails()
            details.insertHere = .init(disposition: disposition, replaceAll: replaceAll,
                                       unknownOptions: unknownOptions)
            details.outcome = disposition == .ran ? .completed : .failed
            diagnostics?.emit("insertHere", subsystem: .control, context: context.diagnosticContext, details: details)
            if let outcome {
                let current = owner?.submission == context.submission.id
                let announce = current && disposition != .duplicate && disposition != .superseded
                ledger.record(outcome, row: row, position: context.position, announce: announce ? context.submission : nil)
            }
        }
        if let ran, ran.turn == context.turnID {
            // A second call in the same message is not shown, so it gets no outcome.
            finish(.duplicate, ran.row == row ? nil : .notInserted); return
        }
        let attempt = UUID()
        ran = (context.turnID, row, attempt)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { finish(.emptyText, .couldNotInsert); return }
        guard owner?.submission == context.submission.id, let invocation = owner?.invocation else {
            finish(.noComposer, .couldNotInsert); return
        }
        guard targets.invocation == invocation else { finish(.superseded, .couldNotInsert); return }
        guard targets.current != nil else { finish(.noComposer, .couldNotInsert); return }
        finish(.ran, nil)
        let targets = targets
        Task { [weak self] in
            let result = await targets.insert(text, replaceAll: replaceAll, invocation: invocation)
            guard let self else { return }
            let current = ran?.attempt == attempt && targets.invocation == invocation && !Task.isCancelled
            let target = result?.outcome == .inserted ? result?.refreshed?.source : nil
            let outcome = result.map {
                HostActionOutcome(kind: .insertHere, state: .init($0.outcome), message: $0.message,
                                  application: target.map(HostActionApplication.init))
            } ?? .couldNotInsert
            ledger.record(outcome, row: row, position: context.position, announce: current ? context.submission : nil)
        }
    }
}

private extension HostActionOutcome.State {
    init(_ outcome: ComposerInsertResult.Outcome) {
        switch outcome {
        case .inserted: self = .done
        case .unconfirmed: self = .unconfirmed
        case .failed: self = .failed
        }
    }
}

extension AgentTimelineItem {
    /// The text the agent asked to have inserted: the `text` argument of the message's first
    /// `insert_here(...)` call. It is shown with a Copy button whether or not it was inserted.
    var draft: String? {
        guard kind == .assistant else { return nil }
        for block in blocks where block.kind.isEmpty {
            guard case .success(let calls) = OkoCallParser.parse(block.body) else { continue }
            for call in calls where call.name == HostActionKind.insertHere.rawValue {
                if let text = call.argument(named: "text", positionalIndex: 0)?.stringValue,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    /// What the host did with that draft, once known.
    var insertOutcome: HostActionOutcome? { actions.first { $0.kind == .insertHere } }
}
