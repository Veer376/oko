import AppKit
import ApplicationServices
import Foundation

// Read-only, target-only diagnosis of the failed fixture setup. No field text
// or browser/window contents are emitted.
@main struct SelectionProbe {
    static func main() throws {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.google.Chrome" else { exit(77) }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        var raw: CFTypeRef?
        let focusError = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw)
        guard focusError == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { exit(1) }
        let field = unsafeBitCast(raw, to: AXUIElement.self)
        var result: [String: Any] = ["pid": getpid(), "effectiveAccessibilityTrusted": true]
        for attribute in [kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute,
                          kAXSelectedTextRangeAttribute, kAXSelectedTextAttribute, kAXValueAttribute] {
            var raw: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(field, attribute as CFString, &raw)
            var value: Any = NSNull()
            if attribute == kAXSelectedTextRangeAttribute, let raw, CFGetTypeID(raw) == AXValueGetTypeID() {
                var range = CFRange()
                if AXValueGetValue(unsafeBitCast(raw, to: AXValue.self), .cfRange, &range) {
                    value = ["location": range.location, "length": range.length]
                }
            } else if let text = raw as? String {
                if attribute == kAXValueAttribute || attribute == kAXSelectedTextAttribute {
                    value = ["utf16Length": text.utf16.count, "hasSyntheticMarker": text.contains("OKO-7F3A-"),
                             "isEmpty": text.isEmpty]
                    if attribute == kAXValueAttribute,
                       text.range(of: "^before OKO-7F3A-[A-F0-9]{8}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{12}-setup after$", options: .regularExpression) != nil {
                        let directory = URL(fileURLWithPath: "evaluations/composer-insert-validation/setups", isDirectory: true)
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let record: [String: Any] = ["baseline": text, "source": "recovered synthetic baseline from the stopped setup; no insertion attempt"]
                        try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]).write(to: directory.appendingPathComponent("recovered-chrome-setup.json"))
                    }
                } else if attribute == kAXRoleAttribute || text.hasPrefix("OKO fixture ") { value = text }
                else { value = "[unrelated metadata omitted]" }
            }
            var settable = DarwinBoolean(false)
            let settableError = AXUIElementIsAttributeSettable(field, attribute as CFString, &settable)
            result[attribute] = ["value": value, "readError": error.rawValue,
                                 "settable": settable.boolValue, "settableQueryError": settableError.rawValue]
        }
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .prettyPrinted])
        let destination = URL(fileURLWithPath: "evaluations/composer-insert-validation/chrome-selection-probe.json")
        try data.write(to: destination)
        print(String(decoding: data, as: UTF8.self))
    }
}
