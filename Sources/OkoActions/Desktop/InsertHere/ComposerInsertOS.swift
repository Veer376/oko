import AppKit
import ApplicationServices

enum ComposerPasteResult: Sendable, Equatable {
    /// The clipboard could not be saved or written; nothing was pasted.
    case unavailable
    /// The paste key was posted. `restored` is false when something else changed the
    /// clipboard meanwhile, in which case it was left alone.
    case posted(restored: Bool)
}

/// The OS boundary of insertion. Tests replace it with a fixture.
protocol ComposerInsertOS: Sendable {
    var isTrusted: Bool { get }
    var uptime: TimeInterval { get }
    var now: Date { get }
    var frontmostProcessID: Int32? { get }
    func processMatches(_ source: WindowContextSource) -> Bool
    func pastesFirst(_ source: WindowContextSource) -> Bool
    func focusedElement(_ processID: Int32) -> AXUIElement?
    func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError)
    func settable(_ node: AXUIElement, _ name: String) -> Bool?
    func set(_ node: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError
    func paste(_ text: String, processID: Int32, delivery: ComposerPasteDelivery, consumed: () -> Bool) -> ComposerPasteResult
    /// Presses Command-A. Used only when a focused composer refuses a selection range.
    func selectAllKey(processID: Int32, delivery: ComposerPasteDelivery) -> Bool
    func wait(_ seconds: TimeInterval)
}

extension ComposerInsertOS {
    func text(_ node: AXUIElement, _ name: String) -> String? {
        let read = attribute(node, name)
        return read.error == .success ? read.value as? String : nil
    }
    func selection(_ node: AXUIElement) -> NSRange? {
        let read = attribute(node, kAXSelectedTextRangeAttribute)
        guard read.error == .success, let raw = read.value, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }
    func characterCount(_ node: AXUIElement) -> Int? {
        let read = attribute(node, kAXNumberOfCharactersAttribute)
        return read.error == .success ? (read.value as? NSNumber)?.intValue : nil
    }
    func setSelection(_ node: AXUIElement, _ range: NSRange) -> AXError {
        var raw = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &raw) else { return .failure }
        return set(node, kAXSelectedTextRangeAttribute, value)
    }
}

struct NativeComposerInsertOS: ComposerInsertOS {
    private let reader = NativeContextAXAccess()
    var isTrusted: Bool { reader.isTrusted }
    var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var now: Date { Date() }
    var frontmostProcessID: Int32? { NativeProcessIdentity.frontmostApplication?.processIdentifier }
    func processMatches(_ source: WindowContextSource) -> Bool { reader.processMatches(source) }
    func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) { reader.attribute(node, name) }
    func settable(_ node: AXUIElement, _ name: String) -> Bool? { reader.settable(node, name) }
    func wait(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    /// Web content accepts an accessibility write and ignores it, so browsers and
    /// Electron apps are pasted into without trying it. A field captured inside a
    /// web area is treated the same way whatever its app.
    func pastesFirst(_ source: WindowContextSource) -> Bool {
        if Self.browsers.contains(where: { source.bundleID == $0 || source.bundleID.hasPrefix($0 + ".") }) { return true }
        guard let bundle = NSRunningApplication(processIdentifier: source.processID)?.bundleURL else { return false }
        return FileManager.default.fileExists(
            atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
    }
    static let browsers = ["com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac", "com.brave.Browser",
                           "company.thebrowser.Browser", "com.apple.Safari", "com.apple.SafariTechnologyPreview"]

    func focusedElement(_ processID: Int32) -> AXUIElement? {
        let read = attribute(AXUIElementCreateApplication(processID), kAXFocusedUIElementAttribute)
        guard read.error == .success, let raw = read.value, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    func set(_ node: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError {
        AXUIElementSetMessagingTimeout(node, 1)
        return AXUIElementSetAttributeValue(node, name as CFString, value)
    }

    func paste(_ text: String, processID: Int32, delivery: ComposerPasteDelivery, consumed: () -> Bool) -> ComposerPasteResult {
        let pasteboard = NSPasteboard.general
        guard let saved = ClipboardSnapshot(pasteboard) else { return .unavailable }
        // Clipboard managers skip entries carrying these marker types.
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for marker in ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
            item.setData(Data(), forType: .init(marker))
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { _ = saved.restore(to: pasteboard); return .unavailable }
        let written = pasteboard.changeCount
        let posted = Self.postCommand(9, processID: delivery == .process ? processID : nil)
        if posted {
            // The app reads the clipboard when it handles the key, so hold the text
            // there until the field changes, or for one second.
            let deadline = uptime + 1
            while !consumed(), uptime < deadline { wait(0.02) }
            wait(0.05)
        }
        guard pasteboard.changeCount == written else { return posted ? .posted(restored: false) : .unavailable }
        let restored = saved.restore(to: pasteboard)
        return posted ? .posted(restored: restored) : .unavailable
    }

    func selectAllKey(processID: Int32, delivery: ComposerPasteDelivery) -> Bool {
        Self.postCommand(0, processID: delivery == .process ? processID : nil)
    }

    /// Command-V (9) and Command-A (0) only. This type never posts Return or any other key.
    private static func postCommand(_ key: CGKeyCode, processID: Int32?) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        if let processID { down.postToPid(processID); up.postToPid(processID) }
        else { down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap) }
        return true
    }
}

/// Every item and type on the clipboard, held in memory for the length of one paste.
private struct ClipboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]
    init?(_ pasteboard: NSPasteboard) {
        let count = pasteboard.changeCount
        var items: [[(NSPasteboard.PasteboardType, Data)]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var types: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                // A representation that cannot be read cannot be put back, so refuse
                // to overwrite it.
                guard let data = item.data(forType: type) else { return nil }
                types.append((type, data))
            }
            items.append(types)
        }
        guard pasteboard.changeCount == count else { return nil }
        self.items = items
    }
    func restore(to pasteboard: NSPasteboard) -> Bool {
        let restored = items.map { saved -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in saved { item.setData(data, forType: type) }
            return item
        }
        pasteboard.clearContents()
        return restored.isEmpty || pasteboard.writeObjects(restored)
    }
}
