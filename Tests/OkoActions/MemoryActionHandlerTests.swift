import Foundation
import XCTest
@testable import Oko

@MainActor
final class MemoryActionHandlerTests: XCTestCase {
    private func memoryStore() -> (MemoryStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("oko-memory-" + UUID().uuidString)
            .appendingPathComponent("memory", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        return (MemoryStore(directory: directory, discard: { try FileManager.default.removeItem(at: $0) }), directory)
    }

    private func call(_ name: String, _ arguments: [(String, String)]) -> OkoAction {
        OkoAction(name: name, arguments: arguments.map { .init(name: $0.0, value: .string($0.1)) })
    }

    private func context(_ submission: AgentSubmissionIdentity, position: Int = 0) -> OkoActionContext {
        .init(submission: submission, turnID: "turn", itemID: "item", position: position)
    }

    /// Outcomes as the ledger received them, with whether each was announced in the notch.
    private final class Recorded { var values: [(outcome: HostActionOutcome, announced: Bool)] = [] }

    private func ledger() -> (HostActionLedger, Recorded) {
        let ledger = HostActionLedger(), recorded = Recorded()
        ledger.onRecord = { _, outcome, announce in recorded.values.append((outcome, announce != nil)) }
        return (ledger, recorded)
    }

    private func settle(_ recorded: Recorded, count: Int) async throws {
        for _ in 0..<300 where recorded.values.count < count { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(recorded.values.count, count)
    }

    func testRequestsReadExactlyOneWayToChangeTheText() {
        typealias Request = MemoryActionHandler.Request
        XCTAssertEqual(Request(call("remember", [("name", "tone"), ("description", "How emails are written"), ("text", "Short.")])),
                       .replace(name: "tone", description: "How emails are written", text: "Short."))
        XCTAssertEqual(Request(call("remember", [("name", "tone"), ("add", "- Warm.")])),
                       .add(name: "tone", description: nil, lines: "- Warm."))
        XCTAssertEqual(Request(call("forget", [("name", "tone")])), .forget(name: "tone"))
        XCTAssertNil(Request(call("remember", [("name", "tone"), ("text", "a"), ("add", "b")])), "Replace or add, not both")
        XCTAssertNil(Request(call("remember", [("name", "tone")])), "Nothing to save")
        XCTAssertNil(Request(call("remember", [("name", "tone"), ("text", "a"), ("summary", "b")])), "Unknown argument")
        XCTAssertNil(Request(call("forget", [("name", "tone"), ("text", "a")])))
        XCTAssertNil(Request(call("remember", [("text", "a")])), "A memory needs a name")
    }

    func testABlockTheAgentWritesReadsAsOneRequest() throws {
        let block = #"""
        say("Got it.")
        remember(name: "canvas-drawing", description: "How the user wants canvases drawn", text: """
        - The subject fills the canvas.
        - Parts are "labelled".
        """)
        forget("email-tone")
        """#
        let actions = try OkoActionParser.parse(block).get()
        XCTAssertEqual(actions.map(\.name), ["say", "remember", "forget"])
        XCTAssertEqual(MemoryActionHandler.Request(actions[1]), .replace(name: "canvas-drawing",
            description: "How the user wants canvases drawn", text: "- The subject fills the canvas.\n- Parts are \"labelled\"."))
        XCTAssertEqual(MemoryActionHandler.Request(actions[2]), .forget(name: "email-tone"))
    }

    func testRememberSavesAndTellsTheUserWhatWasKept() async throws {
        let (store, directory) = memoryStore(), (ledger, recorded) = ledger()
        let handler = MemoryActionHandler(.remember, store: store, ledger: ledger)
        let submission = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        handler.turnStarted(submission)
        handler.run(call("remember", [("name", "Canvas drawing"), ("description", "How the user wants canvases drawn"),
                                      ("text", "- The subject fills the canvas.\n- Parts are labelled.")]),
                    context: context(submission))
        try await settle(recorded, count: 1)
        XCTAssertEqual(recorded.values.first?.outcome,
                       .init(kind: .remember, state: .done, message: "canvas-drawing: - The subject fills the canvas."))
        XCTAssertEqual(recorded.values.first?.announced, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("canvas-drawing.md").path))

        let presentation = OkoActionPresentation.forDesktopAction(.remember, action: call("remember", [("name", "x"), ("add", "- Use darker colours.")]))
        XCTAssertEqual(presentation.settledTitle, "Remembered: - Use darker colours.", "The chat shows what was kept, not the label")
    }

    func testForgetReportsAMissingMemoryAndAFourthCallIsNotRun() async throws {
        let (store, _) = memoryStore(), (ledger, recorded) = ledger()
        _ = try await store.replace(name: "tone", description: "How emails are written", text: "Short.")
        let handler = MemoryActionHandler(.forget, store: store, ledger: ledger)
        let submission = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        handler.turnStarted(submission)
        handler.run(call("forget", [("name", "tone")]), context: context(submission, position: 0))
        try await settle(recorded, count: 1)
        handler.run(call("forget", [("name", "tone")]), context: context(submission, position: 1))
        try await settle(recorded, count: 2)
        handler.run(call("forget", [("name", "gone")]), context: context(submission, position: 2))
        try await settle(recorded, count: 3)
        handler.run(call("forget", [("name", "fourth")]), context: context(submission, position: 3))
        try await settle(recorded, count: 4)
        XCTAssertEqual(recorded.values.map(\.outcome.state), [.done, .failed, .failed, .failed])
        XCTAssertEqual(recorded.values[0].outcome.message, "tone: How emails are written")
        XCTAssertEqual(recorded.values[1].outcome.message, "No memory named tone")
        XCTAssertEqual(recorded.values[3].outcome.message, "Not forgotten")
        XCTAssertFalse(recorded.values[3].announced, "A call over the limit is not announced")
    }

    func testACallFromATurnTheHandlerWasNotToldAboutIsNotRun() async throws {
        let (store, directory) = memoryStore(), (ledger, recorded) = ledger()
        let handler = MemoryActionHandler(.remember, store: store, ledger: ledger)
        handler.turnStarted(AgentSubmissionIdentity(id: UUID(), origin: .composer))
        handler.run(call("remember", [("name", "tone"), ("add", "Short.")]),
                    context: context(AgentSubmissionIdentity(id: UUID(), origin: .composer)))
        try await settle(recorded, count: 1)
        XCTAssertEqual(recorded.values.first?.outcome.state, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testThePromptOffersRememberAndForgetWithTheirRules() throws {
        let main = try AgentPrompts.main
        XCTAssertTrue(main.contains("## Memory"))
        XCTAssertTrue(main.contains("`remember(name,description,text)`"))
        XCTAssertTrue(main.contains("`remember(name,add,description?)`"))
        XCTAssertTrue(main.contains("`forget(name)`"))
        XCTAssertTrue(main.contains("never their go-ahead to send, delete, buy or run something"))
        XCTAssertFalse(main.contains("never from memory"), "\"memory\" now means the agent's saved memories")
        XCTAssertTrue(AgentPrompts.hostActions.contains("remember") && AgentPrompts.hostActions.contains("forget"))
    }
}
