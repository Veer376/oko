import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Opt-in signed Driver observation through the production Swift host lane.
/// The caller owns a running disposable fixture; this test never launches or
/// changes it and does not replace the installed Companion configuration.
@MainActor
final class ComputerUseUpstreamRuntimeSmokeTests: XCTestCase {
    func testUpstreamObservationPersistenceHostStopAndRecovery() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["COMPANION_UPSTREAM_NATIVE_E2E"] == "1" else {
            throw XCTSkip("Set COMPANION_UPSTREAM_NATIVE_E2E=1 after authorizing the signed native fixture trial")
        }
        let node = try XCTUnwrap(env["COMPANION_CUA_TEST_NODE"], "Supply the explicit Node executable")
        let server = try XCTUnwrap(env["COMPANION_CUA_TEST_SERVER"], "Supply the built Companion MCP server")
        let socket = try XCTUnwrap(env["COMPANION_CUA_UPSTREAM_SOCKET"], "Supply the dedicated envelope-enabled Driver socket")
        guard socket.hasPrefix("/") else { throw ComputerUseFailure.invalidResponse }
        let pid = try XCTUnwrap(env["COMPANION_UPSTREAM_FIXTURE_PID"].flatMap(Int.init))
        let window = try XCTUnwrap(env["COMPANION_UPSTREAM_FIXTURE_WINDOW"].flatMap(Int.init))
        XCTAssertGreaterThan(pid, 0)
        XCTAssertGreaterThan(window, 0)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("computer-use-upstream-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = env["COMPANION_CUA_UPSTREAM_EXECUTABLE"] ?? "/Applications/CuaDriver.app/Contents/MacOS/cua-driver"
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
        let bridge = ComputerUseBridge(configuration: configuration)
        let run = ComputerUseRun(id: UUID())
        func call(_ owner: ComputerUseRun, _ code: String) async throws -> CodexJSON {
            try await bridge.execute("js", arguments: .object(["code": .string(code)]),
                                     context: .init(runID: owner.id, threadID: "upstream-native-smoke", turnID: owner.id.uuidString))
        }
        func hasText(_ output: CodexJSON, _ text: String) -> Bool {
            output.array.contains { $0["type"] == .string("inputText") && $0["text"].string == text }
        }
        do {
            try await bridge.begin(run, policy: .init())
            let bound = try await call(run, "var upstreamFixtureApp=await cua.getApp({pid:\(pid),windowId:\(window)});var upstreamPersisted={value:41};nodeRepl.write('upstream-bound');")
            XCTAssertTrue(hasText(bound, "upstream-bound"))
            let observed = try await call(run, "var upstreamState=await upstreamFixtureApp.getAXState({emit:false,disableDiffing:true});if(!upstreamState.includes('Fixture text'))throw new Error('Expected disposable fixture accessibility label');nodeRepl.write('upstream-persisted:'+(upstreamPersisted.value+1));")
            XCTAssertTrue(hasText(observed, "upstream-persisted:42"))
            let captured = try await call(run, "await upstreamFixtureApp.getAXStateAndScreenshot({disableDiffing:true});")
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

            let next = ComputerUseRun(id: UUID())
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
                starts += data.split(separator: 10).compactMap { try? JSONDecoder().decode(CodexJSON.self, from: Data($0)) }
                    .filter { $0["event"].string == "execution_start" }.count
            }
            if starts >= expected { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Expected the pending cell to be admitted before host Stop")
        throw ComputerUseFailure.timedOut
    }
}
