import Foundation
import XCTest
@testable import MacVoiceCompanion

private actor CodexTestEvents {
    var texts: [String] = []
    var threads: [String] = []
    var activities: [String] = []
    func record(_ event: CodexClientEvent) {
        switch event {
        case .text(let value): texts.append(value)
        case .thread(let value): threads.append(value)
        case .activity(let value): activities.append(value)
        }
    }
}

private actor CodexToolGate {
    var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    func hold() async { started = true; await withCheckedContinuation { waiter = $0 } }
    func release() { waiter?.resume(); waiter = nil }
}

final class CodexClientTests: XCTestCase {
    func testTurnCarriesActualLocalImageAndOriginalSceneMetadata() async throws {
        let client = CodexClient(settings: settings())
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10),
            bundleID: "test.app", application: "Editor", windowID: 12, title: "Original",
            bounds: CGRect(x: -800, y: 100, width: 800, height: 600))
        let scene = SceneSnapshot(id: UUID(), invokedAt: Date(), capturedAt: Date(), target: target,
            imageWidth: 1600, imageHeight: 1200, imagePath: "/private/tmp/original-scene.png")
        let result = try await client.run(prompt: "inspect-input", threadID: nil, scene: .captured(scene)) { _ in }
        let input = try JSONDecoder().decode([CodexJSON].self, from: Data(result.0.utf8))
        XCTAssertEqual(input.count, 3)
        XCTAssertEqual(input[0]["text"].string, "inspect-input")
        XCTAssertTrue(input[1]["text"].string?.contains(scene.id.uuidString) == true)
        XCTAssertEqual(input[2]["type"].string, "localImage")
        XCTAssertEqual(input[2]["path"].string, scene.imagePath)
        await client.close()
    }
    private func settings() -> CodexRuntimeSettings {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("codex-wire-test-\(UUID())")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/codex_app_server.py")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), fixture.path)
        return .init(home: base.appendingPathComponent("Codex"), scratch: base.appendingPathComponent("Scratch"),
                     executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [fixture.path])
    }

    func testBlockedProcessWriteIsObservableAndProcessIsReaped() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("blocked-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), transport = CodexTransport(diagnostics: store, writeDeadline: 0.05)
        var config = settings(); config.arguments.append("blocked-stdin")
        let generation = UUID()
        let stream = try await transport.open(config, generation: generation, context: store.context())
        _ = stream
        do {
            try await transport.send(.init(id: .integer(1), method: "fixture", params: .object(["fixture": .string(String(repeating: "x", count: 512_000))])), generation: generation)
            XCTFail("Expected blocked write failure")
        } catch { XCTAssertEqual(error as? CodexAgentError, .serverClosed) }
        await transport.close(generation: generation); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        XCTAssertTrue(rows.contains { $0.event == "processWriteBlocked" })
        XCTAssertTrue(rows.contains { $0.event == "processWriteTimedOut" && $0.details.outcome == .timedOut })
        XCTAssertTrue(rows.contains { $0.event == "processReaped" && $0.details.running == false })
    }

    func testRPCDiagnosticsRetainMethodCodeAndLocalCorrelation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rpc-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        let context = store.context(interaction: UUID())
        let client = CodexClient(settings: settings(), diagnostics: store)
        do { _ = try await client.run(prompt: "reject", threadID: nil, diagnosticContext: context) { _ in }; XCTFail("Expected rejection") }
        catch { XCTAssertTrue(error is CodexAgentError) }
        await client.close(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        let rejected = try XCTUnwrap(rows.first { $0.details.outcome == .rejected })
        XCTAssertEqual(rejected.details.method, .turnStart); XCTAssertEqual(rejected.details.code, -32602)
        XCTAssertEqual(rejected.context.interactionID, context.interactionID)
        XCTAssertNotNil(rejected.context.rpcID); XCTAssertNotNil(rejected.context.connectionID)
        XCTAssertNotNil(rejected.context.threadAlias)
        let text = String(decoding: try Data(contentsOf: root.appendingPathComponent("status.json")), as: UTF8.self)
        XCTAssertFalse(text.contains("fixture-thread")); XCTAssertFalse(text.contains("fixture invalid input"))
    }

    func testTimedOutRPCAndMalformedFrameRemainDiagnosable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("timeout-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        var config = settings(); config.arguments.append("stall-initialize")
        let client = CodexClient(settings: config, diagnostics: store, requestDeadline: 0.05)
        do { _ = try await client.configuration(); XCTFail("Expected timeout") }
        catch { XCTAssertEqual(error as? CodexAgentError, .timedOut) }
        await client.close(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        XCTAssertTrue(rows.contains { $0.details.method == .initialize && $0.details.outcome == .timedOut })
        let malformed = CodexClient(settings: settings(), diagnostics: store)
        do { _ = try await malformed.run(prompt: "malformed", threadID: nil) { _ in }; XCTFail("Expected parse failure") }
        catch { XCTAssertEqual(error as? CodexAgentError, .invalidResponse) }
        await malformed.close()
    }

    func testPersistentProcessAndAuthoritativeItemsWithCommentary() async throws {
        let config = settings(), client = CodexClient(settings: config), log = CodexTestEvents()
        let firstPID = try await client.configuration()["fixturePID"]
        let first = try await client.run(prompt: "mixed", threadID: nil) { await log.record($0) }
        XCTAssertEqual(first.0, "authoritative final")
        let second = try await client.run(prompt: "second", threadID: first.1) { await log.record($0) }
        XCTAssertEqual(second.0, "answer second")
        let secondPID = try await client.configuration()["fixturePID"]
        XCTAssertEqual(firstPID, secondPID)
        let texts = await log.texts, activities = await log.activities
        XCTAssertFalse(texts.contains("planning"))
        XCTAssertEqual(activities, ["commandExecution"])
        await client.close()
    }

    func testEarlyTerminalBeforeTurnAcknowledgement() async throws {
        let client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "early", threadID: nil) { _ in }
        XCTAssertEqual(result.0, "नमस्ते early completion")
        await client.close()
    }

    func testInterruptAndFollowUpRemainOnSameThread() async throws {
        let client = CodexClient(settings: settings()), log = CodexTestEvents()
        let beforePID = try await client.configuration()["fixturePID"]
        let running = Task { try await client.run(prompt: "hold", threadID: nil) { await log.record($0) } }
        for _ in 0..<200 {
            if !(await log.texts).isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await client.interrupt()
        do { _ = try await running.value; XCTFail("Expected interruption") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        let next = try await client.run(prompt: "follow-up", threadID: "fixture-thread") { _ in }
        XCTAssertEqual(next.1, "fixture-thread")
        let afterPID = try await client.configuration()["fixturePID"]
        XCTAssertEqual(beforePID, afterPID)
        await client.close()
    }

    func testDynamicHandlerDoesNotBlockOtherResponses() async throws {
        let gate = CodexToolGate()
        let tool = CodexDynamicTool(name: "fixture", description: "Fixture", inputSchema: .object([:])) { argument in
            XCTAssertEqual(argument["value"], .integer(42))
            await gate.hold()
            return .array([.object(["type": .string("inputText"), "text": .string("fixture result")])])
        }
        let client = CodexClient(settings: settings(), tools: [tool]), log = CodexTestEvents()
        let running = Task { try await client.run(prompt: "tool", threadID: nil) { await log.record($0) } }
        for _ in 0..<200 {
            if await gate.started { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let handlerStarted = await gate.started
        XCTAssertTrue(handlerStarted)
        _ = try await client.configuration()
        await gate.release()
        let finished = try await running.value
        XCTAssertEqual(finished.0, "tool response received")
        await client.close()
    }

    func testUnknownStringIDRequestGetsErrorAndTurnCanFinish() async throws {
        let client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "unknown", threadID: nil) { _ in }
        XCTAssertEqual(result.0, "tool response received")
        await client.close()
    }

    func testWrongTurnCannotContaminateAnswer() async throws {
        let client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "wrong-turn", threadID: nil) { _ in }
        XCTAssertEqual(result.0, "current text")
        await client.close()
    }

    func testEOFUnblocksTurnAndNextConnectionWorks() async throws {
        let client = CodexClient(settings: settings())
        do { _ = try await client.run(prompt: "eof", threadID: nil) { _ in }; XCTFail("Expected EOF") }
        catch { XCTAssertEqual(error as? CodexAgentError, .serverClosed) }
        let result = try await client.run(prompt: "next", threadID: "fixture-thread") { _ in }
        XCTAssertEqual(result.0, "answer next")
        await client.close()
    }

    func testCancelledPreparationDoesNotLeaveProcessInUse() async throws {
        let client = CodexClient(settings: settings())
        let task = Task { try await client.run(prompt: "hold", threadID: nil) { _ in } }
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch {}
        let next = try await client.run(prompt: "next", threadID: nil) { _ in }
        XCTAssertEqual(next.0, "answer next")
        await client.close()
    }

    func testMissingThreadIsNotSilentlyReplaced() async throws {
        let client = CodexClient(settings: settings())
        do { _ = try await client.run(prompt: "next", threadID: "missing-thread") { _ in }; XCTFail("Expected failure") } catch {}
        await client.close()
    }

    func testRuntimeVersionMismatchIsRejected() async throws {
        var config = settings(); config.expectedVersion = "0.157.01"
        let client = CodexClient(settings: config)
        do { _ = try await client.configuration(); XCTFail("Expected a version failure") }
        catch { guard case .turnFailed = error as? CodexAgentError else { return XCTFail("Unexpected error: \(error)") } }
        await client.close()
    }

    func testLateStopForFinishedRunCannotInterruptNewRun() async throws {
        let client = CodexClient(settings: settings()), log = CodexTestEvents()
        let oldID = UUID(), newID = UUID()
        _ = try await client.run(prompt: "old", threadID: nil, runID: oldID) { _ in }
        let running = Task { try await client.run(prompt: "hold", threadID: "fixture-thread", runID: newID) { await log.record($0) } }
        for _ in 0..<200 {
            if !(await log.texts).isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await client.interrupt(runID: oldID)
        await client.forceInterrupt(runID: oldID)
        let configuration = try await client.configuration()
        XCTAssertEqual(configuration["activeTurn"].string, "turn-2")
        await client.interrupt(runID: newID)
        do { _ = try await running.value; XCTFail("Expected interruption") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        await client.close()
    }

    func testStopDeliveredBeforeRunDoesNotStartProcess() async throws {
        let config = settings(), client = CodexClient(settings: config)
        let id = UUID()
        await client.interrupt(runID: id)
        do { _ = try await client.run(prompt: "hold", threadID: nil, runID: id) { _ in }; XCTFail("Expected cancellation") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.home.path))
        let next = try await client.run(prompt: "next", threadID: nil) { _ in }
        XCTAssertEqual(next.0, "answer next")
        await client.close()
    }

    func testOwnedConfigurationPreservesExistingContentsAndRejectsUserHome() throws {
        let config = settings()
        try config.prepare()
        let file = config.home.appendingPathComponent("config.toml")
        let generated = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(generated.contains("danger-full-access"))
        XCTAssertTrue(generated.contains("approval_policy = \"never\""))
        try Data("model = \"custom\"\n".utf8).write(to: file)
        try config.prepare()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "model = \"custom\"\n")
        var unsafe = config
        unsafe.home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        XCTAssertThrowsError(try unsafe.prepare())
        XCTAssertNil(config.environment["OPENAI_API_KEY"])
        XCTAssertEqual(config.environment["CODEX_HOME"], config.home.path)
    }

    func testInstalledCodexLoadsOnlyAppOwnedDefaultsWithoutAnAgentTurn() async throws {
        guard let binary = CodexAppServer.executable() else { throw XCTSkip("No installed Codex executable") }
        var config = settings(); config.executable = binary
        config.arguments = ["app-server", "--listen", "stdio://"]
        let client = CodexClient(settings: config)
        do {
            let response = try await client.configuration()
            XCTAssertEqual(response["config"]["model"].string, "gpt-6-luna")
            XCTAssertEqual(response["config"]["approval_policy"].string, "never")
            XCTAssertEqual(response["config"]["sandbox_mode"].string, "danger-full-access")
            await client.close()
        } catch { await client.close(); throw error }
        // Configuration only: no account login, model turn, or native tool call.
    }
}
