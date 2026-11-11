import XCTest
@testable import MacVoiceCompanion

@MainActor
final class InteractionRequestTests: XCTestCase {
    private let context = ResourcePermissionContext(conversationID: UUID(), runID: UUID(), threadID: "thread", turnID: "turn", connectionID: UUID())
    private func params(blocking: Bool = true) -> CodexJSON {
        .object(["isBlocking": .bool(blocking), "questions": .array([
            .object(["id": .string("choice"), "question": .string("Which destination?"), "isOther": .bool(true),
                "options": .array([.object(["label": .string("Local"), "description": .string("Save locally")])])])
        ])])
    }
    private func ready(_ store: InteractionRequestStore, count: Int) async {
        for _ in 0..<1000 { if store.pending.count == count { return }; await Task.yield() }
        XCTFail("Request count did not settle")
    }
    func testRPCAnswerPreservesQuestionIDAndRequiresExplicitSubmission() async throws {
        let store = InteractionRequestStore()
        let task = Task { await store.request(params(), context: context) }
        await ready(store, count: 1)
        let prompt = try XCTUnwrap(store.latest)
        XCTAssertTrue(store.hasBlocking)
        XCTAssertFalse(store.canSubmit(prompt))
        store.update(prompt.id, question: "choice", answer: "Custom folder")
        XCTAssertEqual(store.pending.count, 1)
        store.submit(prompt.id)
        let reply = await task.value
        XCTAssertEqual(reply["answers"]["choice"]["answers"], .array([.string("Custom folder")]))
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(store.currentReceipt?.title, "Answer submitted")
        XCTAssertEqual(store.currentReceipt?.context, context)
        store.finish(prompt.id) // duplicate completion is harmless
        store.isCurrent = { _ in false }
        XCTAssertNil(store.currentReceipt, "A receipt must not survive its execution context")
    }
    func testLatestRequestRetainsOlderDraftAndBlockingState() async throws {
        let store = InteractionRequestStore()
        let first = Task { await store.request(params(), context: context) }
        await ready(store, count: 1)
        let older = try XCTUnwrap(store.latest)
        store.update(older.id, question: "choice", answer: "Local")
        let second = Task { await store.request(params(blocking: false), context: context) }
        await ready(store, count: 2)
        let newest = try XCTUnwrap(store.latest)
        XCTAssertTrue(newest.blocking)
        XCTAssertTrue(store.hasBlocking)
        store.submit(older.id)
        store.skipDisplayed(older.id)
        XCTAssertEqual(store.pending.count, 2)
        store.finish(newest.id)
        _ = await second.value
        XCTAssertEqual(store.latest?.answers["choice"], "Local")
        store.cancelQuestions()
        _ = await first.value
    }
    func testCancellationRemovesWaiterAndIgnoresLateAnswer() async throws {
        let store = InteractionRequestStore()
        let task = Task { await store.request(params(), context: context) }
        await ready(store, count: 1)
        let id = try XCTUnwrap(store.latest?.id)
        task.cancel()
        _ = await task.value
        XCTAssertTrue(store.pending.isEmpty)
        store.update(id, question: "choice", answer: "late")
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertNil(store.currentReceipt)
    }
    func testDefaultModeAndLegacyDeadlineStillWaitForExplicitSubmission() async throws {
        let store = InteractionRequestStore()
        var value = params(blocking: false)
        if case .object(var fields) = value { fields["autoResolutionMs"] = .integer(1); value = .object(fields) }
        var returned = false
        let task = Task { let reply = await store.request(value, context: context); returned = true; return reply }
        defer { task.cancel() }
        await ready(store, count: 1)
        let id = try XCTUnwrap(store.latest?.id)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(returned)
        XCTAssertTrue(store.hasBlocking)
        store.update(id, question: "choice", answer: "Local")
        XCTAssertFalse(returned, "Selecting an option must not submit it")
        store.submit(id)
        let reply = await task.value
        XCTAssertEqual(reply["answers"]["choice"]["answers"], .array([.string("Local")]))
        XCTAssertTrue(store.pending.isEmpty)
    }
    func testSkipReturnsEmptyAnswersWithoutChoosingAnOption() async throws {
        let store = InteractionRequestStore()
        let task = Task { await store.request(params(), context: context) }
        defer { task.cancel() }
        await ready(store, count: 1)
        store.skipDisplayed(try XCTUnwrap(store.latest?.id))
        let reply = await task.value
        XCTAssertEqual(reply, .object(["answers": .object([:])]))
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(store.currentReceipt?.title, "Skipped")
    }
    func testInvalidAndStaleRequestsDoNotCreatePrompts() async {
        let store = InteractionRequestStore()
        _ = await store.request(.object([:]), context: context)
        store.isCurrent = { _ in false }
        _ = await store.request(params(), context: context)
        XCTAssertTrue(store.pending.isEmpty)
    }
    func testSecretAndOptionMetadataArePreserved() throws {
        let value: CodexJSON = .object(["questions": .array([.object([
            "id": .string("secret"), "question": .string("Token?"), "isSecret": .bool(true), "options": .null])])])
        let question = try XCTUnwrap(InteractionRequestStore.questions(value).first)
        XCTAssertTrue(question.secret)
        XCTAssertTrue(question.allowsText)
    }
}
