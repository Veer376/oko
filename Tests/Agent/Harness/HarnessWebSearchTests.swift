import Foundation
import Synchronization
import XCTest
@testable import Oko

@MainActor
final class HarnessWebSearchTests: XCTestCase {
    private final class Requests: Sendable { let values = Mutex<[JSONValue]>([]) }
    private let requests = Requests()
    private var posted: [JSONValue] { requests.values.withLock { $0 } }
    private let workspace = FileManager.default.temporaryDirectory

    private func reply(_ body: Data, keepOpen: Bool = false, onStop: (@Sendable () -> Void)? = nil) -> StubModelProtocol.Reply {
        .init(body: body, keepOpen: keepOpen, inspect: { [requests] request in
            do {
                let body = try XCTUnwrap(StubModelProtocol.postedBody(request))
                let value = try JSONDecoder().decode(JSONValue.self, from: body)
                requests.values.withLock { $0.append(value) }
            } catch { XCTFail("Invalid model request: \(error)") }
        }, onStop: onStop)
    }
    private func run(_ runtime: OkoAgentRuntime) async throws -> (text: String, threadID: String) {
        try await runtime.run(prompt: "Find sources", threadID: nil, scene: nil, workspace: workspace, onDelta: { _ in }, onWorking: {})
    }
    private func search(_ status: String = "completed", action: String = "search") -> JSONValue {
        .object(["type": .string("web_search_call"), "id": .string("ws_1"), "status": .string(status),
            "action": .object(["type": .string(action), "queries": .array([.string("fixture query")]), "url": .string("https://example.com/page")])])
    }
    private func annotation(_ url: String = "https://example.com/page", start: Int = 0, end: Int) -> JSONValue {
        .object(["type": .string("url_citation"), "url": .string(url), "title": .string("Fixture source"),
                 "start_index": .integer(start), "end_index": .integer(end)])
    }
    private func message(_ text: String, annotations: [JSONValue]) -> JSONValue {
        .object(["type": .string("message"), "id": .string("answer"), "role": .string("assistant"), "phase": .string("final_answer"),
            "content": .array([.object(["type": .string("output_text"), "text": .string(text), "annotations": .array(annotations)])])])
    }

    func testHostedSearchProjectsProgressAndCitationsWithoutLocalDispatchAndReplaysRawItems() async throws {
        let progress = ModelStreamParserTests.sse(
            #"{"type":"response.output_item.added","item":{"type":"web_search_call","id":"ws_1","status":"in_progress"}}"#,
            #"{"type":"response.web_search_call.searching","item_id":"ws_1"}"#,
            #"{"type":"response.web_search_call.completed","item_id":"ws_1"}"#)
        let answer = message("A source.", annotations: [annotation(end: 9)])
        let runtime = HarnessTestModel.runtime([reply(progress + HarnessCommandFrames.response([search(), answer])),
            reply(HarnessCommandFrames.response(answer: "Follow up"))])
        var rows: [AgentTimelineItem] = [], spoken = ""
        runtime.observeContent { event in
            if case .item(let turn, let value, let completed) = event,
               let row = AgentTimelineProjection.item(value, turnID: turn, completed: completed) { rows.append(row) }
        }
        let first = try await runtime.run(prompt: "Find sources", threadID: nil, scene: nil, workspace: workspace,
            onDelta: { spoken += $0 }, onWorking: {})
        XCTAssertEqual(posted.count, 1); XCTAssertEqual(spoken, "A source."); XCTAssertEqual(first.text, spoken)
        let activity = rows.filter { $0.tool?.family == "webSearch" }
        XCTAssertEqual(activity.map(\.status), ["inProgress", "inProgress", "inProgress", "completed"])
        XCTAssertEqual(Set(activity.map(\.id)).count, 1)
        XCTAssertEqual(activity.last?.toolPresentation.kind, .webSearch)
        XCTAssertEqual(activity.last?.toolPresentation.subtitle, "fixture query")
        XCTAssertEqual(rows.last?.displayText, "A source. [1](<https://example.com/page>)")
        _ = try await run(runtime)
        XCTAssertEqual(Array(posted[1]["input"].array.dropFirst(2).dropLast()), [search(), answer])
        XCTAssertFalse(posted[1]["input"].array.contains { $0["type"].string == "function_call_output" })
        XCTAssertEqual(posted[0]["tools"], .array(HarnessTools.definitions))
        XCTAssertEqual(HarnessTools.definitions.compactMap { $0["name"].string }, ["exec_command", "command_job", "view_image", "clipboard", "open"])
        let history = try await runtime.readHistory(threadID: first.threadID)
        XCTAssertEqual(history.first { $0.kind == .assistant }?.displayText, "A source. [1](<https://example.com/page>)")
    }

    func testSearchAndLocalCommandInOneResponseKeepHostedItemWithoutFabricatingItsResult() async throws {
        let f = try await CommandTestFixture.make()
        let call = HarnessCommandFrames.call("local", "printf checked")
        let runtime = HarnessTestModel.runtime([reply(HarnessCommandFrames.response([search(), call])),
            reply(HarnessCommandFrames.response(answer: "Done"))],
            commands: .init(workspace: f.work, environment: f.environment))
        _ = try await run(runtime)
        let input = posted[1]["input"].array
        XCTAssertEqual(Array(input.dropFirst(2).prefix(2)), [search(), call])
        XCTAssertEqual(input.filter { $0["type"].string == "function_call_output" }.map { $0["call_id"].string }, ["local"])
        XCTAssertTrue(input.last?["output"].string?.hasSuffix("checked") == true)
    }

    func testStopDuringSearchCancelsHTTPAndDoesNotSendContinuationOrReplayPartialSearch() async throws {
        let active = expectation(description: "search active"), stopped = expectation(description: "request cancelled")
        let progress = ModelStreamParserTests.sse(#"{"type":"response.web_search_call.searching","item_id":"ws_1"}"#)
        let runtime = HarnessTestModel.runtime([reply(progress, keepOpen: true, onStop: { stopped.fulfill() }),
            reply(HarnessCommandFrames.response(answer: "Recovered"))])
        var ended: [String] = []
        runtime.observeContent {
            if case .activity("webSearch") = $0 { active.fulfill() }
            if case .turnEnded(_, let status) = $0 { ended.append(status) }
        }
        let task = Task { try await self.run(runtime) }
        await fulfillment(of: [active], timeout: 3)
        runtime.stop()
        do { _ = try await task.value; XCTFail("Stop completed normally") }
        catch { XCTAssertEqual(error as? AgentError, .interrupted) }
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertEqual(posted.count, 1)
        _ = try await run(runtime)
        XCTAssertEqual(posted[1]["input"].array.count, 2)
        XCTAssertEqual(ended, ["interrupted", "completed"])
    }

    func testSearchRequiresAuthoritativeCompletionAndRejectsDuplicateOrMalformedItems() throws {
        var output = AgentTurnOutput(turnID: "turn")
        let progress = try ModelWebSearch(search("searching"))
        _ = try output.receive(.webSearchProgress(progress))
        XCTAssertThrowsError(try output.validateCompletion(previousCalls: []))
        XCTAssertThrowsError(try output.receive(.item(.webSearch(progress, raw: search("searching")))))
        let complete = try ModelWebSearch(search())
        _ = try output.receive(.item(.webSearch(complete, raw: search())))
        XCTAssertNoThrow(try output.validateCompletion(previousCalls: []))
        XCTAssertThrowsError(try output.receive(.item(.webSearch(complete, raw: search()))))
        var parser = ModelStreamParser()
        XCTAssertThrowsError(try parser.append(ModelStreamParserTests.sse(#"{"type":"response.web_search_call.searching"}"#)))
        for action in ["open_page", "find_in_page"] {
            let row = try XCTUnwrap(AgentTimelineProjection.item(ModelWebSearch(search("failed", action: action)).timelineItem, turnID: "turn"))
            XCTAssertEqual(row.status, "failed"); XCTAssertEqual(row.toolPresentation.kind, .webSearch)
            XCTAssertEqual(row.title, action == "open_page" ? "Reading a web page" : "Searching a web page")
        }
    }

    func testUnicodeCitationOffsetsAndSplitMarkersStayOutOfSpeech() throws {
        let full = "🌙 Moon.\u{E200}cite\u{E202}source\u{E201} Next."
        let end = "🌙 Moon.\u{E200}cite\u{E202}source\u{E201}".unicodeScalars.count
        let raw = message(full, annotations: [annotation(end: end)])
        var output = AgentTurnOutput(turnID: "turn"), speech = ""
        for chunk in ["🌙 Moon.\u{E200}ci", "te\u{E202}source", "\u{E201} Next."] {
            for event in try output.receive(.textDelta(itemID: "answer", phase: .finalAnswer, text: chunk)) {
                if case .text(let text) = event { speech += text }
            }
        }
        _ = try output.receive(.item(.message(text: full, raw: raw)))
        XCTAssertEqual(speech, "🌙 Moon. Next.")
        XCTAssertEqual(try output.finalAnswer(), speech)
        XCTAssertEqual(output.rows.last?.displayText, "🌙 Moon. [1](<https://example.com/page>) Next.")
        XCTAssertEqual(output.raw, [raw])
    }

    func testInvalidCitationLinksAreOmittedAndBadOffsetsUseVisibleSources() {
        let raw = message("Text", annotations: [annotation("javascript:alert(1)", end: 4), annotation("file:///tmp/secret", end: 4),
            annotation("https://user:pass@example.com", end: 4), annotation(end: 500)])
        XCTAssertEqual(ResponseCitations.display(raw), "Text\n\nSources: [1](<https://example.com/page>)")
        XCTAssertNil(ResponseCitations.display(message("Text", annotations: [annotation("file:///tmp/private", end: 4)])))
    }

    func testLiveHostedSearchAndCitations() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["OKO_HARNESS_WEB_SEARCH_LIVE"] == "1" else {
            throw XCTSkip("Use scripts/test-harness-commands.py --live --suite web-search for hosted search acceptance.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(environment["OKO_HARNESS_WEB_SEARCH_OUTPUT"]))
        var result: [String: JSONValue] = ["status": .string("running"), "mode": .string("live-openai-responses-web-search"),
            "endpoint": .string("https://api.openai.com/v1/responses")]
        func save() throws {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(JSONValue.object(result)).write(to: output.appendingPathComponent("results.json"), options: .atomic)
        }
        try save()
        let authorization = ChatGPTAuthorization()
        do {
            let model = try await authorization.modelSelection()
            result["model"] = .string(model.slug)
            let f = try await CommandTestFixture.make()
            let runtime = OkoAgentRuntime(client: ModelClient(authorizer: authorization), model: model.slug, effort: model.effort ?? "low",
                commands: .init(workspace: f.work, environment: f.environment), configuration: { _, _ in model })
            var speech = ""
            let work = Task {
                try await runtime.run(prompt: "Use web_search to find OpenAI's official Responses API web search documentation. Reply in one sentence with a citation to that documentation.",
                    threadID: nil, scene: nil, workspace: f.work, onDelta: { speech += $0 }, onWorking: {})
            }
            let deadline = Task { do { try await Task.sleep(for: .seconds(180)); work.cancel() } catch {} }
            defer { deadline.cancel() }
            let response: (text: String, threadID: String)
            do { response = try await work.value }
            catch { await runtime.shutdown(); throw error }
            await runtime.shutdown()
            let history = try await runtime.readHistory(threadID: response.threadID)
            let searches = history.filter { $0.tool?.family == "webSearch" }
            let display = history.last { $0.kind == .assistant }?.displayText ?? ""
            result["searches"] = .integer(searches.count)
            result["search_statuses"] = .array(searches.map { .string($0.status) })
            result["answer"] = .string(response.text)
            result["display"] = .string(display)
            let passed = searches.contains { $0.status == "completed" } && display.contains("](<https://") &&
                !speech.contains("\u{E200}") && speech == response.text
            result["status"] = .string(passed ? "passed" : "failed")
            XCTAssertTrue(passed, "Hosted search or its displayed citation was missing; see results.json.")
        } catch {
            result["status"] = .string(result["model"] == nil ? "blocked" : "failed")
            result["message"] = .string((error as? ChatGPTAuthError)?.localizedDescription ??
                (error as? AgentError)?.userMessage ?? "Live search validation could not finish.")
            XCTFail(result["message"]?.string ?? "Live search failed")
        }
        await authorization.shutdown()
        try save()
    }
}
