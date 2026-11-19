import Foundation

/// The one owner of what the host did with each block, by chat row. Handlers record here; the
/// app writes the outcomes onto the timeline and announces them in the notch. Kept in memory
/// only, so a replayed conversation shows no outcomes.
@MainActor
final class HostActionLedger {
    /// An outcome was recorded for a row. `announce` is the submission whose notch may show it,
    /// or nil when it must not be announced, for example because a newer interaction began.
    var onRecord: (@MainActor (_ row: String, _ outcome: HostActionOutcome, _ announce: CodexSubmissionIdentity?) -> Void)?
    private var rows: [String: [Int: HostActionOutcome]] = [:]

    /// Records the outcome of the block at `position` in the message shown as `row`.
    /// A later outcome for the same block replaces the earlier one.
    func record(_ outcome: HostActionOutcome, row: String, position: Int, announce: CodexSubmissionIdentity?) {
        rows[row, default: [:]][position] = outcome
        onRecord?(row, outcome, announce)
    }

    /// The timeline with each message's outcomes written on it, in block order.
    func annotated(_ timeline: CodexTimelineSnapshot) -> CodexTimelineSnapshot {
        guard !rows.isEmpty else { return timeline }
        var next = timeline
        for index in next.items.indices where next.items[index].kind == .assistant {
            let outcomes = rows[next.items[index].id] ?? [:]
            next.items[index].actions = outcomes.keys.sorted().compactMap { outcomes[$0] }
        }
        return next
    }
}
