import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexAgentCoordinatorTests: XCTestCase {
    private func waitForCapture(_ capturer: DeferredWindowCapturer) async {
        for _ in 0..<300 {
            if await capturer.targets.count == 1 { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for capture fixture")
    }
    private func sceneTarget(_ id: UInt32) -> SceneTarget {
        .init(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10), bundleID: "test.app",
              application: "Test", windowID: id, title: "Window \(id)", bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
    }
    func testQueuedRequestKeepsItsOwnCompletedCaptureUntilItsTurnStarts() async throws {
        let worker = QueueCodexWorker(), capturer = DeferredWindowCapturer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("queued-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(22)), capturer: capturer, store: .init(root: root))
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A")
        await wait { worker.prompts == ["A"] }
        session.submit("B", scene: scene)
        await waitForCapture(capturer)
        await capturer.complete()
        guard case .captured(let snapshot) = await scene.resolve() else { return XCTFail("Expected B scene") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.imagePath))
        worker.complete("A done")
        await wait { worker.prompts == ["A", "B"] }
        XCTAssertEqual(worker.scenes, [nil, .captured(snapshot)])
        XCTAssertEqual(snapshot.target.windowID, 22)
        worker.complete("B done")
        await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testStopDuringCaptureAllowsNextTurnAndRejectsLateImage() async {
        let worker = QueueCodexWorker(), capturer = DeferredWindowCapturer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stopped-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(11)), capturer: capturer, store: .init(root: root))
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A", scene: scene)
        await waitForCapture(capturer)
        session.interrupt()
        XCTAssertEqual(session.display.phase, .interrupted)
        session.submit("B")
        await wait { worker.prompts == ["B"] }
        await capturer.complete()
        _ = await scene.resolve()
        XCTAssertEqual(worker.prompts, ["B"])
        XCTAssertNil(worker.scenes[0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        worker.complete("B done")
        await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testClearingQueuedCaptureDiscardsImageWithoutRunningThatRequest() async {
        let worker = QueueCodexWorker(), capturer = DeferredWindowCapturer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleared-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(11)), capturer: capturer, store: .init(root: root))
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A")
        await wait { worker.prompts == ["A"] }
        session.submit("B", scene: scene)
        await waitForCapture(capturer)
        await capturer.complete()
        guard case .captured(let snapshot) = await scene.resolve() else { return XCTFail("Expected scene") }
        session.clearQueue()
        await wait { !FileManager.default.fileExists(atPath: snapshot.imagePath) }
        worker.complete("A done")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(worker.prompts, ["A"])
        await session.shutdown()
    }

    func testNewConversationDuringCaptureRejectsLateOriginalRequest() async {
        let first = QueueCodexWorker(), second = QueueCodexWorker(), capturer = DeferredWindowCapturer()
        var workers = [first, second]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("retired-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(11)), capturer: capturer, store: .init(root: root))
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
        session.submit("Old", scene: scene)
        await waitForCapture(capturer)
        session.newConversation(); session.submit("New")
        await wait { second.prompts == ["New"] }
        await capturer.complete(); _ = await scene.resolve()
        XCTAssertTrue(first.prompts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        second.complete("New done")
        await wait { session.display.phase == .completed }
        await session.shutdown()
    }
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "codex-session-\(UUID())")! }
    private func wait(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Session did not settle", file: file, line: line)
    }

    func testQueuedDiagnosticsAndStaleCallbacksRetainOriginalContext() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("queue-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), worker = QueueCodexWorker()
        let traces = InteractionTraceStore(writer: TraceFileWriter(directory: root), diagnostics: store, persistLegacy: false)
        let conversation = UUID()
        let a = traces.begin(conversationID: conversation, provider: "typed", trigger: .typedQuestion)
        let b = traces.begin(conversationID: conversation, provider: "typed", trigger: .typedQuestion)
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }, diagnostics: store) { _ in }
        session.submit("A", trace: a); await wait { worker.prompts == ["A"] }
        session.submit("B", trace: b)
        let stale = worker.callbacks[0]
        worker.complete("A done"); await wait { worker.prompts == ["A", "B"] }
        stale("obsolete A"); worker.complete("B done")
        await wait { session.display.phase == .completed }; await session.shutdown(); await store.flush()
        XCTAssertEqual(worker.contexts.count, 2)
        XCTAssertEqual(worker.contexts[0]?.interactionID, a.id)
        XCTAssertEqual(worker.contexts[1]?.interactionID, b.id)
        XCTAssertNotEqual(worker.contexts[0]?.runID, worker.contexts[1]?.runID)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        XCTAssertEqual(rows.first { $0.event == "deltaDiscarded" }?.context.interactionID, a.id)
        XCTAssertEqual(rows.first { $0.event == "submissionDequeued" }?.context.interactionID, b.id)
        XCTAssertNotNil(rows.first { $0.event == "submissionQueued" }?.context.submissionID)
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
    var scenes: [SceneEvidence?] = []
    var prompts: [String] = []
    var threads: [String?] = []
    var callbacks: [@MainActor (String) -> Void] = []
    var wasStopped = false
    var contexts: [DiagnosticContext?] = []
    func setDiagnosticContext(_ context: DiagnosticContext?) { contexts.append(context) }
    private var observer: (@MainActor (String) -> Void)?
    private var pending: CheckedContinuation<(text: String, threadID: String), Error>?
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { observer = handler }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); threads.append(threadID); scenes.append(scene); callbacks.append(onDelta)
        observer?("thread"); onWorking()
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func complete(_ answer: String) { let waiter = pending; pending = nil; waiter?.resume(returning: (answer, "thread")) }
    func fail(_ error: CodexAgentError) { let waiter = pending; pending = nil; waiter?.resume(throwing: error) }
    func stop() { wasStopped = true; fail(.interrupted) }
}
