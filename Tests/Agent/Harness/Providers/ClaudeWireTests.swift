import Foundation
import Synchronization
import XCTest
@testable import Oko

final class ClaudeWireTests: XCTestCase {
    // MARK: Stream

    func testSearchAnswerBecomesHarnessEventsAndCarriesTheOriginalBlocks() throws {
        let events = try Self.parse(Self.searchAnswer)
        let search = try ModelWebSearch(.object(["id": .string("ws_srvtoolu_1"), "status": .string("searching")]))
        let query = JSONValue.object(["type": .string("search"), "query": .string("delhi weather")])
        XCTAssertEqual(events.prefix(4), [
            .started(responseID: "msg_1"),
            .webSearchProgress(search),
            .webSearchProgress(try ModelWebSearch(.object(["id": .string("ws_srvtoolu_1"), "status": .string("searching"), "action": query]))),
            .item(.webSearch(try ModelWebSearch(.object(["type": .string("web_search_call"), "id": .string("ws_srvtoolu_1"),
                "status": .string("completed"), "action": query])), raw: .object(["type": .string("web_search_call"),
                "id": .string("ws_srvtoolu_1"), "status": .string("completed"), "action": query]))),
        ])
        let spoken = events.compactMap { if case .textDelta(let id, let phase, let text) = $0, id == "msg_1_2", phase == .unspecified { text } else { nil } }
        XCTAssertEqual(spoken.joined(), "It is 14°C and hazy.")

        guard case .item(.message(let text, let message)) = events[events.count - 3] else { return XCTFail("Missing message") }
        XCTAssertEqual(text, "It is 14°C and hazy.")
        XCTAssertEqual(message["id"].string, "msg_1_2")
        let annotation = message["content"].array.first?["annotations"].array.first
        XCTAssertEqual(annotation?["url"].string, "https://weather.example/delhi")
        XCTAssertEqual(annotation?["start_index"].modelInteger, 0)
        XCTAssertEqual(annotation?["end_index"].modelInteger, "It is 14°C".unicodeScalars.count)

        guard case .item(.reasoning(let carrier)) = events[events.count - 2] else { return XCTFail("Missing carrier") }
        XCTAssertEqual(carrier["provider"].string, "claude")
        XCTAssertEqual(carrier["id"].string, "rs_msg_1")
        let blocks = ClaudeStreamParser.carriedBlocks(carrier)
        XCTAssertEqual(blocks.map { $0["type"].string }, ["server_tool_use", "web_search_tool_result", "text", "text"])
        XCTAssertEqual(blocks[0]["input"]["query"].string, "delhi weather")
        XCTAssertEqual(blocks[1]["content"].array.first?["encrypted_content"].string, "opaque")
        XCTAssertEqual(blocks[2]["text"].string, "It is 14°C")
        XCTAssertEqual(blocks[2]["citations"].array.first?["encrypted_index"].string, "idx")
        XCTAssertEqual(blocks[3]["citations"], .null)

        XCTAssertEqual(events.last, .finished(.init(inputTokens: 112, cachedInputTokens: 80, reasoningTokens: 0,
                                                    outputTokens: 40, cacheWriteInputTokens: 30)))
    }

    func testToolUseBecomesAFunctionCallWithItsInput() throws {
        let events = try Self.parse(Self.sse(
            #"{"type":"message_start","message":{"id":"msg_2","usage":{"input_tokens":10}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_1","name":"exec_command","input":{},"caller":{"type":"direct"}}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"cmd\":"}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"df -h\"}"}}"#,
            #"{"type":"content_block_stop","index":1}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"input_tokens":10,"output_tokens":20}}"#,
            #"{"type":"message_stop"}"#))
        guard case .item(.functionCall(let id, let name, let arguments, let raw)) = events[1] else { return XCTFail("Missing call") }
        XCTAssertEqual([id, name, arguments], ["toolu_1", "exec_command", #"{"cmd":"df -h"}"#])
        XCTAssertEqual(raw["id"].string, "fc_toolu_1")
        XCTAssertEqual(raw["status"].string, "completed")
        guard case .item(.reasoning(let carrier)) = events[2] else { return XCTFail("Missing carrier") }
        let blocks = ClaudeStreamParser.carriedBlocks(carrier)
        XCTAssertEqual(blocks[0], .object(["type": .string("thinking"), "thinking": .string(""), "signature": .string("sig")]))
        XCTAssertEqual(blocks[1]["input"], .object(["cmd": .string("df -h")]))
        XCTAssertEqual(blocks[1]["caller"]["type"].string, "direct")
    }

    func testDeclinesErrorsAndCutOffStreamsStayDistinct() {
        func stopped(_ reason: String) -> Data {
            Self.sse(#"{"type":"message_start","message":{"id":"msg_3","usage":{}}}"#,
                     #"{"type":"message_delta","delta":{"stop_reason":"\#(reason)","stop_details":{"category":"cyber"}},"usage":{}}"#,
                     #"{"type":"message_stop"}"#)
        }
        XCTAssertThrowsError(try Self.parse(stopped("refusal"))) { XCTAssertEqual($0 as? ModelError, .failed(code: "refusal", message: "cyber")) }
        XCTAssertThrowsError(try Self.parse(stopped("max_tokens"))) { XCTAssertEqual($0 as? ModelError, .incomplete(reason: "max_output_tokens")) }
        XCTAssertThrowsError(try Self.parse(stopped("pause_turn"))) { XCTAssertEqual($0 as? ModelError, .incomplete(reason: "pause_turn")) }
        XCTAssertThrowsError(try Self.parse(Self.sse(#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#))) {
            XCTAssertEqual($0 as? ModelError, .failed(code: "overloaded_error", message: "Overloaded"))
        }
        var parser = ClaudeStreamParser()
        for byte in Self.sse(#"{"type":"message_start","message":{"id":"msg_4","usage":{}}}"#) { _ = try? parser.decode(byte, record: nil) }
        XCTAssertThrowsError(try parser.end()) { XCTAssertEqual($0 as? ModelError, .streamEndedEarly) }
    }

    // MARK: Request

    func testRequestBecomesAlternatingClaudeTurns() throws {
        let carrierBlocks: [JSONValue] = [
            .object(["type": .string("text"), "text": .string("Checking.")]),
            .object(["type": .string("tool_use"), "id": .string("toolu_1"), "name": .string("exec_command"), "input": .object(["cmd": .string("df")])]),
        ]
        let request = JSONValue.object([
            "model": .string("claude-sonnet-5-5"), "instructions": .string("now: 15:20"),
            "reasoning": .object(["effort": .string("low")]),
            "tools": .array([HarnessCommandTool.definition, .object(["type": .string("web_search")])]),
            "input": .array([
                Self.message("developer", "Be brief."),
                .object(["type": .string("message"), "role": .string("user"), "content": .array([
                    .object(["type": .string("input_text"), "text": .string("How much space?")]),
                    .object(["type": .string("input_image"), "image_url": .string("data:image/jpeg;base64,AAAA"), "detail": .string("auto")])])]),
                .object(["type": .string("message"), "role": .string("assistant"), "id": .string("msg_1_0"),
                         "content": .array([.object(["type": .string("output_text"), "text": .string("Checking.")])])]),
                .object(["type": .string("function_call"), "id": .string("fc_toolu_1"), "call_id": .string("toolu_1"),
                         "name": .string("exec_command"), "arguments": .string(#"{"cmd":"df"}"#)]),
                .object(["type": .string("reasoning"), "id": .string("rs_msg_1"), "provider": .string("claude"),
                         "summary": .array([]), "claude_content": .array(carrierBlocks)]),
                .object(["type": .string("function_call_output"), "call_id": .string("toolu_1"), "output": .string("159Gi free")]),
                Self.message("user", "Also check the time."),
                // Another provider's turn: its reasoning and hosted search have no Claude form.
                .object(["type": .string("reasoning"), "id": .string("rs_o"), "summary": .array([]), "encrypted_content": .string("gAAA")]),
                .object(["type": .string("web_search_call"), "id": .string("ws_o"), "status": .string("completed")]),
                .object(["type": .string("message"), "role": .string("assistant"), "id": .string("msg_o"),
                         "content": .array([.object(["type": .string("output_text"), "text": .string("One moment.")])])]),
                .object(["type": .string("function_call"), "id": .string("fc_o"), "call_id": .string("call_o"),
                         "name": .string("exec_command"), "arguments": .string(#"{"cmd":"date"}"#)]),
                .object(["type": .string("function_call_output"), "call_id": .string("call_o"), "output": .array([
                    .object(["type": .string("input_text"), "text": .string("15:20")])])]),
            ]),
        ])
        let body = ClaudeRequest.messages(fromResponses: request)
        XCTAssertEqual(body["system"], .array([
            .object(["type": .string("text"), "text": .string("Be brief."), "cache_control": .object(["type": .string("ephemeral")])])]))
        XCTAssertEqual(body["output_config"]["effort"].string, "low")
        XCTAssertEqual(body["thinking"]["type"].string, "adaptive")
        // The next turn sends this one without its facts and pictures; Claude would refuse its own thinking.
        XCTAssertEqual(body["thinking"]["block_binding"]["prefix_mismatch_behavior"].string, "drop_block")
        XCTAssertTrue(ClaudeAPI.betas.contains("thinking-binding-controls-2026-08-01"), "The field is refused without its beta")
        XCTAssertEqual(body["fallbacks"].string, "default")
        XCTAssertEqual(body["tools"].array.map { $0["name"].string }, ["exec_command", "web_search"])
        XCTAssertEqual(body["tools"].array[0]["input_schema"], HarnessCommandTool.definition["parameters"])
        XCTAssertEqual(body["tools"].array[1]["type"].string, "web_search_20250305")

        // One turn, its words added while a tool ran included: its facts follow each user message.
        let facts = body["messages"].array.filter { $0["role"].string == "system" }
        XCTAssertEqual(body["messages"].array.map { $0["role"].string },
                       ["user", "system", "assistant", "user", "system", "assistant", "user", "system"])
        XCTAssertEqual(Set(facts.compactMap { $0["content"].string }), ["now: 15:20"])
        XCTAssertEqual(facts.map { $0["clear_at"].string }, Array(repeating: "next_user_message", count: 3))
        XCTAssertTrue(ClaudeAPI.betas.contains("mid-conversation-system-clear-at-2026-08-21"), "The field is refused without its beta")

        let messages = body["messages"].array.filter { $0["role"].string != "system" }
        XCTAssertEqual(messages.map { $0["role"].string }, ["user", "assistant", "user", "assistant", "user"])
        XCTAssertEqual(messages[0]["content"].array.map { $0["type"].string }, ["text", "image"])
        XCTAssertEqual(messages[0]["content"].array[1]["source"], .object(["type": .string("base64"),
            "media_type": .string("image/jpeg"), "data": .string("AAAA")]))
        XCTAssertEqual(messages[1]["content"], .array(carrierBlocks), "Claude's own turn replays verbatim")
        XCTAssertEqual(messages[2]["content"].array.map { $0["type"].string }, ["tool_result", "text"])
        XCTAssertEqual(messages[2]["content"].array[0]["tool_use_id"].string, "toolu_1")
        XCTAssertEqual(messages[3]["content"], .array([ClaudeRequest.textBlock("One moment."),
            .object(["type": .string("tool_use"), "id": .string("call_o"), "name": .string("exec_command"), "input": .object(["cmd": .string("date")])])]))
        XCTAssertEqual(messages[4]["content"].array.first?["content"], .array([ClaudeRequest.textBlock("15:20")]))

        var haiku = request
        if case .object(var fields) = haiku { fields["model"] = .string("claude-haiku-5-5"); haiku = .object(fields) }
        let haikuBody = ClaudeRequest.messages(fromResponses: haiku)
        XCTAssertEqual(haikuBody["fallbacks"], .null)
        // Haiku thinks before a plain answer when the facts stand next to the question.
        XCTAssertEqual(haikuBody["messages"].array, messages)
        XCTAssertEqual(haikuBody["system"].array.map { $0["text"].string }, ["Be brief.", "now: 15:20"])
        XCTAssertEqual(haikuBody["system"].array.map { $0["cache_control"] != .null }, [true, false],
                       "The shared rules stay cached when the clock behind them moves")
    }

    /// What Claude keys its cache on is everything but the facts, so that has to stay the same,
    /// and in the same place, when the clock moves and the chat grows.
    func testAMovedClockAndANewTurnLeaveTheEarlierRequestInPlace() {
        func request(_ time: String, _ items: [JSONValue]) -> JSONValue {
            ClaudeRequest.messages(fromResponses: .object([
                "model": .string("claude-sonnet-5-5"), "instructions": .string("now: \(time)"),
                "tools": .array([HarnessCommandTool.definition]),
                "input": .array([Self.message("developer", "Be brief.")] + items)]))
        }
        let call = JSONValue.object(["type": .string("function_call"), "call_id": .string("toolu_1"),
                                     "name": .string("exec_command"), "arguments": .string(#"{"cmd":"df"}"#)])
        let output = JSONValue.object(["type": .string("function_call_output"), "call_id": .string("toolu_1"), "output": .string("159Gi")])
        let first = [Self.message("user", "How much space?"), call, output, Self.message("assistant", "159 gigabytes.")]
        let earlier = request("15:20", Array(first.dropLast()))
        let later = request("15:21", first + [Self.message("user", "And on the other disk?")])

        XCTAssertEqual(later["system"], earlier["system"])
        XCTAssertEqual(later["tools"], earlier["tools"])
        func cached(_ body: JSONValue) -> [JSONValue] { body["messages"].array.filter { $0["role"].string != "system" } }
        XCTAssertEqual(Array(cached(later).prefix(3)), cached(earlier))
        // Only the newest turn has facts, and they are its own.
        XCTAssertEqual(later["messages"].array.map { $0["role"].string }, ["user", "assistant", "user", "assistant", "user", "system"])
        XCTAssertEqual(later["messages"].array.last?["content"].string, "now: 15:21")
    }

    /// A request of its own, with no shared rules ahead of it, has its whole prompt in `instructions`.
    func testInstructionsWithoutADeveloperMessageStayTheSystemPrompt() {
        for model in ["claude-sonnet-5-5", "claude-haiku-5-5"] {
            let body = ClaudeRequest.messages(fromResponses: .object([
                "model": .string(model), "instructions": .string("You check one command."),
                "input": .array([Self.message("user", "rm x")])]))
            XCTAssertEqual(body["system"].array.map { $0["text"].string }, ["You check one command."], model)
            XCTAssertEqual(body["messages"].array.map { $0["role"].string }, ["user"], model)
        }
    }

    /// Only Claude's wire moves the facts. OpenAI gets the harness's own bytes.
    func testTheResponsesWireSendsTheRequestUnchanged() throws {
        let body = Data(#"{"input":[{"role":"developer","content":"Be brief."}],"instructions":"now: 15:20"}"#.utf8)
        XCTAssertEqual(try ModelWire.responses.requestBody(body), body)
    }

    func testReopenedHistoryKeepsTaggedReasoningWithItsProvider() {
        let carrier = JSONValue.object(["type": .string("reasoning"), "id": .string("rs_msg_1"), "provider": .string("claude"),
                                        "summary": .array([]), "claude_content": .array([])])
        let history = HarnessHistory(stored: [Self.message("user", "Hi"), carrier, Self.message("assistant", "Hello")],
                                     capturedParts: [:], latestUser: 0)
        XCTAssertFalse(history.requestItems(forProvider: "chatgpt").contains(carrier))
        XCTAssertTrue(history.requestItems(forProvider: "claude").contains(carrier))
    }

    // MARK: Client

    func testClientTranslatesTheRequestAndDecodesClaudesStream() async throws {
        let responses = Data(#"{"model":"claude-haiku-5-5","input":[{"type":"message","role":"user","content":"Hi"}]}"#.utf8)
        let url = StubModelProtocol.register(.init(body: Self.searchAnswer, inspect: {
            XCTAssertEqual($0.value(forHTTPHeaderField: "x-api-key"), "sk-ant-fixture-secret")
            let posted = try? JSONDecoder().decode(JSONValue.self, from: StubModelProtocol.postedBody($0) ?? Data())
            XCTAssertEqual(posted?["messages"].array.first?["content"], .array([ClaudeRequest.textBlock("Hi")]))
            XCTAssertEqual(posted?["max_tokens"].modelInteger, ClaudeRequest.maxTokens)
        }))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubModelProtocol.self]
        let client = ModelClient(authorizer: ClaudeStub(url: url), configuration: configuration)
        let events = try await client.stream(body: responses).reduce(into: [ModelEvent]()) { $0.append($1) }
        XCTAssertEqual(events.first, .started(responseID: "msg_1"))
        guard case .finished = events.last else { return XCTFail("Missing finish") }
    }

    func testRefusedKeyIsReportedAndRedacted() async {
        let url = StubModelProtocol.register(.init(status: 401, body: Data(#"{"error":{"message":"bad sk-ant-fixture-secret"}}"#.utf8)))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubModelProtocol.self]
        let client = ModelClient(authorizer: ClaudeStub(url: url), configuration: configuration)
        do {
            for try await _ in client.stream(body: Data(#"{"model":"claude-haiku-5-5","input":[]}"#.utf8)) {}
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error as? ModelError, .http(status: 401, message: "Claude did not accept the API key.")) }
        XCTAssertEqual(ModelAuthorization(endpoint: url, headers: ClaudeAPI.headers(key: "sk-ant-fixture-secret"))
            .redact("bad sk-ant-fixture-secret"), "bad [redacted]")
    }

    // MARK: Key

    func testKeyFileIsPrivateAndRemovable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProviderKeyStore(.claude, directory: directory)
        XCTAssertNil(store.load())
        XCTAssertThrowsError(try store.save("not a key")) { XCTAssertEqual($0 as? ProviderKeyStore.StoreError, .invalidKey) }
        try store.save("  sk-ant-api03-fixture-0123456789\n")
        XCTAssertEqual(store.load(), "sk-ant-api03-fixture-0123456789")
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent("claude-api-key").path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        try store.remove()
        XCTAssertNil(store.load())
        XCTAssertNoThrow(try store.remove())
    }

    func testEveryLineOfClaudeCanBeChosenAndOnlyHaikuHasNoFallback() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProviderKeyStore(.claude, directory: directory)
        try store.save("sk-ant-api03-fixture-0123456789")
        let provider = ClaudeProvider(keys: store)
        let models = try await provider.models(refresh: false)
        for line in ["Haiku", "Sonnet", "Opus", "Fable"] {
            XCTAssertTrue(models.contains { $0.name.contains(line) }, line)
        }
        for model in models {
            let selection = try await provider.modelSelection(model: model.id, effort: nil)
            XCTAssertEqual([selection.slug, selection.name], [model.id, model.name])
            XCTAssertEqual(ClaudeRequest.fallbackModels.contains(model.id), !model.name.contains("Haiku"), model.name)
        }
        let unknown = try await provider.modelSelection(model: "claude-nobody-knows", effort: nil)
        XCTAssertEqual(unknown.slug, ClaudeProvider.standard.id)
    }

    @MainActor
    func testSettingsSaveOnlyAKeyClaudeDoesNotRefuse() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProviderKeyStore(.claude, directory: directory)
        let verdict = Mutex(KeyedProvider.KeyCheck.rejected)
        var changes = 0
        let settings = ProviderKeySettings(.checked { verdict.withLock { $0 } }, directory: directory, onChange: { changes += 1 })
        await settings.save("sk-ant-api03-fixture-0123456789")
        XCTAssertFalse(settings.hasKey); XCTAssertNil(store.load()); XCTAssertEqual(settings.note?.isError, true)
        verdict.withLock { $0 = .unknown }
        await settings.save("sk-ant-api03-fixture-0123456789")
        XCTAssertTrue(settings.hasKey); XCTAssertEqual(changes, 1); XCTAssertEqual(settings.note?.isError, false)
        settings.remove()
        XCTAssertFalse(settings.hasKey); XCTAssertNil(store.load()); XCTAssertEqual(changes, 2)
        let models = try? await ClaudeProvider(keys: store).models(refresh: false)
        XCTAssertEqual(models, [])
    }

    // MARK: Fixtures

    private static let searchAnswer = sse(
        #"{"type":"message_start","message":{"id":"msg_1","usage":{"input_tokens":2}}}"#,
        #"{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"srvtoolu_1","name":"web_search","input":{}}}"#,
        #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"query\":\"delhi weather\"}"}}"#,
        #"{"type":"content_block_stop","index":0}"#,
        #"{"type":"content_block_start","index":1,"content_block":{"type":"web_search_tool_result","tool_use_id":"srvtoolu_1","content":[{"type":"web_search_result","url":"https://weather.example/delhi","title":"Delhi","encrypted_content":"opaque"}]}}"#,
        #"{"type":"content_block_stop","index":1}"#,
        #"{"type":"content_block_start","index":2,"content_block":{"type":"text","text":"","citations":[]}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://weather.example/delhi","title":"Delhi","encrypted_index":"idx","cited_text":"14"}}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"It is "}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"14°C"}}"#,
        #"{"type":"content_block_stop","index":2}"#,
        #"{"type":"content_block_start","index":3,"content_block":{"type":"text","text":""}}"#,
        #"{"type":"content_block_delta","index":3,"delta":{"type":"text_delta","text":" and hazy."}}"#,
        #"{"type":"content_block_stop","index":3}"#,
        #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"input_tokens":2,"cache_read_input_tokens":80,"cache_creation_input_tokens":30,"output_tokens":40,"output_tokens_details":{"thinking_tokens":0}}}"#,
        #"{"type":"message_stop"}"#)

    private static func sse(_ frames: String...) -> Data {
        Data(frames.map { "event: x\ndata: \($0)\n\n" }.joined().utf8)
    }

    private static func parse(_ data: Data) throws -> [ModelEvent] {
        var parser = ClaudeStreamParser(), events: [ModelEvent] = []
        for byte in data { events += try parser.decode(byte, record: nil) }
        try parser.end()
        return events
    }

    private static func message(_ role: String, _ text: String) -> JSONValue {
        .object(["type": .string("message"), "role": .string(role),
                 "content": .array([.object(["type": .string(role == "assistant" ? "output_text" : "input_text"), "text": .string(text)])])])
    }
}

private struct ClaudeStub: ModelAuthorizing {
    let url: URL
    func authorization() async throws -> ModelAuthorization {
        .init(endpoint: url, headers: ClaudeAPI.headers(key: "sk-ant-fixture-secret"), supportsSocket: false, wire: .claudeMessages,
              rejection: .http(status: 401, message: "Claude did not accept the API key."))
    }
}

extension KeyedProvider {
    /// Claude's key with a scripted check instead of a request to Anthropic.
    static func checked(_ verdict: @escaping @Sendable () -> KeyCheck) -> KeyedProvider {
        KeyedProvider(id: "claude", name: "Claude", company: "Anthropic", keyFile: "claude-api-key",
                      keyPage: URL(string: "https://example.invalid")!, starterModel: "claude-haiku-5-5", isFastest: true,
                      check: { _ in verdict() })
    }
}
