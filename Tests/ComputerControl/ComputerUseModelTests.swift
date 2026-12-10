import Foundation
import Synchronization
import XCTest
@testable import Oko

@MainActor
final class ComputerUseModelFixture {
    let root: URL
    let store: ResourcePermissionStore
    let test: XCTestCase
    var sessions: [ComputerUseScriptFixture] = []
    var mode: String
    lazy var bridge = ComputerUseBridge { [weak self] context, record in
        guard let self else { throw ComputerUseProcessFailure.unavailable }
        var environment = ComputerUseNativeEnvironment()
        environment.window = { pid, id in
            pid == 12345 && id == 6789 ? ComputerUseScriptFixture.editor : nil
        }
        let fixture = try ComputerUseScriptFixture(test, mode: mode, driverExitTimeout: .seconds(2), store: store, context: context,
                                                   environment: environment, record: record)
        sessions.append(fixture)
        return fixture.session
    }
    init(_ test: XCTestCase, mode: String = "api", approve: Bool = true) throws {
        self.test = test; self.mode = mode
        root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-model-\(UUID())")
        store = .init(storageURL: root.appendingPathComponent("grants.json"), protectedPaths: [], protectedReadablePaths: [])
        if approve {
            store.onChange = { [weak store] in
                if let store, let card = store.pending.last { store.resolve(card.id, decision: .thisChat) }
            }
        }
        test.addTeardownBlock { [root] in try? FileManager.default.removeItem(at: root) }
        test.addTeardownBlock { [weak self] in try? await self?.bridge.shutdown() }
    }
    func wait(_ condition: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Native model fixture did not settle")
        throw ComputerUseProcessFailure.timedOut
    }
}

@MainActor
final class ComputerUseModelTests: XCTestCase {
    private final class Requests: Sendable { let values = Mutex<[JSONValue]>([]) }
    private let requests = Requests()
    private var posted: [JSONValue] { requests.values.withLock { $0 } }
    private func reply(_ data: Data) -> StubModelProtocol.Reply {
        .init(body: data, inspect: { [requests] request in
            if let data = StubModelProtocol.postedBody(request), let value = try? JSONDecoder().decode(JSONValue.self, from: data) {
                requests.values.withLock { $0.append(value) }
            }
        })
    }
    private func cell(_ id: String, _ code: String, reset: Bool = false) -> JSONValue {
        let args: JSONValue = .object(reset ? ["title": .string("Resetting computer use")] :
            ["code": .string(code), "title": .string("Looking at Fixture")])
        return HarnessCommandFrames.function(id, name: reset ? "cua_repl_js_reset" : "cua_repl_js",
            arguments: String(decoding: try! JSONEncoder().encode(args), as: UTF8.self))
    }
    private func harness(_ f: ComputerUseModelFixture, _ responses: [Data], diagnostics: DiagnosticStore? = nil) -> OkoAgentRuntime {
        let runtime = HarnessTestModel.runtime(responses.map(reply), permissionStore: f.store, diagnostics: diagnostics)
        runtime.setComputerUseBridge(f.bridge)
        return runtime
    }
    private func run(_ runtime: OkoAgentRuntime, _ text: String = "Fixture task") async throws -> (text: String, threadID: String) {
        try await runtime.run(prompt: text, threadID: nil, scene: nil, workspace: FileManager.default.temporaryDirectory,
                              onDelta: { _ in }, onWorking: {})
    }
    private func summary(_ output: JSONValue, responses: Bool = true) throws -> ScriptCellResult {
        let blocks = responses ? output["output"].array : output["contentItems"].array
        let text = try XCTUnwrap(blocks.last?["text"].string)
        return try JSONDecoder().decode(ScriptCellResult.self, from: Data(text.utf8))
    }

    func testHarnessPublishesReferenceAndImagesThenPreservesStateAcrossCellsAndResetsIt() async throws {
        let f = try ComputerUseModelFixture(self)
        let directory = f.root.appendingPathComponent("diagnostics")
        let diagnostics = DiagnosticStore(directory: directory)
        let runtime = harness(f, [
            HarnessCommandFrames.response([cell("look", "state.n=4; show(await cua.screenshot()); return 'looked';")]),
            HarnessCommandFrames.response([cell("read", "return ++state.n;")]),
            HarnessCommandFrames.response([cell("reset", "", reset: true)]),
            HarnessCommandFrames.response([cell("fresh", "return state.n === undefined;")]),
            HarnessCommandFrames.response(answer: "Done")
        ], diagnostics: diagnostics)
        let done = try await run(runtime)
        XCTAssertEqual(done.text, "Done"); XCTAssertEqual(f.sessions.count, 1)
        XCTAssertNil(f.sessions[0].session.helperProcessIdentifier)
        let tools = posted[0]["tools"].array
        XCTAssertEqual(tools.compactMap { $0["name"].string }, ["exec_command", "command_job", "view_image", "clipboard", "open", "cua_repl_js", "cua_repl_js_reset"])
        XCTAssertTrue(tools.first { $0["name"].string == "cua_repl_js" }?["description"].string?.contains("## Targets and actions") == true)
        XCTAssertFalse(posted[0]["instructions"].string?.contains("computer-use tools are unavailable") == true)
        let outputs = posted.last!["input"].array.filter { $0["type"].string == "function_call_output" }
        XCTAssertEqual(outputs.map { $0["call_id"].string }, ["look", "read", "reset", "fresh"])
        XCTAssertEqual(outputs[0]["output"].array.first?["type"].string, "input_image")
        XCTAssertTrue(outputs[0]["output"].array.first?["image_url"].string?.hasPrefix("data:image/jpeg;base64,") == true)
        XCTAssertEqual(try summary(outputs[1]).value, .number(5))
        XCTAssertEqual(try summary(outputs[3]).value, .bool(true))
        let rows = try await runtime.readHistory(threadID: done.threadID)
        XCTAssertEqual(rows.first { $0.itemID == "look" }?.toolPresentation.title, "Looking at Fixture")
        XCTAssertEqual(rows.first { $0.itemID == "look" }?.toolPresentation.kind, .computer)
        XCTAssertFalse(rows.contains { $0.text.contains("base64,") })
        await runtime.shutdown()
        await diagnostics.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            .sorted { $0.sequence < $1.sequence }
        let calls = records.compactMap(\.details.modelCall)
        XCTAssertEqual(calls.map(\.functionCalls), [1, 1, 1, 1, 0])
        XCTAssertEqual(calls.map(\.unsupportedFunctionCalls), [0, 0, 0, 0, 0])
        XCTAssertEqual(calls.map(\.images), [0, 1, 1, 1, 1])
        let turn = try XCTUnwrap(records.first { $0.event == "turnSummary" }?.details.turn)
        XCTAssertEqual(turn.tools.total, 4)
        XCTAssertEqual(turn.tools.dynamic, 4)
    }

    func testStopDuringPendingConsentDispatchesNothingAndClosesRemainingBatch() async throws {
        let f = try ComputerUseModelFixture(self, approve: false)
        let runtime = harness(f, [
            HarnessCommandFrames.response([cell("blocked", "return await cua.screenshot();"), cell("late", "return await cua.click([1,2]);")]),
            HarnessCommandFrames.response(answer: "Recovered")
        ])
        let task = Task { try await run(runtime) }
        try await f.wait { !f.store.pending.isEmpty }
        let card = try XCTUnwrap(f.store.pending.last)
        runtime.stop()
        f.store.resolve(card.id, decision: .always)
        do { _ = try await task.value; XCTFail("Stopped turn completed") } catch { XCTAssertEqual(error as? AgentError, .interrupted) }
        XCTAssertTrue(f.store.grants.isEmpty); XCTAssertTrue(f.store.pending.isEmpty)
        XCTAssertTrue(f.sessions.allSatisfy { $0.calls.isEmpty && $0.session.helperProcessIdentifier == nil })
        _ = try await run(runtime, "Next")
        let outputs = posted.last!["input"].array.filter { $0["type"].string == "function_call_output" }
        XCTAssertEqual(outputs.map { $0["call_id"].string }, ["blocked", "late"])
        XCTAssertEqual(try summary(outputs[1]).failure?.reason, .stopped)
        await runtime.shutdown()
    }

    func testForcedNativeExitKeepsUnknownReceiptAndFencesReplacement() async throws {
        let f = try ComputerUseModelFixture(self, mode: "script-click-blocked")
        let runtime = harness(f, [
            HarnessCommandFrames.response([cell("input", "await cua.screenshot(); return await cua.click([1,2]);")]),
            HarnessCommandFrames.response(answer: "Recovered")
        ])
        var thread: String?
        runtime.observeThread { thread = $0 }
        let task = Task { try await run(runtime) }
        try await f.wait { f.sessions.first?.calls.contains("click") == true }
        runtime.revokeComputerControl(); runtime.stop()
        do { _ = try await task.value; XCTFail("Forced driver exit was accepted") }
        catch { XCTAssertTrue((error as? AgentError)?.userMessage.contains("cleanup") == true) }
        let rows = try await runtime.readHistory(threadID: XCTUnwrap(thread))
        let row = try XCTUnwrap(rows.first { $0.itemID == "input" })
        let result = try JSONDecoder().decode(ScriptCellResult.self, from: Data(try XCTUnwrap(row.tool?.result.array.last?["text"].string).utf8))
        XCTAssertEqual(result.actions.last?.dispatch, .unknown)
        do { _ = try await run(runtime, "Next"); XCTFail("Unconfirmed cleanup allowed a replacement") } catch {}
        XCTAssertEqual(posted.count, 1)
        XCTAssertThrowsError(try f.bridge.register(ComputerUseRun(id: UUID()), policy: .init(), conversationID: UUID()))
        XCTAssertEqual(f.sessions.flatMap(\.calls).filter { $0 == "click" }.count, 1)
        await runtime.shutdown()
    }

    func testDeclineSurvivesResetAndNewTurnCanAskAgain() async throws {
        let f = try ComputerUseModelFixture(self, approve: false)
        let runtime = harness(f, [
            HarnessCommandFrames.response([cell("declined", "return await cua.screenshot();")]),
            HarnessCommandFrames.response([cell("reset", "", reset: true), cell("again", "return await cua.screenshot();")]),
            HarnessCommandFrames.response(answer: "Declined"),
            HarnessCommandFrames.response([cell("new", "return (await cua.screenshot()).width;")]),
            HarnessCommandFrames.response(answer: "Allowed")
        ])
        var cards = 0
        f.store.onChange = { [weak store = f.store] in
            if let store, let card = store.pending.last { cards += 1; store.resolve(card.id, decision: cards == 1 ? .notNow : .thisChat) }
        }
        _ = try await run(runtime)
        XCTAssertEqual(cards, 1)
        let second = try await run(runtime)
        XCTAssertEqual(second.text, "Allowed"); XCTAssertEqual(cards, 2)
        await runtime.shutdown()
    }

    func testDisabledPolicyAndForeignContextNeverCreateSession() async throws {
        let f = try ComputerUseModelFixture(self), run = ComputerUseRun(id: UUID()), chat = UUID()
        try f.bridge.register(run, policy: .init(enabled: false), conversationID: chat)
        let context = ResourcePermissionContext(conversationID: chat, runID: run.id, threadID: "t", turnID: "u", connectionID: UUID())
        let denied = await f.bridge.execute(code: "return 1", context: context)
        XCTAssertEqual(denied.failure?.reason, .unavailable)
        try await f.bridge.end(run)
        let next = ComputerUseRun(id: UUID())
        try f.bridge.register(next, policy: .init(), conversationID: chat)
        let stale = await f.bridge.execute(code: "return 1", context: context)
        XCTAssertEqual(stale.failure?.reason, .stopped)
        XCTAssertTrue(f.sessions.isEmpty)
        try await f.bridge.end(next)
    }

    func testMalformedToolArgumentsRefuseBeforeHelperAndDeadlineLosesState() async throws {
        let f = try ComputerUseModelFixture(self), run = ComputerUseRun(id: UUID()), chat = UUID()
        try f.bridge.register(run, policy: .init(), conversationID: chat)
        let context = ResourcePermissionContext(conversationID: chat, runID: run.id, threadID: "t", turnID: "u", connectionID: UUID())
        for args: JSONValue in [.object(["code": .string("return 1"), "timeout_ms": .integer(90000)]),
                               .object(["code": .string("return 1"), "lease": .string("model")])] {
            let result = await ComputerUseTools.execute(f.bridge, reset: false, arguments: args, context: context, diagnosticContext: nil)
            XCTAssertEqual(result.failure?.reason, .invalidMessage)
        }
        XCTAssertTrue(f.sessions.isEmpty)
        let result = await ComputerUseTools.execute(f.bridge, reset: false,
            arguments: .object(["code": .string("while(true){}"), "timeout_ms": .integer(100)]), context: context, diagnosticContext: nil)
        XCTAssertEqual(result.failure?.reason, .timedOut)
        let recovery = await f.bridge.execute(code: "return Object.keys(state).length", context: context)
        XCTAssertEqual(recovery.value, .number(0)); XCTAssertTrue(recovery.stateLost)
        try await f.bridge.end(run)
    }

    func testCoordinatorNewChatDropsStateAndChatGrantWhileTitlesReachActivity() async throws {
        let f = try ComputerUseModelFixture(self)
        let runtime = harness(f, (0..<3).flatMap { i in [
            HarnessCommandFrames.response([cell("cell\(i)", "if(state.old) throw Error('old state'); state.old=1; show(await cua.screenshot());")]),
            HarnessCommandFrames.response(answer: "Done \(i)")
        ] })
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let agent = AgentCoordinator(defaults: defaults, harness: runtime, computerUse: f.bridge,
                                          permissionStore: f.store, publish: { _ in })
        f.store.isContextCurrent = { [weak agent] context in agent?.isCurrentPermissionContext(context) == true }
        var cards = 0, activity: [String] = []
        f.store.onChange = { [weak store = f.store] in
            if let store, let card = store.pending.last { cards += 1; store.resolve(card.id, decision: .thisChat) }
        }
        for i in 0..<3 {
            if i == 2 { agent.newConversation() }
            let done = expectation(description: "turn \(i)")
            agent.observeExecution { if case .completed = $0 { done.fulfill() } }
            agent.submit("Look at fixture", controlPolicy: .init())
            await fulfillment(of: [done], timeout: 5)
            activity += agent.timeline.items.filter { $0.kind == .tool }.map(\.toolActivityTitle)
        }
        XCTAssertEqual(cards, 2)
        XCTAssertTrue(activity.contains("Looking at Fixture"))
        XCTAssertEqual(f.sessions.count, 3)
        XCTAssertTrue(f.sessions.allSatisfy { $0.session.helperProcessIdentifier == nil })
        await agent.shutdown()
    }

    func testModelContinuationFailurePreservesPartialReceiptAndNeverReplaysInput() async throws {
        let f = try ComputerUseModelFixture(self, mode: "script-partial")
        let runtime = harness(f, [
            HarnessCommandFrames.response([cell("partial", "show(await cua.screenshot()); return await cua.click([1,2]);")]),
            HarnessCommandFrames.response(complete: false),
            HarnessCommandFrames.response(answer: "Observed")
        ])
        do { _ = try await run(runtime); XCTFail("Broken continuation completed") } catch {}
        _ = try await run(runtime, "Inspect the existing result")
        let outputs = posted.last!["input"].array.filter { $0["type"].string == "function_call_output" }
        XCTAssertEqual(outputs.count, 1)
        XCTAssertEqual(try summary(outputs[0]).actions.last?.effect, .partial)
        XCTAssertEqual(outputs[0]["output"].array.first?["type"], .string("input_text"))
        XCTAssertTrue(outputs[0]["output"].array.first?["text"].string?.contains("omitted") == true)
        XCTAssertEqual(f.sessions.flatMap(\.calls).filter { $0 == "click" }.count, 1)
        await runtime.shutdown()
    }

    func testComputerUseScreenshotsPruneWithinTurnAndAcrossTurnsWhileKeepingReceipts() async throws {
        let f = try ComputerUseModelFixture(self)
        let runtime = harness(f, [
            HarnessCommandFrames.response([cell("look1", "show(await cua.screenshot()); return 'first';")]),
            HarnessCommandFrames.response([cell("look2", "show(await cua.screenshot()); return 'second';")]),
            HarnessCommandFrames.response(answer: "Done turn 1"),
            HarnessCommandFrames.response(answer: "Done turn 2")
        ])
        _ = try await run(runtime, "Turn 1")
        let turn1FinalOutputs = posted[2]["input"].array.filter { $0["type"].string == "function_call_output" }
        XCTAssertEqual(turn1FinalOutputs.count, 2)
        XCTAssertEqual(turn1FinalOutputs[0]["output"].array.first?["type"], .string("input_text"))
        XCTAssertEqual(try summary(turn1FinalOutputs[0]).value, .string("first"))
        XCTAssertEqual(turn1FinalOutputs[1]["output"].array.first?["type"], .string("input_image"))
        XCTAssertTrue(turn1FinalOutputs[1]["output"].array.first?["image_url"].string?.hasPrefix("data:image/jpeg;base64,") == true)
        XCTAssertEqual(try summary(turn1FinalOutputs[1]).value, .string("second"))

        _ = try await run(runtime, "Turn 2")
        let turn2Outputs = posted[3]["input"].array.filter { $0["type"].string == "function_call_output" }
        XCTAssertEqual(turn2Outputs.count, 2)
        XCTAssertTrue(turn2Outputs.allSatisfy { $0["output"].array.first?["type"] == .string("input_text") })
        XCTAssertEqual(try summary(turn2Outputs[0]).value, .string("first"))
        XCTAssertEqual(try summary(turn2Outputs[1]).value, .string("second"))
        await runtime.shutdown()
    }

    func testCodexTimelineTitlesUseTheComputerPresentationForBothToolRoutes() throws {
        for direct in [false, true] {
            let item: JSONValue = .object(["id": .string("look"), "type": .string("dynamicToolCall"),
                "tool": .string(direct ? "js" : "cua_repl_js"), "namespace": direct ? .string("cua_repl") : .null,
                "arguments": .object(["title": .string("Looking at Notes\nnow"), "code": .string("show(await cua.screenshot())")])])
            let row = try XCTUnwrap(AgentTimelineProjection.item(item, turnID: "t", completed: false))
            XCTAssertEqual(row.toolPresentation.kind, .computer)
            XCTAssertEqual(row.toolActivityTitle, "Looking at Notes now")
            XCTAssertEqual(row.toolJavaScript, "show(await cua.screenshot())")
            XCTAssertEqual(row.status, "inProgress")
        }
    }
}
