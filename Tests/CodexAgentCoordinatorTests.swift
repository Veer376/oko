import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexAgentCoordinatorTests: XCTestCase {
    func testStreamedAnswerAndFollowUpStayOnOneThread() async {
        let defaults = testingDefaults()
        let store = InteractionTraceStore(writer: TraceFileWriter(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("codex-trace-\(UUID().uuidString)")
        ))
        let conversationID = UUID()
        let firstTrace = store.begin(
            conversationID: conversationID, provider: "gemini", trigger: .shortcut
        )
        let secondTrace = store.begin(
            conversationID: conversationID, provider: "gemini", trigger: .shortcut
        )
        let first = FakeCodexRun(answer: "First answer.", thread: "thread-test-1")
        let second = FakeCodexRun(answer: "Second answer.", thread: "thread-test-1")
        var engines: [FakeCodexRun] = [first, second]
        let session = CodexAgentCoordinator(defaults: defaults, makeWorker: {
            engines.removeFirst()
        }) { _ in }

        session.submit("First question", trace: firstTrace)
        await wait { session.display.phase == .completed }
        XCTAssertEqual(session.display.answer, "First answer.")
        XCTAssertEqual(defaults.string(forKey: "companionCodexThread"), "thread-test-1")
        XCTAssertTrue(first.wasStopped)

        session.submit("Follow-up question", trace: secondTrace)
        await wait { session.display.phase == .completed && session.display.answer == "Second answer." }
        XCTAssertEqual(second.requestedThread, "thread-test-1")
        XCTAssertTrue(second.wasStopped)
        let firstEvents = store.records(for: firstTrace.id).map(\.event)
        let secondEvents = store.records(for: secondTrace.id).map(\.event)
        for events in [firstEvents, secondEvents] {
            XCTAssertTrue(events.contains(.codexSubmitted))
            XCTAssertTrue(events.contains(.codexWorking))
            XCTAssertTrue(events.contains(.codexFirstToken))
            XCTAssertTrue(events.contains(.codexCompleted))
            XCTAssertTrue(events.contains(.interactionCompleted))
        }
        session.newConversation()
        XCTAssertNil(defaults.string(forKey: "companionCodexThread"))
        XCTAssertEqual(session.display.phase, .idle)
    }

    func testOldCallbackAfterInterruptCannotCorruptNewResponse() async {
        let defaults = testingDefaults()
        let first = FakeCodexRun(answer: "Old answer.", thread: "thread-old", pause: true)
        let second = FakeCodexRun(answer: "New answer.", thread: "thread-new")
        var engines = [first, second]
        let session = CodexAgentCoordinator(defaults: defaults, makeWorker: {
            engines.removeFirst()
        }) { _ in }

        session.submit("Question A")
        await wait { first.hasStarted }
        XCTAssertEqual(session.display.phase, .working)
        session.interrupt()
        XCTAssertTrue(first.wasStopped)
        XCTAssertEqual(session.display.phase, .interrupted)

        session.submit("Question B")
        await wait { session.display.phase == .completed }
        first.emitStale("A late token from A")
        try? await Task.sleep(for: .milliseconds(140))
        XCTAssertEqual(session.display.answer, "New answer.")
        XCTAssertEqual(session.threadID, "thread-new")
    }

    func testFailureIsVisibleButNeverSaysCompleted() async {
        let defaults = testingDefaults()
        let failed = FakeCodexRun(answer: "", thread: "thread-failed", error: .serverClosed)
        let session = CodexAgentCoordinator(defaults: defaults, makeWorker: {
            failed
        }) { _ in }
        session.submit("Help me understand closures")
        await wait { session.display.phase == .failed }
        XCTAssertTrue(session.display.error?.contains("unexpectedly") == true)
        XCTAssertNil(session.threadID)
    }

    private func testingDefaults() -> UserDefaults {
        let name = "MacVoiceCompanionTests-" + UUID().uuidString
        return UserDefaults(suiteName: name)!
    }

    private func wait(_ condition: @escaping @MainActor () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<120 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out waiting for Codex agent state", file: file, line: line)
    }
}

@MainActor
private final class FakeCodexRun: CodexRunning {
    var hasStarted = false
    var wasStopped = false
    var requestedThread: String?
    private var callback: (@MainActor (String) -> Void)?
    private var continuation: CheckedContinuation<(text: String, threadID: String), Error>?
    let answer: String
    let thread: String
    let pause: Bool
    let error: CodexAgentError?

    init(answer: String, thread: String, pause: Bool = false, error: CodexAgentError? = nil) {
        self.answer = answer
        self.thread = thread
        self.pause = pause
        self.error = error
    }

    func run(
        prompt: String, threadID: String?,
        onDelta: @escaping @MainActor (String) -> Void,
        onWorking: @escaping @MainActor () -> Void
    ) async throws -> (text: String, threadID: String) {
        hasStarted = true
        requestedThread = threadID
        callback = onDelta
        onWorking()
        onDelta(pause ? "Partial" : answer)
        if pause {
            return try await withCheckedThrowingContinuation { continuation = $0 }
        }
        if let error { throw error }
        return (answer, thread)
    }

    func emitStale(_ text: String) { callback?(text) }

    func stop() {
        wasStopped = true
        continuation?.resume(throwing: CodexAgentError.interrupted)
        continuation = nil
    }
}
