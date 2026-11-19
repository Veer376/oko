import Foundation
import XCTest
@testable import Oko

/// Opt-in signed Driver observation through the production Swift host lane.
/// The caller owns a running disposable fixture; this test never launches or
/// changes it and does not replace the installed Oko configuration.
@MainActor
final class ComputerUseUpstreamRuntimeSmokeTests: XCTestCase {
    /// Production Swift host lane + real evaluator only. No native or browser
    /// operation is requested and no installed configuration is replaced.
    func testWarmJavaScriptRuntimeRetiresBindingsBetweenTurns() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["COMPANION_WARM_JS_RUNTIME_SMOKE"] == "1" else {
            throw XCTSkip("Set COMPANION_WARM_JS_RUNTIME_SMOKE=1 for the JavaScript-only process trial")
        }
        let node = try XCTUnwrap(env["COMPANION_CUA_TEST_NODE"])
        let server = try XCTUnwrap(env["COMPANION_CUA_TEST_SERVER"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("computer-use-warm-js-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = DiagnosticStore(directory: root.appendingPathComponent("app-diagnostics"))
        let configuration = ComputerUseConfiguration(executable: URL(fileURLWithPath: node), arguments: [server], environment: [
            "PATH": "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "TMPDIR": NSTemporaryDirectory(), "COMPANION_CUA_HOME": root.path,
            "COMPANION_CUA_NATIVE_PROVIDER": "upstream",
            "COMPANION_CUA_UPSTREAM_EXECUTABLE": "/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local",
        ], requestTimeout: .seconds(45), profileURL: env["COMPANION_CUA_TEST_PROFILE"].map { URL(fileURLWithPath: $0) })
        let bridge = LegacyComputerUseBridge(configuration: configuration)
        let first = LegacyComputerUseRun(id: UUID()), second = LegacyComputerUseRun(id: UUID())
        func call(_ owner: LegacyComputerUseRun, _ code: String) async throws -> JSONValue {
            var trace = diagnostics.context(interaction: UUID()); trace.runID = owner.id
            return try await bridge.execute("js", arguments: .object(["code": .string(code)]),
                context: .init(runID: owner.id, threadID: "warm-js-smoke", turnID: owner.id.uuidString,
                               diagnosticContext: trace, diagnostics: diagnostics))
        }
        func hasText(_ output: JSONValue, _ text: String) -> Bool {
            output.array.contains { $0["type"] == .string("inputText") && $0["text"].string == text }
        }
        do {
            try await bridge.register(first, policy: .init())
            let initialized = try await call(first, "var warmValue=41;nodeRepl.write(warmValue+1)")
            XCTAssertTrue(hasText(initialized, "42"))
            let persisted = try await call(first, "nodeRepl.write(warmValue+1)")
            XCTAssertTrue(hasText(persisted, "42"))
            try await bridge.end(first)
            try await bridge.register(second, policy: .init())
            let cleared = try await call(second, "nodeRepl.write(typeof warmValue)")
            XCTAssertTrue(hasText(cleared, "undefined"))
            do { _ = try await call(first, "nodeRepl.write('obsolete')"); XCTFail("Old run acquired the warm transport") }
            catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
            let pending = Task { try await call(second, "await new Promise(()=>{});nodeRepl.write('late')") }
            try await waitForExecutionCount(4, in: root)
            second.revoke(); try await bridge.end(second, reason: "stop")
            do { _ = try await pending.value; XCTFail("Retired evaluator published output") } catch { }
            try await bridge.disconnect()
            await diagnostics.flush()
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("app-diagnostics"), includingPropertiesForKeys: nil)
            let rows = try files.filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
            XCTAssertEqual(rows.filter { $0.event == "computerUseMCPReady" }.count, 1, "Both turns must use one MCP process")
            XCTAssertEqual(rows.filter { $0.event == "computerUseHostBeginAcknowledged" }.count, 2)
            try await bridge.shutdown()
        } catch {
            try? await bridge.shutdown()
            throw error
        }
    }

    func testUpstreamObservationPersistenceHostStopAndRecovery() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["COMPANION_UPSTREAM_NATIVE_E2E"] == "1" else {
            throw XCTSkip("Set COMPANION_UPSTREAM_NATIVE_E2E=1 after authorizing the signed native fixture trial")
        }
        let node = try XCTUnwrap(env["COMPANION_CUA_TEST_NODE"], "Supply the explicit Node executable")
        let server = try XCTUnwrap(env["COMPANION_CUA_TEST_SERVER"], "Supply the built Oko MCP server")
        let socket = try XCTUnwrap(env["COMPANION_CUA_UPSTREAM_SOCKET"], "Supply the dedicated envelope-enabled Driver socket")
        guard socket.hasPrefix("/") else { throw ComputerUseFailure.invalidResponse }
        let pid = try XCTUnwrap(env["COMPANION_UPSTREAM_FIXTURE_PID"].flatMap(Int.init))
        let window = try XCTUnwrap(env["COMPANION_UPSTREAM_FIXTURE_WINDOW"].flatMap(Int.init))
        XCTAssertGreaterThan(pid, 0)
        XCTAssertGreaterThan(window, 0)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("computer-use-upstream-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = env["COMPANION_CUA_UPSTREAM_EXECUTABLE"] ?? "/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local"
        let configuration = ComputerUseConfiguration(
            executable: URL(fileURLWithPath: node), arguments: [server], environment: [
                "PATH": "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "TMPDIR": NSTemporaryDirectory(),
                "COMPANION_CUA_HOME": root.path,
                "COMPANION_CUA_NATIVE_PROVIDER": "upstream",
                "COMPANION_CUA_UPSTREAM_EXECUTABLE": executable,
                "COMPANION_CUA_UPSTREAM_SOCKET": socket,
                "CUA_DRIVER_MCP_ENVELOPES": "1",
                "DO_NOT_TRACK": "1",
                "CUA_DRIVER_RS_TELEMETRY_ENABLED": "0",
                "CUA_DRIVER_RS_UPDATE_CHECK": "false",
            ], requestTimeout: .seconds(45))
        let bridge = LegacyComputerUseBridge(configuration: configuration)
        let run = LegacyComputerUseRun(id: UUID())
        func call(_ owner: LegacyComputerUseRun, _ code: String) async throws -> JSONValue {
            try await bridge.execute("js", arguments: .object(["code": .string(code)]),
                                     context: .init(runID: owner.id, threadID: "upstream-native-smoke", turnID: owner.id.uuidString))
        }
        func hasText(_ output: JSONValue, _ text: String) -> Bool {
            output.array.contains { $0["type"] == .string("inputText") && $0["text"].string == text }
        }
        do {
            try await bridge.begin(run, policy: .init())
            let bound = try await call(run, "var upstreamFixtureApp=await cua.getApp({pid:\(pid),windowId:\(window)});var upstreamPersisted={value:41};nodeRepl.write('upstream-bound');")
            XCTAssertTrue(hasText(bound, "upstream-bound"))
            let observed = try await call(run, "var upstreamState=await upstreamFixtureApp.getAXState({emit:false});if(!upstreamState.elements.some(e=>e.label?.startsWith('Fixture text')))throw new Error('Expected disposable fixture accessibility label');nodeRepl.write('upstream-persisted:'+(upstreamPersisted.value+1));")
            XCTAssertTrue(hasText(observed, "upstream-persisted:42"))
            let captured = try await call(run, "await upstreamFixtureApp.getAXStateAndScreenshot({});")
            let imageURL = try XCTUnwrap(captured.array.first { $0["type"] == .string("inputImage") }?["imageUrl"].string)
            let encoded = try XCTUnwrap(imageURL.split(separator: ",", maxSplits: 1).last)
            let image = try XCTUnwrap(Data(base64Encoded: String(encoded)))
            XCTAssertGreaterThan(image.count, 64, "A native observation must return actual image bytes")
            XCTAssertTrue(imageURL.hasPrefix("data:image/"))

            let pending = Task { try await call(run, "await new Promise(()=>{});nodeRepl.write('upstream-late-output');") }
            // Prove the fourth cell was admitted before invoking the actual
            // inherited host Stop path. No native mutation is scheduled here.
            try await waitForExecutionCount(4, in: root)
            run.revoke()
            try await bridge.end(run, reason: "stop")
            do { _ = try await pending.value; XCTFail("A retired cell returned output") }
            catch { }

            let next = LegacyComputerUseRun(id: UUID())
            try await bridge.begin(next, policy: .init())
            let cleared = try await call(next, "nodeRepl.write(typeof upstreamPersisted+':'+typeof upstreamFixtureApp)")
            XCTAssertTrue(hasText(cleared, "undefined:undefined"))
            let fresh = try await call(next, "var freshFixture=await cua.getApp({pid:\(pid),windowId:\(window)});await freshFixture.getAXState({emit:false});nodeRepl.write('upstream-recovered');")
            XCTAssertTrue(hasText(fresh, "upstream-recovered"))
            do { _ = try await call(run, "nodeRepl.write('obsolete-owner')"); XCTFail("An old accepted run regained authority") }
            catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
            try await bridge.end(next)
            try await bridge.shutdown()
        } catch {
            try? await bridge.shutdown()
            throw error
        }
    }

    private func waitForExecutionCount(_ expected: Int, in root: URL) async throws {
        for _ in 0..<500 {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent("diagnostics"), includingPropertiesForKeys: nil)
            var starts = 0
            while let path = files?.nextObject() as? URL {
                guard path.lastPathComponent == "events.jsonl", let data = try? Data(contentsOf: path) else { continue }
                starts += data.split(separator: 10).compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0)) }
                    .filter { $0["event"].string == "execution_start" }.count
            }
            if starts >= expected { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Expected the pending cell to be admitted before host Stop")
        throw ComputerUseFailure.timedOut
    }
}
