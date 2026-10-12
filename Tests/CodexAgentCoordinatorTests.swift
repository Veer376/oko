import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexAgentCoordinatorTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "codex-session-\(UUID())")! }
    private func wait(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Session did not settle", file: file, line: line)
    }

    func testQueuedTurnsReuseWorkerAndConversation() async {
        let worker = QueueCodexWorker(), storage = defaults()
        var starts = 0
        let session = CodexAgentCoordinator(defaults: storage, makeWorker: { starts += 1; return worker }) { _ in }
        session.submit("A")
        await wait { worker.prompts == ["A"] }
        session.submit("B"); session.submit("C")
        XCTAssertEqual(session.display.queuedQuestions, ["B", "C"])
        XCTAssertFalse(worker.wasStopped)
        worker.complete("Answer A")
        await wait { worker.prompts == ["A", "B"] }
        worker.complete("Answer B")
        await wait { worker.prompts == ["A", "B", "C"] }
        worker.complete("Answer C")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(session.display.answer, "Answer C")
        XCTAssertEqual(worker.threads, [nil, "thread", "thread"])
        XCTAssertTrue(session.display.queuedQuestions.isEmpty)
        let restored = CodexAgentCoordinator(defaults: storage, makeWorker: { QueueCodexWorker() }) { _ in }
        XCTAssertEqual(restored.threadID, "thread")
        await session.shutdown()
    }

    func testStopPausesQueueAndRejectsLateSpeechUntilExplicitResume() async {
        let worker = QueueCodexWorker()
        var speech: [String] = []
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }, onRawDelta: { speech.append($0) }) { _ in }
        session.submit("A")
        await wait { worker.prompts.count == 1 }
        session.submit("B")
        let stale = worker.callbacks[0]
        session.interrupt(); stale("obsolete")
        await wait { session.display.phase == .interrupted }
        XCTAssertEqual(worker.prompts, ["A"])
        XCTAssertEqual(session.display.queuedQuestions, ["B"])
        XCTAssertTrue(speech.isEmpty)
        session.resumeQueue()
        await wait { worker.prompts.count == 2 }
        stale("late A")
        worker.complete("B done")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(session.display.answer, "B done")
        XCTAssertTrue(speech.isEmpty)
        await session.shutdown()
    }

    func testStopBeforeScheduledStartupDoesNotCallWorker() async {
        let worker = QueueCodexWorker()
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A"); session.interrupt()
        await wait { session.display.phase == .interrupted }
        XCTAssertTrue(worker.prompts.isEmpty)
        session.submit("B")
        await wait { worker.prompts == ["B"] }
        worker.complete("done")
        await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testFailureHoldsQueueAndThreadIsSavedBeforeAnswer() async {
        let worker = QueueCodexWorker(), storage = defaults()
        let session = CodexAgentCoordinator(defaults: storage, makeWorker: { worker }) { _ in }
        session.submit("A")
        await wait { worker.prompts.count == 1 }
        XCTAssertEqual(session.threadID, "thread")
        session.submit("B")
        worker.fail(.serverClosed)
        await wait { session.display.phase == .failed }
        XCTAssertEqual(worker.prompts, ["A"])
        session.clearQueue()
        XCTAssertTrue(session.display.queuedQuestions.isEmpty)
        await session.shutdown()
        let restored = CodexAgentCoordinator(defaults: storage) { _ in }
        XCTAssertEqual(restored.threadID, "thread")
    }

    func testNewConversationRejectsOldCallbacksAndClearsQueuedRequests() async {
        let first = QueueCodexWorker(), second = QueueCodexWorker()
        var workers = [first, second]
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
        session.submit("A")
        await wait { first.prompts.count == 1 }
        session.submit("B")
        let stale = first.callbacks[0]
        session.newConversation(); session.submit("C")
        await wait { second.prompts == ["C"] }
        stale("obsolete")
        second.complete("C done")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(second.threads, [nil])
        XCTAssertEqual(session.display.answer, "C done")
        await session.shutdown()
    }

    func testLegacyHomeThreadIsNotImportedIntoCompanionHome() {
        let storage = defaults(); storage.set("legacy-thread", forKey: "companionCodexThread")
        let session = CodexAgentCoordinator(defaults: storage) { _ in }
        XCTAssertNil(session.threadID)
    }

    func testNewConversationCanStreamAfterCancellingOldRenderTask() async {
        let first = QueueCodexWorker(), second = QueueCodexWorker()
        var workers = [first, second]
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
        session.submit("A")
        await wait { first.prompts.count == 1 }
        first.callbacks[0]("partial A")
        session.newConversation(); session.submit("B")
        await wait { second.prompts.count == 1 }
        second.callbacks[0]("stream B")
        await wait { session.display.answer == "stream B" }
        second.complete("final B")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(session.display.answer, "final B")
        await session.shutdown()
    }
}

@MainActor
private final class QueueCodexWorker: CodexRunning {
    var prompts: [String] = []
    var threads: [String?] = []
    var callbacks: [@MainActor (String) -> Void] = []
    var wasStopped = false
    private var observer: (@MainActor (String) -> Void)?
    private var pending: CheckedContinuation<(text: String, threadID: String), Error>?
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { observer = handler }
    func run(prompt: String, threadID: String?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); threads.append(threadID); callbacks.append(onDelta)
        observer?("thread"); onWorking()
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func complete(_ answer: String) { let waiter = pending; pending = nil; waiter?.resume(returning: (answer, "thread")) }
    func fail(_ error: CodexAgentError) { let waiter = pending; pending = nil; waiter?.resume(throwing: error) }
    func stop() { wasStopped = true; fail(.interrupted) }
}
