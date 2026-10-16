import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexAgentCoordinatorTests: XCTestCase {
    func testQueuedForegroundPolicyIsImmutableAndRevocationIsSynchronousOnStop() async {
        let worker = QueueCodexWorker()
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A", controlPolicy: .init(foregroundAllowed: true))
        await wait { worker.prompts == ["A"] }
        session.submit("B", controlPolicy: .init(foregroundAllowed: false))
        XCTAssertEqual(worker.controlPolicies.map(\.foregroundAllowed), [true])
        XCTAssertEqual(session.timeline.items.filter { $0.kind == .user }.map(\.controlForegroundAllowed), [true, false])
        worker.complete("A done")
        await wait { worker.prompts == ["A", "B"] }
        XCTAssertEqual(worker.controlPolicies.map(\.foregroundAllowed), [true, false])
        session.interrupt()
        XCTAssertGreaterThan(worker.controlRevocations, 0)
        await session.shutdown()
    }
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

    func testResetThenNewConversationDuringCaptureRejectsLateOriginalRequest() async {
        let first = QueueCodexWorker(), second = QueueCodexWorker(), capturer = DeferredWindowCapturer()
        var workers = [first, second]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("retired-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(11)), capturer: capturer, store: .init(root: root))
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
        session.submit("Old", scene: scene)
        await waitForCapture(capturer)
        session.resetRuntime(); session.newConversation(); session.submit("New")
        await wait { second.prompts == ["New"] }
        await capturer.complete(); _ = await scene.resolve()
        XCTAssertTrue(first.prompts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        second.complete("New done")
        await wait { session.display.phase == .completed }
        await session.shutdown()
    }
    func testQueuedFrozenPreviewIsImmediateAndClearNeverSendsIt() async throws {
        let worker = QueueCodexWorker(), capturer = DeferredWindowCapturer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("queued-preview-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(22)), capturer: capturer, store: .init(root: root))
        await waitForCapture(capturer); await capturer.complete()
        let evidence = await scene.resolve()
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A"); await wait { worker.prompts == ["A"] }
        session.submit("B", scene: scene, preview: evidence)
        XCTAssertEqual(session.timeline.items.last?.scene, evidence)
        XCTAssertEqual(session.timeline.items.last?.status, "queued")
        XCTAssertEqual(worker.prompts, ["A"])
        session.clearQueue()
        XCTAssertEqual(session.timeline.items.last?.status, "cancelled")
        if case .captured(let snapshot) = evidence { await wait { !FileManager.default.fileExists(atPath: snapshot.imagePath) } }
        worker.complete("done"); await wait { session.display.phase == .completed }
        XCTAssertEqual(worker.prompts, ["A"])
        await session.shutdown()
    }

    func testTimelineObserverCoalescesBurstAndFlushesTerminalImmediately() async {
        let worker = QueueCodexWorker(), session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        var snapshots: [CodexTimelineSnapshot] = []
        session.observeTimeline { snapshots.append($0) }
        session.submit("Stream"); await wait { worker.prompts.count == 1 }
        let initialCount = snapshots.count
        worker.emit(.item(turnID: "mock-turn-1", value: .object(["id": .string("cmd"), "type": .string("commandExecution"),
            "command": .string("echo"), "status": .string("inProgress")]), completed: false))
        for _ in 0..<100 { worker.emit(.itemDelta(turnID: "mock-turn-1", itemID: "cmd", kind: "commandExecution", delta: "x")) }
        XCTAssertEqual(snapshots.count, initialCount)
        XCTAssertEqual(session.timeline.items.first { $0.itemID == "cmd" }?.text.count, 100)
        worker.emit(.turnEnded(id: "mock-turn-1", status: "completed"))
        XCTAssertEqual(snapshots.count, initialCount + 1)
        XCTAssertEqual(snapshots.last?.items.first { $0.itemID == "cmd" }?.text.count, 100)
        worker.complete("done"); await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testTimelineRetainsAllTurnsAndAuthoritativeToolCompletion() async {
        let worker = QueueCodexWorker(), session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        var snapshots: [CodexTimelineSnapshot] = []
        session.observeTimeline { snapshots.append($0) }
        XCTAssertTrue(snapshots[0].items.isEmpty)
        session.submit("First")
        await wait { worker.prompts == ["First"] }
        worker.emit(.item(turnID: "mock-turn-1", value: .object(["id": .string("comment"), "type": .string("agentMessage"),
            "phase": .string("commentary"), "text": .string("")]), completed: false))
        worker.emit(.itemDelta(turnID: "mock-turn-1", itemID: "comment", kind: "agentMessage", delta: "Checking"))
        worker.emit(.item(turnID: "mock-turn-1", value: .object(["id": .string("tool"), "type": .string("commandExecution"),
            "command": .string("pwd"), "status": .string("inProgress")]), completed: false))
        worker.emit(.itemDelta(turnID: "mock-turn-1", itemID: "tool", kind: "commandExecution", delta: "partial"))
        worker.emit(.item(turnID: "mock-turn-1", value: .object(["id": .string("tool"), "type": .string("commandExecution"),
            "command": .string("pwd"), "status": .string("completed"), "aggregatedOutput": .string("authoritative")]), completed: true))
        XCTAssertEqual(session.timeline.items.first { $0.itemID == "tool" }?.text, "authoritative")
        XCTAssertEqual(session.timeline.items.first { $0.itemID == "comment" }?.kind, .commentary)
        XCTAssertTrue(session.display.answer.isEmpty)
        worker.complete("First answer"); await wait { session.display.phase == .completed }
        session.submit("Second"); await wait { worker.prompts.count == 2 }
        worker.complete("Second answer"); await wait { session.display.phase == .completed }
        XCTAssertEqual(session.timeline.items.filter { $0.kind == .user }.map(\.text), ["First", "Second"])
        XCTAssertEqual(session.timeline.items.filter { $0.kind == .assistant }.map(\.text), ["First answer", "Second answer"])
        session.dismiss()
        XCTAssertFalse(session.display.isVisible)
        XCTAssertFalse(session.timeline.items.isEmpty)
        await session.shutdown()
    }

    func testHistoryHydrationPreservesLiveItemsAndCannotContaminateNewConversation() async throws {
        let storage = defaults(), runtime = CodexRuntimeSettings.standard
        storage.set(try JSONEncoder().encode(CodexConversation(threadID: "thread", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)),
                    forKey: CodexAgentCoordinator.conversationKey)
        let first = QueueCodexWorker(), second = QueueCodexWorker()
        first.holdHistory = true
        var workers = [first, second]
        let session = CodexAgentCoordinator(defaults: storage, makeWorker: { workers.removeFirst() }) { _ in }
        session.loadHistory(); await wait { first.historyReads == 1 }
        XCTAssertTrue(first.prompts.isEmpty)
        session.submit("Live"); await wait { first.prompts.count == 1 }
        first.emit(.item(turnID: "mock-turn-1", value: .object(["id": .string("answer"), "type": .string("agentMessage"),
            "text": .string("Fresh")]), completed: true))
        first.finishHistory([.init(id: "mock-turn-1:answer", turnID: "mock-turn-1", itemID: "answer", kind: .assistant, text: "Old snapshot")])
        await wait { !session.timeline.isLoading }
        XCTAssertEqual(session.timeline.items.first { $0.itemID == "answer" }?.text, "Fresh")
        first.complete("Fresh"); await wait { session.display.phase == .completed }
        session.newConversation(); session.submit("New")
        await wait { second.prompts == ["New"] }
        XCTAssertEqual(session.timeline.items.filter { $0.kind == .user }.map(\.text), ["New"])
        second.complete("New answer"); await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testHistoryUserEchoBindsOnceUsingServerIdentityAndRetainsOriginalPreview() async throws {
        for acknowledgesBeforeHistory in [true, false] {
            let storage = defaults(), runtime = CodexRuntimeSettings.standard
            storage.set(try JSONEncoder().encode(CodexConversation(threadID: "thread", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)),
                        forKey: CodexAgentCoordinator.conversationKey)
            let worker = QueueCodexWorker(); worker.holdHistory = true; worker.acknowledgesTurn = acknowledgesBeforeHistory
            let session = CodexAgentCoordinator(defaults: storage, makeWorker: { worker }) { _ in }
            let scene = SceneCaptureLease(target: .failure(.disabled), capturer: DeferredWindowCapturer(), store: SceneArtifactStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("unused-scene-\(UUID())")))
            let evidence = await scene.resolve()
            session.loadHistory(); await wait { worker.historyReads == 1 }
            session.submit("Same text", scene: scene, preview: evidence)
            await wait { worker.prompts.count == 1 }
            let originalID = try XCTUnwrap(session.timeline.items.first?.id)
            worker.finishHistory([
                .init(id: "older:user", turnID: "older", itemID: "user", kind: .user, text: "Same text"),
                .init(id: "mock-turn-1:server-user", turnID: "mock-turn-1", itemID: "server-user", kind: .user, text: "Same text")
            ])
            await wait { !session.timeline.isLoading }
            if acknowledgesBeforeHistory { XCTAssertEqual(session.timeline.items.filter { $0.kind == .user }.count, 2) }
            worker.emit(.turnStarted("mock-turn-1"))
            worker.emit(.item(turnID: "mock-turn-1", value: .object(["id": .string("server-user"), "type": .string("userMessage"),
                "content": .array([.object(["type": .string("text"), "text": .string("Same text")])])]), completed: true))
            let users = session.timeline.items.filter { $0.kind == .user }
            XCTAssertEqual(users.count, 2)
            XCTAssertEqual(users.filter { $0.turnID == "mock-turn-1" }.count, 1)
            XCTAssertEqual(users.first { $0.turnID == "mock-turn-1" }?.id, originalID)
            XCTAssertEqual(users.first { $0.turnID == "mock-turn-1" }?.scene, evidence)
            XCTAssertEqual(users.first { $0.turnID == "older" }?.text, "Same text")
            worker.complete("done"); await wait { session.display.phase == .completed }
            await session.shutdown()
        }
    }

    func testLateHistoryAfterNewConversationIsDiscarded() async throws {
        let storage = defaults(), runtime = CodexRuntimeSettings.standard
        storage.set(try JSONEncoder().encode(CodexConversation(threadID: "thread", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)),
                    forKey: CodexAgentCoordinator.conversationKey)
        let worker = QueueCodexWorker(); worker.holdHistory = true
        let session = CodexAgentCoordinator(defaults: storage, makeWorker: { worker }) { _ in }
        session.loadHistory(); await wait { worker.historyReads == 1 }
        session.newConversation()
        worker.finishHistory([.init(id: "old:answer", turnID: "old", itemID: "answer", kind: .assistant, text: "Obsolete")])
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(session.timeline.items.isEmpty)
        XCTAssertFalse(session.timeline.isLoading)
        XCTAssertNil(session.threadID)
        await session.shutdown()
    }

    func testAttachmentOnlySubmissionAndQueueClearOwnArtifacts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("queued-attachment-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("document.txt"); try Data("contents".utf8).write(to: source)
        let store = AttachmentStore(root: root.appendingPathComponent("store"))
        let first = try await store.stageFile(source), second = try await store.stageFile(source)
        let worker = QueueCodexWorker(), session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("", attachments: [.init(attachment: first, store: store)])
        await wait { worker.prompts.count == 1 }
        XCTAssertEqual(worker.attachments[0], [first])
        session.submit("queued", attachments: [.init(attachment: second, store: store)])
        session.clearQueue()
        await wait { !FileManager.default.fileExists(atPath: second.path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        worker.complete("done"); await wait { session.display.phase == .completed }
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(session.timeline.items.first?.attachments, [first])
        await session.shutdown()
    }

    func testBackgroundPreparationJoinsSubmissionWithoutPublishingAnAnswer() async {
        let worker = QueueCodexWorker(); worker.holdPreparation = true
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.prepare(); session.prepare()
        await wait { worker.preparations == 1 }
        XCTAssertEqual(session.display.phase, .idle)
        XCTAssertTrue(session.timeline.items.isEmpty)
        session.submit("Question")
        await Task.yield()
        XCTAssertTrue(worker.prompts.isEmpty)
        worker.finishPreparation("prepared-thread")
        await wait { worker.prompts == ["Question"] }
        XCTAssertEqual(worker.preparations, 1)
        XCTAssertEqual(worker.threads, ["prepared-thread"])
        worker.complete("Answer"); await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testStopDuringPreparationNeverDispatchesAndKeepsQueuePaused() async {
        let worker = QueueCodexWorker(); worker.holdPreparation = true
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A"); session.submit("B")
        await wait { worker.preparations == 1 }
        session.interrupt()
        worker.finishPreparation("stale-thread")
        await Task.yield()
        XCTAssertEqual(session.display.phase, .interrupted)
        XCTAssertEqual(session.display.queuedQuestions, ["B"])
        XCTAssertTrue(worker.prompts.isEmpty)
        XCTAssertNil(session.threadID)
        session.clearQueue(); await session.shutdown()
    }

    func testStopAfterTerminalEventDoesNotDiscardConsumedInput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("input".utf8).write(to: source)
        let store = AttachmentStore(root: root.appendingPathComponent("attachments"))
        let attachment = try await store.stageFile(source)
        let worker = QueueCodexWorker()
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("Question", attachments: [.init(attachment: attachment, store: store)])
        await wait { worker.prompts.count == 1 }
        worker.emit(.turnEnded(id: "mock-turn-1", status: "completed"))
        session.interrupt()
        await wait { session.display.phase == .interrupted }
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachment.path))
        await session.shutdown()
    }

    func testFirstAnswerPublishesImmediatelyThenCoalesces() async {
        let worker = QueueCodexWorker()
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        var snapshots: [CodexTimelineSnapshot] = []
        session.observeTimeline { snapshots.append($0) }
        session.submit("Question"); await wait { worker.prompts.count == 1 }
        worker.emit(.itemDelta(turnID: "mock-turn-1", itemID: "answer", kind: "agentMessage", delta: "First"))
        XCTAssertEqual(snapshots.last?.items.last?.text, "First")
        let count = snapshots.count
        worker.emit(.itemDelta(turnID: "mock-turn-1", itemID: "answer", kind: "agentMessage", delta: " second"))
        XCTAssertEqual(snapshots.count, count)
        worker.callbacks[0]("First")
        XCTAssertEqual(session.display.answer, "First")
        worker.callbacks[0](" second")
        XCTAssertEqual(session.display.answer, "First")
        worker.complete("Final"); await wait { session.display.phase == .completed }
        XCTAssertEqual(session.display.answer, "Final")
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

    func testResetThenNewConversationRejectsOldCallbacksAndClearsQueuedRequests() async {
        let first = QueueCodexWorker(), second = QueueCodexWorker()
        var workers = [first, second]
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
        session.submit("A")
        await wait { first.prompts.count == 1 }
        session.submit("B")
        let stale = first.callbacks[0]
        session.resetRuntime(); session.newConversation(); session.submit("C")
        await wait { second.prompts == ["C"] }
        stale("obsolete")
        second.complete("C done")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(second.threads, [nil])
        XCTAssertEqual(session.display.answer, "C done")
        await session.shutdown()
    }

    func testTurnClockExcludesPreparationAndQueueAndAcceptsAuthoritativeCompletion() async {
        var now: TimeInterval = 10
        let worker = QueueCodexWorker(), capturer = DeferredWindowCapturer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("timed-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(11)), capturer: capturer, store: .init(root: root))
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { worker }, monotonicNow: { now }) { _ in }
        session.submit("A", scene: scene)
        await waitForCapture(capturer)
        XCTAssertNil(session.timeline.turns.first?.startedAt)
        now = 100; await capturer.complete()
        await wait { worker.prompts == ["A"] }
        session.submit("B")
        now = 150
        worker.emit(.turnEnded(id: "mock-turn-1", status: "completed"))
        XCTAssertEqual(session.timeline.turns.first?.durationMS, 50000)
        worker.emit(.turnInfo(.init(id: "mock-turn-1", status: "completed", durationMS: 842)))
        now = 160
        worker.emit(.turnEnded(id: "mock-turn-1", status: "completed"))
        XCTAssertEqual(session.timeline.turns.first?.durationMS, 842)
        worker.complete("A done")
        await wait { worker.prompts == ["A", "B"] }
        now = 161.25
        worker.complete("B done")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(session.timeline.turns.map(\.durationMS), [842, 1250])
        await session.shutdown()
    }

    func testLegacyHomeThreadIsNotImportedIntoCompanionHome() {
        let storage = defaults(); storage.set("legacy-thread", forKey: "companionCodexThread")
        let session = CodexAgentCoordinator(defaults: storage) { _ in }
        XCTAssertNil(session.threadID)
    }

    func testResetThenNewConversationCanStreamAfterCancellingOldRenderTask() async {
        let first = QueueCodexWorker(), second = QueueCodexWorker()
        var workers = [first, second]
        let session = CodexAgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
        session.submit("A")
        await wait { first.prompts.count == 1 }
        first.callbacks[0]("partial A")
        session.resetRuntime(); session.newConversation(); session.submit("B")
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
    var controlPolicies: [ComputerControlPolicy] = []
    var controlRevocations = 0
    func setComputerControlPolicy(_ policy: ComputerControlPolicy) { controlPolicies.append(policy) }
    func revokeComputerControl() { controlRevocations += 1 }
    var preparations = 0
    var holdPreparation = false
    private var preparationWaiter: CheckedContinuation<String?, Error>?
    func prepare(conversation: CodexConversation) async throws -> String? {
        preparations += 1
        if holdPreparation { return try await withCheckedThrowingContinuation { preparationWaiter = $0 } }
        return conversation.threadID
    }
    func finishPreparation(_ thread: String) { preparationWaiter?.resume(returning: thread); preparationWaiter = nil }
    var scenes: [SceneEvidence?] = []
    var prompts: [String] = []
    var threads: [String?] = []
    var callbacks: [@MainActor (String) -> Void] = []
    var wasStopped = false
    var contexts: [DiagnosticContext?] = []
    var attachments: [[CodexAttachment]] = []
    var historyReads = 0
    var holdHistory = false
    var acknowledgesTurn = true
    private var historyWaiter: CheckedContinuation<[CodexTimelineItem], Error>?
    private var contentObserver: (@MainActor (CodexClientEvent) -> Void)?
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { contentObserver = handler }
    func emit(_ event: CodexClientEvent) { contentObserver?(event) }
    func readHistory(threadID: String) async throws -> [CodexTimelineItem] {
        historyReads += 1
        if holdHistory { return try await withCheckedThrowingContinuation { historyWaiter = $0 } }
        return []
    }
    func finishHistory(_ rows: [CodexTimelineItem]) { historyWaiter?.resume(returning: rows); historyWaiter = nil }
    func setDiagnosticContext(_ context: DiagnosticContext?) { contexts.append(context) }
    private var observer: (@MainActor (String) -> Void)?
    private var pending: CheckedContinuation<(text: String, threadID: String), Error>?
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { observer = handler }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: [], workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); threads.append(threadID); scenes.append(scene); callbacks.append(onDelta)
        self.attachments.append(attachments)
        contentObserver?(.inputSent)
        if acknowledgesTurn { contentObserver?(.turnStarted("mock-turn-" + String(prompts.count))) }
        observer?("thread"); onWorking()
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func complete(_ answer: String) { let waiter = pending; pending = nil; waiter?.resume(returning: (answer, "thread")) }
    func fail(_ error: CodexAgentError) { let waiter = pending; pending = nil; waiter?.resume(throwing: error) }
    func stop() { wasStopped = true; fail(.interrupted) }
}
