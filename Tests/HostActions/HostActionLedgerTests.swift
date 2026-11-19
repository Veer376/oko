import XCTest
@testable import Oko

@MainActor
final class HostActionLedgerTests: XCTestCase {
    func testOutcomesLandOnTheirMessageInBlockOrderAndALaterOutcomeReplacesTheEarlierOne() {
        let ledger = HostActionLedger()
        var records: [(row: String, outcome: HostActionOutcome, announce: CodexSubmissionIdentity?)] = []
        ledger.onRecord = { records.append(($0, $1, $2)) }
        let submission = CodexSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        let inserted = HostActionOutcome(kind: .insertHere, state: .done, message: "Inserted in Notes")
        ledger.record(.couldNotInsert, row: "turn:answer", position: 2, announce: nil)
        ledger.record(inserted, row: "turn:answer", position: 0, announce: submission)
        ledger.record(.notInserted, row: "turn:answer", position: 2, announce: nil)

        let answer = CodexTimelineItem(id: "turn:answer", turnID: "turn", itemID: "answer", kind: .assistant)
        let other = CodexTimelineItem(id: "turn:other", turnID: "turn", itemID: "other", kind: .assistant)
        let shown = ledger.annotated(.init(items: [answer, other])).items
        XCTAssertEqual(shown[0].actions, [inserted, .notInserted])
        XCTAssertTrue(shown[1].actions.isEmpty)
        XCTAssertEqual(records.map(\.row), ["turn:answer", "turn:answer", "turn:answer"])
        XCTAssertEqual(records.map(\.announce), [nil, submission, nil])
    }

    func testOnlyAnswersCarryOutcomesAndAnEmptyLedgerChangesNothing() {
        let ledger = HostActionLedger()
        var user = CodexTimelineItem(id: "turn:answer", turnID: "turn", itemID: "answer", kind: .user)
        user.actions = [.couldNotInsert]
        XCTAssertEqual(ledger.annotated(.init(items: [user])).items, [user])

        ledger.record(.couldNotInsert, row: "turn:answer", position: 0, announce: nil)
        XCTAssertEqual(ledger.annotated(.init(items: [user])).items.first?.actions, [.couldNotInsert],
                       "A row that is not an answer is left as it was")
    }
}
