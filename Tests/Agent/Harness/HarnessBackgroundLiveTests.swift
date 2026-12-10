import Darwin
import Foundation
import XCTest
@testable import Oko

/// TEST_RUNNER_OKO_BACKGROUND_LIVE=1 and TEST_RUNNER_OKO_BACKGROUND_LIVE_OUTPUT=<folder>
/// pass the opt-in and report destination through xcodebuild to the test host.
@MainActor
final class HarnessBackgroundLiveTests: XCTestCase {
    func testSignedInBackgroundCommandsAndWakeAnswers() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_BACKGROUND_LIVE"] == "1" else { throw XCTSkip("Opt-in signed-in background command test.") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_BACKGROUND_LIVE_OUTPUT"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let authorization = ChatGPTAuthorization()
        addTeardownBlock { await authorization.shutdown() }
        let model = try await authorization.modelSelection()
        var samples: [String: [JSONValue]] = [:]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func record(_ name: String, _ entry: JSONValue) throws {
            samples[name, default: []].append(entry)
            let report: JSONValue = .object(["model": .string(model.slug), "effort": .string(model.effort ?? "low"),
                                             "cases": .object(samples.mapValues(JSONValue.array))])
            try encoder.encode(report).write(to: output.appendingPathComponent("live.json"), options: .atomic)
        }

        for name in ["explicit", "server", "failure", "foreground"] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-background-live-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let settings = AgentRuntimeSettings(home: root.appendingPathComponent("home"), scratch: root.appendingPathComponent("work"))
            try settings.prepare()
            let history = ConversationStore(root: root.appendingPathComponent("history"))
            let runtime = OkoAgentRuntime.makeDefault(settings: settings, authorizer: authorization, historyStore: history,
                                                     configuration: { _, _ in model }, memory: nil)
            let jobs = try XCTUnwrap(runtime.backgroundCommands)
            let failure: Error?
            do {
                try await exercise(name, runtime: runtime, jobs: jobs, history: history, settings: settings) { try record(name, $0) }
                failure = nil
            } catch { failure = error }
            await jobs.shutdown()
            await runtime.shutdown()
            if let failure {
                XCTFail("\(name): \(failure)")
                try record(name, .object(["error": .string(failure.localizedDescription)]))
            }
        }
    }

    private func exercise(_ name: String, runtime: OkoAgentRuntime, jobs: BackgroundCommands, history: ConversationStore,
                          settings: AgentRuntimeSettings, record: (JSONValue) throws -> Void) async throws {
        let chat = AgentConversation(runtimeHome: settings.home.path, workspace: settings.scratch.path)
        _ = try await runtime.prepare(conversation: chat)
        let start = ContinuousClock.now
        var historyOffset = 0
        var endTimes: [Int] = []
        func ms() -> Int { Int((ContinuousClock.now - start) / .milliseconds(1)) }
        jobs.onEnded = { endTimes.append(ms()) }

        // Durable model call + call ID → actual arguments/result; observed row → timing on the same clock as each wake.
        @MainActor func turn(_ prompt: String, label: String) async throws -> [JSONValue] {
            let started = ms()
            var firstDelta: Int?, startTimes: [String: Int] = [:], finishTimes: [String: Int] = [:]
            runtime.observeContent { event in
                guard case .item(_, let row, let complete) = event, let id = row["id"].string else { return }
                if complete { finishTimes[id] = ms() } else { startTimes[id] = ms() }
            }
            var answer = "", failure: Error?
            do {
                answer = try await runtime.run(prompt: prompt, threadID: nil, scene: nil, workspace: settings.scratch,
                    onDelta: { _ in if firstDelta == nil { firstDelta = ms() } }, onWorking: {}).text
            } catch { failure = error }
            let finished = ms()
            let stored = (try? await history.load(conversationID: chat.id))?.history.stored ?? []
            let items = stored.dropFirst(historyOffset)
            historyOffset = stored.count
            let calls = items.filter { $0["type"].string == "function_call" }.map { call -> JSONValue in
                let id = call["call_id"].string ?? ""
                let raw = call["arguments"].string ?? ""
                let args = (try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))) ?? .string(raw)
                let result = items.first { $0["type"].string == "function_call_output" && $0["call_id"].string == id }
                return .object(["id": .string(id), "tool": call["name"], "arguments": args, "output": result?["output"] ?? .null,
                    "started_ms": startTimes[id].map(JSONValue.integer) ?? .null, "finished_ms": finishTimes[id].map(JSONValue.integer) ?? .null])
            }
            try record(.object(["turn": .string(label), "prompt": .string(prompt), "answer": .string(answer),
                "calls": .array(calls), "started_ms": .integer(started), "first_delta_ms": firstDelta.map(JSONValue.integer) ?? .null,
                "finished_ms": .integer(finished), "on_ended_ms": .array(endTimes.map(JSONValue.integer)),
                "error": failure.map { .string($0.localizedDescription) } ?? .null]))
            if let failure { throw failure }
            return calls
        }

        let prompt: String
        var server: URL?
        switch name {
        case "explicit": prompt = "Run `sleep 6; echo all done` in the background and tell me when it finishes."
        case "server":
            let address = "http://127.0.0.1:\(try Self.freePort())/"
            server = URL(string: address)
            try "Oko server fixture".write(to: settings.scratch.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            prompt = "Start a static web server for \(settings.scratch.path) at \(address) so I can browse the folder."
        case "failure":
            let script = settings.scratch.appendingPathComponent("check.sh")
            try "echo 'fixture build error' >&2\nexit 3\n".write(to: script, atomically: true, encoding: .utf8)
            prompt = "Run `sh check.sh` in the background and tell me how it ends."
        default: prompt = "What's today's date? Use the shell."
        }
        let calls = try await turn(prompt, label: "request")
        let shell = calls.filter { $0["tool"].string == "exec_command" }
        XCTAssertFalse(shell.isEmpty, name)
        if name == "foreground" {
            XCTAssertFalse(shell.contains { $0["arguments"]["background"] == .bool(true) })
            XCTAssertNil(jobs.job(1, in: chat.id))
            return
        }
        XCTAssertTrue(shell.contains { $0["arguments"]["background"] == .bool(true) }, name)
        if let server {
            let responding = await servesFixture(server)
            XCTAssertTrue(responding)
            let check = try await turn("Is the server still running?", label: "read")
            XCTAssertTrue(check.contains { $0["tool"].string == "command_job" && $0["arguments"]["stop"] != .bool(true) })
            let stop = try await turn("Stop the server.", label: "stop")
            XCTAssertTrue(stop.contains { $0["tool"].string == "command_job" && $0["arguments"]["stop"] == .bool(true) })
            let stopped = try XCTUnwrap(jobs.job(1, in: chat.id))
            XCTAssertEqual(stopped.status, .stopped)
            XCTAssertTrue(stopped.reported); XCTAssertTrue(endTimes.isEmpty)
            guard stopped.status == .stopped else { return }
            // Production reports an agent stop in its tool reply. Replay its envelope only for this model sample.
            let replay = try XCTUnwrap(HostEventEnvelope.commandFinished([stopped]))
            _ = try await turn(replay.renderedMessage, label: "stopped-envelope-replay")
            return
        }
        let deadline = ContinuousClock.now + .seconds(25)
        while jobs.job(1, in: chat.id)?.status == .running, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let batch = jobs.unreported(in: chat.id)
        let job = try XCTUnwrap(batch.first)
        XCTAssertEqual(job.exitCode, name == "failure" ? 3 : 0)
        XCTAssertTrue(job.outputTail.contains(name == "failure" ? "fixture build error" : "all done"))
        let event = try XCTUnwrap(HostEventEnvelope.commandFinished(batch))
        let wakeCalls = try await turn(event.renderedMessage, label: "wake")
        jobs.markReported(batch.map(\.id))
        XCTAssertFalse(wakeCalls.contains { $0["tool"].string == "command_job" })
    }

    private func servesFixture(_ url: URL) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1)
            if let (data, _) = try? await URLSession.shared.data(for: request),
               String(decoding: data, as: UTF8.self) == "Oko server fixture" { return true }
            try? await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        return false
    }

    private static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.ENOTSOCK) }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        try withUnsafeMutablePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                guard Darwin.bind(fd, $0, length) == 0, getsockname(fd, $0, &length) == 0 else { throw POSIXError(.EADDRNOTAVAIL) }
            }
        }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}
