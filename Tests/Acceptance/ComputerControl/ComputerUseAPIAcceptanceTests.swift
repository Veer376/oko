import AppKit
import ApplicationServices
import XCTest
@testable import Oko

/// Opt-in signed qualification. Owns a new TextEdit instance and one Finder
/// folder window. Notes is observed only; no user document is edited.
@MainActor
final class ComputerUseAPIAcceptanceTests: XCTestCase {
    @MainActor private final class ForegroundObservation { var activated = false }

    /// Task-owned foreground qualification, independent of a model or account.
    func testForegroundDemoInDisposableTextEdit() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_RUN_CUA_API_ACCEPTANCE"] == "1" else { throw XCTSkip("Requires specific signed desktop authorization") }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else { throw XCTSkip("Existing Oko macOS permissions are required") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_CUA_SCRIPT_RESULT"]))
        let root = output.deletingLastPathComponent().appendingPathComponent("Foreground demo \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let document = root.appendingPathComponent("Oko-FG-\(UUID().uuidString.prefix(8)).rtf")
        let initial = "Disposable foreground fixture"
        let replacement = "Oko foreground replacement"
        let replacementJSON = String(decoding: try JSONEncoder().encode(replacement), as: UTF8.self)
        let expected = "Oko foreground replacement / Oko foreground verified"
        let rich = NSAttributedString(string: initial, attributes: [.font: NSFont.systemFont(ofSize: 14)])
        try rich.data(from: NSRange(location: 0, length: rich.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: document)
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false; options.addsToRecentItems = false; options.createsNewApplicationInstance = true
        options.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        let editor = try await NSWorkspace.shared.open([document], withApplicationAt:
            XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")), configuration: options)
        let originalFront = NSWorkspace.shared.frontmostApplication
        let consent = ComputerUseConsentPanel()
        let observed = ForegroundObservation()
        let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main) { note in
                if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier == editor.processIdentifier {
                    MainActor.assumeIsolated { observed.activated = true }
                }
            }
        defer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            consent.close()
            if !editor.isTerminated { editor.forceTerminate() }
            if let originalFront, !originalFront.isTerminated { originalFront.activate() }
        }
        let target: SceneTarget
        do { target = try await waitForDocumentWindow(editor.processIdentifier, document: document) }
        catch {
            let app = AXUIElementCreateApplication(editor.processIdentifier)
            let windows = attribute(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
            let rows = windows.map { window -> ScriptValue in
                .object(["title": .string(attribute(window,kAXTitleAttribute) as? String ?? ""),
                         "document": .string(attribute(window,kAXDocumentAttribute) as? String ?? "")])
            }
            try ComputerUseScriptDebug.write(.init(value: .object(["stage": .string("setup"), "pid": .number(Double(editor.processIdentifier)),
                "expectedDocument": .string(document.path), "windows": .array(rows)]), failure: .init(.unavailable)), to: output)
            throw error
        }
        _ = try await waitForEditor(target.processID, document: document)
        // TextEdit may restore windows from earlier force-terminated fixture
        // instances. Never choose among identically titled documents.
        let ownedWindow = try XCTUnwrap(axWindow(target.processID, document: document))
        XCTAssertEqual(attribute(ownedWindow, kAXTitleAttribute) as? String, target.title)
        func diskText() -> String? {
            guard let bytes = try? Data(contentsOf: document) else { return nil }
            return try? NSAttributedString(data: bytes, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        }
        func saved(_ expected: String) async throws -> Bool {
            for _ in 0..<60 {
                if diskText() == expected { return true }
                try await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        var calls: [ScriptOperation] = []
        let driver = NativeDriverClient(configuration: try .bundled())
        let operations = ComputerUseOperations(driver: driver, access: consent.access, select: { .success(target) },
            record: { calls.append($0.name) })
        let live = ComputerUseScriptSession(configuration: try .bundled(), operations: operations)
        var result = ScriptCellResult()
        var checks: [String: ScriptValue] = [:]
        var stage = "consent"
        func run(_ name: String, _ code: String) async throws {
            stage = name
            let cell = await live.evaluate(code)
            result.actions += cell.actions; result.outputs += cell.outputs
            guard cell.failure == nil, !cell.actions.isEmpty,
                  cell.actions.allSatisfy({ $0.dispatch == .completed && $0.deliveryMode == "foreground" }) else {
                throw ComputerUseProcessFailure.unavailable
            }
        }
        do {
            let first = Task { await live.evaluate("state.h = await cua.getApp({pid:\(target.processID),windowId:\(target.windowID)}); show(await state.h.screenshot()); return await state.h.getAXState();") }
            try await consent.allowFixtureApp("com.apple.TextEdit")
            let firstResult = await first.value
            result.outputs += firstResult.outputs
            guard firstResult.failure == nil else { throw ComputerUseProcessFailure.unavailable }
            let inputFront = try XCTUnwrap(NSWorkspace.shared.frontmostApplication?.processIdentifier)
            checks["targetStartedInBackground"] = .bool(inputFront != target.processID)
            guard inputFront != target.processID, diskText() == initial else { throw ComputerUseProcessFailure.unavailable }

            // Persisted RTF is independent of the driver. Exact replacement
            // proves Cmd+A and real typing in this uniquely owned document.
            try await run("foreground selection and typing", """
                await state.h.pressKey('cmd+a', {role:'AXTextArea'});
                await state.h.typeText(\(replacementJSON), {role:'AXTextArea'});
                return await state.h.pressKey('cmd+s', {role:'AXTextArea'});
                """)
            checks["hotkeyAndTypingObserved"] = .bool(try await saved(replacement))
            checks["savedAfterReplacement"] = diskText().map(ScriptValue.string) ?? .null
            guard checks["hotkeyAndTypingObserved"] == .bool(true) else { throw ComputerUseProcessFailure.unavailable }
            checks["keyboardForegroundActivated"] = .bool(observed.activated)
            checks["keyboardPriorFrontRestored"] = .bool(NSWorkspace.shared.frontmostApplication?.processIdentifier == inputFront)
            var pixelFailure: String?
            do {
                try await run("select before click", "return await state.h.pressKey('cmd+a', {role:'AXTextArea'});")

                // Use AX window-local geometry: Stage Manager's composited CG frame
                // can differ from the editor's canonical screen position.
                let window = try XCTUnwrap(axWindow(target.processID, document: document))
                let body = try XCTUnwrap(find(window, role: kAXTextAreaRole))
                func rect(_ element: AXUIElement) throws -> CGRect {
                    let position = try XCTUnwrap(attribute(element, kAXPositionAttribute))
                    let size = try XCTUnwrap(attribute(element, kAXSizeAttribute))
                    guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { throw ComputerUseProcessFailure.unavailable }
                    var point = CGPoint.zero, dimensions = CGSize.zero
                    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
                          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { throw ComputerUseProcessFailure.unavailable }
                    return CGRect(origin: point, size: dimensions)
                }
                let frame = try rect(window), visible = try rect(body).intersection(frame)
                guard !visible.isNull, !visible.isEmpty else { throw ComputerUseProcessFailure.unavailable }
                let x = (visible.midX - frame.minX) / frame.width
                let y = (visible.minY + min(14, visible.height / 2) - frame.minY) / frame.height
                guard (0..<1).contains(x), (0..<1).contains(y) else { throw ComputerUseProcessFailure.unavailable }
                observed.activated = false
                try await run("foreground pixel click", "const image = await state.h.screenshot(); return await state.h.click([image.width * \(x), image.height * \(y)]);")
                try await run("type after click and save", """
                    await state.h.typeText(' / Oko foreground verified', {role:'AXTextArea'});
                    return await state.h.pressKey('cmd+s', {role:'AXTextArea'});
                    """)
                // Clicking beyond the first line must collapse the selection at its
                // end. If it did not, this suffix would replace the whole fixture.
                checks["clickAndTypingObserved"] = .bool(try await saved(expected))
                checks["savedAfterClick"] = diskText().map(ScriptValue.string) ?? .null
                guard checks["clickAndTypingObserved"] == .bool(true) else { throw ComputerUseProcessFailure.unavailable }
            } catch { pixelFailure = stage }
            stage = "focus restoration"
            for _ in 0..<100 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == inputFront { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            checks["foregroundActivated"] = .bool(observed.activated)
            checks["priorFrontRestored"] = .bool(NSWorkspace.shared.frontmostApplication?.processIdentifier == inputFront)
            guard checks["keyboardForegroundActivated"] == .bool(true), checks["priorFrontRestored"] == .bool(true) else { throw ComputerUseProcessFailure.unavailable }
            let textBeforeStop = try XCTUnwrap(diskText())
            stage = "Stop"
            let waiting = Task { await live.evaluate("await cua.sleep(60000); await state.h.typeText('LATE INPUT');") }
            for _ in 0..<100 {
                if live.isSleeping { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            guard live.isSleeping else { throw ComputerUseProcessFailure.unavailable }
            let callsBeforeStop = calls.filter(\.mayMutate).count
            live.stop()
            let stopped = await waiting.value
            checks["stopReason"] = .string(stopped.failure?.reason.rawValue ?? "none")
            checks["noNativeCallAfterStop"] = .bool(calls.filter(\.mayMutate).count == callsBeforeStop && stopped.actions.isEmpty)
            checks["savedTextUnchangedAfterStop"] = .bool(diskText() == textBeforeStop)
            guard stopped.failure?.reason == .stopped, checks["noNativeCallAfterStop"] == .bool(true), diskText() == textBeforeStop else {
                throw ComputerUseProcessFailure.unavailable
            }
            try await live.shutdown()
            guard live.helperProcessIdentifier == nil else { throw ComputerUseProcessFailure.cleanupUnconfirmed }
            checks["stopVerified"] = .bool(true); checks["helperExited"] = .bool(true)
            if let pixelFailure {
                stage = pixelFailure
                throw ComputerUseProcessFailure.unavailable
            }
            result.value = .object(checks)
        } catch {
            try? await live.shutdown()
            result.value = .object(["stage": .string(stage), "foregroundActivated": .bool(observed.activated), "checks": .object(checks)])
            result.failure = .init(.unavailable, message: "Foreground fixture failed at \(stage)")
            XCTFail("Foreground fixture failed at \(stage): \(type(of: error))")
        }
        try ComputerUseScriptDebug.write(result, to: output)
    }

    func testSignedNativeAPI() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_RUN_CUA_API_ACCEPTANCE"] == "1" else { throw XCTSkip("Requires specific signed desktop authorization") }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else { throw XCTSkip("Existing Oko macOS permissions are required") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_CUA_SCRIPT_RESULT"]))
        // Close only prior fixtures from this exact private acceptance directory.
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            for folder in (try? FileManager.default.contentsOfDirectory(at: output.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
                where folder.lastPathComponent.hasPrefix("Native API ") && FileManager.default.fileExists(atPath: folder.appendingPathComponent("Oko API fixture.rtf").path) {
                if let window = axWindow(finder.processIdentifier, title: folder.lastPathComponent),
                   let close = attribute(window, kAXCloseButtonAttribute) {
                    _ = AXUIElementPerformAction(unsafeDowncast(close, to: AXUIElement.self), kAXPressAction as CFString)
                }
            }
        }
        let root = output.deletingLastPathComponent().appendingPathComponent("Native API \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let document = root.appendingPathComponent("Oko API fixture.rtf")
        let initial = "Oko slice four fixture\n" + String(repeating: "Disposable fixture paragraph for scrolling.\n", count: 30)
        let rich = NSAttributedString(string: initial, attributes: [.font: NSFont.systemFont(ofSize: 14)])
        try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: document)
        let textEditURL = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit"))
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false; options.addsToRecentItems = false; options.createsNewApplicationInstance = true
        let editor = try await NSWorkspace.shared.open([document], withApplicationAt: textEditURL, configuration: options)
        let consent = ComputerUseConsentPanel()
        var session: ComputerUseScriptSession?
        var finderWindow: AXUIElement?
        var report = ScriptCellResult()
        var results: [String: ScriptValue] = [:]
        var stage = "fixtureSetup"
        do {
            let target = try await waitForWindow(editor.processIdentifier, title: document.lastPathComponent)
            let (editorWindow, body) = try await waitForEditor(target.processID, document: document)
            let live = try ComputerUseScriptDebug.session(access: consent.access) { .success(target) }
            session = live
            func run(_ name: String, _ code: String) async throws -> ScriptCellResult {
                stage = name
                let result = await live.evaluate(code)
                guard result.failure == nil else { throw ComputerUseProcessFailure.unavailable }
                results[name] = result.value
                report.actions += result.actions
                return result
            }
            let first = Task { await live.evaluate("""
                state.h = await cua.getApp({pid:\(target.processID),windowId:\(target.windowID)});
                const image = await state.h.screenshot();
                return {width:image.width,height:image.height, apps:(await cua.listApps()).length, windows:(await cua.listWindows()).length};
                """) }
            try await consent.allowFixtureApp("com.apple.TextEdit")
            let captured = await first.value
            XCTAssertNil(captured.failure); XCTAssertGreaterThan(captured.value["width"].number ?? 0, 0)
            results["screenshotAndDiscovery"] = captured.value
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            _ = try await run("axAndQuery", """
                const read=await state.h.getAXState(); const q=await state.h.query({role:"AXTextArea"});
                if(q.matches.length!==1) throw Error("Expected one owned text area");
                return {rows:read.elements.length, matches:q.matches.length, complete:q.complete};
                """)
            _ = try await run("setValue", "return await state.h.setValue({role:'AXTextArea'}, 'Oko unique phrase');")
            let afterSet = attribute(body, kAXValueAttribute) as? String
            results["setValueObserved"] = .bool(afterSet == "Oko unique phrase")
            guard afterSet == "Oko unique phrase" else { throw ComputerUseProcessFailure.unavailable }
            _ = try await run("selectText", "return await state.h.selectText({role:'AXTextArea'}, 'unique');")
            let selected = attribute(body, kAXSelectedTextAttribute) as? String
            results["selectionObserved"] = .bool(selected == "unique")
            guard selected == "unique" else { throw ComputerUseProcessFailure.unavailable }
            _ = try await run("typeText", "return await state.h.typeText('verified', {role:'AXTextArea'});")
            let typed = attribute(body, kAXValueAttribute) as? String ?? ""
            results["typedTextObserved"] = .bool(typed.contains("verified"))
            guard typed.contains("verified") else { throw ComputerUseProcessFailure.unavailable }
            _ = try await run("pressKey", "return await state.h.pressKey('right', {role:'AXTextArea'});")
            _ = try await run("hotkeyAlias", "return await state.h.hotkey(['cmd','a'], {role:'AXTextArea'});")
            results["selectAllObserved"] = .bool((attribute(body, kAXSelectedTextAttribute) as? String) == (attribute(body, kAXValueAttribute) as? String))
            _ = try await run("doubleClick", "return await state.h.doubleClick({role:'AXTextArea'});")
            _ = try await run("rightClick", "return await state.h.rightClick({role:'AXTextArea'});")
            // Dismiss only an observed fixture menu; this is cleanup, not replay.
            if let menu = find(editorWindow, role: kAXMenuRole) { _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
            let buttons = try await run("buttonQuery", "state.buttons = (await state.h.query({role:'AXPopUpButton'})).matches; return state.buttons.map(x=>({name:x.name,actions:x.actions}));")
            results["buttonQuery"] = buttons.value
            _ = try await run("click", """
                const button=state.buttons.find(x=>(x.name||'').toLowerCase().includes('line spacing'));
                if(!button) throw Error("Fixture line-spacing button is missing");
                return await state.h.click(button.token);
                """)
            guard let button = find(editorWindow, role: kAXPopUpButtonRole, description: "line spacing") else { throw ComputerUseProcessFailure.unavailable }
            results["clickMenuObserved"] = .bool(find(button,role:kAXMenuRole) != nil)
            if let menu = find(button, role: kAXMenuRole) { _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
            _ = try await run("scroll", "return await state.h.scroll({role:'AXTextArea'}, 'down', 1);")
            _ = try await run("zoom", """
                const full=await state.h.getScreenshot(); const crop=await state.h.zoom({x:0,y:0,width:Math.min(100,full.width),height:Math.min(100,full.height)});
                return {mime:crop.mimeType,width:crop.width,height:crop.height};
                """)
            _ = try await run("verification", """
                return {verify:await state.h.verify({window:{exists:true}}), wait:await state.h.waitFor({window:{exists:true}}, {timeoutMS:1000,stableSamples:2})};
                """)
            _ = try await run("limitedPixelTargets", """
                const values=[await state.h.drag([1,1],[2,2]), await state.h.typeText('x',[1,1]), await state.h.scroll([1,1],'down')];
                return values.map(x=>({effect:x.effect,dispatch:x.dispatch,code:x.code}));
                """)
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, front, "Driver must restore prior focus after input")

            stage = "finderSetup"
            let finder = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder"))
            let folderOptions = NSWorkspace.OpenConfiguration(); folderOptions.activates = false; folderOptions.addsToRecentItems = false
            let finderApp = try await NSWorkspace.shared.open([root], withApplicationAt: finder, configuration: folderOptions)
            finderWindow = axWindow(finderApp.processIdentifier, title: root.lastPathComponent)
            let finderTarget = try await waitForWindow(finderApp.processIdentifier, title: root.lastPathComponent)
            finderWindow = axWindow(finderApp.processIdentifier, title: root.lastPathComponent)
            stage = "finderRead"
            let finderRead = Task { await live.evaluate("""
                state.finder=await cua.getApp({pid:\(finderTarget.processID),windowId:\(finderTarget.windowID)});
                const image=await state.finder.screenshot(); const read=await state.finder.getAXState();
                return {width:image.width,rows:read.elements.length,verified:await state.finder.verify({window:{exists:true}})};
                """) }
            try await consent.allowFixtureApp("com.apple.finder")
            let finderResult = await finderRead.value
            XCTAssertNil(finderResult.failure); XCTAssertGreaterThan(finderResult.value["width"].number ?? 0, 0)
            results["finder"] = finderResult.value

            stage = "notesRead"
            let notesRead = Task { await live.evaluate("""
                state.notes=await cua.getApp('com.apple.Notes');
                if(typeof state.notes.screenshot!=='function') return state.notes;
                const image=await state.notes.screenshot(); const read=await state.notes.getAXState();
                return {width:image.width,rows:read.elements.length,verified:await state.notes.verify({window:{exists:true}})};
                """) }
            try await consent.allowFixtureApp("com.apple.Notes")
            let notesResult = await notesRead.value
            XCTAssertNil(notesResult.failure); XCTAssertGreaterThan(notesResult.value["width"].number ?? 0, 0)
            results["notesReadOnly"] = notesResult.value
            results["cards"] = .number(Double(consent.cards.count))
            try await live.shutdown()
        } catch {
            report.failure = .init(.unavailable, message: "Signed API acceptance did not complete at \(stage); inspect fixture evidence.")
            try? await session?.shutdown()
            XCTFail("Signed API acceptance failed at \(stage): \(type(of: error))")
        }
        consent.close()
        // The exact instance was created by this test. Never quit an existing editor.
        if !editor.isTerminated { editor.forceTerminate() }
        for _ in 0..<100 {
            if editor.isTerminated { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(editor.isTerminated, "Owned TextEdit process must exit")
        if let finderWindow, let close = attribute(finderWindow, kAXCloseButtonAttribute) {
            _ = AXUIElementPerformAction(unsafeDowncast(close, to: AXUIElement.self), kAXPressAction as CFString)
        }
        report.value = .object(results)
        try ComputerUseScriptDebug.write(report, to: output)
        // Keep the owned files beside the private result for inspection; no user files are touched.
    }
    private func waitForWindow(_ pid: Int32, title: String) async throws -> SceneTarget {
        let native = ComputerUseNativeEnvironment()
        for _ in 0..<100 {
            let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
            for row in rows where row[kCGWindowOwnerPID as String] as? Int32 == pid {
                if let id = row[kCGWindowNumber as String] as? UInt32, let target = native.window(pid,id), target.title.contains(title) { return target }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ComputerUseProcessFailure.timedOut
    }
    private func waitForDocumentWindow(_ pid: Int32, document: URL) async throws -> SceneTarget {
        typealias WindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else {
            throw ComputerUseProcessFailure.unavailable
        }
        let getWindowID = unsafeBitCast(symbol, to: WindowID.self)
        let native = ComputerUseNativeEnvironment()
        for _ in 0..<100 {
            if let window = axWindow(pid, document: document) {
                var id: CGWindowID = 0
                if getWindowID(window, &id) == .success, let target = native.window(pid, id) { return target }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ComputerUseProcessFailure.timedOut
    }
    private func waitForEditor(_ pid: Int32, document: URL) async throws -> (AXUIElement, AXUIElement) {
        for _ in 0..<100 {
            if let window = axWindow(pid, document: document), let body = find(window, role: kAXTextAreaRole) { return (window,body) }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ComputerUseProcessFailure.timedOut
    }
    private func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(node,name as CFString,&value) == .success ? value : nil
    }
    private func axWindow(_ pid: Int32, document: URL? = nil, title: String? = nil) -> AXUIElement? {
        let windows = attribute(AXUIElementCreateApplication(pid),kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.first {
            if let document { return (attribute($0,kAXDocumentAttribute) as? String).flatMap(URL.init(string:))?.resolvingSymlinksInPath() == document.resolvingSymlinksInPath() }
            return attribute($0,kAXTitleAttribute) as? String == title
        }
    }
    private func find(_ node: AXUIElement, role: String, description: String? = nil, depth: Int = 0) -> AXUIElement? {
        guard depth < 30 else { return nil }
        if attribute(node,kAXRoleAttribute) as? String == role,
           description == nil || attribute(node,kAXDescriptionAttribute) as? String == description { return node }
        for child in attribute(node,kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let found = find(child,role:role,description:description,depth:depth+1) { return found }
        }
        return nil
    }
}
