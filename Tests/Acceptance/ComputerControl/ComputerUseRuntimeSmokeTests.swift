import Foundation
import XCTest
@testable import Oko

/// Explicit opt-in for the separately built runtime. Uses JavaScript only;
/// helper paths are inert placeholders and no browser provider is configured.
@MainActor
final class LegacyComputerUseRuntimeSmokeTests: XCTestCase {
    func testRealRuntimePersistenceHostStopAndFreshRun() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let node = env["COMPANION_CUA_TEST_NODE"], let server = env["COMPANION_CUA_TEST_SERVER"] else {
            throw XCTSkip("Supply explicit built-runtime and Node paths for the JavaScript-only wire smoke test")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("computer-use-runtime-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = ComputerUseConfiguration(executable: URL(fileURLWithPath: node), arguments: [server], environment: [
            "PATH": "/usr/bin:/bin", "HOME": root.path,
            "COMPANION_CUA_BINARY": "/unused/native", "COMPANION_CUA_APP": "/unused.app", "COMPANION_CUA_HOME": root.path])
        let bridge = LegacyComputerUseBridge(configuration: configuration), run = LegacyComputerUseRun(id: UUID())
        func call(_ run: LegacyComputerUseRun, _ code: String) async throws -> JSONValue {
            try await bridge.execute("js", arguments: .object(["code": .string(code)]),
                                     context: .init(runID: run.id, threadID: "smoke", turnID: "turn"))
        }
        try await bridge.begin(run, policy: .init())
        _ = try await call(run, "var persisted=41; nodeRepl.write(persisted)")
        let value = try await call(run, "nodeRepl.write(persisted+1)")
        XCTAssertEqual(value.array.first?["text"].string, "42")
        let pending = Task { try await call(run, "await new Promise(()=>{}); nodeRepl.write('late')") }
        // Observe runtime admission rather than guessing a startup sleep. This
        // does not claim native input or application effects occurred.
        var admitted = false
        for _ in 0..<300 {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent("diagnostics"), includingPropertiesForKeys: nil)
            var starts = 0
            while let path = files?.nextObject() as? URL {
                if path.lastPathComponent == "events.jsonl", let data = try? Data(contentsOf: path) {
                    starts += data.split(separator: 10).compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0)) }
                        .filter { $0["event"].string == "execution_start" }.count
                }
            }
            if starts >= 3 { admitted = true; break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(admitted, "Third cell must be admitted before Stop")
        run.revoke()
        try await bridge.end(run, reason: "stop")
        do { _ = try await pending.value; XCTFail("Retired cell published output") } catch { }
        let next = LegacyComputerUseRun(id: UUID())
        try await bridge.begin(next, policy: .init())
        let result = try await call(next, "nodeRepl.write(typeof persisted)")
        XCTAssertEqual(result.array.first?["text"].string, "undefined")
        do { _ = try await call(run, "nodeRepl.write('obsolete')"); XCTFail("Old run renewed") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
        try await bridge.end(next)
        try await bridge.shutdown()
    }
}
