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
                ? .object(["type": .string("input_text"), "text": .string("[Earlier screenshot removed]")]) : part
        })
        XCTAssertEqual(Array(posted[1]["input"].array.dropLast()), [developer, .object(oldUser)] + raw)
        XCTAssertEqual(raw.first?["encrypted_content"].string, "fixture-opaque")
        XCTAssertEqual(posted[1]["input"].array.last?["content"].array.compactMap { $0["text"].string }, ["Again?"])
        XCTAssertTrue(developer["content"].array.first?["text"].string?.hasPrefix(try AgentPrompts.shared) == true)
        XCTAssertFalse(posted[0]["instructions"].string?.contains(try AgentPrompts.shared) == true)
        XCTAssertTrue(posted.allSatisfy { $0["input"].array.filter { $0["role"].string == "developer" }.count == 1 })
        let actions = "\"host_actions\":[\"open\",\"copy_to_clipboard\"]"
        XCTAssertTrue(posted[0]["instructions"].string?.contains(actions) == true,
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
        catch { XCTAssertNotEqual(error as? CodexAgentError, .interrupted) }
        runtime.stop(); runtime.forceStop()
        do { _ = try await first.value; XCTFail("Interrupted turn completed") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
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
            catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains(expected) == true) }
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
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        _ = try await runtime.prepare(conversation: .init(runtimeHome: "fixture", workspace: workspace.path))
        let next = try await run(runtime, "Second")
        XCTAssertNotEqual(next.threadID, previous)
        do { _ = try await runtime.readHistory(threadID: previous); XCTFail("Old chat was restored") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("not in the harness") == true) }
        XCTAssertEqual(requests.values.withLock { $0.map { $0["input"].array.count } }, [2, 2])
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
        XCTAssertEqual(wire.map { $0["input"].array.count }, [2, 4, 2])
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
        XCTAssertEqual(turns.first?.details.codex?.model, "openai-native")
        XCTAssertEqual(turns.first?.details.codex?.effort, .low)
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
        XCTAssertTrue(turns.allSatisfy { $0.details.codex == nil && $0.details.turn?.harness?.images == nil })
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
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("-1009") == true) }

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
        XCTAssertEqual(answered.details.codex?.model, "gpt-6-sol")
        XCTAssertEqual(answered.details.codex?.effort, .high)
        let evidence = try XCTUnwrap(answered.details.turn?.harness)
        XCTAssertEqual(evidence.images?.first?.width, 1280)
        XCTAssertEqual(evidence.images?.first?.height, 800)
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
}
