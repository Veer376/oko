import AppKit
import ApplicationServices
import XCTest
@testable import Oko

/// The default automated run never selects an app or sends native input.
/// Explicit opt-in owns only a supplied disposable TextEdit window and panel.
@MainActor
final class ComputerUseScriptAcceptanceTests: XCTestCase {
    private func authorized() throws -> [String: String] {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_RUN_SCRIPT_HOST_ACCEPTANCE"] == "1" else { throw XCTSkip("Requires specific signed desktop authorization") }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else { throw XCTSkip("Oko's existing macOS permissions are required") }
        return env
    }

    func testDebugCellFromFile() async throws {
        let env = try authorized()
        guard let code = env["OKO_CUA_SCRIPT_FILE"], let result = env["OKO_CUA_SCRIPT_RESULT"] else {
            throw XCTSkip("Supply an explicit cell and a new result file")
        }
        let tracker = SceneTargetTracker()
        let consent = ComputerUseConsentPanel(); defer { consent.close() }
        let session = try ComputerUseScriptDebug.session(access: consent.access, select: tracker.select)
        let completed = try await ComputerUseScriptDebug.run(codeFile: URL(fileURLWithPath: code),
            resultFile: URL(fileURLWithPath: result), session: session)
        XCTAssertNil(completed.failure)
    }

    func testTextEditButtonAndDriverRefusalAfterResize() async throws {
        let env = try authorized()
        let pid = try XCTUnwrap(env["OKO_CUA_NATIVE_PID"].flatMap(Int32.init))
        let windowID = try XCTUnwrap(env["OKO_CUA_NATIVE_WINDOW"].flatMap(UInt32.init))
        let document = URL(fileURLWithPath: try XCTUnwrap(env["OKO_CUA_NATIVE_FILE"])).resolvingSymlinksInPath()
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_CUA_SCRIPT_RESULT"]))
        let app = try XCTUnwrap(NSRunningApplication(processIdentifier: pid))
        XCTAssertEqual(app.bundleIdentifier, "com.apple.TextEdit")
        guard app.bundleIdentifier == "com.apple.TextEdit" else { return }
        let root = AXUIElementCreateApplication(pid)
        let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let matching = windows.filter {
            (attribute($0, kAXDocumentAttribute) as? String).flatMap(URL.init(string:))?.resolvingSymlinksInPath() == document
        }
        let window = try XCTUnwrap(matching.count == 1 ? matching.first : nil, "The supplied file must identify one disposable window")
        let originalFrame = try frame(window)
        let button = try XCTUnwrap(findElement(window, role: kAXPopUpButtonRole, description: "line spacing"),
                                  "Use a rich-text fixture with its formatting controls visible")
        guard findElement(button, role: kAXMenuRole) == nil else { XCTFail("Fixture menu must start closed"); return }
        XCTAssertFalse(attribute(window, kAXMinimizedAttribute) as? Bool ?? true)
        let originalFront = NSWorkspace.shared.frontmostApplication
        let panel = NSPanel(contentRect: .init(x: 35, y: 45, width: 208, height: 52),
                            styleMask: [.titled, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Oko script fixture"
        panel.collectionBehavior = [.canJoinAllApplications, .moveToActiveSpace, .ignoresCycle]
        panel.level = .floating; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        defer {
            if let menu = findElement(button, role: kAXMenuRole) {
                _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            }
            _ = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            var size = originalFrame.size
            if let value = AXValueCreate(.cgSize, &size) { _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
            panel.close()
            if let originalFront, !originalFront.isTerminated { originalFront.activate() }
        }
        XCTAssertEqual(AXUIElementPerformAction(window, kAXRaiseAction as CFString), .success)
        app.activate()
        try await wait("TextEdit foreground before tracker creation") { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        let tracker = SceneTargetTracker()
        XCTAssertEqual(try tracker.select().get().windowID, windowID)
        panel.makeKeyAndOrderFront(nil); panel.orderFrontRegardless(); NSApp.activate()
        try await wait("owned test panel visible") {
            guard let row = NativeWindowCapture.exactWindow(CGWindowID(panel.windowNumber)) else { return false }
            return row[kCGWindowIsOnscreen as String] as? Bool == true && NativeWindowCapture.bounds(row) != nil
        }
        // A newly launched XCTest host has no recent user activation. macOS
        // may ignore activate(); this one bounded setup click targets only
        // the verified blank interior of our own visible panel.
        try focusOwnedPanel(panel)
        try await wait("owned test panel foreground") { NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier }
        // Stage Manager thumbnails are not a valid fixture. Refuse before any
        // input unless the actual on-screen window still has its AX size.
        try await wait("full-sized TextEdit window behind test panel") {
            guard let row = NativeWindowCapture.exactWindow(windowID), let bounds = NativeWindowCapture.bounds(row) else { return false }
            return abs(bounds.width - originalFrame.width) < 2 && abs(bounds.height - originalFrame.height) < 2
        }
        let target = try tracker.select().get()
        guard target.windowID == windowID, target.processID == pid else { XCTFail("Front-window selection changed"); return }
        let buttonFrame = try frame(button)
        let x = (buttonFrame.midX - target.bounds.minX) / target.bounds.width
        let y = (buttonFrame.midY - target.bounds.minY) / target.bounds.height
        guard (0..<1).contains(x), (0..<1).contains(y) else { XCTFail("The fixture button is not inside the window"); return }
        let consent = ComputerUseConsentPanel(); defer { consent.close() }
        let session = try ComputerUseScriptDebug.session(access: consent.access, select: tracker.select)
        do {
            let first = Task { await session.evaluate("const image = await cua.screenshot(); return await cua.click([image.width * \(x), image.height * \(y)]);") }
            try await consent.allowFixtureApp("com.apple.TextEdit")
            let clicked = await first.value
            try ComputerUseScriptDebug.write(clicked, to: output.appendingPathExtension("click.json"))
            XCTAssertNil(clicked.failure)
            guard clicked.actions.first?.dispatch == .completed else {
                try ComputerUseScriptDebug.write(clicked, to: output)
                XCTFail("The fixture click did not complete; no retry")
                try await session.shutdown(); return
            }
            try await wait("line-spacing button opened its menu") { self.findElement(button, role: kAXMenuRole) != nil }
            XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, pid)
            let menu = try XCTUnwrap(findElement(button, role: kAXMenuRole))
            guard AXUIElementPerformAction(menu, kAXCancelAction as CFString) == .success else {
                XCTFail("Cannot close fixture menu"); try await session.shutdown(); return
            }
            try await wait("fixture menu closed") { self.findElement(button, role: kAXMenuRole) == nil }
            let look = await session.evaluate("state.image = await cua.screenshot(); return {width: state.image.width, height: state.image.height};")
            guard look.failure == nil, look.value["width"].number != nil else { XCTFail("Fresh look failed"); try await session.shutdown(); return }
            var size = CGSize(width: originalFrame.width + 80, height: originalFrame.height + 40)
            let resized = try XCTUnwrap(AXValueCreate(.cgSize, &size))
            XCTAssertEqual(AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, resized), .success)
            try await wait("fixture resized after capture") {
                guard let row = NativeWindowCapture.exactWindow(windowID), let frame = NativeWindowCapture.bounds(row) else { return false }
                return abs(frame.width - originalFrame.width) >= 40
            }
            let resizedButton = try XCTUnwrap(findElement(window, role: kAXPopUpButtonRole, description: "line spacing"))
            XCTAssertNil(findElement(resizedButton, role: kAXMenuRole))
            let refused = await session.evaluate("return await cua.click([state.image.width * \(x), state.image.height * \(y)]);")
            XCTAssertNil(refused.failure)
            XCTAssertEqual(refused.value["effect"], .string("refused"))
            XCTAssertEqual(refused.value["dispatch"], .string("notDispatched"))
            XCTAssertEqual(refused.value["code"], .string("capture_frame_mismatch"), "The refusal must come from driver resize admission")
            XCTAssertNil(findElement(resizedButton, role: kAXMenuRole))
            XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, pid)
            try await session.shutdown()
            var result = refused; result.actions = clicked.actions + refused.actions
            try ComputerUseScriptDebug.write(result, to: output)
        } catch {
            try? await session.shutdown()
            throw error
        }
    }

    private func wait(_ phase: String, file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Fixture did not reach \(phase); no input retry", file: file, line: line)
        throw ComputerUseProcessFailure.timedOut
    }
    private func focusOwnedPanel(_ panel: NSPanel) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return }
        let rows = try XCTUnwrap(CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]])
        let owned = rows.first { $0[kCGWindowNumber as String] as? Int == panel.windowNumber && $0[kCGWindowOwnerPID as String] as? Int32 == pid }
        let bounds = try XCTUnwrap(owned.flatMap(NativeWindowCapture.bounds))
        let point = CGPoint(x: bounds.midX, y: bounds.minY + 36)
        let hit = rows.first { ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0 && NativeWindowCapture.bounds($0)?.contains(point) == true }
        guard CGPreflightPostEventAccess(), bounds.width == 208, bounds.height > 52,
              hit?[kCGWindowNumber as String] as? Int == panel.windowNumber,
              hit?[kCGWindowOwnerPID as String] as? Int32 == pid,
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            XCTFail("Test panel is not an unobstructed safe setup target")
            throw ComputerUseProcessFailure.unavailable
        }
        let prior = CGEvent(source: nil)?.location
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        if let prior, CGEvent(source: nil)?.location == point { CGWarpMouseCursorPosition(prior) }
    }
    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private func findElement(_ element: AXUIElement, role: String, description: String? = nil, depth: Int = 0) -> AXUIElement? {
        guard depth < 12 else { return nil }
        if attribute(element, kAXRoleAttribute) as? String == role,
           description == nil || attribute(element, kAXDescriptionAttribute) as? String == description { return element }
        for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let found = findElement(child, role: role, description: description, depth: depth + 1) { return found }
        }
        return nil
    }
    private func frame(_ element: AXUIElement) throws -> CGRect {
        let position = try XCTUnwrap(attribute(element, kAXPositionAttribute)), size = try XCTUnwrap(attribute(element, kAXSizeAttribute))
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { throw ComputerUseProcessFailure.unavailable }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { throw ComputerUseProcessFailure.unavailable }
        return .init(origin: point, size: extent)
    }
}
