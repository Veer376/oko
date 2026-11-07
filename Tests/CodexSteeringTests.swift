import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexSteeringTests: XCTestCase {
    func testSteeringKeepsEachAcceptedInstructionContext() async throws {
        let worker = SteeringWorker(), agent = session(worker)
        let voice = CompanionInstructionContext(responseMode: .voiceAssistant, speechProvider: .elevenLabs)
        agent.submit("A")
        await wait { worker.started == 1 }
        agent.submit("Voice direction", instructions: voice)
        agent.submit("Typed direction")
        await wait { worker.directions.count == 2 }
        XCTAssertEqual(worker.instructionContexts, [voice, .init()])
        worker.complete(); await wait { agent.display.phase == .completed }
        await agent.shutdown()
    }
    func testDeliveryAcknowledgementAndExactEchoAreDistinctAndMonotonic() async throws {
        for echoBeforeAck in [false, true] {
            let worker = SteeringWorker(); worker.holdDirection = true; worker.echo = echoBeforeAck
            let agent = session(worker)
            agent.submit("A"); await wait { worker.started == 1 }
            let b = try XCTUnwrap(agent.submit("B"))
            await wait { worker.directions == ["B"] }
            func delivery() -> CodexTimelineItem.Delivery? { agent.timeline.items.first { $0.id == b.uuidString }?.delivery }
            XCTAssertEqual(delivery(), echoBeforeAck ? .ingested : .sending)
            worker.releaseDirection()
            await wait { agent.steeringPendingCount == 0 }
            XCTAssertEqual(delivery(), echoBeforeAck ? .ingested : .delivered)
            let echo: CodexJSON = .object(["id": .string("server-" + b.uuidString), "clientId": .string(b.uuidString),
                "type": .string("userMessage"), "content": .array([.object(["type": .string("text"), "text": .string("B")])])])
            worker.emit(.item(turnID: "turn-1", value: echo, completed: true))
            worker.emit(.item(turnID: "turn-1", value: echo, completed: true))
            XCTAssertEqual(delivery(), .ingested)
            XCTAssertEqual(agent.timeline.items.filter { $0.id == b.uuidString }.count, 1)
            worker.complete(); await wait { agent.display.phase == .completed }; await agent.shutdown()
        }
    }
    func testSameTextForeignEchoCannotMarkFollowupIngestedOrMoveActivity() async throws {
        let worker = SteeringWorker(), agent = session(worker)
        agent.submit("A"); await wait { worker.started == 1 }
        worker.emit(.item(turnID: "turn-1", value: .object(["id": .string("old"), "type": .string("commandExecution"), "status": .string("inProgress")]), completed: false))
        let b = try XCTUnwrap(agent.submit("B"))
        await wait { agent.timeline.items.first { $0.id == b.uuidString }?.delivery == .delivered }
        worker.emit(.item(turnID: "turn-1", value: .object(["id": .string("foreign"), "clientId": .string(UUID().uuidString), "type": .string("userMessage"), "content": .array([.object(["type": .string("text"), "text": .string("B")])])]), completed: true))
        XCTAssertEqual(agent.timeline.items.first { $0.id == b.uuidString }?.delivery, .delivered)
        worker.emit(.item(turnID: "turn-1", value: .object(["id": .string("new"), "type": .string("commandExecution"), "status": .string("completed")]), completed: true))
        worker.emit(.item(turnID: "turn-1", value: .object(["id": .string("old"), "type": .string("commandExecution"), "status": .string("completed")]), completed: true))
        let rows = agent.timeline.items
        XCTAssertLessThan(try XCTUnwrap(rows.firstIndex { $0.itemID == "old" }), try XCTUnwrap(rows.firstIndex { $0.id == b.uuidString }))
        XCTAssertGreaterThan(try XCTUnwrap(rows.firstIndex { $0.itemID == "new" }), try XCTUnwrap(rows.firstIndex { $0.id == b.uuidString }))
        worker.complete(); await wait { agent.display.phase == .completed }; await agent.shutdown()
    }
    private func session(_ worker: SteeringWorker) -> CodexAgentCoordinator {
        CodexAgentCoordinator(defaults: UserDefaults(suiteName: "Steering." + UUID().uuidString)!, makeWorker: { worker }) { _ in }
    }
    private func wait(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 { if condition() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTFail("Steering did not settle", file: file, line: line)
    }
    func testDirectionsStayInOneTurnInAcceptanceOrder() async throws {
        let worker = SteeringWorker(), agent = session(worker)
        agent.submit("A"); await wait { worker.started == 1 }
        let b = try XCTUnwrap(agent.submit("B")), c = try XCTUnwrap(agent.submit("C"))
        await wait { worker.directions.count == 2 }
        XCTAssertEqual(worker.directions, ["B", "C"]); XCTAssertEqual(worker.targets, ["turn-1", "turn-1"])
        XCTAssertEqual(worker.started, 1); XCTAssertTrue(agent.display.queuedQuestions.isEmpty)
        XCTAssertEqual(agent.timeline.items.first { $0.id == b.uuidString }?.text, "B")
        XCTAssertEqual(agent.timeline.items.first { $0.id == c.uuidString }?.text, "C")
        XCTAssertEqual(agent.display.currentInputID, c, "The latest accepted input keeps its identity within the original turn")
        worker.complete(); await wait { agent.display.phase == .completed }; await agent.shutdown()
    }
    func testPendingDirectionWaitsForOriginalAcknowledgement() async {
        let worker = SteeringWorker(); worker.acknowledge = false
        let agent = session(worker); agent.submit("A"); await wait { worker.started == 1 }
        agent.submit("B"); for _ in 0..<5 { await Task.yield() }
        XCTAssertTrue(worker.directions.isEmpty)
        worker.emit(.turnStarted("turn-1")); await wait { worker.directions == ["B"] }
        XCTAssertEqual(worker.started, 1); await agent.shutdown()
    }
    func testCompletionBeforeAcknowledgementPreservesUnsentDirection() async throws {
        let worker = SteeringWorker(); worker.acknowledge = false
        let agent = session(worker); agent.submit("A"); await wait { worker.started == 1 }
        let b = try XCTUnwrap(agent.submit("B")); worker.complete()
        await wait { agent.display.phase == .completed }
        XCTAssertTrue(worker.directions.isEmpty)
        XCTAssertEqual(agent.timeline.items.first { $0.id == b.uuidString }?.status, "notConfirmed")
        XCTAssertEqual(worker.started, 1); await agent.shutdown()
    }
    func testRejectedDirectionDoesNotKillOriginalTurnOrOverwriteNewDraft() async throws {
        let worker = SteeringWorker(); worker.rejection = .turnFailed("Rejected")
        let agent = session(worker); agent.submit("A"); await wait { worker.started == 1 }
        let composer = SidePanelComposerModel(); composer.text = "B"
        let input = try XCTUnwrap(composer.takeSubmission()); let b = try XCTUnwrap(agent.submit(input.text))
        composer.text = "Fresh draft"
        await wait { agent.timeline.items.first { $0.id == b.uuidString }?.status == "notConfirmed" }
        XCTAssertNil(agent.timeline.items.first { $0.id == b.uuidString }?.delivery)
        XCTAssertEqual(composer.text, "Fresh draft"); XCTAssertEqual(agent.display.phase, .working)
        XCTAssertFalse(worker.stopped); XCTAssertTrue(agent.display.queuedQuestions.isEmpty)
        await agent.shutdown()
    }
    func testStopBeforeTurnAcknowledgementNeverSendsPendingDirection() async throws {
        let worker = SteeringWorker(); worker.acknowledge = false
        let agent = session(worker); agent.submit("A"); await wait { worker.started == 1 }
        let b = try XCTUnwrap(agent.submit("B")); agent.interrupt()
        await wait { agent.display.phase == .interrupted }
        worker.emit(.turnStarted("turn-1")); for _ in 0..<5 { await Task.yield() }
        XCTAssertTrue(worker.directions.isEmpty)
        XCTAssertEqual(agent.timeline.items.first { $0.id == b.uuidString }?.status, "notConfirmed")
        await agent.shutdown()
    }
    func testStopDuringDispatchedDirectionSettlesItsRow() async throws {
        let worker = SteeringWorker(); worker.holdDirection = true
        let agent = session(worker); agent.submit("A"); await wait { worker.started == 1 }
        let b = try XCTUnwrap(agent.submit("B")); await wait { worker.directions == ["B"] }
        agent.interrupt(); await wait { agent.display.phase == .interrupted }
        XCTAssertEqual(agent.timeline.items.first { $0.id == b.uuidString }?.status, "notConfirmed")
        worker.releaseDirection();
        XCTAssertNil(agent.timeline.items.first { $0.id == b.uuidString }?.delivery)
        await agent.shutdown()
    }
    func testExactEchoConfirmsInputEvenWhenAcknowledgementFails() async throws {
        let worker = SteeringWorker(); worker.echo = true; worker.rejection = .timedOut
        let agent = session(worker); let a = try XCTUnwrap(agent.submit("A")); await wait { worker.started == 1 }
        let b = try XCTUnwrap(agent.submit("B")); await wait { worker.directions == ["B"] }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(agent.timeline.items.first { $0.id == b.uuidString }?.status, "completed")
        XCTAssertEqual(agent.timeline.items.first { $0.id == a.uuidString }?.text, "A")
        XCTAssertEqual(agent.timeline.items.filter { $0.kind == .user }.count, 2)
        XCTAssertEqual(agent.timeline.items.first { $0.id == b.uuidString }?.delivery, .ingested)
        XCTAssertFalse(agent.timeline.items.contains { $0.id == b.uuidString + ":steering-status" })
        await agent.shutdown()
    }
    func testAcknowledgementAfterCompletionConfirmsOnlyOriginalInput() async throws {
        let worker = SteeringWorker(); worker.holdDirection = true
        let agent = session(worker); agent.submit("A"); await wait { worker.started == 1 }
        let b = try XCTUnwrap(agent.submit("B")); await wait { worker.directions == ["B"] }
        worker.complete(); await wait { agent.display.phase == .completed }
        worker.releaseDirection(); await wait { agent.timeline.items.first { $0.id == b.uuidString }?.status == "completed" }
        XCTAssertEqual(worker.started, 1); XCTAssertEqual(agent.display.answer, "Final")
        await agent.shutdown()
    }
    func testCancelledOldDirectionCannotConsumeNewTurnInputs() async throws {
        let first = SteeringWorker(), second = SteeringWorker(); first.holdDirection = true
        var workers = [first, second]
        let agent = CodexAgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { workers.removeFirst() }) { _ in }
        agent.submit("A"); await wait { first.started == 1 }
        let b = try XCTUnwrap(agent.submit("B")); await wait { first.directions == ["B"] }
        agent.resetRuntime(); agent.newConversation(); agent.submit("C"); await wait { second.started == 1 }
        agent.submit("D"); first.releaseDirection()
        await wait { second.directions == ["D"] }
        XCTAssertEqual(first.directions, ["B"]); XCTAssertEqual(second.started, 1)
        XCTAssertEqual(agent.display.question, "D")
        XCTAssertNil(agent.timeline.items.first { $0.id == b.uuidString }, "Late acknowledgement cannot add a row to the new chat")
        await agent.shutdown()
    }
    func testSteeringKeepsExecutionIdentityAndLatestVoiceOriginSeparate() async throws {
        let worker = SteeringWorker(); worker.echo = true
        let agent = session(worker); var events: [(CodexSubmissionIdentity, CodexSubmissionIdentity)] = []
        agent.observeExecution { if case .steered(let input, let turn, _) = $0 { events.append((input, turn)) } }
        let a = try XCTUnwrap(agent.submit("A")); await wait { worker.started == 1 }
        worker.delta?("Already spoken"); await wait { agent.display.answer == "Already spoken" }
        let invocation = UUID(), b = try XCTUnwrap(agent.submit("B", origin: .voice(invocation)))
        await wait { events.count == 1 }
        XCTAssertEqual(events[0].0, .init(id: b, origin: .voice(invocation)))
        XCTAssertEqual(events[0].1.id, a)
        XCTAssertEqual(agent.display.submissionIdentity?.id, a); await agent.shutdown()
    }
    func testSteeringCannotChangeEffectiveComputerControlPolicy() async {
        let worker = SteeringWorker(); worker.echo = true
        let agent = session(worker)
        agent.submit("A", controlPolicy: .init(foregroundAllowed: false)); await wait { worker.started == 1 }
        agent.submit("B", controlPolicy: .init(foregroundAllowed: true)); await wait { worker.directions == ["B"] }
        XCTAssertEqual(agent.timeline.items.last { $0.kind == .user }?.controlForegroundAllowed, false)
        await agent.shutdown()
    }
    func testSteeringCannotSilentlyRetargetBrowserInvocation() async {
        let worker = SteeringWorker(); worker.echo = true
        let agent = session(worker)
        agent.submit("First turn"); await wait { worker.started == 1 }
        let requested = BrowserInvocationSnapshot(
            invocationID: UUID(), capturedAt: Date(), bundleID: "com.google.Chrome",
            processID: 1234, processLaunchedAt: Date(), windowTitle: nil,
            windowIdentifier: nil, url: "https://example.test/second-tab")
        let result = agent.submit("Switch to second tab", browserInvocation: requested)
        XCTAssertNil(result)
        XCTAssertTrue(worker.directions.isEmpty, "No steer can inherit the wrong tab authority")
        XCTAssertEqual(agent.display.error, "Stop the current turn before targeting another Chrome tab.")
        await agent.shutdown()
    }
    func testSteeringDoesNotCreateAnotherTurnClock() async {
        var now: TimeInterval = 10
        let worker = SteeringWorker()
        let agent = CodexAgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, monotonicNow: { now }) { _ in }
        agent.submit("A"); await wait { worker.started == 1 }
        now = 20; agent.submit("B"); await wait { worker.directions == ["B"] }
        now = 25; worker.emit(.turnEnded(id: "turn-1", status: "completed")); worker.complete()
        await wait { agent.display.phase == .completed }
        XCTAssertEqual(agent.timeline.turns.count, 1); XCTAssertEqual(agent.timeline.turns.first?.durationMS, 15000)
        await agent.shutdown()
    }
}

@MainActor
private final class SteeringWorker: CodexRunning {
    var started = 0, acknowledge = true, holdDirection = false, echo = false, stopped = false
    var rejection: CodexAgentError?
    var directions: [String] = [], targets: [String] = []
    var instructionContexts: [CompanionInstructionContext] = []
    var delta: (@MainActor (String) -> Void)?
    private var content: (@MainActor (CodexClientEvent) -> Void)?
    private var answer: CheckedContinuation<(text: String, threadID: String), Error>?
    private var direction: CheckedContinuation<Void, Never>?
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { content = handler }
    func emit(_ event: CodexClientEvent) { content?(event) }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        started += 1; delta = onDelta; content?(.inputSent)
        if acknowledge { content?(.turnStarted("turn-\(started)")) }; onWorking()
        return try await withCheckedThrowingContinuation { answer = $0 }
    }
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL, instructions: CompanionInstructionContext, onDispatched: @escaping @MainActor () -> Void) async throws {
        instructionContexts.append(instructions)
        directions.append(prompt); targets.append(expectedTurnID); onDispatched()
        if echo { content?(.item(turnID: expectedTurnID, value: .object(["id": .string("server-" + inputID.uuidString), "clientId": .string(inputID.uuidString), "type": .string("userMessage"), "content": .array([.object(["type": .string("text"), "text": .string(prompt)])])]), completed: true)) }
        if holdDirection { await withCheckedContinuation { direction = $0 } }
        if let rejection { throw rejection }
    }
    func releaseDirection() { direction?.resume(); direction = nil }
    func complete() { answer?.resume(returning: ("Final", "thread")); answer = nil }
    func stop() { stopped = true; answer?.resume(throwing: CodexAgentError.interrupted); answer = nil }
}
