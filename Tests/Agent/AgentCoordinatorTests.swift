import Foundation
import XCTest
@testable import Oko

@MainActor
final class AgentCoordinatorTests: XCTestCase {
    func testFirstFailurePublicationContainsItsCauseForTransitionOnlyCues() async {
        let worker = QueueAgentWorker()
        var failurePublications: [AgentDisplay] = []
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { display in
            if display.phase == .failed { failurePublications.append(display) }
        }
        session.submit("Fail once"); await wait { worker.prompts.count == 1 }
        worker.fail(.turnFailed("Connection fixture failed"))
        await wait { session.display.phase == .failed }
        XCTAssertTrue(failurePublications.first?.error?.contains("Connection fixture failed") == true)
        XCTAssertNil(failurePublications.first?.activity)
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
    func testStopDuringCaptureAllowsNextTurnAndRejectsLateImage() async {
        let worker = QueueAgentWorker(), capturer = DeferredWindowCapturer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stopped-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(11)), capturer: capturer, store: .init(root: root))
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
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

    func testResetThenNewConversationDuringCaptureRejectsLateOriginalRequest() async {
        let first = QueueAgentWorker(), second = QueueAgentWorker(), capturer = DeferredWindowCapturer()
        var workers = [first, second]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("retired-scene-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = SceneCaptureLease(target: .success(sceneTarget(11)), capturer: capturer, store: .init(root: root))
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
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
    func testTimelineObserverCoalescesBurstAndFlushesTerminalImmediately() async {
        let worker = QueueAgentWorker(), session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        var snapshots: [AgentTimelineSnapshot] = []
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
        let worker = QueueAgentWorker(), session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        var snapshots: [AgentTimelineSnapshot] = []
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
        let storage = defaults(), runtime = AgentRuntimeSettings.standard
        storage.set(try JSONEncoder().encode(AgentConversation(threadID: "thread", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)),
                    forKey: AgentCoordinator.conversationKey)
        let first = QueueAgentWorker(), second = QueueAgentWorker()
        first.holdHistory = true
        var workers = [first, second]
        let session = AgentCoordinator(defaults: storage, makeWorker: { workers.removeFirst() }) { _ in }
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
            let storage = defaults(), runtime = AgentRuntimeSettings.standard
            storage.set(try JSONEncoder().encode(AgentConversation(threadID: "thread", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)),
                        forKey: AgentCoordinator.conversationKey)
            let worker = QueueAgentWorker(); worker.holdHistory = true; worker.acknowledgesTurn = acknowledgesBeforeHistory
            let session = AgentCoordinator(defaults: storage, makeWorker: { worker }) { _ in }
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
        let storage = defaults(), runtime = AgentRuntimeSettings.standard
        storage.set(try JSONEncoder().encode(AgentConversation(threadID: "thread", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)),
                    forKey: AgentCoordinator.conversationKey)
        let worker = QueueAgentWorker(); worker.holdHistory = true
        let session = AgentCoordinator(defaults: storage, makeWorker: { worker }) { _ in }
        session.loadHistory(); await wait { worker.historyReads == 1 }
        session.newConversation()
        worker.finishHistory([.init(id: "old:answer", turnID: "old", itemID: "answer", kind: .assistant, text: "Obsolete")])
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(session.timeline.items.isEmpty)
        XCTAssertFalse(session.timeline.isLoading)
        XCTAssertNil(session.threadID)
        await session.shutdown()
    }

    func testBackgroundPreparationJoinsSubmissionWithoutPublishingAnAnswer() async {
        let worker = QueueAgentWorker(); worker.holdPreparation = true
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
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

    func testStopAfterTerminalEventDoesNotDiscardConsumedInput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("input".utf8).write(to: source)
        let store = AttachmentStore(root: root.appendingPathComponent("attachments"))
        let attachment = try await store.stageFile(source)
        let worker = QueueAgentWorker()
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("Question", attachments: [.init(attachment: attachment, store: store)])
        await wait { worker.prompts.count == 1 }
        worker.emit(.turnEnded(id: "mock-turn-1", status: "completed"))
        session.interrupt()
        await wait { session.display.phase == .interrupted }
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachment.path))
        await session.shutdown()
    }

    func testFirstAnswerPublishesImmediatelyThenCoalesces() async {
        let worker = QueueAgentWorker()
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        var snapshots: [AgentTimelineSnapshot] = []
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

    private func blockEvent(_ item: String, position: Int = 0, stage: OkoBlockEvent.Stage = .finished,
                            source: OkoBlockSource = .answer, turn: String = "mock-turn-1",
                            block: OkoBlock = .init(body: "insert_here(text: \"Hi Priya,\", replace: \"all\")")) -> OkoBlockEvent {
        .init(turnID: turn, itemID: item, position: position, stage: stage, source: source, block: block)
    }

    func testBlockIsForwardedOnlyFromALiveAnswerOfTheRunningTurn() async {
        let worker = QueueAgentWorker(), session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        var forwarded: [OkoBlockEvent] = [], identities: [AgentSubmissionIdentity] = []
        session.observeExecution { if case .block(let identity, let event) = $0 { forwarded.append(event); identities.append(identity) } }
        let submission = session.submit("Write a reply", origin: .voice(UUID()))
        await wait { worker.prompts.count == 1 }
        func blocks(_ item: String) -> [OkoBlock]? { session.timeline.items.first { $0.itemID == item }?.blocks }
        let draft = blockEvent("answer").block

        // Recorded on the row, never forwarded.
        worker.emit(.block(blockEvent("progress", source: .commentary)))
        worker.emit(.block(blockEvent("early", source: .unclassified)))
        worker.emit(.block(blockEvent("background", source: .asynchronous)))
        var unclosed = draft; unclosed.closed = false
        worker.emit(.block(blockEvent("cut", block: unclosed)))
        XCTAssertTrue(forwarded.isEmpty)
        for item in ["progress", "early", "background"] { XCTAssertEqual(blocks(item), [draft], item) }
        XCTAssertEqual(blocks("cut"), [unclosed])

        // Another turn's block is neither recorded nor forwarded.
        worker.emit(.block(blockEvent("stale", turn: "old-turn")))
        XCTAssertTrue(forwarded.isEmpty); XCTAssertNil(blocks("stale"))

        // An answer's block is forwarded at each stage, with the submission it belongs to.
        worker.emit(.block(blockEvent("answer", stage: .opened, block: .init(closed: false))))
        XCTAssertEqual(forwarded.map(\.stage), [.opened]); XCTAssertNil(blocks("answer"))
        worker.emit(.block(blockEvent("answer")))
        XCTAssertEqual(forwarded.map(\.stage), [.opened, .finished]); XCTAssertEqual(forwarded.last?.block, draft)
        XCTAssertEqual(identities.map(\.id), [submission, submission]); XCTAssertEqual(blocks("answer"), [draft])

        // The completed item rebuilds the row from the server's text. That alone forwards nothing.
        worker.emit(.item(turnID: "mock-turn-1", value: .object(["id": .string("answer"), "type": .string("agentMessage"),
            "phase": .string("final_answer"), "text": .string("Here's a draft.\n\n```oko\ninsert_here(text: \"Hi Priya,\", replace: \"all\")\n```")]), completed: true))
        XCTAssertEqual(session.timeline.items.first { $0.itemID == "answer" }?.text, "Here's a draft.\n\n")
        XCTAssertEqual(blocks("answer"), [draft]); XCTAssertEqual(forwarded.count, 2)

        // After Stop, a block that closes is still recorded and no longer forwarded.
        session.interrupt()
        XCTAssertEqual(session.display.phase, .stopping)
        worker.emit(.block(blockEvent("answer", position: 1, stage: .opened)))
        worker.emit(.block(blockEvent("answer", position: 1)))
        XCTAssertEqual(forwarded.count, 2); XCTAssertEqual(blocks("answer"), [draft, draft])
        await wait { session.display.phase == .interrupted }
        await session.shutdown()
    }

    /// The wiring the app uses: execution events feed `OkoActionRouter`, which runs the
    /// `insert_here` handler, and the ledger keeps the outcome for the row.
    func testInsertHereReachesItsHandlerOnlyThroughTheGateAndTheRowKeepsTheDraft() async {
        let worker = QueueAgentWorker(), session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        let router = OkoActionRouter(diagnostics: nil), ledger = HostActionLedger()
        var outcomes: [String] = []
        ledger.onRecord = { row, outcome, _ in outcomes.append(row + " " + outcome.message) }
        router.register(InsertHereHandler(targets: ComposerTargetStore(), ledger: ledger, diagnostics: nil))
        session.observeExecution { event in
            switch event {
            case .started(let identity, _): router.turnStarted(identity)
            case .steered(let input, let turn, _): router.turnSteered(turn, by: input)
            case .block(let identity, let block): router.dispatch(block, identity: identity)
            default: break
            }
        }
        session.submit("Write a reply", origin: .voice(UUID()))
        await wait { worker.prompts.count == 1 }

        let insertCall = OkoBlock(body: "insert_here(text: \"Hi Priya,\", replace: \"all\")")
        // Commentary and history never reach the handler, so nothing is reported for them.
        worker.emit(.block(blockEvent("progress", source: .commentary, block: insertCall)))
        XCTAssertTrue(outcomes.isEmpty)

        // This invocation kept no composer. The draft stays on the row for Copy.
        worker.emit(.block(blockEvent("answer", block: insertCall)))
        XCTAssertEqual(outcomes, ["mock-turn-1:answer Couldn't insert"])
        let row = ledger.annotated(session.timeline).items.first { $0.itemID == "answer" }
        XCTAssertEqual(row?.draft, "Hi Priya,"); XCTAssertEqual(row?.insertOutcome, .couldNotInsert)

        // After Stop a closing block is recorded and not run.
        session.interrupt()
        worker.emit(.block(blockEvent("late", block: insertCall)))
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertNil(ledger.annotated(session.timeline).items.first { $0.itemID == "late" }?.insertOutcome)
        await wait { session.display.phase == .interrupted }
        await session.shutdown()
    }

    func testReplayedHistoryKeepsBlocksAsDataAndForwardsNothing() async throws {
        let storage = defaults(), runtime = AgentRuntimeSettings.standard
        storage.set(try JSONEncoder().encode(AgentConversation(threadID: "thread", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)),
                    forKey: AgentCoordinator.conversationKey)
        let worker = QueueAgentWorker(); worker.holdHistory = true
        let session = AgentCoordinator(defaults: storage, makeWorker: { worker }) { _ in }
        var events = 0
        session.observeExecution { _ in events += 1 }
        session.loadHistory(); await wait { worker.historyReads == 1 }
        worker.finishHistory(AgentTimelineProjection.history(.object(["turns": .array([.object([
            "id": .string("past"), "status": .string("completed"), "items": .array([.object([
                "id": .string("answer"), "type": .string("agentMessage"), "phase": .string("final_answer"),
                "text": .string("Here's a draft.\n\n```oko\ninsert_here(text: \"Hi Priya,\")\n```")])])])])])))
        await wait { !session.timeline.isLoading && !session.timeline.items.isEmpty }
        let row = try XCTUnwrap(session.timeline.items.first { $0.itemID == "answer" })
        XCTAssertEqual(row.text, "Here's a draft.\n\n")
        XCTAssertEqual(row.blocks, [.init(body: "insert_here(text: \"Hi Priya,\")")])
        XCTAssertEqual(events, 0)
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

    func testStopBeforeScheduledStartupDoesNotCallWorker() async {
        let worker = QueueAgentWorker()
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { worker }) { _ in }
        session.submit("A"); session.interrupt()
        await wait { session.display.phase == .interrupted }
        XCTAssertTrue(worker.prompts.isEmpty)
        session.submit("B")
        await wait { worker.prompts == ["B"] }
        worker.complete("done")
        await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testLegacyHomeThreadIsNotImportedIntoCompanionHome() {
        let storage = defaults(); storage.set("legacy-thread", forKey: "companionCodexThread")
        let session = AgentCoordinator(defaults: storage) { _ in }
        XCTAssertNil(session.threadID)
    }

    func testResetThenNewConversationCanStreamAfterCancellingOldRenderTask() async {
        let first = QueueAgentWorker(), second = QueueAgentWorker()
        var workers = [first, second]
        let session = AgentCoordinator(defaults: defaults(), makeWorker: { workers.removeFirst() }) { _ in }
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

    func testResetForAccountChangeLeavesComputerUseBridgeOpenWhileShutdownClosesIt() async throws {
        let bridge = ComputerUseBridge { _, _ in throw ComputerUseProcessFailure.unavailable }
        let runtime = try HarnessTestModel.runtime([
            .init(body: HarnessTestModel.recording("text")),
            .init(body: HarnessTestModel.recording("text")),
            .init(body: HarnessTestModel.recording("text")),
        ])
        let session = AgentCoordinator(
            defaults: defaults(),
            settings: .standard,
            harness: runtime,
            computerUse: bridge,
            publish: { _ in }
        )

        session.submit("First turn")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(session.display.answer, "Sky.")

        await session.resetForAccountChange()
        session.newConversation()

        session.submit("Turn after account change")
        await wait { session.display.phase == .completed }
        XCTAssertEqual(session.display.answer, "Sky.")

        await session.shutdown()
        session.newConversation()

        session.submit("Turn after shutdown")
        await wait { session.display.phase == .failed }
        XCTAssertEqual(session.display.error, "The harness could not prepare the request.")
    }
}

@MainActor
private final class QueueAgentWorker: AgentRunning {
    var controlPolicies: [ComputerControlPolicy] = []
    var controlRevocations = 0
    func setComputerControlPolicy(_ policy: ComputerControlPolicy) { controlPolicies.append(policy) }
    func revokeComputerControl() { controlRevocations += 1 }
    var preparations = 0
    var holdPreparation = false
    private var preparationWaiter: CheckedContinuation<String?, Error>?
    func prepare(conversation: AgentConversation) async throws -> String? {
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
    var attachments: [[AgentAttachment]] = []
    var historyReads = 0
    var holdHistory = false
    var acknowledgesTurn = true
    private var historyWaiter: CheckedContinuation<[AgentTimelineItem], Error>?
    private var contentObserver: (@MainActor (AgentClientEvent) -> Void)?
    func observeContent(_ handler: @escaping @MainActor (AgentClientEvent) -> Void) { contentObserver = handler }
    func emit(_ event: AgentClientEvent) { contentObserver?(event) }
    func readHistory(threadID: String) async throws -> [AgentTimelineItem] {
        historyReads += 1
        if holdHistory { return try await withCheckedThrowingContinuation { historyWaiter = $0 } }
        return []
    }
    func finishHistory(_ rows: [AgentTimelineItem]) { historyWaiter?.resume(returning: rows); historyWaiter = nil }
    func setDiagnosticContext(_ context: DiagnosticContext?) { contexts.append(context) }
    private var observer: (@MainActor (String) -> Void)?
    private var pending: CheckedContinuation<(text: String, threadID: String), Error>?
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { observer = handler }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: [], workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); threads.append(threadID); scenes.append(scene); callbacks.append(onDelta)
        self.attachments.append(attachments)
        contentObserver?(.inputSent)
        if acknowledgesTurn { contentObserver?(.turnStarted("mock-turn-" + String(prompts.count))) }
        observer?("thread"); onWorking()
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func complete(_ answer: String) { let waiter = pending; pending = nil; waiter?.resume(returning: (answer, "thread")) }
    func fail(_ error: AgentError) { let waiter = pending; pending = nil; waiter?.resume(throwing: error) }
    func stop() { wasStopped = true; fail(.interrupted) }
}
