import Darwin
import Foundation
import Synchronization
import XCTest
@testable import Oko

enum HarnessCommandFrames {
    static func call(_ id: String, _ command: String, extra: [String: JSONValue] = [:]) -> JSONValue {
        var args = extra; args["cmd"] = .string(command)
        return function(id, name: "exec_command", arguments: String(decoding: try! JSONEncoder().encode(JSONValue.object(args)), as: UTF8.self))
    }
    static func function(_ id: String, name: String, arguments: String) -> JSONValue {
        .object(["id": .string("fc_" + id), "type": .string("function_call"), "status": .string("completed"),
                 "call_id": .string(id), "name": .string(name), "arguments": .string(arguments)])
    }
    static func response(_ items: [JSONValue] = [], answer: String? = nil, complete: Bool = true) -> Data {
        var items = items
        if let answer {
            items.append(.object(["id": .string("msg_" + UUID().uuidString), "type": .string("message"),
                "role": .string("assistant"), "phase": .string("final_answer"),
                "content": .array([.object(["type": .string("output_text"), "text": .string(answer)])])]))
        }
        var frames = items.map { JSONValue.object(["type": .string("response.output_item.done"), "item": $0]) }
        if complete { frames.append(.object(["type": .string("response.completed"), "response": .object(["status": .string("completed")])])) }
        return frames.reduce(into: Data()) { result, frame in
            result.append(Data("data: ".utf8)); result.append(try! JSONEncoder().encode(frame)); result.append(Data("\n\n".utf8))
        }
    }
}

@MainActor
final class HarnessCommandTests: XCTestCase {
    private final class Requests: Sendable { let values = Mutex<[JSONValue]>([]) }
    private let requests = Requests()
    private var posted: [JSONValue] { requests.values.withLock { $0 } }

    private func reply(_ data: Data, keepOpen: Bool = false, onStop: (@Sendable () -> Void)? = nil) -> StubModelProtocol.Reply {
        .init(body: data, keepOpen: keepOpen, inspect: { [requests] request in
            do {
                let value = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(StubModelProtocol.postedBody(request)))
                requests.values.withLock { $0.append(value) }
            } catch { XCTFail("Invalid request: \(error)") }
        }, onStop: onStop)
    }
    private func runtime(_ f: CommandTestFixture, _ replies: [StubModelProtocol.Reply]) -> OkoAgentRuntime {
        HarnessTestModel.runtime(replies, commands: .init(workspace: f.work, policy: f.policy, environment: f.environment))
    }
    private func run(_ runtime: OkoAgentRuntime, _ f: CommandTestFixture, prompt: String = "Work") async throws -> String {
        try await runtime.run(prompt: prompt, threadID: nil, scene: nil, workspace: f.work, onDelta: { _ in }, onWorking: {}).text
    }
    private func results(_ request: JSONValue) -> [JSONValue] { request["input"].array.filter { $0["type"].string == "function_call_output" } }

    func testNetworkRecoveryAfterACommandDoesNotExecuteItAgainAndRecordsRetries() async throws {
        let f = try await CommandTestFixture.make()
        let store = DiagnosticStore(directory: f.root.appendingPathComponent("RetryDiagnostics"))
        var offline = reply(Data()); offline.networkError = .notConnectedToInternet
        let runtime = HarnessTestModel.runtime([
            reply(HarnessCommandFrames.response([HarnessCommandFrames.call("once", "printf x >> count")])),
            offline, reply(HarnessCommandFrames.response(answer: "Recovered."))],
            commands: .init(workspace: f.work, policy: f.policy, environment: f.environment), diagnostics: store,
            retry: .init(delays: [.milliseconds(1)]))
        let answer = try await run(runtime, f)
        XCTAssertEqual(answer, "Recovered.")
        XCTAssertEqual(try String(contentsOf: f.work.appendingPathComponent("count"), encoding: .utf8), "x")
        XCTAssertEqual(posted.count, 3)
        XCTAssertEqual(posted[1], posted[2], "Retry resends the saved tool result rather than rerunning the command")
        await runtime.shutdown(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
        let retry = try XCTUnwrap(records.first { $0.event == "harnessModelRetry" })
        XCTAssertEqual(retry.details.code, -1009); XCTAssertEqual(retry.details.durationMS, 1)
        XCTAssertEqual(retry.details.modelCall?.retries, 1)
        let calls = records.filter { $0.event == "harnessModelCall" }.sorted { $0.sequence < $1.sequence }
        XCTAssertEqual(calls.map { $0.details.modelCall?.retries }, [0, 1])
        let turn = try XCTUnwrap(records.first { $0.event == "turnSummary" })
        XCTAssertEqual(turn.details.outcome, .completed); XCTAssertEqual(turn.details.turn?.retries, 1)
        XCTAssertEqual(turn.details.turn?.errors, 0)
    }

    func testCommandThenAnswerKeepsRawReasoningStableToolsAndSpeechIsolation() async throws {
        let f = try await CommandTestFixture.make()
        let reasoning: JSONValue = .object(["type": .string("reasoning"), "id": .string("r"), "encrypted_content": .string("opaque")])
        let call = HarnessCommandFrames.call("one", "printf command-only; printf stderr-only >&2", extra: ["description": .string("Checking command output")])
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([reasoning, call])), reply(HarnessCommandFrames.response(answer: "Done."))])
        var events: [AgentClientEvent] = [], speech = ""
        runtime.observeContent { events.append($0) }
        let result = try await runtime.run(prompt: "Work", threadID: nil, scene: nil, workspace: f.work,
            onDelta: { speech += $0 }, onWorking: {})
        XCTAssertEqual(result.text, "Done."); XCTAssertEqual(speech, "Done.")
        XCTAssertEqual(posted.count, 2)
        for key in ["instructions", "tools", "model", "reasoning", "prompt_cache_key", "parallel_tool_calls"] { XCTAssertEqual(posted[0][key], posted[1][key]) }
        XCTAssertEqual(posted[0]["tools"], .array(HarnessTools.definitions))
        XCTAssertEqual(posted[0]["parallel_tool_calls"], .bool(false))
        XCTAssertEqual(Array(posted[1]["input"].array.dropFirst(2).prefix(2)), [reasoning, call])
        let output = try XCTUnwrap(results(posted[1]).first)
        XCTAssertEqual(output["call_id"].string, "one")
        XCTAssertTrue(output["output"].string?.contains("command-only") == true)
        XCTAssertTrue(output["output"].string?.contains("stderr-only") == true)
        let rows = try await runtime.readHistory(threadID: result.threadID)
        let command = try XCTUnwrap(rows.first { $0.kind == .tool })
        XCTAssertEqual(command.status, "completed"); XCTAssertEqual(command.tool?.exitCode, 0)
        XCTAssertEqual(command.tool?.cwd, f.work.path)
        XCTAssertEqual(command.toolPresentation.title, "Checking command output")
        XCTAssertEqual(command.toolActivityTitle, "Checking command output")
        XCTAssertNil(command.toolPresentation.subtitle)
        XCTAssertTrue(command.toolDetailText.contains("printf command-only; printf stderr-only >&2"))
        XCTAssertEqual(events.filter { if case .turnStarted = $0 { true } else { false } }.count, 1)
        XCTAssertEqual(events.filter { if case .turnEnded = $0 { true } else { false } }.count, 1)
    }

    func testZshRunsWithoutUserStartupAndWritesVerifiedArtifact() async throws {
        let f = try await CommandTestFixture.make()
        let scratch = try f.directory("work/Scratch with spaces")
        let settings = AgentRuntimeSettings(home: f.root.appendingPathComponent("Harness"), scratch: scratch)
        var environment = CommandSandboxPolicy.environment(settings: settings)
        environment["SHELL"] = "/bin/zsh"
        environment["HOME"] = scratch.path
        try "printf 'unexpected startup output\\n' >&2\n".write(
            to: scratch.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
        let write = """
        cat > demo.html <<'HTML' && test -s demo.html && cat demo.html && printf 'command stderr\\n' >&2
        <p>fixture</p>
        HTML
        """
        let denied = "printf fixture > ../../outside/denied.html && printf verified"
        let commands = HarnessCommandTool(workspace: scratch, policy: .standard(settings: settings, userHome: scratch),
                                          environment: environment)
        let runtime = HarnessTestModel.runtime([
            reply(HarnessCommandFrames.response([HarnessCommandFrames.call("write", write), HarnessCommandFrames.call("denied", denied)])),
            reply(HarnessCommandFrames.response(answer: "Done."))], commands: commands)
        let result = try await runtime.run(prompt: "Write a fixture", threadID: nil, scene: nil, workspace: scratch,
                                           onDelta: { _ in }, onWorking: {})
        let artifact = scratch.appendingPathComponent("demo.html")
        XCTAssertEqual(try String(contentsOf: artifact, encoding: .utf8), "<p>fixture</p>\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.outside.appendingPathComponent("denied.html").path))
        let rows = try await runtime.readHistory(threadID: result.threadID).filter { $0.kind == .tool }
        XCTAssertEqual(rows.map(\.status), ["completed", "failed"])
        let check = try XCTUnwrap(rows.last?.tool?.exitCode)
        XCTAssertNotEqual(check, 0)
        let continuation = try XCTUnwrap(posted.last)
        let outputs = results(continuation).compactMap { $0["output"].string }
        XCTAssertEqual(outputs.count, 2)
        XCTAssertTrue(outputs.first?.contains("<p>fixture</p>") == true)
        XCTAssertTrue(outputs.first?.contains("command stderr") == true)
        XCTAssertFalse(outputs.contains { $0.contains("unexpected startup output") })
        XCTAssertFalse(outputs.last?.contains("verified") == true)
    }

    func testCommandTitleFallbackTracksStatusWithoutChangingExecutionOrIcon() async throws {
        let f = try await CommandTestFixture.make()
        let tool = HarnessCommandTool(workspace: f.work, policy: f.policy, environment: f.environment)
        func call(_ title: JSONValue?) throws -> HarnessFunctionCall {
            var args: [String: JSONValue] = ["cmd": .string("printf actual-command")]
            if let title { args["description"] = title }
            return .init(id: "label", name: "exec_command",
                arguments: String(decoding: try JSONEncoder().encode(JSONValue.object(args)), as: UTF8.self))
        }
        let original = try tool.prepare(call(nil))
        let titled = try tool.prepare(call(.string("Comparing documents")))
        XCTAssertEqual(titled.request.arguments, original.request.arguments)
        XCTAssertEqual(titled.request.workingDirectory, original.request.workingDirectory)
        XCTAssertEqual(titled.resources, original.resources)
        let missingTitles: [JSONValue?] = [nil, .string(""), .string("   ")]
        for title in missingTitles {
            let invocation = try call(title)
            let prepared = try tool.prepare(invocation)
            var row = try XCTUnwrap(AgentTimelineProjection.item(tool.item(call: invocation, prepared: prepared, outcome: nil), turnID: "turn", completed: false))
            XCTAssertEqual(row.toolPresentation.title, f.work.lastPathComponent + " · Running")
            XCTAssertNil(row.toolPresentation.subtitle)
            let projection = IslandConversationProjection(items: [row], turns: [.init(id: "turn")])
            XCTAssertEqual(projection.work.first?.symbol, "terminal")
            XCTAssertEqual(projection.work.first?.title, row.toolPresentation.title)
            for (status, label) in [("completed", "Completed"), ("failed", "Failed"), ("interrupted", "Stopped")] {
                row.status = status
                XCTAssertEqual(row.toolPresentation.title, f.work.lastPathComponent + " · " + label)
            }
            XCTAssertTrue(row.toolDetailText.contains("printf actual-command"))
        }
        for invalid in [JSONValue.integer(7), .string("line\nbreak"), .string(String(repeating: "x", count: 181))] {
            XCTAssertThrowsError(try tool.prepare(call(invalid)))
        }
    }

    func testSequentialBatchAndMultipleRoundsNeverReplaySideEffects() async throws {
        let f = try await CommandTestFixture.make()
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([
            HarnessCommandFrames.call("a", "printf a >> count"), HarnessCommandFrames.call("b", "printf b >> count; cat count")])),
            reply(HarnessCommandFrames.response([HarnessCommandFrames.call("c", "printf c >> count; cat count")])),
            reply(HarnessCommandFrames.response(answer: "Finished")), reply(HarnessCommandFrames.response(answer: "Remembered"))])
        let first = try await run(runtime, f)
        XCTAssertEqual(first, "Finished")
        XCTAssertEqual(try String(contentsOf: f.work.appendingPathComponent("count"), encoding: .utf8), "abc")
        XCTAssertTrue(results(posted[1])[1]["output"].string?.hasSuffix("ab") == true)
        let next = try await run(runtime, f, prompt: "Follow up")
        XCTAssertEqual(next, "Remembered")
        XCTAssertEqual(results(posted[3]).map { $0["call_id"].string }, ["a", "b", "c"])
        XCTAssertEqual(try String(contentsOf: f.work.appendingPathComponent("count"), encoding: .utf8), "abc")
    }

    func testBadArgumentsUnknownToolsAndNonzeroExitProduceResults() async throws {
        let f = try await CommandTestFixture.make()
        let calls = [HarnessCommandFrames.function("a", name: "exec_command", arguments: "{"),
            HarnessCommandFrames.function("b", name: "missing_tool", arguments: "{}"),
            HarnessCommandFrames.call("c", "touch forbidden", extra: ["sandbox_permissions": .string("require_escalated")]),
            HarnessCommandFrames.call("d", "printf failed; exit 37")]
        let runtime = runtime(f, [reply(HarnessCommandFrames.response(calls)), reply(HarnessCommandFrames.response(answer: "Reported failures"))])
        _ = try await run(runtime, f)
        let outputs = results(posted[1]).compactMap { $0["output"].string }
        XCTAssertEqual(outputs.count, 4)
        XCTAssertTrue(outputs[0].contains("JSON object")); XCTAssertTrue(outputs[1].contains("Unsupported tool"))
        XCTAssertTrue(outputs[2].contains("Unsupported exec_command")); XCTAssertTrue(outputs[3].contains("code 37"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("forbidden").path))
    }

    func testIncompleteAndDuplicateCallBatchesNeverExecute() async throws {
        let f = try await CommandTestFixture.make()
        let call = HarnessCommandFrames.call("same", "printf x >> marker")
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([call], complete: false)),
            reply(HarnessCommandFrames.response([call, call])), reply(HarnessCommandFrames.response(answer: "Recovered"))])
        for _ in 0..<2 {
            do { _ = try await run(runtime, f); XCTFail("Malformed batch accepted") } catch {}
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("marker").path))
        _ = try await run(runtime, f)
        XCTAssertEqual(posted.map { $0["input"].array.count }, [2, 2, 2])
    }

    func testReusedCallIDAndFailedContinuationKeepEarlierCommandCheckpoint() async throws {
        let f = try await CommandTestFixture.make()
        let call = HarnessCommandFrames.call("same", "printf x >> marker")
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([call])), reply(HarnessCommandFrames.response([call])),
            reply(HarnessCommandFrames.response(answer: "Recovered"))])
        do { _ = try await run(runtime, f); XCTFail("Duplicate accepted") } catch {}
        XCTAssertEqual(try String(contentsOf: f.work.appendingPathComponent("marker"), encoding: .utf8), "x")
        _ = try await run(runtime, f)
        XCTAssertEqual(results(posted[2]).count, 1)
        XCTAssertEqual(posted[2]["input"].array.filter { $0["type"].string == "function_call" }.count, 1)
    }

    func testHTTPFailureAfterCommandPreservesResultWithoutRetryingMutation() async throws {
        let f = try await CommandTestFixture.make()
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([HarnessCommandFrames.call("once", "printf x >> count")])),
            .init(status: 503), reply(HarnessCommandFrames.response(answer: "Recovered"))])
        do { _ = try await run(runtime, f); XCTFail("HTTP failure hidden") }
        catch { XCTAssertTrue((error as? AgentError)?.userMessage.contains("503") == true) }
        _ = try await run(runtime, f)
        XCTAssertEqual(results(posted[1]).map { $0["call_id"].string }, ["once"])
        XCTAssertEqual(try String(contentsOf: f.work.appendingPathComponent("count"), encoding: .utf8), "x")
    }

    func testToolContinuationReusesImageAfterItsFileIsRemoved() async throws {
        let f = try await CommandTestFixture.make()
        let path = f.work.appendingPathComponent("image.png")
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j8xkAAAAASUVORK5CYII="))
        try png.write(to: path)
        let attachment = AgentAttachment(id: UUID(), name: "image", path: path.path, kind: .image, createdAt: Date())
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([HarnessCommandFrames.call("remove", "rm image.png")])),
            reply(HarnessCommandFrames.response(answer: "Done"))])
        _ = try await runtime.run(prompt: "Remove the attached fixture", threadID: nil, scene: nil,
            attachments: [attachment], workspace: f.work, onDelta: { _ in }, onWorking: {})
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        XCTAssertEqual(posted[0]["input"].array.dropFirst().first, posted[1]["input"].array.dropFirst().first)
        XCTAssertTrue(posted[1]["input"].array.dropFirst().first?["content"].array.contains { $0["image_url"].string == "data:image/png;base64," + png.base64EncodedString() } == true)
    }

    func testStopDuringCommandClosesBatchAndNextTurnRemembersPartialOutput() async throws {
        let f = try await CommandTestFixture.make()
        let calls = [HarnessCommandFrames.call("running", "echo ready > ready; printf partial; sleep 60"),
            HarnessCommandFrames.call("pending", "touch must-not-run")]
        let runtime = runtime(f, [reply(HarnessCommandFrames.response(calls)), reply(HarnessCommandFrames.response(answer: "Recovered"))])
        let task = Task { try await self.run(runtime, f) }; defer { task.cancel() }
        _ = try await f.waitForFile(f.work.appendingPathComponent("ready"))
        runtime.stop()
        do { _ = try await task.value; XCTFail("Stop completed normally") }
        catch { XCTAssertEqual(error as? AgentError, .interrupted) }
        XCTAssertEqual(posted.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("must-not-run").path))
        _ = try await run(runtime, f)
        let outputs = results(posted[1]).compactMap { $0["output"].string }
        XCTAssertEqual(outputs.count, 2); XCTAssertTrue(outputs[0].contains("partial")); XCTAssertTrue(outputs[0].contains("aborted by user"))
        XCTAssertTrue(outputs[1].contains("not executed"))
    }

    func testStopBetweenCommandsPreventsSecondAndDoesNotHideFirstSuccess() async throws {
        let f = try await CommandTestFixture.make()
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([
            HarnessCommandFrames.call("first", "touch first"), HarnessCommandFrames.call("second", "touch second")])),
            reply(HarnessCommandFrames.response(answer: "Recovery"))])
        runtime.observeContent { event in
            if case .item(_, let value, true) = event, value["id"].string == "first" { runtime.stop() }
        }
        do { _ = try await run(runtime, f); XCTFail("Stop completed normally") } catch {}
        _ = try await run(runtime, f)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("first").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("second").path))
        XCTAssertTrue(results(posted[1])[0]["output"].string?.contains("code 0") == true)
        XCTAssertTrue(results(posted[1])[1]["output"].string?.contains("interrupted") == true)
    }

    func testStopDuringContinuationCancelsHTTPAndPreservesExecutedCommand() async throws {
        let f = try await CommandTestFixture.make()
        let received = expectation(description: "answer delta"), cancelled = expectation(description: "cancelled request")
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([HarnessCommandFrames.call("executed", "touch marker")])),
            reply(ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"old","delta":"Partial"}"#), keepOpen: true, onStop: { cancelled.fulfill() }),
            reply(HarnessCommandFrames.response(answer: "Recovered"))])
        let task = Task { try await runtime.run(prompt: "Work", threadID: nil, scene: nil, workspace: f.work,
            onDelta: { _ in received.fulfill() }, onWorking: {}) }
        await fulfillment(of: [received], timeout: 5)
        runtime.stop()
        do { _ = try await task.value; XCTFail("Stopped stream completed") } catch {}
        await fulfillment(of: [cancelled], timeout: 3)
        _ = try await run(runtime, f)
        XCTAssertEqual(results(posted[2]).count, 1)
        XCTAssertFalse(posted[2]["input"].array.contains { $0["id"].string == "old" })
    }

    func testTimeoutAndTruncationReachModelAndCommandRows() async throws {
        let f = try await CommandTestFixture.make()
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([
            HarnessCommandFrames.call("timeout", "printf before; sleep 60", extra: ["timeout_ms": .integer(200)]),
            HarnessCommandFrames.call("output", "./probe flood 20000", extra: ["max_output_tokens": .integer(20)])])),
            reply(HarnessCommandFrames.response(answer: "Done"))])
        _ = try await run(runtime, f)
        let outputs = results(posted[1]).compactMap { $0["output"].string }
        XCTAssertTrue(outputs[0].contains("timed out")); XCTAssertTrue(outputs[0].contains("before"))
        XCTAssertFalse(outputs[0].contains("exited with code"))
        XCTAssertTrue(outputs[1].contains("HEAD")); XCTAssertTrue(outputs[1].contains("TAIL"))
        XCTAssertTrue(outputs[1].contains("truncated")); XCTAssertLessThan(outputs[1].utf8.count, 400)
    }

    func testWorkdirNeverGrantsAccessAndRelativeWorkdirUsesScratch() async throws {
        let f = try await CommandTestFixture.make()
        _ = try f.directory("work/nested")
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([
            HarnessCommandFrames.call("inside", "touch allowed", extra: ["workdir": .string("nested")]),
            HarnessCommandFrames.call("outside", "touch denied", extra: ["workdir": .string(f.outside.path)])])),
            reply(HarnessCommandFrames.response(answer: "Done"))])
        _ = try await run(runtime, f)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("nested/allowed").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.outside.appendingPathComponent("denied").path))
        XCTAssertFalse(results(posted[1])[1]["output"].string?.contains("exited with code 0") == true)
    }

    func testCallLimitClosesOutstandingCallsAndNextTurnCanContinue() async throws {
        let f = try await CommandTestFixture.make()
        let calls = (0..<34).map { HarnessCommandFrames.call("call-\($0)", "printf x >> count") }
        let runtime = runtime(f, [reply(HarnessCommandFrames.response(calls)), reply(HarnessCommandFrames.response(answer: "Recovered"))])
        do { _ = try await run(runtime, f); XCTFail("Limit ignored") }
        catch { XCTAssertTrue((error as? AgentError)?.userMessage.contains("limit") == true) }
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(try Data(contentsOf: f.work.appendingPathComponent("count")).count, 32)
        _ = try await run(runtime, f)
        XCTAssertEqual(results(posted[1]).count, 34)
        XCTAssertTrue(results(posted[1])[33]["output"].string?.contains("not executed") == true)
    }

    func testShutdownDuringCommandThenResetAndNewChatRemainUsable() async throws {
        let f = try await CommandTestFixture.make()
        let runtime = runtime(f, [reply(HarnessCommandFrames.response([HarnessCommandFrames.call("old", "echo ready > ready; sleep 60")])),
            reply(HarnessCommandFrames.response([HarnessCommandFrames.call("new", "touch new")])), reply(HarnessCommandFrames.response(answer: "Done"))])
        let task = Task { try await self.run(runtime, f) }; defer { task.cancel() }
        _ = try await f.waitForFile(f.work.appendingPathComponent("ready"))
        await runtime.shutdown()
        do { _ = try await task.value; XCTFail("Shutdown ignored") } catch {}
        _ = try await runtime.prepare(conversation: .init(runtimeHome: "fixture", workspace: f.work.path))
        _ = try await run(runtime, f)
        XCTAssertEqual(posted[1]["input"].array.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("new").path))
    }

    func testSchemaValidationBoundsAndUnknownExitRemainTruthful() async throws {
        let f = try await CommandTestFixture.make()
        let tool = HarnessCommandTool(workspace: f.work, policy: f.policy, environment: f.environment)
        let invalid: [[String: JSONValue]] = [["timeout_ms": .integer(0)], ["timeout_ms": .integer(120001)],
            ["timeout_ms": .number(1.5)], ["max_output_tokens": .integer(-1)], ["shell": .string("sh")], ["login": .bool(false)]]
        for extra in invalid {
            let item = HarnessCommandFrames.call("bad", "touch bad", extra: extra)
            XCTAssertThrowsError(try tool.prepare(.init(id: "bad", name: "exec_command", arguments: item["arguments"].string!)))
        }
        let outcome = HarnessCommandOutput(result: .empty(.statusUnavailable), tokens: 100, timeoutMS: 10)
        func offline(_ end: CommandResult.End, network: Bool) -> Bool {
            HarnessCommandOutput(result: .empty(end), tokens: 100, timeoutMS: 10, networkAllowed: network).text.contains("Internet is off for commands")
        }
        XCTAssertTrue(offline(.exited(6), network: false), "A failure while the Internet is off says so")
        XCTAssertFalse(offline(.exited(6), network: true)); XCTAssertFalse(offline(.exited(0), network: false))
        XCTAssertFalse(outcome.cleanupConfirmed); XCTAssertNil(outcome.exitCode)
        XCTAssertFalse(outcome.text.contains("exited with code"))
        XCTAssertEqual(HarnessCommandOutput.truncate("é🙂tail", bytes: 4).contains("�"), false)
        let properties = HarnessCommandTool.definition["parameters"]["properties"]
        guard case .object(let fields) = properties else { return XCTFail("Missing schema") }
        XCTAssertEqual(Set(fields.keys), ["cmd", "description", "workdir", "timeout_ms", "max_output_tokens", "resources"])
    }
}
