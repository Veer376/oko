import XCTest
@testable import Oko

final class AgentNarrationAccumulatorTests: XCTestCase {
    private func item(_ id: String, _ text: String, phase: String? = nil, done: Bool = false, type: String = "agentMessage") -> AgentClientEvent {
        var value: [String: JSONValue] = ["id": .string(id), "type": .string(type), "text": .string(text)]
        if let phase { value["phase"] = .string(phase) }
        return .item(turnID: "turn", value: .object(value), completed: done)
    }
    private func delta(_ id: String, _ text: String) -> AgentClientEvent {
        .itemDelta(turnID: "turn", itemID: id, kind: "agentMessage", delta: text)
    }
    func testCommentaryAndFinalRetainOrderWithoutToolOrReasoning() {
        var state = AgentNarrationAccumulator()
        XCTAssertTrue(state.receive(item("progress", "", phase: "commentary")).isEmpty)
        XCTAssertEqual(state.receive(delta("progress", "Opening it.")).map(\.delta), ["Opening it."])
        XCTAssertTrue(state.receive(item("tool", "secret", done: true, type: "commandExecution")).isEmpty)
        XCTAssertTrue(state.receive(item("thinking", "summary", done: true, type: "reasoning")).isEmpty)
        XCTAssertTrue(state.receive(item("plan", "plan", done: true, type: "plan")).isEmpty)
        XCTAssertTrue(state.receive(item("progress", "Opening it.", phase: "commentary", done: true))[0].completed)
        XCTAssertEqual(state.receive(item("final", "Done.", done: true)).map(\.delta), ["Done."])
        XCTAssertTrue(state.finish().isEmpty)
        XCTAssertTrue(state.hasFinalMessage)
    }
    func testCompletedTextIsComparedAndDeliveredWithoutItsBlocks() {
        let whole = "Here's a draft.\n\n```oko\ninsert_here(text: \"Hi Priya,\")\n```\nLet me know."
        // Streamed: the client's deltas already carry no block, and completion adds only the visible rest.
        var streamed = AgentNarrationAccumulator()
        _ = streamed.receive(item("f", ""))
        XCTAssertEqual(streamed.receive(delta("f", "Here's a draft.\n\n")).map(\.delta), ["Here's a draft.\n\n"])
        XCTAssertEqual(streamed.receive(item("f", whole, done: true)).map(\.delta), ["Let me know."])
        // Whole: a message with no deltas is delivered without its block.
        var arrived = AgentNarrationAccumulator()
        XCTAssertEqual(arrived.receive(item("f", whole, done: true)).map(\.delta), ["Here's a draft.\n\nLet me know."])
        // A message that is only a block completes with nothing to say.
        var silent = AgentNarrationAccumulator()
        let only = silent.receive(item("f", "```oko\ninsert_here(text: \"Hi Priya,\")\n```", done: true))
        XCTAssertEqual(only.map(\.delta), [""]); XCTAssertEqual(only.map(\.completed), [true])
    }
    func testLateClassificationReleasesBufferedDeltasOnce() {
        var state = AgentNarrationAccumulator()
        XCTAssertTrue(state.receive(delta("p", "Checking.")).isEmpty)
        let released = state.receive(item("p", "", phase: "commentary"))
        XCTAssertEqual(released.map(\.delta), ["Checking."])
        XCTAssertEqual(released.first?.phase, "commentary")
        XCTAssertTrue(state.receive(item("p", "", phase: "commentary")).isEmpty)
        XCTAssertFalse(state.hasFinalMessage)
    }
    func testAuthoritativeSuffixAndDuplicateCompletion() {
        var state = AgentNarrationAccumulator()
        _ = state.receive(item("f", ""))
        _ = state.receive(delta("f", "First."))
        XCTAssertEqual(state.receive(item("f", "First. Second.", done: true)).map(\.delta), [" Second."])
        XCTAssertTrue(state.receive(item("f", "First. Second.", done: true)).isEmpty)
        XCTAssertTrue(state.receive(delta("f", "late")).isEmpty)
    }
    func testRewriteCannotReplayDeliveredText() {
        var state = AgentNarrationAccumulator()
        _ = state.receive(item("f", "")); _ = state.receive(delta("f", "Original."))
        let completion = state.receive(item("f", "Rewritten.", done: true))
        XCTAssertEqual(completion.map(\.delta), [""])
        XCTAssertTrue(completion[0].completed)
    }
    func testMessageOrderBlocksLaterItemUntilPriorCompletion() {
        var state = AgentNarrationAccumulator()
        _ = state.receive(item("p", "", phase: "commentary"))
        _ = state.receive(delta("p", "Progress"))
        XCTAssertTrue(state.receive(item("f", "Done.", done: true)).isEmpty)
        let events = state.receive(item("p", "Progress.", phase: "commentary", done: true))
        XCTAssertEqual(events.map(\.itemID), ["p", "f"])
        XCTAssertEqual(events.map(\.delta), [".", "Done."])
    }
    func testSteeringExcludesAllEarlierItemsAndResetsFinalPresence() {
        var state = AgentNarrationAccumulator()
        _ = state.receive(item("old", "Old.", done: true))
        state.excludeExisting()
        XCTAssertFalse(state.hasFinalMessage)
        XCTAssertFalse(state.allowsFinalFallback)
        XCTAssertTrue(state.hasStructuredMessages)
        XCTAssertTrue(state.receive(delta("old", "Late")).isEmpty)
        XCTAssertEqual(state.receive(item("new", "New progress.", phase: "commentary", done: true)).map(\.delta), ["New progress."])
        XCTAssertFalse(state.hasFinalMessage)
    }
    func testTurnEndFlushesClassifiedTailsAndSkipsUnknownMetadata() {
        var state = AgentNarrationAccumulator()
        _ = state.receive(delta("unknown", "Do not guess"))
        XCTAssertTrue(state.receive(item("f", "Final.", done: true)).isEmpty)
        XCTAssertEqual(state.finish().map(\.delta), ["Final."])
        XCTAssertTrue(state.finish().isEmpty)
    }
    func testStartedSnapshotDoesNotDuplicateSubsequentDeltas() {
        var state = AgentNarrationAccumulator()
        XCTAssertTrue(state.receive(item("f", "Answer.")).isEmpty)
        XCTAssertEqual(state.receive(delta("f", "Answer.")).map(\.delta), ["Answer."])
        XCTAssertEqual(state.receive(item("f", "Answer.", done: true)).map(\.delta), [""])
    }
}
