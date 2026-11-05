import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Opt-in real desktop test. Never use the installed Companion's profile, driver
/// socket, desktop lease, defaults or fixture. A separate signed XCTest host is
/// required; the fixture publishes a window-state oracle outside the backend.
@MainActor
final class P5SignedDesktopAcceptanceTests: XCTestCase {
    private struct Window: Decodable {
        let windowId: Int
        let clicks: Int
        let key: Bool
    }
    private struct Fixture: Decodable {
        let pid: Int
        let windows: [Window]
        let blocked: Bool
        let active: Bool
        let lastCommand: String
    }

    private func read(_ directory: URL) throws -> Fixture {
        try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: directory.appendingPathComponent("state.json")))
    }
    private func until(_ directory: URL, _ description: String, _ matches: (Fixture) -> Bool) async throws -> Fixture {
        for _ in 0..<300 {
            if let state = try? read(directory), matches(state) { return state }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("P5 independent fixture oracle timeout: \(description)")
        throw ComputerUseFailure.timedOut
    }
    private func code(_ bridge: ComputerUseBridge, run: ComputerUseRun, _ text: String) async throws -> CodexJSON {
        try await bridge.execute("js", arguments: .object(["code": .string(text), "timeout_ms": .integer(8000)]),
                                 context: .init(runID: run.id, threadID: "p5-signed-g2", turnID: "isolated-acceptance"))
    }
    private func visibleText(_ result: CodexJSON) -> String {
        result.array.compactMap { $0["text"].string }.joined(separator: "\n")
    }
    private func fixtureCommand(_ directory: URL, action: String, extra: [String: Any] = [:]) async throws -> Fixture {
        let id = UUID().uuidString
        let command = extra.merging(["id": id, "action": action, "window": 0]) { _, next in next }
        try JSONSerialization.data(withJSONObject: command).write(to: directory.appendingPathComponent("command.json"), options: .atomic)
        return try await until(directory, "command \(action)") { $0.lastCommand == id }
    }
    private func nativeStarts(_ root: URL) -> Int {
        let dir = root.appendingPathComponent("diagnostics")
        guard let runs = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return 0 }
        var count = 0
        for run in runs.prefix(8) {
            let file = run.appendingPathComponent("events.jsonl")
            guard let bytes = try? Data(contentsOf: file), bytes.count <= 2 * 1024 * 1024 else { continue }
            for line in bytes.split(separator: 10) {
                guard let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
                if row["event"] as? String == "native_start" { count += 1 }
            }
        }
        return count
    }

    func testSignedP5BridgeWithIndependentNativeFixtureAndRecovery() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["COMPANION_P5_SIGNED_G2"] == "1" else {
            throw XCTSkip("Opt-in signed P5 fixture gate is disabled")
        }
        // Test host identity must never alias the user's live installed app.
        XCTAssertEqual(Bundle.main.bundleIdentifier, "dev.macvoicecompanion.p5acceptance")
        guard Bundle.main.bundleIdentifier == "dev.macvoicecompanion.p5acceptance",
              let rootPath = env["COMPANION_P5_G2_INSTALL_ROOT"],
              let oraclePath = env["COMPANION_P5_G2_ORACLE"],
              let expectedRelease = env["COMPANION_P5_G2_RELEASE"] else {
            XCTFail("Missing isolated signed host or P5 profile arguments")
            return
        }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        let oracle = URL(fileURLWithPath: oraclePath, isDirectory: true)
        let profileURL = root.appendingPathComponent("upstream/connection.json")
        let profile = try JSONSerialization.jsonObject(with: Data(contentsOf: profileURL)) as? [String: Any]
        XCTAssertEqual(profile?["release"] as? String, expectedRelease)
        XCTAssertEqual(profile?["selectedApps"] as? [String], ["dev.macvoicecompanion.computeruse.fixture"])
        XCTAssertNotNil(profile?["upstreamSocket"] as? String)
        let original = try read(oracle)
        XCTAssertEqual(original.windows.count >= 2, true)
        _ = try await fixtureCommand(oracle, action: "focus")
        _ = try await until(oracle, "fixture key target") { $0.active && $0.windows[0].key }

        let configuration = ComputerUseInstallation.configuration(root: root, environment: env)
        let bridge = ComputerUseBridge(configuration: configuration)
        defer { Task { try? await bridge.shutdown() } }
        guard let nativeHome = profile?["home"] as? String else { XCTFail("P5 private native home unavailable"); return }
        let nativeHomeURL = URL(fileURLWithPath: nativeHome, isDirectory: true)
        let policy = ComputerControlPolicy(foregroundAllowed: true, visualGroundingEnabled: true, enabled: true)
        let run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: policy)
        let target = original.windows[0].windowId
        let bind = "var p5Target=await cua.getApp({pid:\(original.pid),windowId:\(target)});nodeRepl.write('bound')"
        let bound = try await code(bridge, run: run, bind)
        XCTAssertTrue(visibleText(bound).contains("bound"))
        let click = "var p5AX=await p5Target.getAXState({emit:false,disableDiffing:true});var p5Row=p5AX.split('\\n').find(r=>r.includes('Count click A'));var p5Index=Number(/\\[(\\d+)\\]/.exec(p5Row)?.[1]);if(!Number.isSafeInteger(p5Index))throw Error('Missing fixture click');await p5Target.click(p5Index);nodeRepl.write('clicked')"
        let clickedResult = try await code(bridge, run: run, click)
        XCTAssertTrue(visibleText(clickedResult).contains("clicked"))
        let clicked = try await until(oracle, "exact target click") { $0.windows[0].clicks == original.windows[0].clicks + 1 }
        XCTAssertEqual(clicked.windows[1].clicks, original.windows[1].clicks)
        let image = try await code(bridge, run: run,
            "var p5Screenshot=await p5Target.getScreenshot({emit:false});if(p5Screenshot[0]!==137||p5Screenshot[1]!==80)throw Error('Screenshot PNG absent');nodeRepl.write('screenshot-verified');nodeRepl.emitImage(p5Screenshot)")
        XCTAssertTrue(visibleText(image).contains("screenshot-verified"))
        XCTAssertTrue(image.array.contains {
            $0["type"].string == "inputImage" &&
                $0["imageUrl"].string?.hasPrefix("data:image/png;base64,") == true
        }, "Screenshot bytes must traverse the native provider, JavaScript IPC and Swift bridge as an image")

        // Force an actual native operation in-flight and confirm the Swift
        // bridge's Stop/retirement prevents the next input from being applied.
        _ = try await fixtureCommand(oracle, action: "block", extra: ["durationMs": 2200])
        _ = try await until(oracle, "target stalled") { $0.blocked }
        let beforeStop = try read(oracle)
        let nativeBefore = nativeStarts(nativeHomeURL)
        let active = Task { try await code(bridge, run: run, "await p5Target.click(p5Index);await p5Target.click(p5Index)") }
        for _ in 0..<125 {
            if nativeStarts(nativeHomeURL) > nativeBefore { break }
            try await Task.sleep(for: .milliseconds(12))
        }
        XCTAssertGreaterThan(nativeStarts(nativeHomeURL), nativeBefore, "Stop must follow verified native admission")
        try await bridge.end(run, reason: "stop")
        do { _ = try await active.value; XCTFail("Stopped cell returned success") }
        catch { /* Expected retired or stopped tool */ }
        let afterStop = try await until(oracle, "native cleanup") { !$0.blocked }
        XCTAssertLessThanOrEqual(afterStop.windows[0].clicks, beforeStop.windows[0].clicks + 1)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(try read(oracle).windows[0].clicks, afterStop.windows[0].clicks)
        XCTAssertEqual(try read(oracle).windows[1].clicks, original.windows[1].clicks)

        let recovery = ComputerUseRun(id: UUID())
        try await bridge.begin(recovery, policy: policy)
        let rebound = try await code(bridge, run: recovery, bind)
        XCTAssertTrue(visibleText(rebound).contains("bound"))
        let recoveredClick = try await code(bridge, run: recovery, click)
        XCTAssertTrue(visibleText(recoveredClick).contains("clicked"))
        let final = try await until(oracle, "fresh-run recovery") { $0.windows[0].clicks == afterStop.windows[0].clicks + 1 }
        XCTAssertEqual(final.windows[1].clicks, original.windows[1].clicks)
        try await bridge.end(recovery, reason: "turn_end")
        try await bridge.shutdown()
        print("P5_SIGNED_G2_PASS release=\(expectedRelease) exactClick=1 screenshot=1 stop=confirmed recovery=1 siblingClicks=0")
    }
}
