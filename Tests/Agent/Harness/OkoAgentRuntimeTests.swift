import Foundation
import Synchronization
import XCTest
@testable import Oko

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

    func testFollowUpPreservesRawOutputsButRemovesEarlierCaptureAfterItsFileIsRemoved() async throws {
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
        let developer = try XCTUnwrap(posted[0]["input"].array.first)
        XCTAssertEqual(developer["role"].string, "developer")
        let user = try XCTUnwrap(posted[0]["input"].array.dropFirst().first)
        XCTAssertTrue(user["content"].array.contains { $0["image_url"].string?.hasPrefix("data:image/jpeg;base64,") == true })
        let texts = user["content"].array.compactMap { $0["text"].string }.joined()
        XCTAssertFalse(texts.contains("responseMode")); XCTAssertTrue(texts.contains("noWindow")); XCTAssertFalse(texts.contains(dir.path))
        var parser = ModelStreamParser()
        let raw = try parser.append(stream).compactMap { event -> JSONValue? in if case .item(let item) = event { item.raw } else { nil } }
        guard case .object(var oldUser) = user else { return XCTFail("Missing user message") }
        oldUser["content"] = .array(user["content"].array.map { part in
            part["type"].string == "input_image"
                ? .object(["type": .string("input_text"),
                           "text": .string("[Earlier screenshot removed. To see it again: view_image \(path.path)]")]) : part
        })
        XCTAssertEqual(Array(posted[1]["input"].array.dropLast()), [developer, .object(oldUser)] + raw)
        XCTAssertEqual(raw.first?["encrypted_content"].string, "fixture-opaque")
        XCTAssertEqual(posted[1]["input"].array.last?["content"].array.compactMap { $0["text"].string }, ["Again?"])
        XCTAssertTrue(developer["content"].array.first?["text"].string?.hasPrefix(try AgentPrompts.shared) == true)
        XCTAssertFalse(posted[0]["instructions"].string?.contains(try AgentPrompts.shared) == true)
        XCTAssertTrue(posted.allSatisfy { $0["input"].array.filter { $0["role"].string == "developer" }.count == 1 })
        let offered = AgentPrompts.hostActions.filter { $0 != "insert_here" }.map { "\"\($0)\"" }.joined(separator: ",")
        XCTAssertTrue(posted[0]["instructions"].string?.contains("\"host_actions\":[\(offered)]") == true,
                      "Insertion is unavailable without a captured field")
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
        catch { XCTAssertNotEqual(error as? AgentError, .interrupted) }
        runtime.stop(); runtime.forceStop()
        do { _ = try await first.value; XCTFail("Interrupted turn completed") }
        catch { XCTAssertEqual(error as? AgentError, .interrupted) }
        let next = try await run(runtime, "Next")
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertEqual(visible, "Partial."); XCTAssertEqual(next.text, "Sky.")
        XCTAssertEqual(terminals, ["interrupted", "completed"])
        XCTAssertEqual(requests.values.withLock { $0.map { $0["input"].array.count } }, [2, 2])
    }

    func testBrokenStreamDoesNotEnterTheNextRequest() async throws {
        let runtime = try HarnessTestModel.runtime([
            reply(ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"m","delta":"unfinished"}"#)),
            reply(HarnessTestModel.recording("text"))])
        var endings: [String] = []
        runtime.observeContent { if case .turnEnded(_, let status) = $0 { endings.append(status) } }
        for expected in ["stream ended"] {
            do { _ = try await run(runtime, "Test"); XCTFail("Expected failure") }
            catch { XCTAssertTrue((error as? AgentError)?.userMessage.contains(expected) == true) }
        }
        let result = try await run(runtime, "Recover")
        let history = try await runtime.readHistory(threadID: result.threadID)
        XCTAssertEqual(history.map(\.text), ["Recover", "Sky."])
        XCTAssertEqual(endings, ["failed", "completed"])
        XCTAssertEqual(requests.values.withLock { $0.map { $0["input"].array.count } }, [2, 2])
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
        catch { XCTAssertEqual(error as? AgentError, .interrupted) }
        _ = try await runtime.prepare(conversation: .init(runtimeHome: "fixture", workspace: workspace.path))
        let next = try await run(runtime, "Second")
        XCTAssertNotEqual(next.threadID, previous)
        do { _ = try await runtime.readHistory(threadID: previous); XCTFail("Old chat was restored") }
        catch { XCTAssertTrue((error as? AgentError)?.userMessage.contains("not in the harness") == true) }
        XCTAssertEqual(requests.values.withLock { $0.map { $0["input"].array.count } }, [2, 2])
    }

    func testHarnessChatDoesNotReadOrChangeNativeChatIndexAndNewChatResetsHistory() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let native = AgentCoordinator(defaults: defaults, publish: { _ in })
        let nativeID = native.conversationID
        let keys = [AgentCoordinator.indexKey, AgentCoordinator.conversationKey]
        let saved = keys.map { defaults.data(forKey: $0) }
        let fixture = try HarnessTestModel.recording("text")
        let runtime = HarnessTestModel.runtime([reply(fixture), reply(fixture), reply(fixture)])
        let agent = AgentCoordinator(defaults: defaults, harness: runtime, publish: { _ in })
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
        XCTAssertEqual(wire.map { $0["input"].array.count }, [2, 4, 2])
        XCTAssertEqual(wire.first?["prompt_cache_key"], wire.dropFirst().first?["prompt_cache_key"])
        XCTAssertNotEqual(wire.first?["prompt_cache_key"], wire.last?["prompt_cache_key"])
        XCTAssertEqual(agent.timeline.chats.count, 1)
        XCTAssertEqual(keys.map { defaults.data(forKey: $0) }, saved)
        await agent.shutdown()
    }

    func testLaunchFlagRequiresAnExplicitAuthorizer() async throws {
        let root = workspace.appendingPathComponent("oko-launch-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: root.appendingPathComponent("Scratch"))
        // No store: the default one is the person's own history in ~/.oko.
        let runtime = OkoAgentRuntime.makeDefault(settings: settings, historyStore: nil, memory: nil)
        do { _ = try await run(runtime, "Test"); XCTFail("Missing authorization should fail locally") }
        catch { XCTAssertEqual((error as? AgentError)?.userMessage, "The selected model's account is not set up. Check Account settings.") }
        let fixture = try HarnessTestModel.recording("text")
        let ready = HarnessTestModel.runtime([reply(fixture)])
        let result = try await run(ready, "Test")
        XCTAssertEqual(result.text, "Sky.")
    }

    func testModelSelectionAndCatalogRefreshKeepChatAndCannotChangeAnActiveTurn() async throws {
        let models = try ["fixture", "other"].map {
            try AgentModel(id: $0, name: $0.capitalized, defaultEffort: .low, efforts: [.low, .high], inputModalities: ["text", "image"])
        }
        let catalogRefreshes = Mutex([Bool]())
        let fixture = try HarnessTestModel.recording("text")
        let streamed = expectation(description: "third request streaming")
        let partial = ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"partial","delta":"Partial."}"#)
        let runtime = HarnessTestModel.runtime([reply(fixture), reply(fixture), reply(partial, keepOpen: true)],
            configuration: { model, effort in .init(slug: model, name: model, effort: effort) },
            modelCatalog: { refresh in catalogRefreshes.withLock { $0.append(refresh) }; return models })
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let agent = AgentCoordinator(defaults: defaults, harness: runtime, onRawDelta: { text in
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
        XCTAssertEqual(posted.map { $0["reasoning"]["summary"].string }, ["auto", "auto"])
        let noneData = try await HarnessTurnInput.body(history: [], instructions: "", thread: "t", model: "m", effort: "none")
        let noneJSON = try JSONDecoder().decode(JSONValue.self, from: noneData)
        XCTAssertEqual(noneJSON["reasoning"]["effort"].string, "none")
        XCTAssertEqual(noneJSON["reasoning"]["summary"], .null)
        let nilData = try await HarnessTurnInput.body(history: [], instructions: "", thread: "t", model: "m", effort: nil)
        let nilJSON = try JSONDecoder().decode(JSONValue.self, from: nilData)
        XCTAssertEqual(nilJSON["reasoning"], .null)
        XCTAssertEqual(posted.map { $0["input"].array.count }, [2, 4])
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
        XCTAssertEqual(call.map(\.toolResults), [0, 1, 1])
        XCTAssertTrue(call.allSatisfy { $0.startedAtTurnMS != nil })
        XCTAssertFalse(records.contains { $0.event == "harnessModelConnection" })
        XCTAssertEqual(call.map(\.inputItems), [2, 4, 6])
        XCTAssertEqual(call.map(\.functionCalls), [1, 0, 0])
        XCTAssertEqual(call.map(\.tokens), [.init(input: 973, cachedInput: 0, output: 20, reasoningOutput: 0, total: 993),
                                            .init(input: 854, cachedInput: 0, output: 6, reasoningOutput: 0, total: 860), nil])
        XCTAssertEqual(call.map { $0.connection?.transport }, [.http, .http, .http])
        XCTAssertTrue(call.allSatisfy { $0.requestBytes > 0 && $0.finishedMS != nil && $0.connectedMS != nil })
        XCTAssertNotNil(call[1].firstTextMS); XCTAssertNotNil(call[1].createdMS)

        let turns = records.filter { $0.event == "turnSummary" }
        XCTAssertEqual(turns.map(\.details.outcome), [.completed, .failed])
        let turn = try XCTUnwrap(turns.first?.details.turn)
        XCTAssertEqual(turn.harness?.lastStage, .answer)
        XCTAssertEqual(turn.harness?.answer, .text)
        XCTAssertEqual(turns.first?.details.agent?.model, "openai-native")
        XCTAssertEqual(turns.first?.details.agent?.effort, .low)
        XCTAssertEqual(turns.last?.details.turn?.harness?.lastStage, .model)
        XCTAssertNotNil(turns.first?.context.runID)
        XCTAssertNotEqual(turns.first?.context.runID, turns.last?.context.runID)
        XCTAssertEqual(turn.tokens, .init(input: 1827, cachedInput: 0, output: 26, reasoningOutput: 0, total: 1853))
        XCTAssertEqual(turn.lastRequest?.input, 854); XCTAssertEqual(turn.largestRequestInput, 973)
        XCTAssertEqual(turn.usageUpdates, 2)
        // The recorded function is benchmark_accept_word, which Oko cannot execute.
        XCTAssertEqual(call.map(\.unsupportedFunctionCalls), [1, 0, 0])
        XCTAssertEqual(turn.tools.command, 0)
        XCTAssertEqual(turn.tools.total, 1)
        XCTAssertEqual(turn.input.messages, 1); XCTAssertGreaterThan(turn.input.textBytes, 0)
        XCTAssertNotNil(turn.preparationMS); XCTAssertNotNil(turn.firstAnswerMS)
        let failed = try XCTUnwrap(turns.last?.details.turn)
        XCTAssertEqual(failed.failure, .responseStreamDisconnected); XCTAssertEqual(failed.errors, 1)
        XCTAssertNil(failed.tokens)
    }

    func testCacheWritesSumAcrossCallsOnlyWhenEveryCallReportsThem() async throws {
        for values: [Int?] in [[120, 0], [nil, 80], [120, nil]] {
            let root = workspace.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = DiagnosticStore(directory: root)
            var meter = HarnessTurnDiagnostics(diagnostics: store, context: nil)
            for value in values {
                _ = meter.begin(history: [], body: Data())
                meter.observe(.finished(.init(inputTokens: 200, cachedInputTokens: 40, reasoningTokens: 0,
                                             outputTokens: 10, cacheWriteInputTokens: value)))
                meter.endCall(.completed)
            }
            meter.summarize(.completed)
            await store.flush()
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jsonl" }
                .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
                .sorted { $0.sequence < $1.sequence }
            XCTAssertEqual(records.filter { $0.event == "harnessModelCall" }.map { $0.details.modelCall?.tokens?.cacheWriteInput }, values)
            let summary = try XCTUnwrap(records.first { $0.event == "turnSummary" }?.details.turn)
            XCTAssertEqual(summary.tokens?.cacheWriteInput, values.allSatisfy { $0 != nil } ? 120 : nil)
            XCTAssertEqual(summary.lastRequest?.cacheWriteInput, values.last!)
            XCTAssertEqual(summary.tokens?.input, 400); XCTAssertEqual(summary.tokens?.cachedInput, 80)
        }
    }

    func testConfigurationFailureAndCancellationLeaveDistinctSummariesWithoutModelRequests() async throws {
        let root = workspace.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        for error in [ChatGPTAuthError.signInRequired as any Error, CancellationError()] {
            let runtime = HarnessTestModel.runtime([], diagnostics: store, configuration: { _, _ in throw error })
            do { _ = try await run(runtime, "fixture"); XCTFail("Expected to stop during configuration") } catch {}
        }
        await store.flush()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            .sorted { $0.sequence < $1.sequence }
        XCTAssertFalse(rows.contains { $0.event == "harnessModelCall" })
        let turns = rows.filter { $0.event == "turnSummary" }
        XCTAssertEqual(turns.map(\.details.outcome), [.failed, .cancelled])
        XCTAssertEqual(turns.map { $0.details.turn?.harness?.lastStage }, [.configuration, .configuration])
        XCTAssertEqual(turns.map { $0.details.turn?.failure }, [.clientSignInRequired, nil])
        XCTAssertTrue(turns.allSatisfy { $0.details.agent == nil && $0.details.turn?.harness?.images == nil })
    }

    func testSharedMetadataDistinguishesOfflineFromWrongAnswerWithoutContent() async throws {
        let root = workspace.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root, continuousCapture: true)
        let session = try XCTUnwrap(store.captureSummary?.id)
        let runtime = try HarnessTestModel.runtime([reply(HarnessTestModel.recording("text")), .init(networkError: .notConnectedToInternet)],
            diagnostics: store, configuration: { _, _ in .init(slug: "gpt-6-sol", name: "ignored", effort: "high") })
        let interaction = UUID()
        var context = store.context(interaction: interaction)
        context.runID = UUID()
        runtime.setDiagnosticContext(context)
        let fixtures = TestPaths.repository
        let path = fixtures.appendingPathComponent("docs/oko-harness/benchmark/tasks/screens/calendar.png")
        let date = Date()
        let target = SceneTarget(processID: 1, processLaunchedAt: date, bundleID: "fixture", application: "fixture",
            windowID: 1, title: "PRIVATE_WINDOW", bounds: .zero)
        let scene = SceneEvidence.captured(.init(id: UUID(), invokedAt: date, capturedAt: date, target: target,
            imageWidth: 1, imageHeight: 1, imagePath: path.path))
        let missing = SceneEvidence.unavailable(id: UUID(), invokedAt: date, target: nil, reason: .noWindow)
        let result = try await runtime.run(prompt: "PRIVATE_QUESTION", threadID: nil, scene: scene, additionalScenes: [missing],
            attachments: [], skills: [], workspace: workspace, onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(result.text, "Sky.") // An unrelated answer still completed the runtime contract.
        context.runID = UUID()
        runtime.setDiagnosticContext(context)
        do { _ = try await run(runtime, "Try again", thread: result.threadID); XCTFail("Expected offline failure") }
        catch { XCTAssertTrue((error as? AgentError)?.userMessage.contains("-1009") == true) }

        let bundle = root.appendingPathComponent("export")
        await store.flush()
        try await store.exportBundle(to: bundle)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var rows: [DiagnosticRecord] = []
        for file in try FileManager.default.contentsOfDirectory(at: bundle, includingPropertiesForKeys: nil) where file.pathExtension == "jsonl" {
            let raw = try Data(contentsOf: file)
            let json = String(decoding: raw, as: UTF8.self)
            for secret in ["PRIVATE_WINDOW", "PRIVATE_QUESTION", "Sky.", path.path, "data:image"] {
                XCTAssertFalse(json.contains(secret))
            }
            rows += try raw.split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
        }
        let turns = rows.filter { $0.event == "turnSummary" }.sorted { $0.sequence < $1.sequence }
        XCTAssertEqual(turns.map(\.details.outcome), [.completed, .failed])
        let answered = try XCTUnwrap(turns.first)
        XCTAssertEqual(answered.details.agent?.model, "gpt-6-sol")
        XCTAssertEqual(answered.details.agent?.effort, .high)
        let evidence = try XCTUnwrap(answered.details.turn?.harness)
        XCTAssertEqual(evidence.images?.first?.width, 1024)
        XCTAssertEqual(evidence.images?.first?.height, 640)
        XCTAssertEqual(evidence.images?.first?.detail, .auto)
        XCTAssertEqual(evidence.images?.first?.source, .scene)
        XCTAssertEqual(evidence.unavailableScenes, 1)
        XCTAssertEqual(turns.last?.details.code, -1009)
        XCTAssertEqual(turns.last?.details.turn?.failure, .httpConnectionFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bundle.appendingPathComponent("content").path))
        let withContent = root.appendingPathComponent("with-content")
        try await store.exportBundle(to: withContent, sessionID: session)
        let captured = try String(contentsOf: withContent.appendingPathComponent("content/text.jsonl"), encoding: .utf8)
        XCTAssertTrue(captured.contains("Sky."))
        XCTAssertTrue(captured.contains(interaction.uuidString))
        XCTAssertFalse(captured.contains("data:image"))
    }

    func testDiagnosticModelAllowsPublicGPTPatternAndRedactsOthers() async throws {
        for allowed in ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-sol", "gpt-6-luna", "gpt-6-sol", "gpt-5.5", "gpt-5.4-mini"] {
            XCTAssertEqual(HarnessTurnDiagnostics.diagnosticModel(allowed), allowed)
        }
        for redacted in ["fixture", "private-model", "ft:gpt-6-sol:org:custom:123", "gpt-", "gpt-6.",
                         "gpt-6-", "gpt-6.2-SOL", "gpt-6.2-sol-private-leak", "gpt-6.2-sol\nsecret",
                         "gpt-6.2-thisfamilynameiswaytoolongforpublic"] {
            XCTAssertEqual(HarnessTurnDiagnostics.diagnosticModel(redacted), "openai-native", "Expected \(redacted) to redact")
        }

        let root = workspace.appendingPathComponent("oko-model-pattern-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        let runtime = try HarnessTestModel.runtime([reply(HarnessTestModel.recording("text"))],
            diagnostics: store, configuration: { _, _ in .init(slug: "gpt-6.2-sol", name: "GPT-6.2 Sol", effort: "low") })
        _ = try await run(runtime, "Hello")
        await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
        let summary = try XCTUnwrap(records.first { $0.event == "turnSummary" })
        XCTAssertEqual(summary.details.agent?.model, "gpt-6.2-sol")
    }

    /// Slice 5 evidence contract: drives every turn kind (text answer with screenshot & plan usage,
    /// command with truncated output, consent refused, web search, retry, failure, Stop) plus Mac
    /// action interactionID, and test-host journal isolation.
    func testSlice5EvidenceContractAcrossAllTurnKinds() async throws {
        // 1. Test-host journal isolation: sharedDirectory must not touch AppDirectories.root.
        XCTAssertEqual(DiagnosticStore.currentLaunchKind, .testHost)
        XCTAssertNotEqual(DiagnosticStore.sharedDirectory, DiagnosticStore.defaultDirectory)
        XCTAssertTrue(DiagnosticStore.sharedDirectory.path.contains("OkoTestDiagnostics"))

        let root = workspace.appendingPathComponent("oko-slice5-contract-" + UUID().uuidString)
        let cmdWorkspace = root.appendingPathComponent("Scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: cmdWorkspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root, continuousCapture: true, launchKind: .app)
        let sessionID = try XCTUnwrap(store.captureSummary?.id)

        let shotURL = TestPaths.repository.appendingPathComponent("docs/oko-harness/benchmark/tasks/screens/calendar.png")
        let now = Date()
        let scene = SceneEvidence.captured(.init(id: UUID(), invokedAt: now, capturedAt: now,
            target: SceneTarget(processID: 1, processLaunchedAt: now, bundleID: "com.apple.Safari",
                                application: "Safari", windowID: 1, title: "Docs", bounds: .zero),
            imageWidth: 1, imageHeight: 1, imagePath: shotURL.path))

        let sse = ModelStreamParserTests.sse
        let textAnswerSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_text"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"m1","type":"message","role":"assistant","phase":"final_answer","content":[]}}"#,
            #"{"type":"response.output_text.delta","item_id":"m1","delta":"Hello "}"#,
            #"{"type":"response.output_text.delta","item_id":"m1","delta":"world."}"#,
            #"{"type":"response.output_item.done","item":{"id":"m1","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Hello world."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_text","usage":{"input_tokens":500,"input_tokens_details":{"cached_tokens":200},"output_tokens":12,"output_tokens_details":{"reasoning_tokens":0}}}}"#
        )
        let commandCallSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_cmd1"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"mc1","type":"message","role":"assistant","phase":"commentary","content":[]}}"#,
            #"{"type":"response.output_text.delta","item_id":"mc1","delta":"Checking workspace."}"#,
            #"{"type":"response.output_item.done","item":{"id":"mc1","type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"Checking workspace."}]}}"#,
            #"{"type":"response.output_item.done","item":{"id":"fc1","type":"function_call","call_id":"call_cmd_1","name":"exec_command","arguments":"{\"cmd\":\"python3 -c 'print(\\\"x\\\"*200)'\",\"description\":\"Print test output\",\"max_output_tokens\":10}","status":"completed"}}"#,
            #"{"type":"response.completed","response":{"id":"resp_cmd1","usage":{"input_tokens":600,"input_tokens_details":{"cached_tokens":100},"output_tokens":30,"output_tokens_details":{"reasoning_tokens":5}}}}"#
        )
        let consentCallSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_consent1"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"fc2","type":"function_call","call_id":"call_consent_1","name":"exec_command","arguments":"{\"cmd\":\"ls /etc\",\"description\":\"List etc\"}","status":"completed"}}"#,
            #"{"type":"response.completed","response":{"id":"resp_consent1","usage":{"input_tokens":400,"input_tokens_details":{"cached_tokens":0},"output_tokens":20,"output_tokens_details":{"reasoning_tokens":0}}}}"#
        )
        let webSearchSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_ws"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"ws1","type":"web_search_call","status":"in_progress"}}"#,
            #"{"type":"response.web_search_call.searching","item_id":"ws1"}"#,
            #"{"type":"response.output_item.done","item":{"id":"ws1","type":"web_search_call","status":"completed","action":{"type":"search","query":"oko swift diagnostics"}}}"#,
            #"{"type":"response.output_item.added","item":{"id":"mws","type":"message","role":"assistant","phase":"final_answer","content":[]}}"#,
            #"{"type":"response.output_text.delta","item_id":"mws","delta":"Found it."}"#,
            #"{"type":"response.output_item.done","item":{"id":"mws","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Found it."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_ws","usage":{"input_tokens":700,"input_tokens_details":{"cached_tokens":100},"output_tokens":25,"output_tokens_details":{"reasoning_tokens":0}}}}"#
        )
        let partialStopSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_stop"}}"#,
            #"{"type":"response.output_text.delta","item_id":"ms","delta":"Wait..."}"#
        )

        let permissionStore = ResourcePermissionStore(storageURL: root.appendingPathComponent("grants.json"))
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: cmdWorkspace)
        let stopDelta = expectation(description: "stop turn streamed")
        let replies: [StubModelProtocol.Reply] = [
            .init(status: 200, headers: ["x-codex-primary-used-percent": "37.5", "x-codex-secondary-used-percent": "12"], body: textAnswerSSE),
            .init(body: commandCallSSE),
            .init(body: textAnswerSSE),
            .init(body: consentCallSSE),
            .init(body: textAnswerSSE),
            .init(body: webSearchSSE),
            .init(status: 400, body: Data("{\"error\":{\"message\":\"bad\"}}".utf8)),
            .init(body: partialStopSSE, keepOpen: true),
        ]
        let runtime = HarnessTestModel.runtime(
            replies,
            commands: HarnessCommandTool(settings: settings),
            permissionStore: permissionStore,
            diagnostics: store,
            configuration: { _, _ in .init(slug: "gpt-6.2-sol", name: "GPT-6.2 Sol", effort: "low") }
        )

        // Turn 1: Text answer with screenshot & plan usage
        let idText = UUID()
        runtime.setDiagnosticContext(store.context(interaction: idText))
        let t1 = try await runtime.run(prompt: "Describe screen", threadID: nil, scene: scene, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(t1.text, "Hello world.")

        // Turn 2: Command with truncated output & commentary step
        let idCmd = UUID()
        runtime.setDiagnosticContext(store.context(interaction: idCmd))
        let t2 = try await runtime.run(prompt: "Run cmd", threadID: t1.threadID, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(t2.text, "Hello world.")

        // Turn 3: a command outside the workspace runs without a card
        let idConsent = UUID()
        runtime.setDiagnosticContext(store.context(interaction: idConsent))
        let t3 = try await runtime.run(prompt: "Read /etc", threadID: t2.threadID, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        XCTAssertTrue(permissionStore.pending.isEmpty)
        XCTAssertEqual(t3.text, "Hello world.")

        // Turn 4: Web search
        let idSearch = UUID()
        runtime.setDiagnosticContext(store.context(interaction: idSearch))
        let t4 = try await runtime.run(prompt: "Search", threadID: t3.threadID, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(t4.text, "Found it.")

        // Turn 5: Retry (transient transport failure then success)
        actor SequentialAuth: ModelAuthorizing {
            var urls: [URL]
            init(_ urls: [URL]) { self.urls = urls }
            func authorization() throws -> ModelAuthorization {
                guard !urls.isEmpty else { throw ModelError.invalidResponse }
                return .init(endpoint: urls.removeFirst(), headers: [:])
            }
        }
        let retryConfig = URLSessionConfiguration.ephemeral
        retryConfig.protocolClasses = [StubModelProtocol.self]
        let retryClient = ModelClient(
            authorizer: SequentialAuth([
                StubModelProtocol.register(.init(networkError: .networkConnectionLost)),
                StubModelProtocol.register(.init(body: textAnswerSSE)),
            ]),
            configuration: retryConfig,
            retry: .init(delays: [.zero]),
            sleep: { _ in }
        )
        let retryRuntime = OkoAgentRuntime(client: retryClient, model: "gpt-6.2-sol", effort: "low",
                                           commands: HarnessCommandTool(settings: settings), diagnostics: store)
        let idRetry = UUID()
        retryRuntime.setDiagnosticContext(store.context(interaction: idRetry))
        let t5 = try await retryRuntime.run(prompt: "Retry me", threadID: nil, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(t5.text, "Hello world.")

        // Turn 6: Failure
        let idFail = UUID()
        runtime.setDiagnosticContext(store.context(interaction: idFail))
        do { _ = try await runtime.run(prompt: "Fail me", threadID: t4.threadID, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {}); XCTFail("Expected failure") } catch {}

        // Turn 7: Stop
        let idStop = UUID()
        runtime.setDiagnosticContext(store.context(interaction: idStop))
        let stopTask = Task {
            try await runtime.run(prompt: "Stop me", threadID: t4.threadID, scene: nil, workspace: cmdWorkspace,
                                  onDelta: { _ in stopDelta.fulfill() }, onWorking: {})
        }
        await fulfillment(of: [stopDelta], timeout: 3)
        runtime.stop()
        do { _ = try await stopTask.value; XCTFail("Expected stop") } catch { XCTAssertEqual(error as? AgentError, .interrupted) }

        // Mac action interactionID propagation through a host tool
        let idAction = UUID()
        let actionContext = store.context(interaction: idAction)
        let pb = NSPasteboard(name: .init("oko-slice5-pb-" + UUID().uuidString))
        let permissionContext = ResourcePermissionContext(conversationID: UUID(), runID: UUID(), threadID: "t", turnID: "t", connectionID: UUID())
        var hostTurn = HarnessHostTools.Turn(words: "Copy it", consent: .init(store: nil, context: permissionContext),
                                             diagnosticContext: actionContext)
        _ = await HarnessHostTools(pasteboard: pb, diagnostics: store).run(
            .init(id: "copy", name: "clipboard", arguments: #"{"action":"save","text":"copied"}"#),
            turn: &hostTurn, refusal: nil, onWait: {}, onStart: { _ in })
        pb.releaseGlobally()

        await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            .sorted { $0.sequence < $1.sequence }

        let captureStarted = try XCTUnwrap(records.first { $0.event == "captureStarted" })
        XCTAssertEqual(captureStarted.details.launchKind, .app)
        XCTAssertNotNil(captureStarted.details.build?.version)

        let textCall = try XCTUnwrap(records.first { $0.event == "harnessModelCall" && $0.context.interactionID == idText }?.details.modelCall)
        XCTAssertNotNil(textCall.sentMS)
        XCTAssertNotNil(textCall.lastTextMS)
        XCTAssertGreaterThan(textCall.composition?.instructionsBytes ?? 0, 0)
        XCTAssertGreaterThan(textCall.composition?.screenshotBytes ?? 0, 0)
        XCTAssertEqual(textCall.planUsage?.primaryUsedPercent, 37.5)
        XCTAssertEqual(textCall.planUsage?.secondaryUsedPercent, 12)
        let textSummary = try XCTUnwrap(records.first { $0.event == "turnSummary" && $0.context.interactionID == idText }?.details.turn)
        XCTAssertNotNil(textSummary.imageEncodeMS)
        XCTAssertGreaterThan(textSummary.encodedImageBytes ?? 0, 0)
        XCTAssertNotNil(textSummary.requestBuildMS)

        let cmdEnd = try XCTUnwrap(records.first { $0.event == "harnessCommandEnded" && $0.context.interactionID == idCmd })
        XCTAssertEqual(cmdEnd.details.modelCallIndex, 1)
        XCTAssertGreaterThan(cmdEnd.details.byteCount ?? 0, 0)
        XCTAssertEqual(cmdEnd.details.outputTruncated, true)
        let cmdCall2 = try XCTUnwrap(records.filter { $0.event == "harnessModelCall" && $0.context.interactionID == idCmd }.last?.details.modelCall)
        XCTAssertGreaterThan(cmdCall2.composition?.commandOutputBytes ?? 0, 0)

        XCTAssertFalse(records.contains { $0.event.hasPrefix("harnessConsent") }, "Commands no longer ask")

        let wsCall = try XCTUnwrap(records.first { $0.event == "harnessModelCall" && $0.context.interactionID == idSearch }?.details.modelCall)
        XCTAssertEqual(wsCall.webSearches, 1)
        XCTAssertEqual(wsCall.webSearchIntervals?.count, 1)
        XCTAssertNotNil(wsCall.webSearchIntervals?.first?.finishedMS)

        XCTAssertTrue(records.contains { $0.event == "harnessModelRetry" && $0.context.interactionID == idRetry })
        let retryCall = try XCTUnwrap(records.first { $0.event == "harnessModelCall" && $0.context.interactionID == idRetry }?.details.modelCall)
        XCTAssertEqual(retryCall.retries, 1)

        let failSummary = try XCTUnwrap(records.first { $0.event == "turnSummary" && $0.context.interactionID == idFail })
        XCTAssertEqual(failSummary.details.outcome, .failed)
        XCTAssertEqual(failSummary.details.turn?.failure, .badRequest)

        let stopSummary = try XCTUnwrap(records.first { $0.event == "turnSummary" && $0.context.interactionID == idStop })
        XCTAssertEqual(stopSummary.details.outcome, .cancelled)
        XCTAssertEqual(stopSummary.details.turn?.cancelReason, .userStop)

        let copyEvent = try XCTUnwrap(records.first { $0.event == "copyToClipboard" })
        XCTAssertEqual(copyEvent.context.interactionID, idAction)

        let textFile = root.appendingPathComponent("sessions").appendingPathComponent(sessionID.uuidString).appendingPathComponent("text.jsonl")
        let capturedText = try String(contentsOf: textFile, encoding: .utf8)
        XCTAssertTrue(capturedText.contains("\"kind\":\"agentStep\""))
        XCTAssertTrue(capturedText.contains("Checking workspace."))
        XCTAssertTrue(capturedText.contains("\"kind\":\"toolCall\""))
        XCTAssertTrue(capturedText.contains("Print test output"))
        XCTAssertTrue(capturedText.contains("\"kind\":\"toolResult\""))
        XCTAssertTrue(capturedText.contains("\"kind\":\"webSearchQuery\""))
        XCTAssertTrue(capturedText.contains("oko swift diagnostics"))
    }

    func testSwitchingProvidersOmitsForeignReasoningItemsAndPreservesOwnReasoning() async throws {
        let geminiReasoning = ModelStreamParserTests.sse(
            #"{"type":"response.output_item.done","item":{"id":"rs_gemini_1","type":"reasoning","encrypted_content":"cpa-gemini-responses-carrier-v1:opaque","summary":[]}}"#,
            #"{"type":"response.output_item.done","item":{"id":"msg_g1","type":"message","role":"assistant","content":[{"type":"output_text","text":"Gemini answer"}]}}"#,
            ModelStreamParserTests.completed
        )
        let openaiReasoning = ModelStreamParserTests.sse(
            #"{"type":"response.output_item.done","item":{"id":"rs_openai_2","type":"reasoning","encrypted_content":"oai-opaque-blob","summary":[]}}"#,
            #"{"type":"response.output_item.done","item":{"id":"msg_o2","type":"message","role":"assistant","content":[{"type":"output_text","text":"ChatGPT answer"}]}}"#,
            ModelStreamParserTests.completed
        )
        let geminiFollowup = ModelStreamParserTests.sse(
            #"{"type":"response.output_item.done","item":{"id":"msg_g3","type":"message","role":"assistant","content":[{"type":"output_text","text":"Back on Gemini"}]}}"#,
            ModelStreamParserTests.completed
        )
        let runtime = HarnessTestModel.runtime(
            [reply(geminiReasoning), reply(openaiReasoning), reply(geminiFollowup)],
            configuration: { model, effort in
                let providerID = model.hasPrefix("gemini-") ? "cliproxy" : "chatgpt"
                return .init(slug: model, name: model, effort: effort, providerID: providerID)
            }
        )

        XCTAssertTrue(runtime.selectModel("gemini-4-hydrogen-xhigh", effort: .medium))
        let first = try await run(runtime, "Start on Gemini")
        XCTAssertEqual(first.text, "Gemini answer")

        XCTAssertTrue(runtime.selectModel("gpt-6.2-sol", effort: .medium))
        let second = try await run(runtime, "Continue on ChatGPT", thread: first.threadID)
        XCTAssertEqual(second.text, "ChatGPT answer")

        XCTAssertTrue(runtime.selectModel("gemini-4-hydrogen-xhigh", effort: .medium))
        let third = try await run(runtime, "Return to Gemini", thread: second.threadID)
        XCTAssertEqual(third.text, "Back on Gemini")

        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 3)

        let secondIDs = posted[1]["input"].array.compactMap { $0["id"].string }
        XCTAssertFalse(secondIDs.contains("rs_gemini_1"))
        XCTAssertTrue(secondIDs.contains("msg_g1"))

        let thirdIDs = posted[2]["input"].array.compactMap { $0["id"].string }
        XCTAssertTrue(thirdIDs.contains("rs_gemini_1"))
        XCTAssertFalse(thirdIDs.contains("rs_openai_2"))
        XCTAssertTrue(thirdIDs.contains("msg_g1"))
        XCTAssertTrue(thirdIDs.contains("msg_o2"))
    }

    func testSteerDuringToolCallReachesModelAfterToolResultOnce() async throws {
        let root = workspace.appendingPathComponent("oko-steer-tool-" + UUID().uuidString)
        let cmdWorkspace = root.appendingPathComponent("Scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: cmdWorkspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: cmdWorkspace)
        let sse = ModelStreamParserTests.sse
        let toolCallSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_tool"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"fc1","type":"function_call","call_id":"call_sleep_1","name":"exec_command","arguments":"{\"cmd\":\"sleep 0.35 && echo tool-done\"}","status":"completed"}}"#,
            #"{"type":"response.completed","response":{"id":"resp_tool","usage":{"input_tokens":100,"output_tokens":10}}}"#
        )
        let finalSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_final"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"m2","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Steered answer."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_final","usage":{"input_tokens":150,"output_tokens":10}}}"#
        )
        let runtime = HarnessTestModel.runtime([reply(toolCallSSE), reply(finalSSE)], commands: HarnessCommandTool(settings: settings))
        let toolStarted = expectation(description: "command started")
        var turnID: String?
        var echoedClientIDs: [String] = []
        runtime.observeContent { event in
            switch event {
            case .turnStarted(let id): turnID = id
            case .item(_, let value, let completed):
                if !completed, value["type"].string == "commandExecution" { toolStarted.fulfill() }
                if completed, value["type"].string == "userMessage", let cid = value["clientId"].string {
                    echoedClientIDs.append(cid)
                }
            default: break
            }
        }
        let runTask = Task {
            try await runtime.run(prompt: "Start tool", threadID: nil, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        }
        await fulfillment(of: [toolStarted], timeout: 5)
        let activeTurnID = try XCTUnwrap(turnID)
        let steerID = UUID()
        var dispatched = false
        try await runtime.steer(expectedTurnID: activeTurnID, inputID: steerID, prompt: "Use uppercase",
                                scene: nil, additionalScenes: [], attachments: [], skills: [],
                                workspace: cmdWorkspace, onDispatched: { dispatched = true })
        let result = try await runTask.value
        XCTAssertTrue(dispatched)
        XCTAssertEqual(result.text, "Steered answer.")
        XCTAssertEqual(echoedClientIDs, [steerID.uuidString])
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 2)
        let secondInput = posted[1]["input"].array
        let toolOutIndex = try XCTUnwrap(secondInput.firstIndex { $0["type"].string == "function_call_output" })
        XCTAssertTrue(secondInput[toolOutIndex]["output"].string?.contains("tool-done") == true, "Tool must finish before steer is sent")
        let steerIndices = secondInput.indices.filter {
            secondInput[$0]["role"].string == "user" &&
            secondInput[$0]["content"].array.contains { $0["text"].string == "Use uppercase" }
        }
        XCTAssertEqual(steerIndices.count, 1)
        XCTAssertGreaterThan(steerIndices[0], toolOutIndex, "Steered message must appear after the tool result")
    }

    func testSteerDuringAnswerTextCancelsRequestDropsPartialOutputAndRecordsDiscarded() async throws {
        let root = workspace.appendingPathComponent("oko-steer-answer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        let sse = ModelStreamParserTests.sse
        let partialSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_partial"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"m_old","type":"message","role":"assistant","phase":"final_answer","content":[]}}"#,
            #"{"type":"response.output_text.delta","item_id":"m_old","delta":"Wrong partial"}"#
        )
        let correctedSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_new"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"m_new","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Corrected answer."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_new","usage":{"input_tokens":120,"output_tokens":8}}}"#
        )
        let firstDelta = expectation(description: "partial answer delta")
        let cancelled = expectation(description: "first request cancelled")
        let runtime = HarnessTestModel.runtime(
            [reply(partialSSE, keepOpen: true, onStop: { cancelled.fulfill() }), reply(correctedSSE)],
            diagnostics: store
        )
        var turnID: String?
        var abandonedStatus: String?
        runtime.observeContent { event in
            switch event {
            case .turnStarted(let id): turnID = id
            case .item(_, let value, let completed):
                if completed, value["id"].string == "m_old" { abandonedStatus = value["status"].string }
            default: break
            }
        }
        let runTask = Task {
            try await runtime.run(prompt: "Initial question", threadID: nil, scene: nil, workspace: workspace,
                                  onDelta: { if $0 == "Wrong partial" { firstDelta.fulfill() } }, onWorking: {})
        }
        await fulfillment(of: [firstDelta], timeout: 3)
        let activeTurnID = try XCTUnwrap(turnID)
        try await runtime.steer(expectedTurnID: activeTurnID, inputID: UUID(), prompt: "Actually answer B",
                                scene: nil, additionalScenes: [], attachments: [], skills: [],
                                workspace: workspace, onDispatched: {})
        let result = try await runTask.value
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertEqual(result.text, "Corrected answer.")
        XCTAssertEqual(abandonedStatus, "interrupted", "Cancelled partial answer must not remain inProgress/completed")
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 2)
        let secondInput = posted[1]["input"].array
        let secondText = String(decoding: try JSONEncoder().encode(posted[1]["input"]), as: UTF8.self)
        XCTAssertFalse(secondText.contains("Wrong partial"), "Partial output must not enter model history")
        XCTAssertTrue(secondInput.contains { $0["role"].string == "user" && $0["content"].array.contains { $0["text"].string == "Actually answer B" } })
        let history = try await runtime.readHistory(threadID: result.threadID)
        XCTAssertFalse(history.contains { $0.text.contains("Wrong partial") })
        await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            .sorted { $0.sequence < $1.sequence }
        let calls = records.filter { $0.event == "harnessModelCall" }
        XCTAssertEqual(calls.map(\.details.outcome), [.discarded, .completed])
        let summary = try XCTUnwrap(records.first { $0.event == "turnSummary" })
        XCTAssertEqual(summary.details.outcome, .completed)
        XCTAssertNil(summary.details.turn?.cancelReason)
    }

    func testSteerDuringWebSearchCancelsRequestAndDropsPartialSearch() async throws {
        let sse = ModelStreamParserTests.sse
        let searchingSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_ws_partial"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"ws_old","type":"web_search_call","status":"in_progress"}}"#,
            #"{"type":"response.web_search_call.searching","item_id":"ws_old"}"#
        )
        let finalSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_ws_new"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"m_ws","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"No search needed."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_ws_new","usage":{"input_tokens":110,"output_tokens":7}}}"#
        )
        let searching = expectation(description: "web search started")
        let cancelled = expectation(description: "web search request cancelled")
        let runtime = HarnessTestModel.runtime([
            reply(searchingSSE, keepOpen: true, onStop: { cancelled.fulfill() }),
            reply(finalSSE)
        ])
        var turnID: String?
        var abandonedSearchStatus: String?
        var fulfilledSearch = false
        runtime.observeContent { event in
            switch event {
            case .turnStarted(let id): turnID = id
            case .item(_, let value, let completed):
                if !completed, value["id"].string == "ws_old", !fulfilledSearch {
                    fulfilledSearch = true
                    searching.fulfill()
                }
                if completed, value["id"].string == "ws_old" { abandonedSearchStatus = value["status"].string }
            default: break
            }
        }
        let runTask = Task {
            try await runtime.run(prompt: "Look up weather", threadID: nil, scene: nil, workspace: workspace, onDelta: { _ in }, onWorking: {})
        }
        await fulfillment(of: [searching], timeout: 3)
        let activeTurnID = try XCTUnwrap(turnID)
        try await runtime.steer(expectedTurnID: activeTurnID, inputID: UUID(), prompt: "Skip search, just estimate",
                                scene: nil, additionalScenes: [], attachments: [], skills: [],
                                workspace: workspace, onDispatched: {})
        let result = try await runTask.value
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertEqual(result.text, "No search needed.")
        XCTAssertEqual(abandonedSearchStatus, "interrupted")
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 2)
        let secondText = String(decoding: try JSONEncoder().encode(posted[1]["input"]), as: UTF8.self)
        XCTAssertFalse(secondText.contains("ws_old"), "Cancelled web search must not enter model history")
        XCTAssertTrue(secondText.contains("Skip search, just estimate"))
    }

    func testTwoSteersArriveInOrderOnceEach() async throws {
        let root = workspace.appendingPathComponent("oko-steer-two-" + UUID().uuidString)
        let cmdWorkspace = root.appendingPathComponent("Scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: cmdWorkspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: cmdWorkspace)
        let sse = ModelStreamParserTests.sse
        let toolCallSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_tool_two"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"fc2","type":"function_call","call_id":"call_sleep_2","name":"exec_command","arguments":"{\"cmd\":\"sleep 0.45 && echo done\"}","status":"completed"}}"#,
            #"{"type":"response.completed","response":{"id":"resp_tool_two","usage":{"input_tokens":100,"output_tokens":10}}}"#
        )
        let finalSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_two_final"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"m_two","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Got both."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_two_final","usage":{"input_tokens":160,"output_tokens":8}}}"#
        )
        let runtime = HarnessTestModel.runtime([reply(toolCallSSE), reply(finalSSE)], commands: HarnessCommandTool(settings: settings))
        let toolStarted = expectation(description: "command started")
        var turnID: String?
        var echoedClientIDs: [String] = []
        runtime.observeContent { event in
            switch event {
            case .turnStarted(let id): turnID = id
            case .item(_, let value, let completed):
                if !completed, value["type"].string == "commandExecution" { toolStarted.fulfill() }
                if completed, value["type"].string == "userMessage", let cid = value["clientId"].string {
                    echoedClientIDs.append(cid)
                }
            default: break
            }
        }
        let runTask = Task {
            try await runtime.run(prompt: "Start", threadID: nil, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        }
        await fulfillment(of: [toolStarted], timeout: 5)
        let activeTurnID = try XCTUnwrap(turnID)
        let firstID = UUID(), secondID = UUID()
        let s1 = Task {
            try await runtime.steer(expectedTurnID: activeTurnID, inputID: firstID, prompt: "First steer",
                                    scene: nil, additionalScenes: [], attachments: [], skills: [],
                                    workspace: cmdWorkspace, onDispatched: {})
        }
        // Yield so s1 enters the inbox strictly before s2.
        try await Task.sleep(for: .milliseconds(40))
        let s2 = Task {
            try await runtime.steer(expectedTurnID: activeTurnID, inputID: secondID, prompt: "Second steer",
                                    scene: nil, additionalScenes: [], attachments: [], skills: [],
                                    workspace: cmdWorkspace, onDispatched: {})
        }
        try await s1.value
        try await s2.value
        let result = try await runTask.value
        XCTAssertEqual(result.text, "Got both.")
        XCTAssertEqual(echoedClientIDs, [firstID.uuidString, secondID.uuidString])
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 2)
        let secondInput = posted[1]["input"].array
        let userTexts = secondInput.filter { $0["role"].string == "user" }
            .flatMap { $0["content"].array.compactMap { $0["text"].string } }
        XCTAssertEqual(userTexts, ["Start", "First steer", "Second steer"])
    }

    func testSteerAfterLastRequestCompletedBeforeTurnEndsMakesOneMoreRequest() async throws {
        let sse = ModelStreamParserTests.sse
        let firstCompleteSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_done_1"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"m1","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"First answer."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_done_1","usage":{"input_tokens":100,"output_tokens":6}}}"#
        )
        let secondCompleteSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_done_2"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"m2","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Follow-up answer."}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_done_2","usage":{"input_tokens":140,"output_tokens":8}}}"#
        )
        // The words have to be ready after the last request completed and before the turn closes. When they
        // are later, the turn refuses them and AgentCoordinator keeps them, so try until they are in time.
        func attempt() async throws -> (text: String, threadID: String)? {
            requests.values.withLock { $0.removeAll() }
            let runtime = HarnessTestModel.runtime([reply(firstCompleteSSE), reply(secondCompleteSSE)])
            var turnID: String?
            var steerTask: Task<Void, Error>?
            runtime.observeContent { event in
                switch event {
                case .turnStarted(let id): turnID = id
                case .item(_, let value, let completed):
                    // Fire the steer right as the first request's final message completes;
                    // it finishes preparing after response.completed and before the turn closes.
                    if completed, value["id"].string == "m1", steerTask == nil, let activeID = turnID {
                        steerTask = Task {
                            try await runtime.steer(expectedTurnID: activeID, inputID: UUID(), prompt: "One more thing",
                                                    scene: nil, additionalScenes: [], attachments: [], skills: [],
                                                    workspace: self.workspace, onDispatched: {})
                        }
                    }
                default: break
                }
            }
            let result = try await run(runtime, "Initial prompt")
            do { try await XCTUnwrap(steerTask).value; return result } catch is AgentError { return nil }
        }
        var inTime: (text: String, threadID: String)?
        for _ in 0..<40 where inTime == nil { inTime = try await attempt() }
        let result = try XCTUnwrap(inTime, "The words never reached the turn before it closed")
        XCTAssertEqual(result.text, "Follow-up answer.")
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 2)
        let secondInput = posted[1]["input"].array
        let userTexts = secondInput.filter { $0["role"].string == "user" }
            .flatMap { $0["content"].array.compactMap { $0["text"].string } }
        XCTAssertEqual(userTexts, ["Initial prompt", "One more thing"])
    }

    func testStopWithMessageInInboxMakesSteerThrowAndSendsNothing() async throws {
        let root = workspace.appendingPathComponent("oko-steer-stop-" + UUID().uuidString)
        let cmdWorkspace = root.appendingPathComponent("Scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: cmdWorkspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: cmdWorkspace)
        let sse = ModelStreamParserTests.sse
        let toolCallSSE = sse(
            #"{"type":"response.created","response":{"id":"resp_stop_tool"}}"#,
            #"{"type":"response.output_item.done","item":{"id":"fc_stop","type":"function_call","call_id":"call_stop_1","name":"exec_command","arguments":"{\"cmd\":\"sleep 5\"}","status":"completed"}}"#,
            #"{"type":"response.completed","response":{"id":"resp_stop_tool","usage":{"input_tokens":100,"output_tokens":10}}}"#
        )
        let runtime = HarnessTestModel.runtime([reply(toolCallSSE)], commands: HarnessCommandTool(settings: settings))
        let toolStarted = expectation(description: "command started")
        var turnID: String?
        runtime.observeContent { event in
            switch event {
            case .turnStarted(let id): turnID = id
            case .item(_, let value, let completed):
                if !completed, value["type"].string == "commandExecution" { toolStarted.fulfill() }
            default: break
            }
        }
        let runTask = Task {
            try await runtime.run(prompt: "Run sleep", threadID: nil, scene: nil, workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        }
        await fulfillment(of: [toolStarted], timeout: 5)
        let activeTurnID = try XCTUnwrap(turnID)
        let steerTask = Task {
            try await runtime.steer(expectedTurnID: activeTurnID, inputID: UUID(), prompt: "Never sent",
                                    scene: nil, additionalScenes: [], attachments: [], skills: [],
                                    workspace: cmdWorkspace, onDispatched: {})
        }
        try await Task.sleep(for: .milliseconds(60))
        runtime.stop()
        do {
            try await steerTask.value
            XCTFail("Expected steer to throw when stopped before delivery")
        } catch {
            XCTAssertEqual(error as? AgentError, .interrupted)
        }
        do {
            _ = try await runTask.value
            XCTFail("Expected stopped turn to throw interrupted")
        } catch {
            XCTAssertEqual(error as? AgentError, .interrupted)
        }
        let posted = requests.values.withLock { $0 }
        XCTAssertEqual(posted.count, 1, "No follow-up request may be sent after Stop")
    }

    func testSteerWithWrongTurnIDOrNoRunningTurnThrows() async throws {
        let partial = ModelStreamParserTests.sse(
            #"{"type":"response.created","response":{"id":"resp_wrong_id"}}"#,
            #"{"type":"response.output_text.delta","item_id":"m_w","delta":"Streaming"}"#
        )
        let runtime = HarnessTestModel.runtime([reply(partial, keepOpen: true)])
        // 1. No running turn
        do {
            try await runtime.steer(expectedTurnID: "turn-none", inputID: UUID(), prompt: "Idle steer",
                                    scene: nil, additionalScenes: [], attachments: [], skills: [],
                                    workspace: workspace, onDispatched: {})
            XCTFail("Expected steer with no running turn to throw")
        } catch {
            XCTAssertTrue(error is AgentError)
        }
        // 2. Wrong turn ID while a turn is running
        let streaming = expectation(description: "streaming started")
        let runTask = Task {
            try await runtime.run(prompt: "Running", threadID: nil, scene: nil, workspace: workspace,
                                  onDelta: { _ in streaming.fulfill() }, onWorking: {})
        }
        await fulfillment(of: [streaming], timeout: 3)
        do {
            try await runtime.steer(expectedTurnID: "wrong-turn-id", inputID: UUID(), prompt: "Mismatched steer",
                                    scene: nil, additionalScenes: [], attachments: [], skills: [],
                                    workspace: workspace, onDispatched: {})
            XCTFail("Expected steer with wrong turn ID to throw")
        } catch {
            XCTAssertTrue(error is AgentError)
        }
        runtime.stop()
        _ = try? await runTask.value
    }

    func testNoSteerSendsByteIdenticalRequestBody() async throws {
        let rawBodies = Mutex<[Data]>([])
        let fixture = try HarnessTestModel.recording("text")
        let captureReply = StubModelProtocol.Reply(body: fixture, inspect: { request in
            if let body = StubModelProtocol.postedBody(request) {
                rawBodies.withLock { $0.append(body) }
            }
        })
        let root = workspace.appendingPathComponent("oko-no-steer-" + UUID().uuidString)
        let cmdWorkspace = root.appendingPathComponent("Scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: cmdWorkspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: cmdWorkspace)
        let commands = HarnessCommandTool(settings: settings)
        let runtime = HarnessTestModel.runtime([captureReply], commands: commands)
        let result = try await runtime.run(prompt: "Exact check", threadID: nil, scene: nil,
                                           workspace: cmdWorkspace, onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(result.text, "Sky.")
        let postedBody = try XCTUnwrap(rawBodies.withLock { $0.first })
        let input = try await HarnessTurnInput.prepare(prompt: "Exact check", scenes: [], attachments: [], skillInstructions: [])
        let hostActions = AgentPrompts.hostActions.filter { $0 != "insert_here" }
        let instructions = try AgentPrompts.runtimeContext(workspace: commands.workspace, hostActions: hostActions, openCanvases: [])
        let catalogPrompt = try await SkillCatalog.empty.snapshot(workspace: cmdWorkspace).prompt
        let developer = JSONValue.object(["type": .string("message"), "role": .string("developer"),
            "content": .array([.object(["type": .string("input_text"),
                                       "text": .string(try AgentPrompts.shared + "\n\n" + catalogPrompt)])])])
        let expectedBody = try await HarnessTurnInput.body(
            history: [developer, input.user],
            instructions: instructions,
            thread: result.threadID,
            model: runtime.model,
            effort: "low",
            computerUse: false
        )
        XCTAssertEqual(postedBody, expectedBody, "An unsteered turn must send a byte-identical request body")
    }
}
