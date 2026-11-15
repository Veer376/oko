import Foundation

/// What the host tells the user about the `insert_here` block of one message.
struct InsertHereStatus: Equatable, Sendable {
    enum State: String, Sendable { case inserted, unconfirmed, failed }
    var state: State
    var message: String

    static let failed = InsertHereStatus(state: .failed, message: "Couldn't insert")
    /// A later block of a turn whose first block already ran.
    static let skipped = InsertHereStatus(state: .failed, message: "Not inserted")
}

/// One record per `insert_here` block that reached the handler. Never text.
struct InsertHereDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Handed to the inserter. The `composerInsert` event records what happened.
        case ran
        /// Not the first block since the turn's latest input.
        case duplicate
        case emptyText
        /// The turn has no composer: it was typed, or its invocation kept none.
        case noComposer
        /// A newer invocation replaced the composer before the block closed.
        case superseded
    }
    var disposition: Disposition
    var replaceAll: Bool
    var unknownOptions: Int
}

/// Runs `insert_here`: puts the block's body into the composer the user invoked Oko on.
///
/// The block names no target. The target is the composer captured for the voice invocation
/// that the running turn last took in, and nothing else. A typed request has none.
@MainActor
final class InsertHereHandler: AgentBlockHandler {
    struct Notice: Sendable {
        let submission: CodexSubmissionIdentity
        var target: WindowContextSource? = nil
    }

    nonisolated static let blockKind = "insert_here"
    let kind = InsertHereHandler.blockKind

    private let targets: ComposerTargetStore
    private let diagnostics: DiagnosticStore?
    /// The running turn and the invocation whose composer it may write to.
    private var owner: (submission: UUID, invocation: UUID?)?
    /// The block that has run since the turn's latest input: its turn and its timeline row.
    private var ran: (turn: String, row: String, attempt: UUID)?
    /// Keyed by timeline row. Kept in memory only: a replayed conversation shows no outcome.
    private var statuses: [String: InsertHereStatus] = [:]
    /// The row keeps its outcome even if a later input has retired the burst.
    var onStatus: (@MainActor (String, InsertHereStatus, Notice?) -> Void)?

    init(targets: ComposerTargetStore, diagnostics: DiagnosticStore? = .shared) {
        self.targets = targets; self.diagnostics = diagnostics
    }

    /// A turn started from this input. Only a voice invocation captures a composer.
    func turnStarted(_ identity: CodexSubmissionIdentity) {
        var invocation: UUID?
        if case .voice(let id) = identity.origin { invocation = id }
        owner = (identity.id, invocation); ran = nil
    }

    /// The running turn took in a later input. A spoken one brings the composer it was
    /// invoked on. Either kind may be answered with a new draft, so a block may run again.
    func turnSteered(_ turn: CodexSubmissionIdentity, by input: CodexSubmissionIdentity) {
        guard owner?.submission == turn.id else { return }
        if case .voice(let id) = input.origin { owner?.invocation = id }
        ran = nil
    }

    func run(_ block: AgentBlock, context: AgentBlockContext) {
        let row = CodexTimelineProjection.identity(context.turnID, context.itemID)
        let replaceAll = block.options["replace"] == "all"
        func finish(_ disposition: InsertHereDiagnostic.Disposition, _ status: InsertHereStatus?) {
            var details = DiagnosticDetails()
            details.insertHere = .init(disposition: disposition, replaceAll: replaceAll,
                                       unknownOptions: block.options.count - (replaceAll ? 1 : 0))
            details.outcome = disposition == .ran ? .completed : .failed
            diagnostics?.emit("insertHere", subsystem: .control, details: details)
            if let status {
                let current = owner?.submission == context.submission.id
                let notice = current && disposition != .duplicate && disposition != .superseded
                    ? Notice(submission: context.submission) : nil
                publish(row, status, notice: notice)
            }
        }
        if let ran, ran.turn == context.turnID {
            // A second block in the same message is not shown, so it gets no status.
            finish(.duplicate, ran.row == row ? nil : .skipped); return
        }
        let attempt = UUID()
        ran = (context.turnID, row, attempt)
        guard !block.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { finish(.emptyText, .failed); return }
        guard owner?.submission == context.submission.id, let invocation = owner?.invocation else {
            finish(.noComposer, .failed); return
        }
        guard targets.invocation == invocation else { finish(.superseded, .failed); return }
        guard targets.current != nil else { finish(.noComposer, .failed); return }
        finish(.ran, nil)
        let targets = targets, text = block.body
        Task { [weak self] in
            let result = await targets.insert(text, replaceAll: replaceAll, invocation: invocation)
            guard let self else { return }
            let status = result.map { InsertHereStatus(state: .init($0.outcome), message: $0.message) }
            let current = ran?.attempt == attempt && targets.invocation == invocation && !Task.isCancelled
            let target = result?.outcome == .inserted ? result?.refreshed?.source : nil
            publish(row, status ?? .failed, notice: current ? .init(submission: context.submission, target: target) : nil)
        }
    }

    private func publish(_ row: String, _ status: InsertHereStatus, notice: Notice?) {
        statuses[row] = status
        onStatus?(row, status, notice)
    }

    /// The timeline with each known outcome written onto its row.
    func annotated(_ timeline: CodexTimelineSnapshot) -> CodexTimelineSnapshot {
        guard !statuses.isEmpty else { return timeline }
        var next = timeline
        for index in next.items.indices where next.items[index].kind == .assistant {
            next.items[index].insert = statuses[next.items[index].id]
        }
        return next
    }
}

private extension InsertHereStatus.State {
    init(_ outcome: ComposerInsertResult.Outcome) {
        switch outcome {
        case .inserted: self = .inserted
        case .unconfirmed: self = .unconfirmed
        case .failed: self = .failed
        }
    }
}

extension CodexTimelineItem {
    /// The text the agent asked to have inserted: the body of the message's first
    /// `insert_here` block. It is shown with a Copy button whether or not it was inserted.
    var draft: String? {
        guard kind == .assistant, let block = blocks.first(where: { $0.kind == InsertHereHandler.blockKind }),
              !block.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return block.body
    }
}
