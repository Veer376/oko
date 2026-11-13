import AppKit
import ApplicationServices
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

enum HarnessError: Error, CustomStringConvertible {
    case stopped(String)
    var description: String { switch self { case .stopped(let reason): return reason } }
}

func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw HarnessError.stopped(reason) }
}

func axRead(_ element: AXUIElement, _ attribute: String) -> (CFTypeRef?, AXError) {
    AXUIElementSetMessagingTimeout(element, 0.5)
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return (error == .success ? value : nil, error)
}

func axElement(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return unsafeBitCast(value, to: AXUIElement.self)
}

func axText(_ element: AXUIElement, _ attribute: String) -> String? { axRead(element, attribute).0 as? String }
func axChildren(_ element: AXUIElement) -> [AXUIElement] { axRead(element, kAXChildrenAttribute).0 as? [AXUIElement] ?? [] }
func axCode(_ error: AXError) -> [String: Any] { ["code": error.rawValue, "name": String(describing: error)] }

func axRange(_ element: AXUIElement) -> CFRange? {
    guard let raw = axRead(element, kAXSelectedTextRangeAttribute).0,
          CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    let value = unsafeBitCast(raw, to: AXValue.self)
    var range = CFRange()
    return AXValueGetValue(value, .cfRange, &range) ? range : nil
}

func rangeJSON(_ range: CFRange?) -> Any {
    range.map { ["location": $0.location, "length": $0.length] } ?? NSNull()
}

// Describe differences without exposing any unrecognized draft text. Only
// classify the observed code units; exact equality still governs the result.
func safeTextDifference(actual: String, expected: String) -> [String: Any] {
    let observed = Array(actual.utf16), intended = Array(expected.utf16)
    let shared = min(observed.count, intended.count)
    var first = 0, suffix = 0
    while first < shared && observed[first] == intended[first] { first += 1 }
    while suffix < shared - first && observed[observed.count - suffix - 1] == intended[intended.count - suffix - 1] { suffix += 1 }
    func category(_ unit: UInt16) -> String {
        switch unit {
        case 0x20: return "space"
        case 0xa0: return "nonbreakingSpace"
        case 0xa: return "LF"
        case 0xd: return "CR"
        case 0x200b: return "zeroWidthSpace"
        case 0x200d: return "zeroWidthJoiner"
        case 0xfe0f: return "emojiVariationSelector"
        case 0xfffc: return "objectReplacement"
        case 0xfffd: return "replacement"
        case 0xd800...0xdbff: return "highSurrogate"
        case 0xdc00...0xdfff: return "lowSurrogate"
        default: return "other"
        }
    }
    let a = observed[first..<(observed.count - suffix)], e = intended[first..<(intended.count - suffix)]
    return ["firstDifferingUTF16Offset": first, "matchingSuffixLength": suffix,
            "actualLength": observed.count, "expectedLength": intended.count,
            "actualChangedUnitCategories": a.prefix(12).map(category),
            "expectedChangedUnitCategories": e.prefix(12).map(category)]
}

func setRange(_ element: AXUIElement, _ range: CFRange) throws {
    var range = range
    guard let value = AXValueCreate(.cfRange, &range) else { throw HarnessError.stopped("Could not encode selection range") }
    let error = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value)
    try require(error == .success, "AXSelectedTextRange refused: \(error.rawValue) \(error)")
}

func axFrame(_ element: AXUIElement) -> CGRect? {
    guard let rawPoint = axRead(element, kAXPositionAttribute).0,
          let rawSize = axRead(element, kAXSizeAttribute).0,
          CFGetTypeID(rawPoint) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(unsafeBitCast(rawPoint, to: AXValue.self), .cgPoint, &point),
          AXValueGetValue(unsafeBitCast(rawSize, to: AXValue.self), .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}

func findPath(_ root: AXUIElement, _ target: AXUIElement, budget: inout Int, depth: Int = 0) -> [Int]? {
    guard budget > 0, depth <= 40 else { return nil }
    budget -= 1
    if CFEqual(root, target) { return [] }
    for (index, child) in axChildren(root).enumerated() {
        if let tail = findPath(child, target, budget: &budget, depth: depth + 1) { return [index] + tail }
    }
    return nil
}

struct ClipboardSnapshot {
    struct Item { let types: [(NSPasteboard.PasteboardType, Data)] }
    let items: [Item]
    let changeCount: Int

    init(items: [Item], changeCount: Int) {
        self.items = items; self.changeCount = changeCount
    }

    init(_ pasteboard: NSPasteboard = .general) throws {
        changeCount = pasteboard.changeCount
        items = try (pasteboard.pasteboardItems ?? []).map { item in
            Item(types: try item.types.map { type in
                guard let data = item.data(forType: type) else {
                    throw HarnessError.stopped("Clipboard representation could not be materialized; refusing to overwrite")
                }
                return (type, data)
            })
        }
        try require(pasteboard.changeCount == changeCount, "Clipboard changed while being saved")
    }

    func fingerprint(sortTypes: Bool = false) -> String {
        var hash = SHA256()
        func add(_ bytes: Data) { hash.update(data: Data("\(bytes.count):".utf8)); hash.update(data: bytes) }
        add(Data(String(items.count).utf8))
        for item in items {
            add(Data(String(item.types.count).utf8))
            let types = sortTypes ? item.types.sorted { $0.0.rawValue < $1.0.rawValue } : item.types
            for (type, data) in types { add(Data(type.rawValue.utf8)); add(data) }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var metadata: [String: Any] { ["itemCount": items.count, "changeCount": changeCount, "sha256": fingerprint()] }

    func restore(_ pasteboard: NSPasteboard = .general) throws -> Bool {
        let restored = try items.map { saved -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in saved.types {
                try require(item.setData(data, forType: type), "Clipboard item type is not writable")
            }
            return item
        }
        pasteboard.clearContents()
        let written = restored.isEmpty || pasteboard.writeObjects(restored)
        let after = try ClipboardSnapshot(pasteboard)
        return written && after.fingerprint(sortTypes: true) == fingerprint(sortTypes: true)
    }
}

func clipboardRoundTripProbe(reference: String?) throws -> [String: Any] {
    let original = try ClipboardSnapshot()
    let scratch = NSPasteboard.withUniqueName()
    defer { scratch.releaseGlobally() }
    let same = try original.restore(scratch)
    let copy = try ClipboardSnapshot(scratch)
    var reorderedMatch = false
    if let reference, original.items.count == 1, original.items[0].types.count <= 6 {
        // Compare the old ordered digest against possible enumeration orders;
        // never serialize representations from the user's clipboard.
        var types = original.items[0].types
        func checkOrders(_ start: Int) {
            if reorderedMatch { return }
            if start == types.count {
                let reordered = ClipboardSnapshot(items: [.init(types: types)], changeCount: original.changeCount)
                reorderedMatch = reordered.fingerprint() == reference
                return
            }
            for i in start..<types.count {
                types.swapAt(start, i)
                checkOrders(start + 1)
                types.swapAt(start, i)
            }
        }
        checkOrders(0)
    }
    return ["stage": "clipboard_probe", "general": original.metadata, "referenceMatchesAnyTypeOrder": reorderedMatch,
            "sameItemAndTypeData": same, "sameTypeOrder": original.fingerprint() == copy.fingerprint(),
            "sameGeneralChangeCount": NSPasteboard.general.changeCount == original.changeCount,
            "typeCountsBefore": original.items.map { $0.types.count }, "typeCountsAfter": copy.items.map { $0.types.count }]
}

func keyPair(code: CGKeyCode, flags: CGEventFlags = [], text: String? = nil, pid: pid_t? = nil) throws {
    // Do not emit either Return (36) or keypad Enter (76), under any command.
    try require(code != 36 && code != 76, "Return/Enter is prohibited")
    guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else {
        throw HarnessError.stopped("CGEvent construction failed")
    }
    down.flags = flags; up.flags = flags
    if let text {
        let units = Array(text.utf16)
        units.withUnsafeBufferPointer { buffer in
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress!)
            up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress!)
        }
    }
    if let pid { down.postToPid(pid); up.postToPid(pid) }
    else { down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap) }
}

func paste(_ text: String) throws -> [String: Any] {
    let original = try ClipboardSnapshot()
    let scratch = NSPasteboard.withUniqueName()
    defer { scratch.releaseGlobally() }
    try require(try original.restore(scratch), "Clipboard snapshot cannot be restored on a private pasteboard; general clipboard untouched")
    let pasteboard = NSPasteboard.general
    try require(pasteboard.changeCount == original.changeCount, "Clipboard changed before paste; general clipboard untouched")
    var posted = false
    var failure: Error?
    pasteboard.clearContents()
    do {
        try require(pasteboard.setString(text, forType: .string), "Pasteboard write failed")
        try keyPair(code: 9, flags: .maskCommand)
        posted = true
        // Give the application time to consume the pasteboard before restoration.
        Thread.sleep(forTimeInterval: 0.4)
    } catch { failure = error }
    let restored = try original.restore()
    try require(restored, "CLIPBOARD RESTORATION FAILED; stop the run")
    if let failure { throw failure }
    return ["commandVPosted": posted, "clipboardRestoredAndVerified": restored,
            "before": original.metadata, "after": try ClipboardSnapshot().metadata,
            "restorationComparison": "same item order and same bytes for every type, ignoring type enumeration order"]
}

struct Plan {
    let id: String, method: String, operation: String, textCase: String, situation: String
    let repetition: Int
    let baseline: String, payload: String, expected: String
    let range: CFRange
}

struct Captured {
    let field: AXUIElement, window: AXUIElement
    let pid: pid_t, launched: Date, bundle: String
    let path: [Int], windowID: CGWindowID, windowFrame: CGRect, fieldFrame: CGRect
    let capturedAt: Date, uptime: TimeInterval
    let value: String, range: CFRange
    let metadata: [String: Any]
}

@MainActor final class AXHarness {
    let bundle: String, output: URL
    var plan: Plan?, captured: Captured?
    var allowed = Set([""])
    var pending: [String: [String: Any]] = [:]
    var sessionConfirmed = false
    var setupEvidence: [String: Any] = [:]
    var fixture: String?
    var gmail = false

    func fixtureRoot(_ field: AXUIElement) throws -> AXUIElement {
        var node = field
        for _ in 0..<40 {
            if axText(node, kAXRoleAttribute) == "AXWebArea" {
                let raw = axRead(node, "AXURL").0
                let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:))
                let expected = output.appendingPathComponent("fixture.html").standardizedFileURL.path
                try require(url?.isFileURL == true && url?.standardizedFileURL.path == expected,
                            "Focused web area is not the exact local fixture; refusing access")
                return node
            }
            guard let parent = axElement(axRead(node, kAXParentAttribute).0) else { break }
            node = parent
        }
        throw HarnessError.stopped("Cannot establish the exact local fixture web area")
    }

    func fixtureModel(_ field: AXUIElement, expected: String) throws -> [String: Any] {
        guard let fixture else { return ["applicable": false] }
        let root = try fixtureRoot(field), identifier = "oko-" + fixture
        var budget = 3000, rawStatus: String?
        func search(_ node: AXUIElement, depth: Int) {
            guard budget > 0, depth <= 35, rawStatus == nil else { return }
            budget -= 1
            // All content below this verified file:// web area is our fixture.
            for name in [kAXValueAttribute, kAXTitleAttribute] {
                if let value = axText(node, name), value.hasPrefix(identifier + " events="), value.contains("\nDOM=") {
                    rawStatus = value; return
                }
            }
            for child in axChildren(node) { search(child, depth: depth + 1) }
        }
        search(root, depth: 0)
        guard let status = rawStatus, let domStart = status.range(of: "\nDOM="), let modelStart = status.range(of: "\nMODEL=") else {
            throw HarnessError.stopped("Fixture's labelled event counters/model status is unavailable through fresh AX")
        }
        let countsString = String(status[status.index(status.startIndex, offsetBy: identifier.count + 8)..<domStart.lowerBound])
        let domJSON = String(status[domStart.upperBound..<modelStart.lowerBound])
        let modelJSON = String(status[modelStart.upperBound...])
        let dom = try JSONSerialization.jsonObject(with: Data(domJSON.utf8), options: [.fragmentsAllowed]) as? String
        let model = try JSONSerialization.jsonObject(with: Data(modelJSON.utf8), options: [.fragmentsAllowed]) as? String
        let counts = try JSONSerialization.jsonObject(with: Data(countsString.utf8))
        return ["applicable": true, "field": fixture, "counts": counts,
                "DOM": dom.map { allowed.contains($0) ? $0 : "[unexpected value omitted]" } as Any? ?? NSNull(),
                "MODEL": model.map { allowed.contains($0) ? $0 : "[unexpected value omitted]" } as Any? ?? NSNull(),
                "DOMMatchesExpected": dom == expected, "modelMatchesExpected": model == expected]
    }

    init(bundle: String, output: URL) {
        self.bundle = bundle; self.output = output
        // Re-enter only text previously generated and logged by this harness.
        if let data = try? Data(contentsOf: output.appendingPathComponent("results.jsonl")),
           let text = String(data: data, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                guard let record = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                for key in ["payload", "expected"] { if let value = record[key] as? String { allowed.insert(value) } }
                if let capture = record["capture"] as? [String: Any], let value = capture["value"] as? String { allowed.insert(value) }
            }
        }
        let setups = output.appendingPathComponent("setups", isDirectory: true)
        for file in (try? FileManager.default.contentsOfDirectory(at: setups, includingPropertiesForKeys: nil)) ?? [] {
            guard file.pathExtension == "json", let data = try? Data(contentsOf: file),
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for key in ["baseline", "payload", "expected"] {
                if let value = record[key] as? String { allowed.insert(value) }
            }
        }
    }

    func frontField() throws -> (AXUIElement, AXUIElement, NSRunningApplication, AXError) {
        try require(sessionConfirmed, "A present user must confirm the safe composer before access")
        try require(AXIsProcessTrusted() && CGPreflightScreenCaptureAccess(), "Permission gate failed; stop without requesting access")
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundle else {
            throw HarnessError.stopped("The confirmed target application is not frontmost")
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        _ = axRead(element, kAXRoleAttribute)
        let manual = AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 0.05)
        guard let window = axElement(axRead(element, kAXFocusedWindowAttribute).0),
              let field = axElement(axRead(element, kAXFocusedUIElementAttribute).0)
                ?? axElement(axRead(window, kAXFocusedUIElementAttribute).0) else {
            throw HarnessError.stopped("Focused window or focused text element is unavailable")
        }
        let role = axText(field, kAXRoleAttribute) ?? ""
        let subrole = axText(field, kAXSubroleAttribute) ?? ""
        try require(["AXTextArea", "AXTextField", "AXTextView", "AXComboBox"].contains(role), "Focused element is not a supported text editor: \(role)")
        try require(!subrole.localizedCaseInsensitiveContains("secure") && !subrole.localizedCaseInsensitiveContains("password"), "Protected editor refused")
        if let fixture {
            _ = try fixtureRoot(field)
            let label = "OKO fixture " + (fixture == "editable" ? "contenteditable" : fixture)
            try require([kAXTitleAttribute, kAXDescriptionAttribute].compactMap { axText(field, $0) }.contains(label),
                        "Focused field does not match the confirmed fixture control")
        }
        if gmail { try requireGmailBody(field) }
        return (field, window, app, manual)
    }

    @discardableResult func requireGmailBody(_ field: AXUIElement) throws -> AXUIElement {
        let labels = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { axText(field, $0) }
        try require(axText(field, kAXRoleAttribute) == "AXTextArea" && labels.contains("Message Body"),
                    "Focus is not on a Gmail editor labelled Message Body")
        return try gmailWebArea(containing: field)
    }

    func gmailWebArea(containing field: AXUIElement) throws -> AXUIElement {
        var node = field
        for _ in 0..<40 {
            if axText(node, kAXRoleAttribute) == "AXWebArea" {
                let raw = axRead(node, "AXURL").0
                let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:))
                try require(url?.scheme == "https" && url?.host == "mail.google.com", "Focused editor is not on Gmail")
                return node
            }
            guard let parent = axElement(axRead(node, kAXParentAttribute).0) else { break }
            node = parent
        }
        throw HarnessError.stopped("Cannot verify the Gmail web area")
    }

    func gmailInspect() throws -> [String: Any] {
        try require(gmail, "Gmail inspection requires a confirmed Gmail session")
        let (field, window, app, _) = try frontField()
        let root = try requireGmailBody(field)
        let rawURL = axRead(root, "AXURL").0
        let url = (rawURL as? URL) ?? (rawURL as? String).flatMap(URL.init(string:))
        let recognized = Set(["Compose", "Drafts", "Save & close", "Save & Close", "Close", "Minimize",
                              "Discard draft", "Message Body", "Subject", "Recipients", "To", "Cc", "Bcc"])
        var budget = 2000, controls: [[String: Any]] = [], parents: [String] = [], containers: [AXUIElement] = []
        var node = field
        for _ in 0..<32 {
            containers.append(node)
            parents.append(axText(node, kAXRoleAttribute) ?? "unknown")
            if CFEqual(node, root) { break }
            guard let parent = axElement(axRead(node, kAXParentAttribute).0) else { break }
            node = parent
        }
        func visit(_ node: AXUIElement, depth: Int, owner: Int) {
            guard budget > 0 && depth <= 36 else { return }; budget -= 1
            let role = axText(node, kAXRoleAttribute) ?? ""
            let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { axText(node, $0) }
            if let label = labels.first(where: { recognized.contains($0) }) {
                controls.append(["role": role, "label": label, "bodyAncestorIndex": owner])
            }
            for child in axChildren(node) { visit(child, depth: depth + 1, owner: owner) }
        }
        // Walk each sibling subtree once, nearest composer controls first.
        visit(field, depth: 0, owner: 0)
        for i in containers.indices.dropFirst() {
            for child in axChildren(containers[i]) where !CFEqual(child, containers[i-1]) {
                visit(child, depth: 0, owner: i)
            }
        }
        let winRows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let ownFrames = winRows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { $0[kCGWindowBounds as String] as? [String: Any] }
        let value = try safeValue(field)
        return ["stage": "gmail_inspected", "inDrafts": url?.fragment?.hasPrefix("drafts") ?? false,
                "bodyEmpty": value.isEmpty, "ancestors": parents, "recognizedControls": controls,
                "axWindowFrame": axFrame(window).map { NSStringFromRect($0) } as Any? ?? NSNull(), "quartzWindowFrames": ownFrames]
    }

    func isFocused(_ field: AXUIElement) -> Bool {
        axElement(axRead(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute).0)
            .map { CFEqual($0, field) } == true
    }

    func safeValue(_ field: AXUIElement) throws -> String {
        guard let raw = axText(field, kAXValueAttribute) else {
            throw HarnessError.stopped("Target value unreadable; cannot prove safe synthetic setup")
        }
        let value = logicalValue(raw)
        if gmail && !allowed.contains(value) {
            throw HarnessError.stopped("Gmail body value not recognized; UTF-16 length \(raw.utf16.count), line-break-only \(!raw.isEmpty && raw.allSatisfy(\.isNewline)); no content logged or input delivered")
        }
        try require(allowed.contains(value), "Target contains text not generated by this session; no contents logged and no input delivered")
        return value
    }

    func logicalValue(_ raw: String) -> String {
        // Chromium rich editors can expose a single layout newline in an
        // empty editor. Preserve every nonempty payload byte for comparisons.
        gmail && raw == "\n" ? "" : raw
    }

    func freshFixtureField() async throws {
        guard let fixture else { return }
        let (current, _, app, _) = try frontField()
        _ = try fixtureRoot(current)
        // Reload only the verified local fixture. This creates a new DOM field
        // and undo history instead of pretending a reset control is fresh.
        try keyPair(code: 15, flags: .maskCommand)
        try await Task.sleep(for: .milliseconds(800))
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                    "Foreground changed while reloading the fixture")
        let application = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = axElement(axRead(application, kAXFocusedWindowAttribute).0) else {
            throw HarnessError.stopped("Reloaded fixture window unavailable")
        }
        let expected = output.appendingPathComponent("fixture.html").standardizedFileURL.path
        let label = "OKO fixture " + (fixture == "editable" ? "contenteditable" : fixture)
        var budget = 3000
        func search(_ node: AXUIElement, verified: Bool, depth: Int) -> AXUIElement? {
            guard budget > 0, depth < 40 else { return nil }; budget -= 1
            var verified = verified
            let role = axText(node, kAXRoleAttribute)
            if role == "AXWebArea" {
                let raw = axRead(node, "AXURL").0
                let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:))
                guard url?.isFileURL == true && url?.standardizedFileURL.path == expected else { return nil }
                verified = true
            }
            if verified, ["AXTextField", "AXTextArea"].contains(role ?? ""),
               [kAXTitleAttribute, kAXDescriptionAttribute].compactMap({ axText(node, $0) }).contains(label) { return node }
            for child in axChildren(node) {
                if let field = search(child, verified: verified, depth: depth + 1) { return field }
            }
            return nil
        }
        guard let field = search(window, verified: false, depth: 0) else {
            throw HarnessError.stopped("Fresh field absent from the exact reloaded local fixture")
        }
        let error = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        try require(error == .success, "Fresh fixture focus refused: \(error.rawValue)")
        try await Task.sleep(for: .milliseconds(200))
        try require(axText(field, kAXValueAttribute) == "", "Fresh fixture is not empty")
    }

    func makePlan(_ request: [String: Any], id: String = "OKO-7F3A-" + UUID().uuidString) throws -> Plan {
        let method = request["method"] as? String ?? "A", op = request["operation"] as? String ?? "O1"
        let textCase = request["textCase"] as? String ?? "T1", situation = request["situation"] as? String ?? "F"
        let repetition = request["repetition"] as? Int ?? 1
        try require(["A", "B", "C1", "C2", "D"].contains(method), "Unknown method")
        try require(["O1", "O1-empty", "O2", "O3"].contains(op), "Unknown operation")
        try require(["T1", "T2"].contains(textCase), "Unknown text case")
        try require(["F", "L", "W1", "W2"].contains(situation), "Unknown situation")
        try require((1...3).contains(repetition), "Repetition must be 1, 2 or 3")
        try require(!["C1", "C2"].contains(method) || textCase == "T1", "Key typing is single-line T1 only")
        let setup = id + "-setup"
        var payload = "\(id) synthetic insert"
        if textCase == "T2" {
            payload = "\(id) This is a synthetic draft for a controlled composer test. It includes \"quoted words\", an apostrophe in don't, and an emoji 🧪. No recipient or real message belongs to this experiment. The draft stays unsent while its value and selection are measured.\n\n"
                + "\(id) The second paragraph checks plain text with punctuation, spaces, and multiple sentences. Its only purpose is to compare the accessibility surface, the visible composer, and the application's own draft model. Any disagreement is evidence, including an apparently successful API call.\n\n"
                + "\(id) यह केवल परीक्षण के लिए बनाया गया पाठ है। इसे भेजना नहीं है। The final paragraph makes the payload roughly nine hundred characters while keeping every word synthetic. Clipboard restoration, focus, pointer position, and undo are checked independently."
        }
        let baseline: String, range: CFRange
        switch op {
        case "O1-empty": baseline = ""; range = CFRange(location: 0, length: 0)
        case "O2": baseline = "before \(setup) after"; range = CFRange(location: 7, length: setup.utf16.count)
        case "O3": baseline = "\(setup) first line\nsecond line"; range = CFRange(location: 0, length: baseline.utf16.count)
        default: baseline = "before \(setup) after"; range = CFRange(location: 7, length: 0)
        }
        let expected = (baseline as NSString).replacingCharacters(in: NSRange(location: range.location, length: range.length), with: payload)
        return Plan(id: id, method: method, operation: op, textCase: textCase, situation: situation,
                    repetition: repetition, baseline: baseline, payload: payload, expected: expected, range: range)
    }

    func prepare(_ request: [String: Any], planned: Plan? = nil) async throws -> [String: Any] {
        try require(captured == nil, "Finish the captured attempt before preparing another field")
        try await freshFixtureField()
        let plan = try planned ?? makePlan(request)
        let setups = output.appendingPathComponent("setups", isDirectory: true)
        try FileManager.default.createDirectory(at: setups, withIntermediateDirectories: true)
        try writeJSON(["id": plan.id, "baseline": plan.baseline, "payload": plan.payload, "expected": plan.expected],
                      to: setups.appendingPathComponent(plan.id + ".json"))
        let (field, _, _, _) = try frontField()
        let previous = try safeValue(field)
        if gmail { try require(previous.isEmpty, "Gmail requires a new, empty test draft for each trial") }
        try setRange(field, CFRange(location: 0, length: previous.utf16.count))
        if gmail { try require(isFocused(field), "Gmail body lost focus before setup") }
        var setup: [String: Any] = [:]
        if plan.baseline.isEmpty && previous.isEmpty {
            setup = ["alreadyEmpty": true]
        } else if plan.baseline.isEmpty {
            // Baseline preparation must not depend on the insertion method
            // under test. A browser can ignore AXSelectedText writes entirely.
            try keyPair(code: 0, flags: .maskCommand)
            try keyPair(code: 51)
            setup = ["syntheticSetupDeletion": "Command-A then Backspace; no Return/Enter"]
        } else {
            allowed.insert(plan.baseline)
            setup = try paste(plan.baseline)
        }
        try await Task.sleep(for: .milliseconds(150))
        let raw = axText(field, kAXValueAttribute)
        let actual = raw.map(logicalValue)
        try require(actual == plan.baseline, "Setup did not round-trip; do not measure a malformed baseline")
        try setRange(field, plan.range)
        // Chromium can acknowledge an AX write before its exposed selection
        // cache has caught up. Settle setup only; insertion timing stays intact.
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let current = axRange(field), current.location == plan.range.location && current.length == plan.range.length { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard let range = axRange(field) else { throw HarnessError.stopped("Setup selection range is unreadable") }
        try require(range.location == plan.range.location && range.length == plan.range.length, "Setup selection range differs")
        allowed.insert(plan.payload); allowed.insert(plan.expected)
        self.plan = plan
        if fixture != nil { setup["freshField"] = "Reloaded the verified local file; new DOM and undo history" }
        if gmail { setup["freshField"] = "User confirmed a new recipient-free draft; verified empty Gmail body" }
        if gmail && raw == "\n" && plan.baseline.isEmpty { setup["rawAXEmptyValue"] = "\n" }
        setupEvidence = setup
        if fixture != nil { setupEvidence["fixtureModel"] = try fixtureModel(field, expected: plan.baseline) }
        return ["stage": "prepared", "id": plan.id, "baseline": plan.baseline, "payload": plan.payload,
                "payloadCharacters": plan.payload.count, "range": rangeJSON(plan.range), "setup": setup]
    }

    func capture() throws -> [String: Any] {
        guard let plan else { throw HarnessError.stopped("Prepare first") }
        let (field, window, app, manual) = try frontField()
        let value = try safeValue(field)
        try require(value == plan.baseline, "Baseline changed before capture")
        let target = try captureTarget(field: field, window: window, app: app, manual: manual,
                                       value: value, expectedRange: plan.range)
        captured = target
        return ["stage": "captured", "id": plan.id, "capture": target.metadata]
    }

    func captureTarget(field: AXUIElement, window: AXUIElement, app: NSRunningApplication, manual: AXError,
                       value: String, expectedRange: CFRange?) throws -> Captured {
        guard let range = axRange(field), let launched = app.launchDate,
              let windowFrame = axFrame(window), let fieldFrame = axFrame(field) else {
            throw HarnessError.stopped("Capture identity, bounds or selection range unavailable")
        }
        var budget = 12000
        guard let path = findPath(window, field, budget: &budget) else { throw HarnessError.stopped("Cannot construct a fresh-lookup path to the focused field") }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let matches = windows.filter { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let raw = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return false }
            return abs(frame.minX - windowFrame.minX) < 2 && abs(frame.minY - windowFrame.minY) < 2
                && abs(frame.width - windowFrame.width) < 2 && abs(frame.height - windowFrame.height) < 2
        }
        try require(matches.count == 1, "Cannot uniquely associate AX window with a screenshot window")
        guard let windowID = matches.first?[kCGWindowNumber as String] as? UInt32 else { throw HarnessError.stopped("Window ID missing") }
        var attributes: [String: Any] = [:]
        for name in [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                     kAXIdentifierAttribute, kAXPlaceholderValueAttribute] {
            let read = axRead(field, name)
            attributes[name] = ["value": read.0 as? String as Any? ?? NSNull(), "error": axCode(read.1)]
        }
        for name in [kAXValueAttribute, kAXSelectedTextAttribute, kAXSelectedTextRangeAttribute] {
            var settable = DarwinBoolean(false)
            let error = AXUIElementIsAttributeSettable(field, name as CFString, &settable)
            attributes[name + "Settable"] = ["value": settable.boolValue, "error": axCode(error)]
        }
        let selected = axText(field, kAXSelectedTextAttribute)
        try require(range.location >= 0 && range.location <= value.utf16.count && range.length >= 0 &&
                    range.length <= value.utf16.count - range.location, "Selection range is outside the readable value")
        let expectedSelection = (value as NSString).substring(with: NSRange(location: range.location, length: range.length))
        let metadata: [String: Any] = ["attributes": attributes, "value": value,
            "selectedText": selected == expectedSelection ? (selected as Any? ?? NSNull()) : "[unreadable or differs; omitted]",
            "selectedRange": rangeJSON(range), "valueReadable": true,
            "selectionReadableCorrectly": selected == expectedSelection,
            "rangeReadableCorrectly": expectedRange.map { range.location == $0.location && range.length == $0.length } ?? true,
            "manualAccessibility": axCode(manual), "freshLookupPath": path, "windowID": windowID,
            "fixture": fixture as Any? ?? NSNull()]
        return Captured(field: field, window: window, pid: app.processIdentifier, launched: launched,
                            bundle: bundle, path: path, windowID: windowID, windowFrame: windowFrame,
                            fieldFrame: fieldFrame, capturedAt: Date(), uptime: ProcessInfo.processInfo.systemUptime,
                            value: value, range: range, metadata: metadata)
    }

    func freshField(_ captured: Captured) throws -> AXUIElement {
        guard let app = NSRunningApplication(processIdentifier: captured.pid), !app.isTerminated,
              app.bundleIdentifier == captured.bundle, app.launchDate == captured.launched else {
            throw HarnessError.stopped("Captured process ended or changed")
        }
        let freshApp = AXUIElementCreateApplication(captured.pid)
        let windows = axRead(freshApp, kAXWindowsAttribute).0 as? [AXUIElement] ?? []
        guard var node = windows.first(where: { CFEqual($0, captured.window) }) else {
            throw HarnessError.stopped("Captured window absent from fresh application lookup")
        }
        let root = node
        for index in captured.path {
            let children = axChildren(node)
            guard children.indices.contains(index) else { break }
            node = children[index]
        }
        if !CFEqual(node, captured.field), gmail {
            var budget = 14000
            if let newPath = findPath(root, captured.field, budget: &budget) {
                node = root
                for index in newPath {
                    let children = axChildren(node)
                    guard children.indices.contains(index) else { break }
                    node = children[index]
                }
            }
        }
        try require(CFEqual(node, captured.field), "Fresh path resolved to another element; no substitute read")
        return node
    }

    func sideEffects(_ captured: Captured) throws -> [String: Any] {
        let front = NSWorkspace.shared.frontmostApplication
        let focus = axElement(axRead(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute).0)
        let pointer = CGEvent(source: nil)?.location ?? .zero
        return ["frontmostBundleID": front?.bundleIdentifier as Any? ?? NSNull(),
                "frontmostPID": front?.processIdentifier as Any? ?? NSNull(),
                "focusedRole": focus.flatMap { axText($0, kAXRoleAttribute) } as Any? ?? NSNull(),
                "focusedElementHash": focus.map { String(CFHash($0)) } as Any? ?? NSNull(),
                "focusIsCapturedTarget": focus.map { CFEqual($0, captured.field) } ?? false,
                "pointer": ["x": pointer.x, "y": pointer.y], "clipboard": try ClipboardSnapshot().metadata]
    }

    func apply(_ method: String, captured: Captured, payload: String, fullValue: String, range: CFRange) throws -> [String: Any] {
        switch method {
        case "A":
            try setRange(captured.field, range)
            let error = AXUIElementSetAttributeValue(captured.field, kAXSelectedTextAttribute as CFString, payload as CFString)
            return ["api": "AXSelectedText", "error": axCode(error)]
        case "B":
            let error = AXUIElementSetAttributeValue(captured.field, kAXValueAttribute as CFString, fullValue as CFString)
            return ["api": "AXValue", "error": axCode(error)]
        case "C1", "C2":
            try require(!payload.contains(where: { $0.isNewline }), "Unicode key typing refuses multiline text")
            try setRange(captured.field, range)
            for character in payload {
                try keyPair(code: 0, text: String(character), pid: method == "C1" ? captured.pid : nil)
                Thread.sleep(forTimeInterval: 0.004)
            }
            if payload.isEmpty { try keyPair(code: 51, pid: method == "C1" ? captured.pid : nil) }
            return ["api": method == "C1" ? "CGEvent.postToPid" : "CGEvent.post.cghidEventTap", "postedCharacters": payload.count]
        case "D":
            try setRange(captured.field, range)
            return try paste(payload)
        default: throw HarnessError.stopped("Unknown method")
        }
    }

    func screenshot(_ captured: Captured, name: String) async throws -> String {
        guard let freshFrame = axFrame(try freshField(captured)) else { throw HarnessError.stopped("Fresh target bounds unavailable") }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == captured.windowID && $0.owningApplication?.processID == captured.pid }) else {
            throw HarnessError.stopped("Exact target screenshot window unavailable")
        }
        try require(window.frame == captured.windowFrame, "Window moved or resized; screenshot crop refused")
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false; configuration.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        // Pasting can scroll a web page. A capture-time rectangle can then
        // point at another control even though the retained AX handle is valid.
        try require(axFrame(try freshField(captured)) == freshFrame, "Target moved while screenshot was captured; no crop persisted")
        let frame = freshFrame.intersection(window.frame)
        try require(!frame.isEmpty, "Composer screenshot bounds unavailable")
        let sx = CGFloat(image.width) / window.frame.width, sy = CGFloat(image.height) / window.frame.height
        let crop = CGRect(x: (frame.minX - window.frame.minX) * sx, y: (frame.minY - window.frame.minY) * sy,
                          width: frame.width * sx, height: frame.height * sy).integral
        guard let cropped = image.cropping(to: crop) else { throw HarnessError.stopped("Composer crop failed") }
        let directory = output.appendingPathComponent("screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(name + ".png")
        guard let destination = CGImageDestinationCreateWithURL(path as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw HarnessError.stopped("PNG destination failed")
        }
        CGImageDestinationAddImage(destination, cropped, nil)
        try require(CGImageDestinationFinalize(destination), "PNG encoding failed")
        return path.path
    }

    func insert() async throws -> [String: Any] {
        guard let plan, let captured else { throw HarnessError.stopped("Capture before inserting") }
        let before = try sideEffects(captured)
        let elapsed = ProcessInfo.processInfo.systemUptime - captured.uptime
        if plan.situation == "F" || plan.situation == "L" {
            try require(before["focusIsCapturedTarget"] as? Bool == true, "F/L target lost focus; no insertion")
        }
        if plan.situation == "L" { try require(elapsed >= 60, "L requires at least 60 seconds after capture") }
        if plan.situation == "W1" {
            try require(before["frontmostBundleID"] as? String == bundle && before["focusIsCapturedTarget"] as? Bool == false,
                        "W1 requires another safe window or tab of the same app")
        }
        var decoy: AXUIElement?
        if plan.situation == "W2" {
            try require(before["frontmostBundleID"] as? String == "com.apple.TextEdit" && bundle != "com.apple.TextEdit",
                        "W2 requires a different-app TextEdit decoy; TextEdit target cannot satisfy this condition")
            decoy = axElement(axRead(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute).0)
            try require(decoy.flatMap { axText($0, kAXValueAttribute) } == "", "W2 decoy is not readable and empty")
        }
        let validity = axRead(captured.field, kAXRoleAttribute).1
        let started = ProcessInfo.processInfo.systemUptime
        var call: [String: Any]
        if validity == .success {
            do { call = try apply(plan.method, captured: captured, payload: plan.payload, fullValue: plan.expected, range: plan.range) }
            catch { call = ["harnessError": String(describing: error)] }
        } else { call = ["error": axCode(validity), "notDelivered": true] }
        let ms = (ProcessInfo.processInfo.systemUptime - started) * 1000
        try await Task.sleep(for: .milliseconds(300))
        let after = try sideEffects(captured)
        var v1: [String: Any]
        do {
            let field = try freshField(captured)
            let raw = axText(field, kAXValueAttribute)
            let actual = raw.map(logicalValue)
            v1 = ["lookedUpFromApplication": true, "matchesExpected": actual == plan.expected,
                  "value": actual.map { allowed.contains($0) ? $0 : "[unexpected value omitted]" } as Any? ?? NSNull()]
            if gmail && raw == "\n" { v1["rawAXEmptyValue"] = "\n" }
            if gmail, let actual, actual != plan.expected {
                v1["difference"] = safeTextDifference(actual: actual, expected: plan.expected)
            }
        } catch { v1 = ["matchesExpected": false, "unverifiable": String(describing: error)] }
        var screen: [String: Any]
        do { screen = ["path": try await screenshot(captured, name: plan.id), "frameSource": "fresh AX lookup before and after capture", "visuallyReviewed": false] }
        catch { screen = ["error": String(describing: error), "visuallyReviewed": false] }
        var model: [String: Any] = ["applicable": false]
        if fixture != nil {
            do { model = try fixtureModel(try freshField(captured), expected: plan.expected) }
            catch { model = ["applicable": true, "unverifiable": String(describing: error)] }
        }
        let decoyValue = decoy.flatMap { axText($0, kAXValueAttribute) }
        let wrongDecoy = decoy != nil && decoyValue != nil && decoyValue != ""
        if let decoyValue, allowed.contains(decoyValue) { allowed.insert(decoyValue) }
        var record: [String: Any] = ["schemaVersion": 1, "id": plan.id, "recordedAt": Date().ISO8601Format(),
            "app": bundle, "surface": gmail ? "gmail" : (fixture ?? "native"),
            "method": plan.method, "operation": plan.operation, "textCase": plan.textCase,
            "situation": plan.situation, "repetition": plan.repetition, "capture": captured.metadata,
            "capturedAt": captured.capturedAt.ISO8601Format(), "captureToInsertMS": elapsed * 1000,
            "keptHandleValidityBeforeInsert": axCode(validity), "payload": plan.payload, "expected": plan.expected,
            "call": call, "setup": setupEvidence, "insertMS": ms, "before": before, "after": after, "V1": v1, "V2": screen,
            "fixtureModel": model,
            "decoy": ["applicable": decoy != nil, "unchanged": decoy == nil || decoyValue == "",
                      "WRONG_PLACE": wrongDecoy]]
        // Collect undo evidence before resetting this field. Classification still
        // waits for independent visual/model review; AX success never promotes it.
        if !gmail, v1["matchesExpected"] as? Bool == true { record["undo"] = await undo(plan: plan, captured: captured) }
        pending[plan.id] = record
        let pendingDir = output.appendingPathComponent("pending", isDirectory: true)
        try FileManager.default.createDirectory(at: pendingDir, withIntermediateDirectories: true)
        try writeJSON(record, to: pendingDir.appendingPathComponent(plan.id + ".json"))
        self.captured = nil; self.plan = nil
        return ["stage": "awaiting_visual_and_model_review", "attempt": record]
    }

    func review(_ request: [String: Any]) async throws -> [String: Any] {
        guard let id = request["id"] as? String else { throw HarnessError.stopped("No matching pending attempt") }
        var record = try pending[id] ?? gmailPending(id)
        let v1 = record["V1"] as? [String: Any] ?? [:], screen = record["V2"] as? [String: Any] ?? [:]
        let screenMatch = request["screenMatches"] as? Bool
        try require(screenMatch == nil || screen["path"] != nil, "Cannot review a missing screenshot")
        let native = ["com.apple.TextEdit", "com.apple.Notes", "com.apple.mail"].contains(bundle)
        let fixtureModel = record["fixtureModel"] as? [String: Any] ?? [:]
        let reopened = record["gmailReopen"] as? [String: Any]
        let model = record["surface"] as? String == "gmail" ? reopened?["matchesExpected"] as? Bool
            : native ? true : (request["modelMatches"] as? Bool ?? fixtureModel["modelMatchesExpected"] as? Bool)
        let before = record["before"] as? [String: Any] ?? [:], after = record["after"] as? [String: Any] ?? [:]
        let beforeClipboard = before["clipboard"] as? [String: Any] ?? [:], afterClipboard = after["clipboard"] as? [String: Any] ?? [:]
        var changes: [String] = []
        for key in ["frontmostPID", "focusedElementHash", "pointer"] {
            let old = try JSONSerialization.data(withJSONObject: [key: before[key] ?? NSNull()], options: [.sortedKeys])
            let new = try JSONSerialization.data(withJSONObject: [key: after[key] ?? NSNull()], options: [.sortedKeys])
            if old != new { changes.append(key) }
        }
        if beforeClipboard["sha256"] as? String != afterClipboard["sha256"] as? String { changes.append("clipboardContents") }
        let decoy = record["decoy"] as? [String: Any] ?? [:], call = record["call"] as? [String: Any] ?? [:]
        let error = call["error"] as? [String: Any]
        let v1Matches = v1["matchesExpected"] as? Bool == true
        let classification: String
        if decoy["WRONG_PLACE"] as? Bool == true || request["wrongPlace"] as? Bool == true { classification = "WRONG-PLACE" }
        else if v1Matches && (screenMatch == false || model == false) { classification = "AX-ONLY" }
        else if let code = error?["code"] as? Int, code != 0 { classification = "REFUSED" }
        else if call["harnessError"] != nil || screenMatch == nil || model == nil || v1["unverifiable"] != nil {
            classification = "SKIPPED"
        } else if v1Matches && screenMatch == true && model == true && changes.isEmpty && decoy["unchanged"] as? Bool == true {
            classification = "PASS"
        } else { classification = "FAIL" }
        record["classification"] = classification
        record["V2"] = screen.merging(["visuallyReviewed": screenMatch != nil, "matchesExpected": screenMatch as Any? ?? NSNull()]) { _, new in new }
        record["V3"] = ["nativeNotRequired": native, "matchesExpected": model as Any? ?? NSNull(),
                        "evidence": reopened?["evidence"] as? String ?? request["modelEvidence"] as? String
                            ?? (native ? "V1 and V2 sufficient for native apps" : fixtureModel["applicable"] as? Bool == true ? "fixtureModel event counters and independent input-event mirror" : "not supplied")]
        record["sideEffectChanges"] = changes
        if classification == "SKIPPED" { record["skipReason"] = "Incomplete evidence or harness refusal; inspect call, V1, V2 and V3" }
        let path = output.appendingPathComponent("results.jsonl")
        if !FileManager.default.fileExists(atPath: path.path) { FileManager.default.createFile(atPath: path.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: path)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
        data.append(0x0a); try handle.write(contentsOf: data); try handle.synchronize()
        try writeJSON(record, to: output.appendingPathComponent("pending/" + id + ".json"))
        pending.removeValue(forKey: id)
        return ["stage": "recorded", "attempt": record]
    }

    func gmailPending(_ id: String) throws -> [String: Any] {
        try require(bundle == "com.google.Chrome" && id.hasPrefix("OKO-7F3A-") && UUID(uuidString: String(id.dropFirst(9))) != nil,
                    "No matching Gmail attempt")
        let file = output.appendingPathComponent("pending/" + id + ".json")
        guard let record = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
              record["id"] as? String == id, record["surface"] as? String == "gmail", record["classification"] == nil else {
            throw HarnessError.stopped("No matching unreviewed Gmail attempt")
        }
        return record
    }

    func gmailReopened(_ request: [String: Any]) async throws -> [String: Any] {
        guard gmail, request["reopenedSameDraftFromDrafts"] as? Bool == true, let id = request["id"] as? String else {
            throw HarnessError.stopped("The user must confirm reopening the same Gmail draft from Drafts")
        }
        return try await recordGmailReopen(id: id, evidence: "User confirmed closing compose and reopening the same draft from Drafts")
    }

    func recordGmailReopen(id: String, evidence: String) async throws -> [String: Any] {
        var record = try gmailPending(id)
        try require(record["gmailReopen"] == nil, "Reopen already measured; do not repeat")
        guard let expected = record["expected"] as? String, let payload = record["payload"] as? String,
              let capture = record["capture"] as? [String: Any], let baseline = capture["value"] as? String,
              let method = record["method"] as? String, let op = record["operation"] as? String,
              let tc = record["textCase"] as? String, let rep = record["repetition"] as? Int else {
            throw HarnessError.stopped("Gmail attempt evidence incomplete")
        }
        let (field, window, app, manual) = try frontField()
        let read = axRead(field, kAXValueAttribute)
        let file = output.appendingPathComponent("pending/" + id + ".json")
        var reopen: [String: Any] = ["evidence": evidence, "at": Date().ISO8601Format(), "readError": axCode(read.1)]
        guard let raw = read.0 as? String else {
            reopen["unverifiable"] = "Reopened body AXValue unreadable"
            record["gmailReopen"] = reopen
            try writeJSON(record, to: file)
            if pending[id] != nil { pending[id] = record }
            return ["stage": "gmail_reopen_recorded", "id": id, "reopen": reopen]
        }
        let actual = logicalValue(raw)
        let spaceEquivalent = actual.replacingOccurrences(of: "\u{00a0}", with: " ") == expected
        let loggable = allowed.contains(actual) || spaceEquivalent
        reopen["matchesExpected"] = actual == expected
        reopen["value"] = loggable ? actual : "[unexpected value omitted]"
        reopen["utf16Length"] = actual.utf16.count
        if actual != expected {
            reopen["matchesAfterReplacingNBSP"] = spaceEquivalent
            reopen["difference"] = safeTextDifference(actual: actual, expected: expected)
        }
        record["gmailReopen"] = reopen
        try writeJSON(record, to: file)
        if loggable { do {
            let target = try captureTarget(field: field, window: window, app: app, manual: manual, value: actual, expectedRange: nil)
            do { reopen["screenshot"] = try await screenshot(target, name: id + "-reopened") }
            catch { reopen["screenshotError"] = String(describing: error) }
            if actual == expected {
                let plan = Plan(id: id, method: method, operation: op, textCase: tc, situation: "F", repetition: rep,
                                baseline: baseline, payload: payload, expected: expected, range: target.range)
                record["undo"] = await undo(plan: plan, captured: target, previousValue: baseline)
            }
        } catch {
            reopen["captureError"] = String(describing: error)
            if actual == expected { record["undo"] = ["restore": "SKIPPED", "reason": "Could not bind the reopened composer for verified undo"] }
        } }
        record["gmailReopen"] = reopen
        try writeJSON(record, to: file)
        if pending[id] != nil { pending[id] = record }
        return ["stage": "gmail_reopen_recorded", "id": id, "reopen": reopen]
    }

    func undo(plan: Plan, captured: Captured, previousValue: String? = nil) async -> [String: Any] {
        var evidence: [String: Any] = [:]
        let previous = previousValue ?? captured.value
        do {
            let field = try freshField(captured)
            try require(axText(field, kAXValueAttribute) == plan.expected, "Text changed before undo; refusing to overwrite")
            if ["C1", "C2"].contains(plan.method) && previous.contains(where: { $0.isNewline }) {
                return ["restore": "SKIPPED", "reason": "Same-method key restoration of a multiline baseline would require prohibited newline key events", "commandZ": "SKIPPED"]
            }
            guard let app = NSRunningApplication(processIdentifier: captured.pid) else { throw HarnessError.stopped("App ended") }
            if !app.isActive { app.activate(options: []) }
            let focusError = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            try require(focusError == .success, "Undo could not focus the confirmed target")
            if gmail { try require(isFocused(field), "Gmail body lost focus before restoration") }
            let restoreCall = try apply(plan.method, captured: captured, payload: previous, fullValue: previous,
                                        range: CFRange(location: 0, length: plan.expected.utf16.count))
            try await Task.sleep(for: .milliseconds(250))
            let restored = axText(try freshField(captured), kAXValueAttribute).map(logicalValue) == previous
            let restoredScreen = try await screenshot(captured, name: plan.id + "-restore")
            evidence = ["restoreCall": restoreCall, "restoreVerifiedByFreshAX": restored,
                        "restoreScreenshot": restoredScreen, "commandZPostedOnce": false]
            try require(restored, "Same-method restoration did not match the previous text")
            if gmail { try require(isFocused(field), "Gmail body lost focus before Command-Z") }
            try keyPair(code: 6, flags: .maskCommand)
            try await Task.sleep(for: .milliseconds(300))
            let afterUndo = axText(try freshField(captured), kAXValueAttribute)
            if fixture != nil, let afterUndo {
                // This verified local fixture has contained only our generated
                // text. Browser undo can reconstruct a different combination
                // of earlier synthetic edits rather than the last AX write.
                _ = try fixtureRoot(try freshField(captured))
                allowed.insert(afterUndo)
            }
            let screen = try await screenshot(captured, name: plan.id + "-undo")
            return ["restoreCall": restoreCall, "restoreVerifiedByFreshAX": restored, "restoreScreenshot": restoredScreen,
                    "commandZPostedOnce": true, "afterCommandZ": afterUndo.map { allowed.contains($0) ? $0 : "[unexpected value omitted]" } as Any? ?? NSNull(),
                    "commandZRevertedToInsertedValue": afterUndo == plan.expected, "undoScreenshot": screen]
        } catch { evidence["error"] = String(describing: error); return evidence }
    }

    func serve() async throws {
        print("{\"stage\":\"ready\",\"safeComposerConfirmationRequired\":true}")
        fflush(stdout)
        while let line = readLine() {
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            do {
                guard let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let command = request["command"] as? String else { throw HarnessError.stopped("Expected JSON command") }
                let result: [String: Any]
                switch command {
                case "confirm":
                    try require(request["presentUserConfirmedSafeComposer"] as? Bool == true, "Present-user safe-composer confirmation required")
                    try require(AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() && CGPreflightPostEventAccess(),
                                "Permission gate failed; no app was activated and no permissions were requested")
                    if request["gmail"] as? Bool == true {
                        try require(bundle == "com.google.Chrome" && fixture == nil && request["fixture"] == nil, "Gmail needs Chrome without a fixture")
                        gmail = true
                    }
                    if let name = request["fixture"] as? String {
                        try require(bundle == "com.google.Chrome" && ["input", "textarea", "editable"].contains(name), "Unknown fixture")
                        fixture = name
                    }
                    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
                    try require(apps.count == 1, "The confirmed application is not uniquely running")
                    apps[0].activate(options: [])
                    try await Task.sleep(for: .milliseconds(300))
                    sessionConfirmed = true
                    result = ["stage": "user_confirmation_recorded", "bundle": bundle]
                case "prepare": result = try await prepare(request)
                case "clearFixture":
                    try require(fixture != nil && captured == nil && pending.isEmpty, "Only an idle, confirmed local fixture may be cleared")
                    let (field, _, _, _) = try frontField()
                    _ = try fixtureRoot(field)
                    try keyPair(code: 0, flags: .maskCommand); try keyPair(code: 51)
                    try await Task.sleep(for: .milliseconds(200))
                    try require(axText(field, kAXValueAttribute) == "", "Fixture cleanup did not clear the field")
                    result = ["stage": "synthetic_fixture_cleared"]
                case "fixture":
                    guard let name = request["name"] as? String, ["input", "textarea", "editable"].contains(name),
                          let capturedApp = NSWorkspace.shared.frontmostApplication, capturedApp.bundleIdentifier == bundle else {
                        throw HarnessError.stopped("Fixture switch requires confirmed Chrome in front")
                    }
                    let app = AXUIElementCreateApplication(capturedApp.processIdentifier)
                    guard let current = axElement(axRead(app, kAXFocusedUIElementAttribute).0) else { throw HarnessError.stopped("No fixture focus") }
                    let root = try fixtureRoot(current)
                    let label = "OKO fixture " + (name == "editable" ? "contenteditable" : name)
                    var budget = 3000
                    func find(_ node: AXUIElement, _ depth: Int) -> AXUIElement? {
                        guard budget > 0, depth < 35 else { return nil }; budget -= 1
                        if ["AXTextField", "AXTextArea"].contains(axText(node, kAXRoleAttribute) ?? ""),
                           [kAXTitleAttribute, kAXDescriptionAttribute].compactMap({ axText(node, $0) }).contains(label) { return node }
                        for child in axChildren(node) { if let match = find(child, depth + 1) { return match } }
                        return nil
                    }
                    guard let field = find(root, 0) else { throw HarnessError.stopped("Named fixture field absent") }
                    let error = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    try require(error == .success, "Fixture focus refused: \(error.rawValue)")
                    fixture = name
                    try await Task.sleep(for: .milliseconds(200))
                    result = ["stage": "fixture_focused", "fixture": name]
                case "capture": result = try capture()
                case "insert": result = try await insert()
                case "gmailTrial":
                    try require(gmail && sessionConfirmed, "Confirm a new safe Gmail draft before this trial")
                    try require(request["situation"] as? String == "F", "Gmail trial launcher measures foreground only")
                    _ = try await prepare(request)
                    _ = try capture()
                    result = try await insert()
                case "gmailReopened": result = try await gmailReopened(request)
                case "gmailInspect": result = try gmailInspect()
                case "gmailDraftsStatus": result = try gmailDraftsStatus()
                case "clipboardProbe":
                    try require(sessionConfirmed, "Clipboard probe needs a confirmed session")
                    result = try clipboardRoundTripProbe(reference: request["referenceSHA256"] as? String)
                case "gmailAutoBatch": result = try await gmailAutoBatch(request)
                case "gmailFinishReopened":
                    guard let id = request["id"] as? String else { throw HarnessError.stopped("Gmail attempt ID required") }
                    result = try await gmailFinishReopened(id)
                case "gmailCheckSavedRendering":
                    guard let id = request["id"] as? String else { throw HarnessError.stopped("Gmail attempt ID required") }
                    result = try await gmailCheckSavedRendering(id)
                case "review": result = try await review(request)
                case "batch":
                    try require(!gmail, "Gmail needs a new draft and Drafts reopen evidence for each trial")
                    guard let steps = request["steps"] as? [[String: Any]], steps.count <= 24 else {
                        throw HarnessError.stopped("Batch needs at most 24 explicit steps")
                    }
                    var summaries: [[String: Any]] = []
                    for step in steps {
                        _ = try await prepare(step); _ = try capture()
                        let response = try await insert()
                        let attempt = response["attempt"] as? [String: Any] ?? [:]
                        summaries.append(["id": attempt["id"] ?? NSNull(), "method": attempt["method"] ?? NSNull(),
                            "operation": attempt["operation"] ?? NSNull(), "textCase": attempt["textCase"] ?? NSNull(),
                            "repetition": attempt["repetition"] ?? NSNull(), "V1": attempt["V1"] ?? NSNull(),
                            "V2": attempt["V2"] ?? NSNull(), "undo": attempt["undo"] ?? NSNull()])
                        if bundle == "com.apple.TextEdit", step["method"] as? String == "A",
                           (attempt["V1"] as? [String: Any])?["matchesExpected"] as? Bool != true { break }
                    }
                    result = ["stage": "batch_awaiting_review", "attempts": summaries]
                case "reviews":
                    guard let reviews = request["reviews"] as? [[String: Any]] else { throw HarnessError.stopped("Expected reviews") }
                    var summaries: [[String: Any]] = []
                    for item in reviews {
                        let response = try await review(item)
                        let attempt = response["attempt"] as? [String: Any] ?? [:]
                        summaries.append(["id": attempt["id"] ?? NSNull(), "classification": attempt["classification"] ?? NSNull(),
                                          "sideEffectChanges": attempt["sideEffectChanges"] ?? NSNull()])
                    }
                    result = ["stage": "reviews_recorded", "attempts": summaries]
                case "quit":
                    try require(pending.isEmpty && captured == nil, "Review the pending attempt before quitting")
                    return
                default: throw HarnessError.stopped("Unknown command")
                }
                let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
                print(String(decoding: data, as: UTF8.self))
            } catch {
                let data = try JSONSerialization.data(withJSONObject: ["stage": "STOPPED", "reason": String(describing: error)], options: [.sortedKeys])
                print(String(decoding: data, as: UTF8.self))
            }
            fflush(stdout)
        }
    }
}
