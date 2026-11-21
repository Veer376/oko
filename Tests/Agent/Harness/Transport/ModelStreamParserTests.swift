import Foundation
import XCTest
@testable import Oko

final class ModelStreamParserTests: XCTestCase {
    func testCacheWritesPreserveReportedZeroAndMissingOnBothTransports() throws {
        for (field, expected): (String, Int?) in [("192", 192), ("0", 0), ("null", nil), ("\"192\"", nil)] {
            let json = Self.completed.replacingOccurrences(of: "\"cached_tokens\":8", with: "\"cached_tokens\":8,\"cache_write_tokens\":" + field)
            var socketParser = ModelStreamParser()
            let socket = try socketParser.event(JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
            let sse = try Self.parse(Self.sse(json), chunkSize: 1)
            XCTAssertEqual(sse, [try XCTUnwrap(socket)])
            guard case .finished(let usage) = socket else { return XCTFail("Missing usage") }
            XCTAssertEqual(usage.cacheWriteInputTokens, expected)
            XCTAssertEqual(usage.inputTokens, 24); XCTAssertEqual(usage.cachedInputTokens, 8)
        }
        let old = try JSONDecoder().decode(ModelUsage.self, from: Data(#"{"inputTokens":24,"outputTokens":6}"#.utf8))
        XCTAssertNil(old.cacheWriteInputTokens)
        let tokens = try JSONDecoder().decode(AgentTurnDiagnostic.Tokens.self,
            from: Data(#"{"input":24,"cachedInput":8,"output":6,"reasoningOutput":2,"total":30}"#.utf8))
        XCTAssertNil(tokens.cacheWriteInput)
    }

    func testTextAndUsageAcrossByteBoundaries() throws {
        let text = "Café 🌙"
        let body = Self.sse(
            #"{"type":"response.created","response":{"id":"resp_fixture"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"msg_fixture","type":"message","phase":"final_answer","content":[]}}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"Café "}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"🌙"}"#,
            #"{"type":"response.output_item.done","item":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Café 🌙"}],"future_field":true}}"#,
            Self.completed
        )
        let whole = try Self.parse(body, chunkSize: body.count)
        XCTAssertEqual(try Self.parse(body, chunkSize: 7), whole)
        XCTAssertEqual(try Self.parse(body, chunkSize: 1), whole)
        XCTAssertEqual(whole.count, 5)
        XCTAssertEqual(whole.prefix(3), [.started(responseID: "resp_fixture"), .textDelta(itemID: "msg_fixture", phase: .finalAnswer, text: "Café "), .textDelta(itemID: "msg_fixture", phase: .finalAnswer, text: "🌙")])
        guard case .item(.message(let message, let raw)) = whole[3] else { return XCTFail("Missing finished message") }
        XCTAssertEqual(message, text)
        XCTAssertEqual(raw["future_field"], .bool(true))
        XCTAssertEqual(whole[4], .finished(.init(inputTokens: 24, cachedInputTokens: 8, reasoningTokens: 2, outputTokens: 6)))
    }

    func testKeepsReasoningAndOtherItemsForHistory() throws {
        let body = Self.sse(
            #"{"type":"response.output_item.done","item":{"type":"reasoning","encrypted_content":"opaque","summary":[{"type":"summary_text","text":"test"}]}}"#,
            #"{"type":"response.output_item.done","item":{"type":"future_tool","opaque":{"x":1}}}"#,
            #"{"type":"response.output_item.done","item":{"type":"message","content":[{"type":"output_text","text":"Yes."}]}}"#,
            Self.completed
        )
        let events = try Self.parse(body, chunkSize: 7)
        XCTAssertEqual(events.count, 4)
        guard case .item(.reasoning(let reasoning)) = events[0], case .item(.other(let other)) = events[1],
              case .item(.message(text: "Yes.", raw: _)) = events[2] else { return XCTFail("Wrong item order or kind") }
        XCTAssertEqual(reasoning["encrypted_content"].string, "opaque")
        XCTAssertEqual(reasoning["summary"].array.first?["text"].string, "test")
        XCTAssertEqual(other["opaque"]["x"], .integer(1))
    }

    func testFunctionCallEmitsOnlyAtItemDone() throws {
        var parser = ModelStreamParser()
        let partial = Self.sse(
            #"{"type":"response.output_item.added","item":{"type":"function_call","name":"dummy","arguments":""}}"#,
            #"{"type":"response.function_call_arguments.delta","delta":"{\"x\":"}"#,
            #"{"type":"response.function_call_arguments.delta","delta":" 1}"}"#,
            #"{"type":"response.function_call_arguments.done","arguments":"{\"x\": 1}"}"#
        )
        XCTAssertTrue(try parser.append(partial).isEmpty)
        let done = #"{"type":"response.output_item.done","item":{"type":"function_call","name":"dummy","call_id":"call_fixture","arguments":"{\"x\": 1}"}}"#
        let events = try parser.append(Self.sse(done, Self.completed))
        XCTAssertEqual(events.count, 2)
        guard case .item(.functionCall(let callID, let name, let arguments, let raw)) = events[0] else { return XCTFail("Missing call") }
        XCTAssertEqual(callID, "call_fixture")
        XCTAssertEqual(name, "dummy")
        XCTAssertEqual(arguments, #"{"x": 1}"#)
        XCTAssertEqual(raw["arguments"].string, arguments)
        try parser.end()
    }

    func testCRLFCommentsUnknownEventsAndMultilineData() throws {
        let body = Data(("\u{FEFF}: keep-alive\r\n\r\nid: 24\r\nretry: 10\r\n" +
                         "event: ping\r\ndata: heartbeat\r\n\r\n" +
                         "data: {\"type\":\"response.future\",\"anything\":true}\r\n\r\n" +
                         "event: response.output_text.delta\r\ndata: {\r\ndata:  \"item_id\": \"msg_fixture\", \"delta\": \"hi\"\r\ndata: }\r\n\r\n" +
                         "data: \(Self.completed)\r\n\r\n").utf8)
        let events = try Self.parse(body, chunkSize: 1)
        XCTAssertEqual(events, [.textDelta(itemID: "msg_fixture", phase: .unspecified, text: "hi"), .finished(.init(inputTokens: 24, cachedInputTokens: 8, reasoningTokens: 2, outputTokens: 6))])
    }

    func testCutoffAndFailureAreNotCompletion() throws {
        var cutoff = ModelStreamParser()
        XCTAssertEqual(try cutoff.append(Self.sse(#"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"part"}"#)), [.textDelta(itemID: "msg_fixture", phase: .unspecified, text: "part")])
        _ = try cutoff.append(Data("data: {\"type\":\"response.compl".utf8))
        XCTAssertThrowsError(try cutoff.end()) { XCTAssertEqual($0 as? ModelError, .streamEndedEarly) }
        for (json, expected): (String, ModelError) in [
            (#"{"type":"response.failed","response":{"error":{"code":"server_error","message":"Unavailable"}}}"#,
             .failed(code: "server_error", message: "Unavailable")),
            (#"{"type":"error","code":"invalid_request","message":"Bad input"}"#, .failed(code: "invalid_request", message: "Bad input")),
            (#"{"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}"#,
             .incomplete(reason: "max_output_tokens")),
            (#"{"type":"response.output_text.delta"}"#, .malformedEvent),
        ] {
            var parser = ModelStreamParser()
            XCTAssertThrowsError(try parser.append(Self.sse(json))) { XCTAssertEqual($0 as? ModelError, expected) }
        }
    }

    func testEqualRequestsEncodeToEqualBytesWithResponsesFields() throws {
        let first = ModelRequest(model: "fixture", instructions: "Answer briefly.", input: [.object(["role": .string("user"), "content": .string("Hi")])],
                                 tools: [], reasoning: .init(effort: "low"), promptCacheKey: "thread")
        let second = ModelRequest(model: "fixture", instructions: "Answer briefly.", input: [.object(["content": .string("Hi"), "role": .string("user")])],
                                  tools: [], reasoning: .init(effort: "low"), promptCacheKey: "thread")
        let bytes = try first.encoded()
        XCTAssertEqual(bytes, try second.encoded())
        let fields = try JSONDecoder().decode(JSONValue.self, from: bytes)
        XCTAssertEqual(fields["store"], .bool(false))
        XCTAssertEqual(fields["stream"], .bool(true))
        XCTAssertEqual(fields["include"], .array([.string("reasoning.encrypted_content")]))
        XCTAssertEqual(fields["prompt_cache_key"].string, "thread")
        XCTAssertEqual(fields["parallel_tool_calls"], .bool(false))
        XCTAssertEqual(fields["tool_choice"].string, "auto")
        XCTAssertEqual(fields["reasoning"]["effort"].string, "low")
    }

    func testToolSchemaPreservesCamelCaseKeys() throws {
        let schema: JSONValue = .object([
            "type": .string("object"), "additionalProperties": .bool(false),
            "properties": .object(["workFolder": .object(["type": .string("string")])]),
            "required": .array([.string("workFolder")])
        ])
        let tool: JSONValue = .object(["type": .string("function"), "name": .string("fixture"), "parameters": schema])
        let request = ModelRequest(model: "fixture", instructions: "", input: [], tools: [tool], reasoning: .init(effort: "low"))
        let encoded = try JSONDecoder().decode(JSONValue.self, from: request.encoded())
        XCTAssertEqual(encoded["tools"].array.first, tool)
        XCTAssertEqual(encoded["tools"].array.first?["parameters"]["additionalProperties"], .bool(false))
        XCTAssertEqual(encoded["tools"].array.first?["parameters"]["properties"]["workFolder"]["type"], .string("string"))
    }

    func testFirstDeltaCarriesItsOwnItemPhase() throws {
        let body = Self.sse(
            #"{"type":"response.output_item.added","item":{"id":"comment","type":"message","phase":"commentary"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"answer","type":"message","phase":"final_answer"}}"#,
            #"{"type":"response.output_text.delta","item_id":"comment","delta":"Checking."}"#,
            #"{"type":"response.output_text.delta","item_id":"answer","delta":"Yes."}"#,
            #"{"type":"response.output_item.added","item":{"id":"future","type":"message","phase":"future_phase"}}"#,
            #"{"type":"response.output_text.delta","item_id":"future","delta":"Future."}"#,
            #"{"type":"response.output_text.delta","item_id":"unlabelled","delta":"Unlabelled."}"#,
            Self.completed
        )
        let expected: [ModelEvent] = [
            .textDelta(itemID: "comment", phase: .commentary, text: "Checking."),
            .textDelta(itemID: "answer", phase: .finalAnswer, text: "Yes."),
            .textDelta(itemID: "future", phase: .other("future_phase"), text: "Future."),
            .textDelta(itemID: "unlabelled", phase: .unspecified, text: "Unlabelled."),
            .finished(.init(inputTokens: 24, cachedInputTokens: 8, reasoningTokens: 2, outputTokens: 6))
        ]
        for size in [body.count, 7, 1] { XCTAssertEqual(try Self.parse(body, chunkSize: size), expected) }
    }

    func testRecordedTextCarriesFinalPhaseFromTheFirstDelta() throws {
        let events = try Self.recorded("text")
        var answer = "", messageID: String?
        for event in events {
            if case .textDelta(let id, let phase, let text) = event {
                XCTAssertEqual(phase, .finalAnswer)
                XCTAssertFalse(id.isEmpty)
                if let messageID { XCTAssertEqual(id, messageID) } else { messageID = id }
                answer += text
            }
            if case .item(.message(let text, let raw)) = event {
                XCTAssertEqual(raw["id"].string, messageID)
                XCTAssertEqual(raw["phase"].string, "final_answer")
                XCTAssertEqual(text, answer)
            }
            if case .item(.reasoning) = event { XCTFail("Text-only fixture contains reasoning") }
        }
        XCTAssertNotNil(messageID)
        XCTAssertEqual(answer, "Sky.")
        XCTAssertEqual(events.last, .finished(.init(inputTokens: 854, cachedInputTokens: 0, reasoningTokens: 0, outputTokens: 6)))
    }

    func testRecordedReasoningPreservesItemBeforeTheAnswer() throws {
        let events = try Self.recorded("reasoning")
        guard events.count == 5, case .item(.reasoning(let raw)) = events[1],
              case .textDelta(let id, let phase, let text) = events[2],
              case .item(.message(let answer, let message)) = events[3] else {
            return XCTFail("Recorded reasoning/answer order changed")
        }
        XCTAssertEqual(raw["encrypted_content"].string, "fixture-opaque")
        XCTAssertEqual(raw["type"].string, "reasoning")
        XCTAssertEqual(message["id"].string, id)
        XCTAssertEqual(phase, .finalAnswer)
        XCTAssertEqual(text, "157")
        XCTAssertEqual(answer, text)
        XCTAssertEqual(events.last, .finished(.init(inputTokens: 887, cachedInputTokens: 0, reasoningTokens: 131, outputTokens: 138)))
    }

    func testRecordedFunctionEmitsOneCompleteCall() throws {
        let events = try Self.recorded("function")
        guard events.count == 3, case .item(.functionCall(let id, let name, let arguments, let raw)) = events[1] else {
            return XCTFail("Expected one completed function call")
        }
        XCTAssertFalse(id.isEmpty)
        XCTAssertEqual(name, "benchmark_accept_word")
        XCTAssertEqual(arguments, #"{"word":"sky"}"#)
        XCTAssertEqual(raw["call_id"].string, id)
        XCTAssertEqual(raw["arguments"].string, arguments)
        XCTAssertEqual(events.last, .finished(.init(inputTokens: 973, cachedInputTokens: 0, reasoningTokens: 0, outputTokens: 20)))
    }

    private static func recorded(_ kind: String) throws -> [ModelEvent] {
        let url = TestPaths.fixture("model-recorded-\(kind).sse")
        let bytes = try Data(contentsOf: url)
        let events = try parse(bytes, chunkSize: bytes.count)
        XCTAssertEqual(try parse(bytes, chunkSize: 7), events)
        XCTAssertEqual(try parse(bytes, chunkSize: 1), events)
        return events
    }

    static let completed = #"{"type":"response.completed","response":{"usage":{"input_tokens":24,"input_tokens_details":{"cached_tokens":8},"output_tokens":6,"output_tokens_details":{"reasoning_tokens":2}}}}"#

    static func sse(_ events: String...) -> Data { Data(events.map { "data: \($0)\n\n" }.joined().utf8) }

    private static func parse(_ bytes: Data, chunkSize: Int) throws -> [ModelEvent] {
        var parser = ModelStreamParser()
        var events: [ModelEvent] = []
        for offset in stride(from: 0, to: bytes.count, by: chunkSize) {
            events += try parser.append(bytes[offset..<min(offset + chunkSize, bytes.count)])
        }
        try parser.end()
        return events
    }
}
