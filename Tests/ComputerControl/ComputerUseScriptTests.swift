import Darwin
import Foundation
import XCTest
@testable import Oko

@MainActor
final class ComputerUseScriptTests: XCTestCase {
    private var diagnostics: [ComputerUseCallDiagnostic] = []

    private func fixture(mode: String = "script", timeout: Duration = .seconds(5), trackShutdown: Bool = true) throws -> (ComputerUseScriptSession, URL) {
        let fixture = try ComputerUseScriptFixture(self, mode: mode, timeout: timeout, trackShutdown: trackShutdown,
            record: { [weak self] in self?.diagnostics.append($0) })
        // These host tests exercise an explicitly granted fixture editor.
        fixture.store.onChange = { [weak store = fixture.store] in
            guard let store, let card = store.pending.last, card.title == ComputerUseScriptFixture.editor.bundleID else { return }
            store.resolve(card.id, decision: .thisChat)
        }
        return (fixture.session, fixture.root)
    }
    private func calls(_ root: URL) -> [String] {
        ((try? String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    private func waitFor(_ name: String, in root: URL) async throws {
        for _ in 0..<300 {
            if calls(root).contains(name) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Fixture did not receive \(name)")
        throw ComputerUseProcessFailure.timedOut
    }
    private func waitForHelper(_ session: ComputerUseScriptSession) async throws -> Int32 {
        for _ in 0..<100 {
            if let pid = session.helperProcessIdentifier { return pid }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw ComputerUseProcessFailure.timedOut
    }

    func testJavaScriptCoreStateOutputsAndNativeReplyDoNotExposeAuthority() async throws {
        let (session, root) = try fixture()
        let first = await session.evaluate("""
            const local = 9;
            state.n = 7;
            print({n: state.n});
            const image = await cua.screenshot();
            show(image);
            await cua.sleep(5);
            const action = await cua.click([5, 6]);
            return {effect: action.effect, shape: Object.keys(image).sort(), capability: [typeof process, typeof require, typeof fetch, typeof XMLHttpRequest, typeof ObjC, typeof setTimeout]};
            """)
        XCTAssertNil(first.failure)
        XCTAssertEqual(first.value["effect"], .string("unverifiable"))
        XCTAssertEqual(first.value["capability"], .array(Array(repeating: .string("undefined"), count: 6)))
        XCTAssertEqual(first.outputs.count, 2)
        XCTAssertEqual(first.actions.first?.dispatch, .completed)
        let second = await session.evaluate("return {n: state.n, local: typeof local};")
        XCTAssertEqual(second.value, .object(["n": .number(7), "local": .string("undefined")]))
        XCTAssertEqual(calls(root).filter { $0 == "get_window_state" }.count, 1)
        XCTAssertEqual(calls(root).filter { $0 == "click" }.count, 1)
        XCTAssertEqual(diagnostics.map(\.name), [.screenshot, .sleep, .click])
        let bytes = try JSONEncoder().encode(first) + JSONEncoder().encode(diagnostics)
        let encoded = String(decoding: bytes, as: UTF8.self)
        for secret in ["private-fixture-capture", "private-accessibility-fixture", "12345", "6789", "Private fixture"] {
            XCTAssertFalse(encoded.contains(secret))
        }
    }

    func testClickRequiresLookAndRejectsOptionsAndReusedCaptures() async throws {
        let (session, root) = try fixture()
        let missing = await session.evaluate("return await cua.click([1, 2]);")
        XCTAssertEqual(missing.value["effect"], .string("refused"))
        let invalid = await session.evaluate("await cua.screenshot(); return await cua.click([1, 2], {delivery_mode: 'foreground'});")
        XCTAssertEqual(invalid.value["effect"], .string("refused"))
        let reused = await session.evaluate("return await cua.click([1, 2]);")
        XCTAssertEqual(reused.value["dispatch"], .string("notDispatched"))
        XCTAssertFalse(calls(root).contains("click"))
    }

    func testDriverRefusalSurvivesTheHelperWithoutBecomingSuccess() async throws {
        let (session, _) = try fixture(mode: "script-resized")
        let result = await session.evaluate("await cua.screenshot(); return await cua.click([1, 2]);")
        XCTAssertNil(result.failure)
        XCTAssertEqual(result.actions.first?.effect, .refused)
        XCTAssertEqual(result.value["code"], .string("capture_frame_mismatch"))
        XCTAssertEqual(result.value["dispatch"], .string("notDispatched"))
    }

    func testPartialAndMissingReceiptsPreserveUncertaintyWithoutRetry() async throws {
        for (mode, expected) in [("script-partial", ComputerUseEffect.partial), ("script-malformed", .unknown)] {
            let (session, root) = try fixture(mode: mode)
            let result = await session.evaluate("await cua.screenshot(); return await cua.click([1, 2]);")
            XCTAssertEqual(result.actions.first?.effect, expected)
            let next = await session.evaluate("return await cua.click([1, 2]);")
            XCTAssertEqual(next.value["effect"], .string("refused"))
            XCTAssertEqual(calls(root).filter { $0 == "click" }.count, 1)
        }
    }

    func testTimeoutDuringNativeCallFencesLaterInputAndRestartsWithEmptyState() async throws {
        let (session, root) = try fixture(mode: "script-blocked", timeout: .seconds(1))
        let result = await session.evaluate("state.secret = 5; await cua.screenshot(); await cua.click([1, 2]);")
        XCTAssertEqual(result.failure?.reason, .timedOut)
        XCTAssertTrue(result.stateLost)
        XCTAssertFalse(calls(root).contains("click"))
        let next = await session.evaluate("return typeof state.secret;")
        XCTAssertEqual(next.value, .string("undefined"))
        XCTAssertTrue(next.stateLost)
    }

    func testStopDuringCallRejectsCaughtAndQueuedInputForTheTurn() async throws {
        let (session, root) = try fixture(mode: "script-blocked")
        let task = Task { await session.evaluate("try { await cua.screenshot(); } catch (_) {} return await cua.click([1, 2]);") }
        try await waitFor("get_window_state", in: root)
        let pid = try XCTUnwrap(session.helperProcessIdentifier)
        session.stop()
        let result = await task.value
        XCTAssertEqual(result.failure?.reason, .stopped)
        let next = await session.evaluate("await cua.click([1, 2]);")
        XCTAssertEqual(next.failure?.reason, .stopped)
        try? await session.shutdown()
        XCTAssertFalse(calls(root).contains("click"))
        XCTAssertEqual(kill(pid, 0), -1)
    }

    func testCancellationOfTheCallerFencesNativeInput() async throws {
        let (session, root) = try fixture(mode: "script-blocked")
        let task = Task { await session.evaluate("await cua.screenshot(); await cua.click([1, 2]);") }
        try await waitFor("get_window_state", in: root)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result.failure?.reason, .stopped)
        try? await session.shutdown()
        XCTAssertFalse(calls(root).contains("click"))
    }

    func testHelperCrashReportsStateLossAndReapsBeforeReplacement() async throws {
        let (session, _) = try fixture()
        let task = Task { await session.evaluate("state.n = 7; await cua.sleep(60000);") }
        let pid = try await waitForHelper(session)
        for _ in 0..<100 {
            if session.isSleeping { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(session.isSleeping)
        XCTAssertEqual(kill(pid, SIGKILL), 0)
        let result = await task.value
        XCTAssertFalse(session.isSleeping)
        XCTAssertEqual(result.failure?.reason, .helperExited)
        let next = await session.evaluate("return typeof state.n;")
        XCTAssertEqual(next.value, .string("undefined"))
        XCTAssertTrue(next.stateLost)
        XCTAssertNotEqual(session.helperProcessIdentifier, pid)
        XCTAssertEqual(kill(pid, 0), -1)
    }

    func testEndlessLoopCannotBlockStopOrFreshHelper() async throws {
        let (session, _) = try fixture(timeout: .milliseconds(300))
        let task = Task { await session.evaluate("state.n = 8; while (true) {}") }
        let pid = try await waitForHelper(session)
        let result = await task.value
        XCTAssertEqual(result.failure?.reason, .timedOut)
        let next = await session.evaluate("return Object.keys(state).length;")
        XCTAssertEqual(next.value, .number(0))
        XCTAssertTrue(next.stateLost)
        XCTAssertEqual(kill(pid, 0), -1)
    }

    func testUnawaitedCallEndsCellAndCannotFeedTheNextOne() async throws {
        let (session, root) = try fixture(mode: "script-blocked")
        let result = await session.evaluate("cua.screenshot(); return 7;")
        XCTAssertEqual(result.failure?.reason, .unawaitedCall)
        let next = await session.evaluate("return await cua.click([1, 2]);")
        XCTAssertEqual(next.value["effect"], .string("refused"))
        XCTAssertFalse(calls(root).contains("click"))
    }

    func testStopDuringDispatchedClickKeepsUnknownEffectWithoutReplay() async throws {
        let (session, root) = try fixture(mode: "script-click-blocked")
        let task = Task { await session.evaluate("await cua.screenshot(); return await cua.click([1, 2]);") }
        try await waitFor("click", in: root)
        session.stop()
        let result = await task.value
        XCTAssertEqual(result.actions.map(\.effect), [.unknown])
        XCTAssertEqual(result.actions.map(\.dispatch), [.unknown])
        try? await session.shutdown()
        XCTAssertEqual(calls(root).filter { $0 == "click" }.count, 1)
    }

    func testResetDropsStateAndCapturesAndScriptErrorKeepsThemTruthfully() async throws {
        let (session, root) = try fixture()
        let first = await session.evaluate("state.n = 7; await cua.screenshot(); throw 0;")
        XCTAssertEqual(first.failure?.reason, .scriptError)
        XCTAssertFalse(first.stateLost)
        let before = session.helperProcessIdentifier
        try await session.reset()
        let next = await session.evaluate("return {n: typeof state.n, result: await cua.click([1, 2])};")
        XCTAssertEqual(next.value["n"], .string("undefined"))
        XCTAssertEqual(next.value["result"]["effect"], .string("refused"))
        XCTAssertNotEqual(session.helperProcessIdentifier, before)
        XCTAssertFalse(calls(root).contains("click"))
    }

    func testDebugEntryWritesOnePrivateResultAndRefusesOverwrite() async throws {
        let (session, root) = try fixture()
        let code = root.appendingPathComponent("cell.js"), output = root.appendingPathComponent("result.json")
        try Data("return 42;".utf8).write(to: code)
        let result = try await ComputerUseScriptDebug.run(codeFile: code, resultFile: output, session: session)
        XCTAssertEqual(result.value, .number(42))
        XCTAssertEqual(try JSONDecoder().decode(ScriptCellResult.self, from: Data(contentsOf: output)), result)
        let mode = try FileManager.default.attributesOfItem(atPath: output.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertThrowsError(try ComputerUseScriptDebug.write(.init(), to: output))
    }

    func testResetDuringCallDrainsOldWorkBeforeNewCell() async throws {
        let (session, root) = try fixture(mode: "script-blocked")
        let task = Task { await session.evaluate("await cua.screenshot(); await cua.click([1, 2]);") }
        try await waitFor("get_window_state", in: root)
        let previous = try XCTUnwrap(session.helperProcessIdentifier)
        try await session.reset()
        let result = await task.value
        XCTAssertTrue(result.stateLost)
        XCTAssertEqual(kill(previous, 0), -1)
        let next = await session.evaluate("return await cua.click([1, 2]);")
        XCTAssertEqual(next.value["effect"], .string("refused"))
        XCTAssertFalse(calls(root).contains("click"))
    }

    func testConcurrentCallsKeepInvocationOrderAndConsumeOnlyOneCapture() async throws {
        let (session, root) = try fixture()
        let result = await session.evaluate("const values = await Promise.all([cua.screenshot(), cua.click([1, 2]), cua.click([1, 2])]); return values.slice(1).map(v => v.effect);")
        XCTAssertNil(result.failure)
        XCTAssertEqual(result.value, .array([.string("unverifiable"), .string("refused")]))
        XCTAssertEqual(calls(root).filter { ["get_window_state", "click"].contains($0) }, ["get_window_state", "click"])
    }

    func testReleasingIdleSessionReapsItsHelper() async throws {
        var session: ComputerUseScriptSession?
        (session, _) = try fixture(trackShutdown: false)
        _ = await session?.evaluate("return 1;")
        let pid = try XCTUnwrap(session?.helperProcessIdentifier)
        session = nil
        for _ in 0..<300 {
            if kill(pid, 0) == -1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(kill(pid, 0), -1)
    }

    func testOutputBurstFitsDocumentedLimitAndOverflowRetiresHelper() async throws {
        let (session, _) = try fixture()
        let burst = await session.evaluate("for (let n = 0; n < 64; ++n) print(n); return 64;")
        XCTAssertNil(burst.failure)
        XCTAssertEqual(burst.outputs.count, 64)
        XCTAssertEqual(burst.value, .number(64))
        let overflow = await session.evaluate("for (let n = 0; n < 65; ++n) print(n);")
        XCTAssertEqual(overflow.failure?.reason, .outputLimit)
        XCTAssertTrue(overflow.stateLost)
        let next = await session.evaluate("return 1;")
        XCTAssertNil(next.failure)
    }
}
