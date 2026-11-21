import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum QuickClickButton: String, Equatable, Sendable {
    case left
    case right
    case double
}

/// Abstraction over macOS `CGEvent` input injection so quick-action handlers
/// can be deterministically unit-tested without synthesizing real OS events.
@MainActor
protocol InputInjecting: AnyObject {
    func isAccessibilityTrusted() -> Bool
    func click(at cgPoint: CGPoint, button: QuickClickButton) async
    func typeText(_ text: String, submit: Bool) async
    func pressKey(_ combo: ParsedKeyCombo)
}

/// Native CoreGraphics input injector for single-shot Oko quick actions.
@MainActor
final class NativeInputInjector: InputInjecting {
    func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func click(at cgPoint: CGPoint, button: QuickClickButton) async {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        // Move the system pointer to the exact global CGEvent coordinate first.
        if let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: cgPoint, mouseButton: .left) {
            move.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(16))

        switch button {
        case .left:
            postMouseClick(source: source, at: cgPoint, down: .leftMouseDown, up: .leftMouseUp, button: .left, clickState: 1)
        case .right:
            postMouseClick(source: source, at: cgPoint, down: .rightMouseDown, up: .rightMouseUp, button: .right, clickState: 1)
        case .double:
            postMouseClick(source: source, at: cgPoint, down: .leftMouseDown, up: .leftMouseUp, button: .left, clickState: 1)
            try? await Task.sleep(for: .milliseconds(35))
            postMouseClick(source: source, at: cgPoint, down: .leftMouseDown, up: .leftMouseUp, button: .left, clickState: 2)
        }
    }

    func typeText(_ text: String, submit: Bool) async {
        guard !text.isEmpty else { return }
        if text.count <= 80 && !text.contains("\n") && !text.contains("\r") {
            await typeUnicodeChunks(text)
        } else {
            await pasteWithClipboardRestore(text)
        }
        if submit {
            try? await Task.sleep(for: .milliseconds(45))
            pressKey(ParsedKeyCombo(keyCode: CGKeyCode(kVK_Return), flags: [], displayLabel: "Return"))
        }
    }

    func pressKey(_ combo: ParsedKeyCombo) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: false) else {
            return
        }
        down.flags = combo.flags
        up.flags = combo.flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func postMouseClick(source: CGEventSource,
                                at point: CGPoint,
                                down: CGEventType,
                                up: CGEventType,
                                button: CGMouseButton,
                                clickState: Int64) {
        guard let downEvent = CGEvent(mouseEventSource: source, mouseType: down, mouseCursorPosition: point, mouseButton: button),
              let upEvent = CGEvent(mouseEventSource: source, mouseType: up, mouseCursorPosition: point, mouseButton: button) else {
            return
        }
        downEvent.setIntegerValueField(.mouseEventClickState, value: clickState)
        upEvent.setIntegerValueField(.mouseEventClickState, value: clickState)
        downEvent.post(tap: .cghidEventTap)
        upEvent.post(tap: .cghidEventTap)
    }

    private func typeUnicodeChunks(_ text: String) async {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let units = Array(text.utf16)
        let chunkSize = 16
        var offset = 0
        while offset < units.count {
            let end = min(offset + chunkSize, units.count)
            var slice = Array(units[offset..<end])
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                down.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                up.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            offset = end
            if offset < units.count {
                try? await Task.sleep(for: .milliseconds(6))
            }
        }
    }

    private func pasteWithClipboardRestore(_ text: String) async {
        let pasteboard = NSPasteboard.general
        let savedString = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let expectedChangeCount = pasteboard.changeCount

        pressKey(ParsedKeyCombo(keyCode: CGKeyCode(kVK_ANSI_V), flags: .maskCommand, displayLabel: "⌘V"))
        try? await Task.sleep(for: .milliseconds(120))

        if pasteboard.changeCount == expectedChangeCount {
            pasteboard.clearContents()
            if let savedString {
                pasteboard.setString(savedString, forType: .string)
            }
        }
    }
}
