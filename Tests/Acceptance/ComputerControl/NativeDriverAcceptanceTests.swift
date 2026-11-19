import AppKit
import ApplicationServices
import CoreGraphics
import XCTest
@testable import Oko

/// Explicit signed-app acceptance only. The caller supplies a disposable
/// TextEdit window. No app is launched, foregrounded, or granted TCC access.
@MainActor
final class NativeDriverAcceptanceTests: XCTestCase {
    private let fixtureText = "Oko driver test fixture"
    private let marker = "[Oko driver acceptance]"

    func testBundledDirectDriverOnDisposableTextEditWindow() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["OKO_RUN_BUNDLED_DRIVER_ACCEPTANCE"] == "1" else {
            throw XCTSkip("Requires specific authorization, a signed Oko host, and a disposable TextEdit window")
        }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            throw XCTSkip("Grant Oko's Accessibility and Screen Recording permissions manually before acceptance")
        }
        let pid = try XCTUnwrap(environment["OKO_CUA_NATIVE_PID"].flatMap(Int.init))
        let window = try XCTUnwrap(environment["OKO_CUA_NATIVE_WINDOW"].flatMap(Int.init))
        guard let process = pid_t(exactly: pid), process > 0, window > 0,
              NSRunningApplication(processIdentifier: process)?.bundleIdentifier == "com.apple.TextEdit" else {
            XCTFail("Acceptance requires an explicitly supplied TextEdit window")
            return
        }
        let client = NativeDriverClient(configuration: try .bundled())
        do {
            let session = try await client.session()
            let apps = try await client.call("list_apps", session: session)
            XCTAssertTrue(apps["isError"] != .bool(true) && apps.toolData["apps"].array.contains {
                $0["bundle_id"] == .string("com.apple.TextEdit") && $0["pid"] == .integer(pid)
            }, "The app list did not identify the fixture")
            let fields: [String: NativeDriverValue] = [
                "pid": .integer(pid), "window_id": .integer(window),
                "include_screenshot": .bool(true), "tree_format": .string("both")
            ]
            let look = try await client.call("get_window_state", arguments: fields, session: session)
            let state = look.toolData
            let editor = try XCTUnwrap(fixtureEditor(in: state), "The exact window does not contain the expected fixture text")
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier != process,
                  state["pid"] == .integer(pid), state["window_id"] == .integer(window),
                  selection(in: process, expectedText: fixtureText)?.length == fixtureText.utf16.count else {
                XCTFail("Select all text in the disposable fixture and leave TextEdit in the background")
                try await client.shutdown()
                return
            }
            let image = look["content"].array.first { $0["type"] == .string("image") }
            let encoded = try XCTUnwrap(image?["data"].string, "No native screenshot returned")
            let bytes = try XCTUnwrap(Data(base64Encoded: encoded), "Screenshot was not base64")
            let capture = try XCTUnwrap(state["capture_id"].string, "The screenshot cannot ground a click")
            let point = try XCTUnwrap(clickPoint(editor: editor, capture: state), "No safe point inside the editor")
            XCTAssertTrue(bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]), "Expected a PNG screenshot")
            let target = NativeDriverValue.object(["kind": .string("window"), "pid": .integer(pid), "window_id": .integer(window)])
            let click = try await client.call("click", arguments: [
                "target": target, "delivery_mode": .string("background"),
                "x": .number(point.x), "y": .number(point.y), "capture_id": .string(capture)
            ], session: session)
            let effect = click.toolData["effect"]
            let current = try await client.call("get_window_state", arguments: fields, session: session)
            let background = click.toolData["delivery"]["mode"] == .string("background")
            let dispatched = effect == .string("confirmed") || effect == .string("unverifiable")
            guard click["isError"] != .bool(true), dispatched, background else {
                XCTFail("Click did not report background delivery (refused: \(effect == .string("refused")), reported background: \(background)); no typing attempted")
                try await client.shutdown()
                return
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier != process,
                  let caret = selection(in: process, expectedText: fixtureText), caret.length == 0,
                  (0...fixtureText.utf16.count).contains(caret.location),
                  let token = fixtureEditor(in: current.toolData)?["element_token"].string else {
                XCTFail("Background click did not move the fixture selection to a caret; no typing attempted")
                try await client.shutdown()
                return
            }
            let typed = try await client.call("type_text", arguments: [
                "target": target, "element_token": .string(token), "text": .string(marker), "delivery_mode": .string("background")
            ], session: session)
            let final = try await client.call("get_window_state", arguments: fields, session: session)
            var expected = fixtureText
            expected.insert(contentsOf: marker, at: expected.index(expected.startIndex, offsetBy: caret.location))
            XCTAssertTrue(typed["isError"] != .bool(true) && editorElement(in: final.toolData)?["value"] == .string(expected),
                          "Typing did not produce the expected fixture text; do not retry")
            XCTAssertTrue(typed.toolData["delivery"]["mode"] == .string("background"), "Typing was not delivered in the background")
            XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, process, "TextEdit came to the foreground")
            try await client.shutdown()
        } catch {
            try? await client.shutdown()
            throw error
        }
    }

    private func editorElement(in state: NativeDriverValue) -> NativeDriverValue? {
        state["elements"].array.first {
            ["axtextarea", "textarea", "text_area"].contains($0["role"].string?.lowercased() ?? "")
        }
    }

    private func fixtureEditor(in state: NativeDriverValue) -> NativeDriverValue? {
        guard let editor = editorElement(in: state), editor["value"] == .string(fixtureText) else { return nil }
        return editor
    }

    private func clickPoint(editor: NativeDriverValue, capture: NativeDriverValue) -> CGPoint? {
        func number(_ value: NativeDriverValue) -> Double? {
            switch value {
            case .integer(let number): Double(number)
            case .number(let number): number
            default: nil
            }
        }
        let frame = editor["frame"], window = capture["window_bounds"]
        guard let ex = number(frame["x"]), let ey = number(frame["y"]),
              let width = number(frame["w"]), let height = number(frame["h"]), width > 0, height > 0,
              let wx = number(window["x"]), let wy = number(window["y"]),
              let ww = number(window["width"]), let wh = number(window["height"]), ww > 0, wh > 0,
              let sw = number(capture["screenshot_width"]), let sh = number(capture["screenshot_height"]), sw > 0, sh > 0 else { return nil }
        let visible = CGRect(x: ex - wx, y: ey - wy, width: width, height: height)
            .intersection(CGRect(x: 0, y: 0, width: ww, height: wh))
        guard !visible.isNull, !visible.isEmpty else { return nil }
        // The PNG can be resized after capture. Its delivered size, not the
        // display backing scale, determines the click's pixel coordinates.
        let x = visible.midX * sw / ww
        let y = (visible.minY + min(14, visible.height / 2)) * sh / wh
        return CGPoint(x: x, y: y)
    }

    private func selection(in pid: pid_t, expectedText: String) -> CFRange? {
        let app = AXUIElementCreateApplication(pid)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        var value: CFTypeRef?, selectedRange: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              value as? String == expectedText,
              AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &selectedRange) == .success,
              let selectedRange, CFGetTypeID(selectedRange) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(selectedRange as! AXValue, .cfRange, &range) ? range : nil
    }
}
