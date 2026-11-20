import Foundation
import XCTest
@testable import Oko

@MainActor
final class ComputerUseAPITests: XCTestCase {
    private func fixture(_ mode: String = "api", approve: Bool = true, timeout: Duration = .seconds(8),
                         validate: @escaping @MainActor (SceneTarget) -> Bool = { _ in true },
                         installed: ((String) -> ComputerUseNativeEnvironment.InstalledApp?)? = nil,
                         runningAppURL: @escaping (Int32) -> URL? = { _ in URL(fileURLWithPath: "/fixture.app") }) throws -> ComputerUseScriptFixture {
        var environment = ComputerUseNativeEnvironment()
        environment.window = { pid, id in
            guard [12345, 12346, 12347].contains(pid), [6789, 6790, 6791, 6792].contains(id) else { return nil }
            let bundle = pid == 12345 ? "com.fixture.editor" : pid == 12346 ? "com.fixture.second" : "com.fixture.closed"
            return .init(processID: pid, processLaunchedAt: Date(timeIntervalSince1970: 1), bundleID: bundle,
                         application: bundle, windowID: id, title: "private-title", bounds: .init(x: 0, y: 0, width: 32, height: 24))
        }
        environment.installed = installed ?? { id in .init(bundleID: id, url: URL(fileURLWithPath: "/fixture.app"), fingerprint: "one") }
        environment.runningAppURL = runningAppURL
        let f = try ComputerUseScriptFixture(self, mode: mode, timeout: timeout, validate: validate, environment: environment)
        if approve {
            f.store.onChange = { [weak store = f.store] in
                guard let store, let card = store.pending.last, card.detail.contains("com.fixture.") else { return }
                store.resolve(card.id, decision: .thisChat)
            }
        }
        return f
    }
    private func run(_ code: String, _ f: ComputerUseScriptFixture) async -> ScriptCellResult {
        let result = await f.session.evaluate(code)
        XCTAssertNil(result.failure, result.failure?.message ?? "")
        return result
    }
    private func wait(_ f: ComputerUseScriptFixture, _ tool: String) async throws {
        for _ in 0..<300 {
            if f.calls.contains(tool) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Missing fixture call \(tool)"); throw ComputerUseProcessFailure.timedOut
    }
    private func card(_ f: ComputerUseScriptFixture) async throws -> PendingResourcePermission {
        for _ in 0..<300 {
            if let card = f.store.pending.last { return card }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Missing permission card"); throw ComputerUseProcessFailure.timedOut
    }
    private func arguments(_ f: ComputerUseScriptFixture, _ name: String) throws -> [ScriptValue] {
        let text = try String(contentsOf: f.root.appendingPathComponent("arguments.jsonl"), encoding: .utf8)
        return try text.split(separator: "\n").map { try JSONDecoder().decode(ScriptValue.self, from: Data($0.utf8)) }
            .filter { $0["name"] == .string(name) }.map { $0["args"] }
    }

    func testDiscoveryHidesTitlesUntilCurrentAppGrantAndHandlesExposeNoAuthority() async throws {
        let f = try fixture()
        let before = await run("""
            state.app = await cua.getApp("Fixture");
            return {windows: await cua.listWindows(), apps: await cua.listApps(),
                    methods: Object.keys(state.app), frozen: Object.isFrozen(state.app)};
            """, f)
        XCTAssertTrue(f.store.grants.isEmpty)
        XCTAssertEqual(before.value["frozen"], .bool(true))
        XCTAssertFalse(before.value["windows"].array!.contains { $0["title"] != .null })
        let methods = before.value["methods"].array!.compactMap(\.string)
        XCTAssertEqual(Set(methods), Set(["screenshot", "getScreenshot", "getAXState", "query", "zoom", "click", "doubleClick",
            "rightClick", "typeText", "pressKey", "hotkey", "scroll", "drag", "setValue", "selectText", "verify", "waitFor"]))
        let after = await run("await state.app.screenshot(); return await cua.listWindows();", f)
        XCTAssertEqual(after.value.array?.filter { $0["title"] != .null }.count, 2)
        f.store.revoke(grantID: try XCTUnwrap(f.store.grants.first?.id))
        let revoked = await run("return await cua.listWindows();", f)
        XCTAssertFalse(revoked.value.array!.contains { $0["title"] != .null })
    }

    func testAllSupportedActionsSelectorsRowsAndAliasesPreserveReceipts() async throws {
        let f = try fixture()
        let result = await run("""
            const h = await cua.getApp("com.fixture.editor"); state.h = h;
            const results = [];
            results.push(await h.click({role:"AXButton",name:"Save"}));
            await h.getAXState(); results.push(await h.doubleClick(1));
            const read = await h.getAXState(); results.push(await h.rightClick(read.elements[0].token));
            results.push(await h.typeText("new", {role:"AXTextArea",name:"Body"}));
            results.push(await h.pressKey("tab"));
            results.push(await h.hotkey(["cmd","a"], {name:"Body"}));
            results.push(await h.pressKey("cmd+s"));
            results.push(await h.scroll({name:"Body"}, "down", 2));
            results.push(await h.setValue({name:"Body"}, "hello"));
            results.push(await h.selectText({name:"Body"}, "hello"));
            return results;
            """, f)
        XCTAssertEqual(result.actions.count, 10)
        for (index, action) in result.actions.enumerated() {
            XCTAssertEqual(action.effect, .confirmed); XCTAssertEqual(action.dispatch, .completed)
            XCTAssertEqual(action.route, "accessibility"); XCTAssertEqual(action.deliveryMode, index < 8 ? "foreground" : "background")
            XCTAssertEqual(action.code, "fixture"); XCTAssertEqual(action.deliveredCount, 3)
        }
        XCTAssertEqual(try arguments(f, "hotkey").count, 2)
        for tool in ["click", "double_click", "right_click", "type_text", "press_key", "hotkey", "scroll"] {
            let sent = try arguments(f, tool)
            XCTAssertFalse(sent.isEmpty)
            XCTAssertTrue(sent.allSatisfy { $0["delivery_mode"] == .string("foreground") }, tool)
        }
        XCTAssertEqual(try arguments(f, "set_value").first?["delivery_mode"], .null)
        XCTAssertEqual(try arguments(f, "select_text").first?["delivery_mode"], .null)
        XCTAssertEqual(try arguments(f, "scroll").first?["amount"], .number(2))
        XCTAssertEqual(f.store.grants.count, 1)
    }

    func testPixelDoubleAndRightClicksUseSingleCaptureBoundClickAndConsumeIt() async throws {
        let f = try fixture()
        let result = await run("""
            const h = await cua.getApp("Fixture");
            await h.getScreenshot(); const double = await h.doubleClick([2,3]);
            const stale = await h.click([2,3]);
            await h.screenshot(); const right = await h.rightClick([2,3]);
            await cua.screenshot(); const direct = await cua.doubleClick([2,3]);
            return {double,stale,right,direct};
            """, f)
        XCTAssertEqual(result.value["stale"]["dispatch"], .string("notDispatched"))
        let args = try arguments(f, "click")
        XCTAssertEqual(args.count, 3)
        XCTAssertEqual(args[0]["count"], .number(2)); XCTAssertEqual(args[1]["button"], .string("right"))
        XCTAssertTrue(args.allSatisfy { $0["capture_id"] == .string("private-fixture-capture") })
        XCTAssertFalse(f.calls.contains("double_click")); XCTAssertFalse(f.calls.contains("right_click"))
    }

    func testUnexpectedDeliveryReceiptRetainsUncertainty() {
        func receipt(_ mode: String) -> NativeDriverValue {
            .object(["structuredContent": .object(["effect": .string("confirmed"), "route": .string("accessibility"),
                "delivery": .object(["mode": .string(mode)])])])
        }
        XCTAssertEqual(ComputerUseReceipt.action(receipt("foreground"), tool: "click").dispatch, .completed)
        XCTAssertEqual(ComputerUseReceipt.action(receipt("background"), tool: "click").dispatch, .unknown)
        XCTAssertEqual(ComputerUseReceipt.action(receipt("background"), tool: "set_value").dispatch, .completed)
        XCTAssertEqual(ComputerUseReceipt.action(receipt("foreground"), tool: "set_value").dispatch, .unknown)
    }

    func testUnsupportedPixelTargetsAndOptionsNeverDispatchInput() async throws {
        let f = try fixture()
        let result = await run("""
            const h = await cua.getApp("Fixture");
            const calls = [
                () => h.drag([1,2],[3,4]), () => h.typeText("x",[1,2]), () => h.pressKey("tab",[1,2]),
                () => h.scroll([1,2],"down"), () => h.setValue([1,2],"x"), () => h.selectText([1,2],"x"),
                () => h.click([1,2], {delivery_mode:"foreground"}), () => h.click([1,2], {pid:1}),
                () => h.click([33,2]), () => h.click({name:"Save",pid:1}),
                () => h.click({name:"Save"},{count:2}), () => h.query({}), () => h.query({name:"Save",within:"Other"})
            ];
            const results=[];
            for (const call of calls) { await h.screenshot(); results.push(await call()); }
            return results.map(x=>x.dispatch);
            """, f)
        XCTAssertEqual(result.value, .array(Array(repeating: .string("notDispatched"), count: 13)))
        for tool in ["click", "type_text", "press_key", "scroll", "set_value", "select_text", "drag"] { XCTAssertFalse(f.calls.contains(tool)) }
    }

    func testQueryOwnShapeAndStaleTokensAcrossAliasesAndWindows() async throws {
        let f = try fixture()
        let result = await run("""
            state.a = await cua.getApp("Fixture"); state.alias = await cua.getApp({pid:12345,windowId:6789});
            state.b = await cua.getApp({pid:12345,windowId:6790});
            const q = await state.a.query({role:"AXButton",name:"Save"});
            const token = q.matches[0].token;
            await state.alias.getAXState();
            const replaced = await state.a.click(token);
            await state.b.getAXState();
            const cross = await state.b.click(token);
            const fresh = await state.a.click({name:"Save"});
            return {q,replaced,cross,fresh};
            """, f)
        XCTAssertEqual(result.value["q"]["complete"], .bool(false))
        XCTAssertEqual(result.value["q"]["matches"].array?.count, 1)
        XCTAssertEqual(result.value["replaced"]["code"], .string("staleTarget"))
        XCTAssertEqual(result.value["cross"]["code"], .string("staleTarget"))
        XCTAssertEqual(result.value["fresh"]["effect"], .string("confirmed"))
        XCTAssertEqual(f.calls.filter { $0 == "click" }.count, 1)
    }

    func testAmbiguousTruncatedAndDegradedSelectorsRefuseBeforeMutation() async throws {
        for mode in ["api-ambiguous", "api-truncated", "api-degraded"] {
            let f = try fixture(mode)
            let result = await run("const h=await cua.getApp('Fixture'); return await h.click({name:'Save'});", f)
            XCTAssertEqual(result.value["dispatch"], .string("notDispatched"))
            XCTAssertFalse(f.calls.contains("click"))
        }
    }

    func testZoomReturnsValidatedJPEGAndRequiresNewFullScreenshotForPixels() async throws {
        let f = try fixture()
        let result = await run("""
            const h=await cua.getApp('Fixture'); await h.screenshot();
            const crop=await h.zoom({x:0,y:0,width:10,height:10}); show(crop);
            const stale=await h.click([1,1]); await h.screenshot(); const fresh=await h.click([1,1]);
            return {mime:crop.mimeType,stale,fresh};
            """, f)
        XCTAssertEqual(result.value["mime"], .string("image/jpeg")); XCTAssertEqual(result.outputs.count, 1)
        XCTAssertEqual(result.value["stale"]["dispatch"], .string("notDispatched"))
        XCTAssertEqual(result.value["fresh"]["effect"], .string("confirmed"))
    }

    func testVerificationBoundedWaitAndUnknownAreDistinct() async throws {
        for mode in ["api", "api-verify-unknown"] {
            let f = try fixture(mode)
            let result = await run("""
                const h=await cua.getApp('Fixture');
                const check=await h.verify({window:{exists:true}});
                const wait=await h.waitFor({element:{selector:{role:"AXTextArea",nameContains:"Body"},valueEquals:"hello"}});
                const invalid=await h.verify({element:{selector:{nameContains:"missing"},exists:false}});
                return {check,wait,invalid};
                """, f)
            XCTAssertEqual(result.value["check"]["status"], .string(mode == "api" ? "satisfied" : "unknown"))
            XCTAssertEqual(result.value["invalid"]["dispatch"], .string("notDispatched"))
            let args = try arguments(f, "verify_state")
            XCTAssertEqual(args.count, 2); XCTAssertEqual(args[0]["timeout_ms"], .number(0))
            XCTAssertEqual(args[1]["timeout_ms"], .number(5000)); XCTAssertEqual(args[1]["stable_samples"], .number(2))
            XCTAssertEqual(args[1]["expect"].array?[0]["element"]["selector"]["label_contains"], .string("Body"))
        }
    }

    func testClosedAppConsentPrecedesSingleLaunchAndValidatesNativeIdentity() async throws {
        let f = try fixture(approve: false)
        let task = Task { await f.session.evaluate("state.h=await cua.getApp('Closed'); return typeof state.h.screenshot;") }
        let pending = try await card(f)
        XCTAssertTrue(pending.detail.contains("com.fixture.closed")); XCTAssertFalse(f.calls.contains("launch_app"))
        f.store.resolve(pending.id, decision: .thisChat)
        let result = await task.value
        XCTAssertEqual(result.value, .string("function")); XCTAssertEqual(f.calls.filter { $0 == "launch_app" }.count, 1)
        _ = await run("return await state.h.screenshot();", f)
        XCTAssertEqual(f.store.grants.count, 1); XCTAssertTrue(f.store.pending.isEmpty)
    }

    func testDeclinedAndReplacedInstalledAppsNeverLaunchOrGrant() async throws {
        for replace in [false, true] {
            var fingerprint = "one"
            let f = try fixture(approve: false, installed: { .init(bundleID: $0, url: URL(fileURLWithPath: "/fixture.app"), fingerprint: fingerprint) })
            let task = Task { await f.session.evaluate("return await cua.getApp('Closed');") }
            let pending = try await card(f)
            if replace { fingerprint = "two" }
            f.store.resolve(pending.id, decision: replace ? .always : .notNow)
            let result = await task.value
            XCTAssertEqual(result.value["dispatch"], .string("notDispatched"))
            XCTAssertFalse(f.calls.contains("launch_app")); XCTAssertTrue(f.store.grants.isEmpty)
            if !replace {
                let again = await run("return await cua.getApp('Closed');", f)
                XCTAssertEqual(again.value["code"], .string("userDeclined")); XCTAssertTrue(f.store.pending.isEmpty)
            }
        }
    }

    func testStopDuringPreparatoryReadVersusMutationUsesActualDispatch() async throws {
        for (mode, tool, expected) in [("api-read-blocked", "get_window_state", ComputerUseEffect.refused),
                                       ("api-input-blocked", "click", .unknown), ("api-launch-blocked", "launch_app", .unknown)] {
            let f = try fixture(mode)
            let code = tool == "launch_app" ? "return await cua.getApp('Closed');" :
                "const h=await cua.getApp('Fixture'); return await h.click({name:'Save'});"
            let task = Task { await f.session.evaluate(code) }
            try await wait(f, tool); f.session.stop()
            let result = await task.value
            XCTAssertEqual(result.failure?.reason, .stopped)
            XCTAssertEqual(result.actions.last?.effect, expected)
            try? await f.session.shutdown()
            XCTAssertEqual(f.calls.filter { $0 == tool }.count, 1)
        }
    }

    func testRevocationDuringSelectorReadOrWaitDiscardsOutputAndCancels() async throws {
        for (mode, tool) in [("api-read-blocked", "get_window_state"), ("api-verify-blocked", "verify_state")] {
            let f = try fixture(mode)
            let task = Task { await f.session.evaluate(tool == "verify_state" ?
                "const h=await cua.getApp('Fixture'); return await h.waitFor({window:{exists:true}});" :
                "const h=await cua.getApp('Fixture'); return await h.typeText('x',{name:'Body'});") }
            try await wait(f, tool)
            f.store.revoke(grantID: try XCTUnwrap(f.store.grants.first?.id))
            let result = await task.value
            XCTAssertEqual(result.value["code"], .string("revoked")); XCTAssertTrue(result.outputs.isEmpty)
            XCTAssertFalse(f.calls.contains("type_text"))
            if tool == "get_window_state" { XCTAssertEqual(result.actions.last?.dispatch, .notDispatched) }
        }
    }

    func testEveryActionPreservesRefusalPartialAndUncertainReceiptWithoutReplay() async throws {
        for (mode, expected) in [("api-refused", ComputerUseEffect.refused), ("api-partial", .partial), ("api-unverified", .unknown)] {
            let f = try fixture(mode)
            let result = await run("""
                const h=await cua.getApp('Fixture'); const results=[];
                for (const method of ['click','doubleClick','rightClick']) results.push(await h[method]({name:'Save'}));
                results.push(await h.typeText('x',{name:'Body'})); results.push(await h.pressKey('tab'));
                results.push(await h.scroll({name:'Body'},'down')); results.push(await h.setValue({name:'Body'},'x'));
                results.push(await h.selectText({name:'Body'},'x')); return results;
                """, f)
            XCTAssertEqual(result.actions.count, 8); XCTAssertTrue(result.actions.allSatisfy { $0.effect == expected })
            XCTAssertEqual(f.calls.filter { ["click","double_click","right_click","type_text","press_key","scroll","set_value","select_text"].contains($0) }.count, 8)
        }
    }

    func testProcessReplacementAndResetRejectOldHandles() async throws {
        var valid = true
        let f = try fixture(validate: { _ in valid })
        _ = await run("state.h=await cua.getApp('Fixture'); await state.h.screenshot();", f)
        valid = false
        let stale = await run("return await state.h.typeText('x');", f)
        XCTAssertEqual(stale.value["code"], .string("staleHandle")); XCTAssertFalse(f.calls.contains("type_text"))
        try await f.session.reset()
        let reset = await run("return typeof state.h;", f)
        XCTAssertEqual(reset.value, .string("undefined"))
    }

    func testClosedAppWrongInstallationAndMissingWindowDoNotReplayLaunch() async throws {
        for mode in ["api", "api-no-window"] {
            let f = try fixture(mode, runningAppURL: { _ in URL(fileURLWithPath: "/different.app") })
            let result = await run("return await cua.getApp('Closed');", f)
            XCTAssertEqual(result.value["dispatch"], .string("unknown"))
            XCTAssertEqual(result.value["code"], .string(mode == "api" ? "launchIdentityMismatch" : "noWindow"))
            XCTAssertEqual(f.calls.filter { $0 == "launch_app" }.count, 1)
            XCTAssertFalse(f.calls.contains("get_window_state"))
        }
    }

    func testWrongObservationAndDriverReplacementCannotReviveOldHandle() async throws {
        let wrong = try fixture("api-wrong-observation")
        let rejected = await run("state.h=await cua.getApp('Fixture'); return await state.h.screenshot();", wrong)
        XCTAssertEqual(rejected.value["code"], .string("invalidObservation"))
        XCTAssertEqual(rejected.value["data"], .null)
        let crashed = try fixture("api-crash-once")
        let lost = await run("state.h=await cua.getApp('Fixture'); return await state.h.screenshot();", crashed)
            XCTAssertEqual(lost.value["effect"], .string("unknown"))
        let stale = await run("return await state.h.typeText('x');", crashed)
        XCTAssertEqual(stale.value["code"], .string("staleHandle"))
        let fresh = await run("state.h=await cua.getApp('Fixture'); const image=await state.h.screenshot(); return image.width;", crashed)
        XCTAssertEqual(fresh.value, .number(32)); XCTAssertFalse(crashed.calls.contains("type_text"))
    }

    func testMalformedObservationAndVerificationRequestsDoNotAskForConsent() async throws {
        let f = try fixture(approve: false)
        let result = await run("""
            const h=await cua.getApp('Fixture');
            return [
                await h.screenshot('owner'), await h.getAXState({pid:1}), await h.query({name:3}),
                await h.verify({}), await h.waitFor({window:{exists:true}},{timeoutMS:10001}),
                await h.waitFor({window:{exists:true}},{timeoutMS:0,stableSamples:2}), await h.drag([1,2],[3,4]),
                await h.typeText('x',[1,2]), await h.pressKey('cmd++s'), await h.setValue(1,3),
                await h.typeText('x',null), await h.pressKey('return',NaN), await h.scroll(1,'down',51)
            ].map(x=>x.dispatch);
            """, f)
        XCTAssertEqual(result.value, .array(Array(repeating: .string("notDispatched"), count: 13)))
        XCTAssertTrue(f.store.grants.isEmpty); XCTAssertTrue(f.store.pending.isEmpty)
        XCTAssertFalse(f.calls.contains("get_window_state")); XCTAssertFalse(f.calls.contains("verify_state"))
    }

    func testWindowChoiceRequiresProvenOrder() async throws {
        typealias W = ComputerUseInventory.Window
        XCTAssertThrowsError(try ComputerUseInventory.choose([]))
        XCTAssertThrowsError(try ComputerUseInventory.choose([W(pid: 1,id: 1,onScreen: true,z: nil), W(pid: 1,id: 2,onScreen: true,z: nil)]))
        XCTAssertThrowsError(try ComputerUseInventory.choose([W(pid: 1,id: 1,onScreen: true,z: 1), W(pid: 1,id: 2,onScreen: true,z: 1)]))
        XCTAssertEqual(try ComputerUseInventory.choose([W(pid: 1,id: 1,onScreen: true,z: 2), W(pid: 1,id: 2,onScreen: true,z: 1)]).id, 1)
    }

    func testNativeProcessBirthTimeAndSelectionReceiptRequireProof() throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let birth = try XCTUnwrap(NativeProcessIdentity.kernelStartDate(pid))
        XCTAssertEqual(birth, NativeProcessIdentity.kernelStartDate(pid))
        XCTAssertLessThan(birth, Date())
        XCTAssertNil(NativeProcessIdentity.kernelStartDate(-1))
        let native: NativeDriverValue = .object(["structuredContent": .object([
            "effect": .string("confirmed"), "verified": .bool(true), "path": .string("ax"),
            "range": .object(["location": .integer(4), "length": .integer(6)])])])
        XCTAssertEqual(ComputerUseReceipt.action(native, tool: "select_text").effect, .confirmed)
        XCTAssertEqual(ComputerUseReceipt.action(native, tool: "click").effect, .unknown)
        let unverified: NativeDriverValue = .object(["structuredContent": .object(["effect": .string("unverified"), "verified": .bool(false)])])
        XCTAssertEqual(ComputerUseReceipt.action(unverified, tool: "select_text").dispatch, .unknown)
        let conflicting: NativeDriverValue = .object(["structuredContent": .object(["effect": .string("refused"), "delivered_chars": .integer(2)])])
        XCTAssertEqual(ComputerUseReceipt.action(conflicting, tool: "type_text").dispatch, .unknown)
    }
}
