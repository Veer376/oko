import Foundation
import Synchronization
import XCTest
@testable import Oko

/// Exercise the real client, parser and runtime. Each reply has its own stub
/// URL, so even unexpected retries cannot silently consume the same response.
struct HarnessTestModel {
    private actor Endpoints: ModelAuthorizing {
        var urls: [URL]
        init(_ urls: [URL]) { self.urls = urls }
        func authorization() throws -> ModelAuthorization {
            guard !urls.isEmpty else { throw ModelError.invalidResponse }
            return .init(endpoint: urls.removeFirst(), headers: [:])
        }
    }
    static func recording(_ kind: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/model-recorded-\(kind).sse"))
    }
    @MainActor static func runtime(_ replies: [StubModelProtocol.Reply], commands: HarnessCommandTool? = nil,
                                  permissionStore: ResourcePermissionStore? = nil, diagnostics: DiagnosticStore? = nil, skills: SkillCatalog = .empty,
                                  configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)? = nil,
                                  modelCatalog: (@Sendable (Bool) async throws -> [CodexModel])? = nil) -> OkoAgentRuntime {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [StubModelProtocol.self]
        let client = ModelClient(authorizer: Endpoints(replies.map(StubModelProtocol.register)), configuration: sessionConfiguration)
        let work = FileManager.default.temporaryDirectory
        return .init(client: client, model: "fixture", effort: "low", commands: commands ?? .init(workspace: work,
            policy: .init(writableFolders: [work]), environment: ["PATH": "/usr/bin:/bin", "HOME": work.path, "SHELL": "/bin/sh"]),
                     skills: skills, permissionStore: permissionStore, diagnostics: diagnostics,
                     configuration: configuration, modelCatalog: modelCatalog)
    }
}

@MainActor
final class OkoAgentRuntimeTests: XCTestCase {
    private let workspace = FileManager.default.temporaryDirectory
    private final class Requests: Sendable { let values = Mutex<[JSONValue]>([]) }
    private let requests = Requests()

    private func reply(_ body: Data, keepOpen: Bool = false, onStop: (@Sendable () -> Void)? = nil) -> StubModelProtocol.Reply {
        .init(body: body, keepOpen: keepOpen, inspect: { [requests] request in
            do {
                let wire = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(StubModelProtocol.postedBody(request)))
                requests.values.withLock { $0.append(wire) }
            } catch { XCTFail("Could not read the model request: \(error)") }
        }, onStop: onStop)
    }

    private func run(_ runtime: OkoAgentRuntime, _ prompt: String, thread: String? = nil) async throws -> (text: String, threadID: String) {
        try await runtime.run(prompt: prompt, threadID: thread, scene: nil, workspace: workspace, onDelta: { _ in }, onWorking: {})
    }

    func testFollowUpKeepsExactRawHistoryAndImageAfterItsFileIsRemoved() async throws {
        let dir = workspace.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j8xkAAAAASUVORK5CYII="))
        let path = dir.appendingPathComponent("one.png"); try png.write(to: path)
        let now = Date(), target = SceneTarget(processID: 1, processLaunchedAt: now, bundleID: "fixture",
            application: "Fixture", windowID: 2, title: "Shapes", bounds: .zero)
        let scene = SceneEvidence.captured(.init(id: UUID(), invokedAt: now, capturedAt: now, target: target,
            imageWidth: 1, imageHeight: 1, imagePath: path.path))
        let missing = SceneEvidence.unavailable(id: UUID(), invokedAt: now, target: nil, reason: .noWindow)
        let stream = try HarnessTestModel.recording("reasoning")
        let runtime = try HarnessTestModel.runtime([reply(stream), reply(HarnessTestModel.recording("text"))])
        let first = try await runtime.run(prompt: "Count.", threadID: nil, scene: scene, additionalScenes: [missing],
            attachments: [], skills: [], workspace: dir, onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(first.text, "157")
        try FileManager.default.removeItem(at: path)
        let second = try await run(runtime, "Again?", thread: first.threadID)
        XCTAssertEqual(second.text, "Sky."); XCTAssertEqual(first.threadID, second.threadID)
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 2)
        guard posted.count == 2 else { return }
        for key in ["model", "instructions", "tools", "reasoning", "prompt_cache_key"] { XCTAssertEqual(posted[0][key], posted[1][key]) }
        XCTAssertEqual(posted[0]["tools"], .array(HarnessTools.definitions)); XCTAssertEqual(posted[0]["tool_choice"].string, "auto")
        let user = try XCTUnwrap(posted[0]["input"].array.first)
        XCTAssertTrue(user["content"].array.contains { $0["image_url"].string == "data:image/png;base64," + png.base64EncodedString() })
        let texts = user["content"].array.compactMap { $0["text"].string }.joined()
        XCTAssertFalse(texts.contains("responseMode")); XCTAssertTrue(texts.contains("noWindow")); XCTAssertFalse(texts.contains(dir.path))
        var parser = ModelStreamParser()
        let raw = try parser.append(stream).compactMap { event -> JSONValue? in if case .item(let item) = event { item.raw } else { nil } }
        XCTAssertEqual(Array(posted[1]["input"].array.dropLast()), [user] + raw)
        XCTAssertEqual(raw.first?["encrypted_content"].string, "fixture-opaque")
        XCTAssertEqual(posted[1]["input"].array.last?["content"].array.compactMap { $0["text"].string }, ["Again?"])
        XCTAssertTrue(posted[0]["instructions"].string?.hasPrefix(try AgentPrompts.shared) == true)
        XCTAssertTrue(posted[0]["instructions"].string?.contains("\"host_actions\":[\"insert_here\"]") == true,
                      "The harness lists the same host actions as Codex mode")
        let rows = try await runtime.readHistory(threadID: first.threadID)
        XCTAssertEqual(rows.map(\.text), ["Count.", "157", "Again?", "Sky."])
        XCTAssertEqual(rows.first?.scene, scene)
    }

    func testStopCancelsHTTPAndNextTurnCannotReceiveItsPartialAnswer() async throws {
        let delta = expectation(description: "first visible answer"), cancelled = expectation(description: "HTTP cancelled")
        let partial = ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"old","delta":"Partial."}"#)
        let runtime = try HarnessTestModel.runtime([reply(partial, keepOpen: true, onStop: { cancelled.fulfill() }),
                                                   reply(HarnessTestModel.recording("text"))])
        var terminals: [String] = [], visible = ""
        runtime.observeContent { if case .turnEnded(_, let status) = $0 { terminals.append(status) } }
        let first = Task { try await runtime.run(prompt: "First", threadID: nil, scene: nil, workspace: workspace,
            onDelta: { visible += $0; delta.fulfill() }, onWorking: {}) }
        await fulfillment(of: [delta], timeout: 3)
        do { _ = try await run(runtime, "Overlapping turn"); XCTFail("Concurrent run accepted") }
        catch { XCTAssertNotEqual(error as? CodexAgentError, .interrupted) }
        runtime.stop(); runtime.forceStop()
        do { _ = try await first.value; XCTFail("Interrupted turn completed") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        let next = try await run(runtime, "Next")
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertEqual(visible, "Partial."); XCTAssertEqual(next.text, "Sky.")
        XCTAssertEqual(terminals, ["interrupted", "completed"])
        XCTAssertEqual(requests.values.withLock { $0.map { $0["input"].array.count } }, [1, 1])
    }

    func testBrokenStreamDoesNotEnterTheNextRequest() async throws {
        let runtime = try HarnessTestModel.runtime([
            reply(ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"m","delta":"unfinished"}"#)),
            reply(HarnessTestModel.recording("text"))])
        var endings: [String] = []
        runtime.observeContent { if case .turnEnded(_, let status) = $0 { endings.append(status) } }
        for expected in ["stream ended"] {
            do { _ = try await run(runtime, "Test"); XCTFail("Expected failure") }
            catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains(expected) == true) }
        }
        let result = try await run(runtime, "Recover")
        let history = try await runtime.readHistory(threadID: result.threadID)
        XCTAssertEqual(history.map(\.text), ["Recover", "Sky."])
        XCTAssertEqual(endings, ["failed", "completed"])
        XCTAssertEqual(requests.values.withLock { $0.map { $0["input"].array.count } }, [1, 1])
    }

    func testCancellingCallerFencesOldConversationBeforePreparingAnother() async throws {
        let received = expectation(description: "streaming")
        let runtime = try HarnessTestModel.runtime([
            reply(ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"old","delta":"Old."}"#), keepOpen: true),
            reply(HarnessTestModel.recording("text"))])
        var oldThread: String?
        runtime.observeThread { oldThread = $0 }
        let task = Task { try await runtime.run(prompt: "First", threadID: nil, scene: nil, workspace: workspace,
            onDelta: { _ in received.fulfill() }, onWorking: {}) }
        await fulfillment(of: [received], timeout: 3)
        let previous = try XCTUnwrap(oldThread)
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled turn completed") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        _ = try await runtime.prepare(conversation: .init(runtimeHome: "fixture", workspace: workspace.path))
        let next = try await run(runtime, "Second")
        XCTAssertNotEqual(next.threadID, previous)
        do { _ = try await runtime.readHistory(threadID: previous); XCTFail("Old chat was restored") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("not in the harness") == true) }
        XCTAssertEqual(requests.values.withLock { $0.map { $0["input"].array.count } }, [1, 1])
    }

    func testHarnessChatDoesNotReadOrChangeNativeChatIndexAndNewChatResetsHistory() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let native = CodexAgentCoordinator(defaults: defaults, publish: { _ in })
        let nativeID = native.conversationID
        let keys = [CodexAgentCoordinator.indexKey, CodexAgentCoordinator.conversationKey]
        let saved = keys.map { defaults.data(forKey: $0) }
        let fixture = try HarnessTestModel.recording("text")
        let runtime = HarnessTestModel.runtime([reply(fixture), reply(fixture), reply(fixture)])
        let agent = CodexAgentCoordinator(defaults: defaults, harness: runtime, publish: { _ in })
        XCTAssertNotEqual(agent.conversationID, nativeID)
        for i in 0..<3 {
            if i == 1 { agent.resetRuntime() }
            if i == 2 {
                let old = agent.conversationID
                agent.newConversation()
                XCTAssertFalse(agent.selectChat(old)); XCTAssertTrue(agent.timeline.items.isEmpty)
            }
            let done = expectation(description: "complete turn")
            agent.observeExecution { if case .completed = $0 { done.fulfill() } }
            agent.submit("Turn \(i)")
            await fulfillment(of: [done], timeout: 3)
        }
        let wire = requests.values.withLock { $0 }
        XCTAssertEqual(wire.map { $0["input"].array.count }, [1, 3, 1])
        XCTAssertEqual(wire.first?["prompt_cache_key"], wire.dropFirst().first?["prompt_cache_key"])
        XCTAssertNotEqual(wire.first?["prompt_cache_key"], wire.last?["prompt_cache_key"])
        XCTAssertEqual(agent.timeline.chats.count, 1)
        XCTAssertEqual(keys.map { defaults.data(forKey: $0) }, saved)
        await agent.shutdown()
        XCTAssertEqual(CodexAgentCoordinator(defaults: defaults, publish: { _ in }).conversationID, nativeID)
        XCTAssertNil(OkoAgentRuntime.forLaunch(settings: .standard, environment: [:]))
    }

    func testLaunchFlagRequiresAnExplicitAuthorizer() async throws {
        let root = workspace.appendingPathComponent("oko-launch-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = CodexRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: root.appendingPathComponent("Scratch"))
        let runtime = try XCTUnwrap(OkoAgentRuntime.forLaunch(settings: settings, environment: ["OKO_HARNESS": "1"]))
        do { _ = try await run(runtime, "Test"); XCTFail("Missing authorization should fail locally") }
        catch { XCTAssertEqual((error as? CodexAgentError)?.userMessage, "OpenAI authorization for the harness is not configured.") }
        let fixture = try HarnessTestModel.recording("text")
        let ready = HarnessTestModel.runtime([reply(fixture)])
        let result = try await run(ready, "Test")
        XCTAssertEqual(result.text, "Sky.")
    }

    func testModelSelectionAndCatalogRefreshKeepChatAndCannotChangeAnActiveTurn() async throws {
        let models = try ["fixture", "other"].map {
            try CodexModel(id: $0, name: $0.capitalized, defaultEffort: .low, efforts: [.low, .high], inputModalities: ["text", "image"])
        }
        let catalogRefreshes = Mutex([Bool]())
        let fixture = try HarnessTestModel.recording("text")
        let streamed = expectation(description: "third request streaming")
        let partial = ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"partial","delta":"Partial."}"#)
        let runtime = HarnessTestModel.runtime([reply(fixture), reply(fixture), reply(partial, keepOpen: true)],
            configuration: { model, effort in .init(slug: model, name: model, effort: effort) },
            modelCatalog: { refresh in catalogRefreshes.withLock { $0.append(refresh) }; return models })
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let agent = CodexAgentCoordinator(defaults: defaults, harness: runtime, onRawDelta: { text in
            if text == "Partial." { streamed.fulfill() }
        }, publish: { _ in })
        let conversation = agent.conversationID
        for index in 0..<2 {
            let done = expectation(description: "turn \(index) completed")
            agent.observeExecution { if case .completed = $0 { done.fulfill() } }
            agent.submit("Turn \(index)")
            await fulfillment(of: [done], timeout: 3)
            for _ in 0..<100 where !agent.canNavigate { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(agent.canNavigate)
            if index == 0 {
                let thread = agent.threadID, timeline = agent.timeline.items
                let catalog = try await agent.listOpenAIModels()
                XCTAssertEqual(catalog, models)
                XCTAssertEqual(agent.threadID, thread); XCTAssertEqual(agent.timeline.items, timeline)
                XCTAssertTrue(agent.selectModel("other", effort: .high))
                XCTAssertEqual(agent.threadID, thread); XCTAssertEqual(agent.conversationID, conversation)
            }
        }
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.map { $0["model"].string }, ["fixture", "other"])
        XCTAssertEqual(posted.map { $0["reasoning"]["effort"].string }, ["low", "high"])
        XCTAssertEqual(posted.map { $0["input"].array.count }, [1, 3])
        XCTAssertEqual(posted.first?["prompt_cache_key"], posted.last?["prompt_cache_key"])
        agent.submit("Wait")
        await fulfillment(of: [streamed], timeout: 3)
        XCTAssertFalse(agent.selectModel("fixture", effort: .low))
        XCTAssertFalse(runtime.selectModel("fixture", effort: .low))
        _ = try await agent.listOpenAIModels()
        XCTAssertEqual(runtime.state, .streaming)
        XCTAssertEqual(runtime.model, "other")
        XCTAssertEqual(catalogRefreshes.withLock { $0 }, [true, true])
        agent.interrupt()
        await agent.shutdown()
        XCTAssertEqual(agent.conversationID, conversation)
    }

    func testEachModelCallAndTurnRecordTokensSizesAndTiming() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-harness-diagnostics-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        let runtime = try HarnessTestModel.runtime([
            reply(HarnessTestModel.recording("function")), reply(HarnessTestModel.recording("text")),
            reply(ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"m","delta":"unfinished"}"#))],
            diagnostics: store)
        let first = try await run(runtime, "Use the tool.")
        do { _ = try await run(runtime, "Again", thread: first.threadID); XCTFail("Expected the broken stream to fail") } catch {}
        await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            .sorted { $0.sequence < $1.sequence }

        let calls = records.filter { $0.event == "harnessModelCall" }
        XCTAssertEqual(calls.map(\.details.outcome), [.completed, .completed, .failed])
        let call = calls.compactMap(\.details.modelCall)
        XCTAssertEqual(call.map(\.index), [1, 2, 1])
        XCTAssertEqual(call.map(\.inputItems), [1, 3, 5])
        XCTAssertEqual(call.map(\.functionCalls), [1, 0, 0])
        XCTAssertEqual(call.map(\.tokens), [.init(input: 973, cachedInput: 0, output: 20, reasoningOutput: 0, total: 993),
                                            .init(input: 854, cachedInput: 0, output: 6, reasoningOutput: 0, total: 860), nil])
        XCTAssertEqual(call.map { $0.connection?.transport }, [.http, .http, .http])
        XCTAssertTrue(call.allSatisfy { $0.requestBytes > 0 && $0.finishedMS != nil && $0.connectedMS != nil })
        XCTAssertNotNil(call[1].firstTextMS); XCTAssertNotNil(call[1].createdMS)

        let turns = records.filter { $0.event == "turnSummary" }
        XCTAssertEqual(turns.map(\.details.outcome), [.completed, .failed])
        let turn = try XCTUnwrap(turns.first?.details.turn)
        XCTAssertEqual(turn.tokens, .init(input: 1827, cachedInput: 0, output: 26, reasoningOutput: 0, total: 1853))
        XCTAssertEqual(turn.lastRequest?.input, 854); XCTAssertEqual(turn.largestRequestInput, 973)
        XCTAssertEqual(turn.usageUpdates, 2); XCTAssertEqual(turn.tools.command, 1); XCTAssertEqual(turn.tools.total, 1)
        XCTAssertEqual(turn.input.messages, 1); XCTAssertGreaterThan(turn.input.textBytes, 0)
        XCTAssertNotNil(turn.preparationMS); XCTAssertNotNil(turn.firstAnswerMS)
        let failed = try XCTUnwrap(turns.last?.details.turn)
        XCTAssertEqual(failed.failure, .responseStreamDisconnected); XCTAssertEqual(failed.errors, 1)
        XCTAssertNil(failed.tokens)
    }
}
