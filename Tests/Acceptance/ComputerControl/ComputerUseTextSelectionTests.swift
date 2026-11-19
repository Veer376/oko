import Foundation
import XCTest
@testable import Oko

/// Opt-in production dynamic-tool → MCP → Driver → AppKit fixture trial.
/// The caller owns the disposable fixture and dedicated Driver daemon.
@MainActor
final class ComputerUseTextSelectionTests: XCTestCase {
    func testSelectionEffectsPersistenceStopAndRecovery() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["COMPANION_UPSTREAM_NATIVE_E2E"] == "1",
              let fixture = env["COMPANION_UPSTREAM_SELECTION_DIR"] else {
            throw XCTSkip("Requires the authorized Cua AppKit selection fixture and dedicated Driver")
        }
        let node = try XCTUnwrap(env["COMPANION_CUA_TEST_NODE"])
        let server = try XCTUnwrap(env["COMPANION_CUA_TEST_SERVER"])
        let driver = try XCTUnwrap(env["COMPANION_CUA_UPSTREAM_EXECUTABLE"])
        let socket = try XCTUnwrap(env["COMPANION_CUA_UPSTREAM_SOCKET"])
        let stateURL = URL(fileURLWithPath: fixture).appendingPathComponent("state.json")
        func state() throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: stateURL)) }
        func integer(_ value: JSONValue) throws -> Int {
            let result: Int? = if case .integer(let number) = value { number } else { nil }
            return try XCTUnwrap(result)
        }
        let initial = try state()
        let pid = try integer(initial["pid"])
        let window = try integer(initial["primary_window"])
        let seed = try XCTUnwrap(initial["primary"]["value"].string)
        let match = (seed as NSString).range(of: "world")
        XCTAssertNotEqual(match.location, NSNotFound)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("companion-selection-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = LegacyComputerUseBridge(configuration: .init(
            executable: URL(fileURLWithPath: node), arguments: [server], environment: [
                "PATH": "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "TMPDIR": NSTemporaryDirectory(), "COMPANION_CUA_HOME": root.path,
                "COMPANION_CUA_NATIVE_PROVIDER": "upstream",
                "COMPANION_CUA_UPSTREAM_EXECUTABLE": driver,
                "COMPANION_CUA_UPSTREAM_SOCKET": socket,
                "CUA_DRIVER_MCP_ENVELOPES": "1",
            ], requestTimeout: .seconds(45)))
        let tool = try XCTUnwrap(bridge.tools.first { $0.name == "cua_repl_js" })
        func call(_ run: LegacyComputerUseRun, _ code: String) async throws -> JSONValue {
            try await tool.invoke(.object(["code": .string(code)]),
                .init(runID: run.id, threadID: "selection-fixture", turnID: run.id.uuidString))
        }
        func bind(_ run: LegacyComputerUseRun) async throws {
            _ = try await call(run, #"var editor = await cua.getApp({pid:\#(pid),windowId:\#(window)});var rows=(await editor.getAXState({emit:false})).elements.filter(e=>(e.identifier==='selection-editor'||e.label==='selection-editor') && e.element_token);if(rows.length!==1)throw Error('Missing selection fixture');var editorIndex=rows[0].element_token;"#)
        }
        let run = LegacyComputerUseRun(id: UUID())
        do {
            try await bridge.begin(run, policy: .init())
            try await bind(run)
            var times: [Double] = []
            // Ten exploratory trials followed by thirty final trials on the
            // same candidate. These measure scripted execution, not reasoning.
            for trial in 0..<40 {
                for kind in ["text", "cursor_before", "cursor_after"] {
                    let start = ContinuousClock.now
                    _ = try await call(run, "await editor.selectText(editorIndex,'world',{selection_type:'\(kind)'});")
                    let elapsed = start.duration(to: .now)
                    if trial >= 10 { times.append(Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15) }
                    let expected: JSONValue = .object([
                        "location": .integer(kind == "cursor_after" ? match.location + match.length : match.location),
                        "length": .integer(kind == "text" ? match.length : 0),
                    ])
                    var observed = try state()
                    for _ in 0..<100 {
                        if observed["primary"]["range"] == expected { break }
                        try await Task.sleep(for: .milliseconds(20))
                        observed = try state()
                    }
                    XCTAssertEqual(observed["primary"]["range"], expected)
                    XCTAssertEqual(observed["primary"]["selected_text"], .string(kind == "text" ? "world" : ""))
                    XCTAssertEqual(observed["primary"]["value"], initial["primary"]["value"])
                    XCTAssertEqual(observed["sibling"], initial["sibling"])
                }
            }
            for (text, code) in [("cat", "ambiguous_text_match"), ("missing", "text_not_found")] {
                let before = try state()
                do {
                    _ = try await call(run, "await editor.selectText(editorIndex,'\(text)');")
                    XCTFail("Expected selection refusal")
                } catch let error as CodexToolOutputFailure {
                    let output = try JSONEncoder().encode(error.content)
                    XCTAssertTrue(String(decoding: output, as: UTF8.self).contains(code))
                }
                XCTAssertEqual(try state()["primary"], before["primary"])
            }
            // End the actual host session, prove its binding is retired, and
            // recover through a fresh session without replaying an old action.
            let beforeStop = try state()
            run.revoke()
            try await bridge.end(run, reason: "stop")
            do {
                _ = try await bridge.execute("js", arguments: .object(["code": .string("await editor.selectText(editorIndex,'world');")]),
                    context: .init(runID: run.id, threadID: "selection-fixture", turnID: run.id.uuidString))
                XCTFail("Retired run acquired control")
            } catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
            XCTAssertEqual(try state()["primary"], beforeStop["primary"])
            let next = LegacyComputerUseRun(id: UUID())
            try await bridge.begin(next, policy: .init())
            let cleared = try await call(next, "nodeRepl.write(typeof editor)")
            XCTAssertTrue(cleared.array.contains { $0["text"] == .string("undefined") })
            try await bind(next)
            _ = try await call(next, "await editor.selectText(editorIndex,'world');")
            try await bridge.end(next)
            try await bridge.shutdown()
            times.sort()
            print("Selection: 10 exploratory + 30 final trials per mode; final calls=\(times.count), median_ms=\(times[times.count / 2]), p95_ms=\(times[Int(ceil(Double(times.count) * 0.95)) - 1])")
        } catch {
            try? await bridge.shutdown()
            throw error
        }
    }
}
