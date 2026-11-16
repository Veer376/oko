import AppKit
import ApplicationServices
import CryptoKit
import Foundation

// Measurement-only adapters let the three unchanged Sources/ComposerInsert files
// compile outside the app. No driver, signing, permissions or app behavior changes.
struct WindowContextSource: Sendable {
    let application: String, bundleID: String, processID: Int32, processLaunchedAt: String
}
struct ContextElementSignature: Equatable, Sendable {
    var role: String
    var subrole: String?, label: String?, identifier: String?, placeholder: String?
}
struct NativeContextAXAccess {
    var isTrusted: Bool { AXIsProcessTrusted() }
    func processMatches(_ source: WindowContextSource) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: source.processID), !app.isTerminated,
              app.bundleIdentifier == source.bundleID, let date = app.launchDate else { return false }
        return date.ISO8601Format(.init(includingFractionalSeconds: true)) == source.processLaunchedAt
    }
    func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
        AXUIElementSetMessagingTimeout(node, 0.2)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(node, name as CFString, &value)
        return (value, error)
    }
    func settable(_ node: AXUIElement, _ name: String) -> Bool? {
        var value = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(node, name as CFString, &value) == .success ? value.boolValue : nil
    }
}
struct ContextAXCaptureReader {
    static func signature(protected: Bool, text: (String) -> String?) -> ContextElementSignature {
        .init(role: text(kAXRoleAttribute) ?? "AXUnknown", subrole: text(kAXSubroleAttribute),
              label: protected ? "Protected field" : [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                .compactMap { text($0) }.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                .map { String($0.prefix(500)) },
              identifier: protected ? nil : text(kAXIdentifierAttribute).map { String($0.prefix(500)) },
              placeholder: protected ? nil : text(kAXPlaceholderValueAttribute).map { String($0.prefix(500)) })
    }
    static func isProtected(text: (String) -> String?) -> Bool {
        [text(kAXRoleAttribute), text(kAXSubroleAttribute)].compactMap { $0 }.contains {
            $0.localizedCaseInsensitiveContains("secure") || $0.localizedCaseInsensitiveContains("password")
        }
    }
}
enum ProbeOutcome { case failed, completed }
enum ProbeSubsystem { case control }
struct DiagnosticDetails {
    var outcome: ProbeOutcome?, durationMS: Int?
    var composerInsert: ComposerInsertDiagnostic?, composerCapture: ComposerCaptureDiagnostic?
}
final class DiagnosticStore: @unchecked Sendable {
    static let shared = DiagnosticStore()
    func emit(_ name: String, subsystem: ProbeSubsystem, details: DiagnosticDetails) {}
}

struct ProbeFailure: Error, CustomStringConvertible { let description: String }
func require(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
    if !condition() { throw ProbeFailure(description: reason) }
}
func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
func output(_ value: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: data, as: UTF8.self)); fflush(stdout)
}

struct ProbeClipboard {
    let items: [[(NSPasteboard.PasteboardType, Data)]]
    init() throws {
        let board = NSPasteboard.general, count = board.changeCount
        items = try (board.pasteboardItems ?? []).map { item in
            try item.types.map { type in
                guard let data = item.data(forType: type) else { throw ProbeFailure(description: "Unreadable clipboard representation") }
                return (type, data)
            }
        }
        try require(count == board.changeCount, "Clipboard changed during snapshot")
    }
    var hash: String {
        var data = Data()
        for item in items {
            data.append(Data("item:\(item.count):".utf8))
            for (type, bytes) in item.sorted(by: { $0.0.rawValue < $1.0.rawValue }) {
                data.append(Data("\(type.rawValue.utf8.count):\(type.rawValue):\(bytes.count):".utf8)); data.append(bytes)
            }
        }
        return digest(data)
    }
    func restore(ifUnchanged count: Int) throws -> Bool {
        let board = NSPasteboard.general
        guard board.changeCount == count else { return false }
        let restored = items.map { values -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in values { item.setData(data, forType: type) }
            return item
        }
        board.clearContents()
        try require(restored.isEmpty || board.writeObjects(restored), "Clipboard restore failed")
        return try ProbeClipboard().hash == hash
    }
}

@MainActor final class GmailStreamingProbe {
    let os = NativeComposerInsertOS()
    let subjectTag = "OKO streaming probe 2026-11-16 101533"
    let expectedPID: Int32 = 95721
    let expectedWindowID = 101533
    let directory: URL
    var window: AXUIElement!, body: AXUIElement!, subject: AXUIElement!
    var source: WindowContextSource!
    init(directory: URL) { self.directory = directory }
    func text(_ element: AXUIElement, _ attribute: String) -> String? { os.text(element, attribute) }
    func element(_ node: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = os.attribute(node, attribute).value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    func search(_ root: AXUIElement, includeLists: Bool = false, match: (AXUIElement) -> Bool) -> [AXUIElement] {
        var result: [AXUIElement] = [], budget = 14000
        func visit(_ node: AXUIElement, _ depth: Int) {
            guard budget > 0, depth < 55 else { return }; budget -= 1
            if match(node) { result.append(node) }
            let role = text(node, kAXRoleAttribute) ?? ""
            if !includeLists && ["AXTable", "AXGrid", "AXOutline", "AXRow"].contains(role) { return }
            for child in os.attribute(node, kAXChildrenAttribute).value as? [AXUIElement] ?? [] { visit(child, depth + 1) }
        }
        visit(root, 0)
        return result
    }
    func named(_ node: AXUIElement, role: String, name: String) -> Bool {
        text(node, kAXRoleAttribute) == role && [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].contains { text(node, $0) == name }
    }
    func checkWindow() throws {
        // This command-line probe has no NSApplication event loop. Deliver workspace
        // notifications before consulting the same frontmost-app API the app uses.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        try require(os.isTrusted && CGPreflightPostEventAccess(), "Permission preflight refused; no permission requested")
        try require(os.frontmostProcessID == expectedPID, "Test Chrome process is no longer frontmost")
        let app = AXUIElementCreateApplication(expectedPID)
        guard let focused = element(app, kAXFocusedWindowAttribute) else { throw ProbeFailure(description: "No focused window") }
        if let number = os.attribute(focused, "AXWindowNumber").value as? NSNumber {
            try require(number.intValue == expectedWindowID, "Focused Chrome window changed")
        } else {
            guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
                  let first = rows.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == expectedPID && ($0[kCGWindowLayer as String] as? Int) == 0 }) else {
                throw ProbeFailure(description: "Cannot verify the test Chrome window")
            }
            try require((first[kCGWindowNumber as String] as? Int) == expectedWindowID, "A different Chrome window is frontmost")
        }
        if let window { try require(CFEqual(window, focused), "AX window changed") }
        window = focused
    }
    func discover(allowEmpty: Bool = false) throws {
        try checkWindow()
        let bodies = search(window) { named($0, role: "AXTextArea", name: "Message Body") }
        let subjects = search(window) { named($0, role: "AXTextField", name: "Subject") }
        try require(bodies.count == 1 && subjects.count == 1, "Need exactly one compose; bodies=\(bodies.count), subjects=\(subjects.count)")
        body = bodies[0]; subject = subjects[0]
        let actual = text(subject, kAXValueAttribute) ?? ""
        try require(actual == subjectTag || (allowEmpty && actual.isEmpty), "Compose is not the owned test draft")
        guard let app = NSRunningApplication(processIdentifier: expectedPID), let launch = app.launchDate else { throw ProbeFailure(description: "Chrome process unavailable") }
        source = .init(application: "Google Chrome", bundleID: "com.google.Chrome", processID: expectedPID,
                       processLaunchedAt: launch.ISO8601Format(.init(includingFractionalSeconds: true)))
    }
    func focus(_ node: AXUIElement) throws {
        try checkWindow()
        try require(os.set(node, kAXFocusedAttribute, kCFBooleanTrue) == .success, "Focus refused")
        let deadline = os.uptime + 1
        while os.uptime < deadline {
            if let focused = os.focusedElement(expectedPID), CFEqual(focused, node) { return }
            os.wait(0.02)
        }
        throw ProbeFailure(description: "Focus did not settle")
    }
    func target(_ node: AXUIElement) -> ComposerTarget {
        .init(element: node, source: source, signature: ContextAXCaptureReader.signature(protected: false) { text(node, $0) },
              value: text(node, kAXValueAttribute), selection: os.selection(node), capturedAt: Date(), web: true)
    }
    func setup() throws {
        try discover(allowEmpty: true)
        let before = text(body, kAXValueAttribute) ?? ""
        try require(before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Blank draft acquired unexpected body")
        try require((text(subject, kAXValueAttribute) ?? "").isEmpty, "Setup subject is already populated; inspect before reuse")
        try focus(subject)
        let result = ComposerInserter().insert(subjectTag, into: target(subject), replaceAll: false)
        try require(result.outcome == .inserted && text(subject, kAXValueAttribute) == subjectTag, "Subject insertion not confirmed")
        try focus(body)
        output(["event": "setup", "ownedSubject": subjectTag, "bodyEmpty": true, "recipientFreeObservedInCUA": true,
                "windowID": expectedWindowID, "pid": expectedPID])
    }
    func copyBody() throws -> (String, Bool) {
        try focus(body)
        let saved = try ProbeClipboard()
        let beforeCount = NSPasteboard.general.changeCount
        try require(postCommand(0), "Select-all event unavailable")
        os.wait(0.06)
        try require(postCommand(8), "Copy event unavailable")
        let deadline = os.uptime + 1
        while NSPasteboard.general.changeCount == beforeCount, os.uptime < deadline { os.wait(0.02) }
        let copiedCount = NSPasteboard.general.changeCount
        guard copiedCount != beforeCount, let value = NSPasteboard.general.string(forType: .string) else {
            throw ProbeFailure(description: "No copy oracle; no clipboard overwrite attempted")
        }
        let restored = try saved.restore(ifUnchanged: copiedCount)
        return (value, restored)
    }
    func copyDifference(actual: String, expected: String) -> [String: Any] {
        let a = Array(actual.utf16), e = Array(expected.utf16)
        var prefix = 0, suffix = 0
        while prefix < min(a.count, e.count), a[prefix] == e[prefix] { prefix += 1 }
        while suffix < min(a.count, e.count) - prefix, a[a.count - suffix - 1] == e[e.count - suffix - 1] { suffix += 1 }
        func category(_ c: UInt16) -> String {
            switch c {
            case 0x20: return "space"
            case 0xa0: return "NBSP"
            case 0xa: return "LF"
            case 0xd: return "CR"
            case 0xfffc: return "objectReplacement"
            case 0x200b: return "zeroWidthSpace"
            default: return "other"
            }
        }
        return ["actualUTF16": a.count, "expectedUTF16": e.count, "matchingPrefixUTF16": prefix,
                "matchingSuffixUTF16": suffix,
                "actualDifferenceCategories": a[prefix..<(a.count - suffix)].prefix(20).map(category),
                "expectedDifferenceCategories": e[prefix..<(e.count - suffix)].prefix(20).map(category),
                "actualSHA256": digest(Data(actual.utf8)), "expectedSHA256": digest(Data(expected.utf8))]
    }
    func verify(_ request: [String: Any]) throws {
        try discover()
        let name = request["name"] as? String ?? "ascii-phrase-250-r1"
        let expected = payload(name: name, unicode: request["unicode"] as? Bool ?? false, short: false)
        let copied = try copyBody()
        output(["event": "verification", "name": name, "clipboardRestored": copied.1,
                "copyDifference": copyDifference(actual: copied.0, expected: expected),
                "axDifference": copyDifference(actual: text(body, kAXValueAttribute) ?? "", expected: expected)])
        // Retain only a draft with the supplied letters or complete character set.
        // Ordering and whitespace differences remain explicit in the evidence.
        let lettersEqual = ComposerInsertVerification.sameLetters(copied.0, expected)
        let sameCharacters = copied.0.filter { !$0.isWhitespace }.unicodeScalars.map(\.value).sorted()
            == expected.filter { !$0.isWhitespace }.unicodeScalars.map(\.value).sorted()
        if lettersEqual || sameCharacters {
            try copied.0.write(to: directory.appendingPathComponent("owned-body.txt"), atomically: true, encoding: .utf8)
            try copied.0.write(to: directory.appendingPathComponent(name + ".actual.txt"), atomically: true, encoding: .utf8)
            try expected.write(to: directory.appendingPathComponent(name + ".expected.txt"), atomically: true, encoding: .utf8)
        }
    }
    func postCommand(_ key: CGKeyCode) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.postToPid(expectedPID); up.postToPid(expectedPID)
        return true
    }
    func chunks(_ text: String, size: Int, wordBoundary: Bool) -> [String] {
        if wordBoundary {
            var result: [String] = [], pending = ""
            for character in text {
                if character.isWhitespace && pending.count >= size && pending.last?.isWhitespace == false {
                    result.append(pending); pending = ""
                }
                pending.append(character)
            }
            if !pending.isEmpty { result.append(pending) }
            return result
        }
        let chars = Array(text)
        return stride(from: 0, to: chars.count, by: size).map { String(chars[$0..<min($0 + size, chars.count)]) }
    }
    func payload(name: String, unicode: Bool, short: Bool) -> String {
        if short { return "OKO STREAM \(name): ABCDEFGHIJ 0123456789. END." }
        if unicode {
            return "OKO STREAM \(name)\n\nHello, Gmail. Hindi: नमस्ते दुनिया। Emoji: 🙂 🚀 👨‍👩‍👧‍👦. Combining: cafe\u{301}.\nSecond paragraph: quotes \"plain\", apostrophe ' and punctuation — done.\n\nEND \(name)."
        }
        return "OKO STREAM \(name): 01-alpha 02-bravo 03-charlie 04-delta 05-echo 06-foxtrot 07-golf 08-hotel 09-india 10-juliet.\n\nSecond paragraph keeps every space, comma, and newline. END \(name)."
    }
    func run(_ request: [String: Any]) throws {
        try discover()
        let name = request["name"] as? String ?? "unnamed"
        let size = request["chunkCharacters"] as? Int ?? 24, gap = request["intervalMS"] as? Int ?? 250
        let scenario = request["scenario"] as? String ?? "normal"
        let unicode = request["unicode"] as? Bool ?? false
        let wordBoundary = request["wordBoundary"] as? Bool ?? false
        let short = request["short"] as? Bool ?? false
        let payload = payload(name: name, unicode: unicode, short: short)
        try require(size > 0 && gap >= 0, "Invalid pacing")
        // Copy has no observable clipboard effect for an empty Gmail body.
        let emptyAX = (text(body, kAXValueAttribute) ?? "?").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let baseline = emptyAX ? ("", true) : try copyBody()
        let ownershipURL = directory.appendingPathComponent("owned-body.txt")
        if !baseline.0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let owned = try String(contentsOf: ownershipURL, encoding: .utf8)
            try require(baseline.0 == owned, "Body differs from last verified synthetic text; refusing replacement")
        }
        try focus(body)
        // The copy oracle selects the body. Let its AX selection publish before
        // capture; the first production insert already owns replace-all selection.
        os.wait(0.15)
        var kept = target(body), attempted = 0, delivered = 0
        var durations: [Int] = [], starts: [Double] = [], failures: [String] = [], clipboardRestored = baseline.1
        var inserted = "", interventionApplied = false
        let pieces = chunks(payload, size: size, wordBoundary: wordBoundary), started = os.uptime
        for (index, piece) in pieces.enumerated() {
            if index > 0, let last = starts.last {
                let wait = Double(gap) / 1000 - (os.uptime - last)
                if wait > 0 { os.wait(wait) }
            }
            try checkWindow()
            if index == 3 && scenario != "normal" {
                interventionApplied = true
                if scenario == "focus" { try focus(subject) }
                if scenario == "caret" || scenario == "caret-guarded" {
                    try require(os.setSelection(body, NSRange(location: 0, length: 0)) == .success, "Simulated caret move refused")
                    os.wait(0.1)
                }
                if scenario == "edit" {
                    let edit = ComposerInserter().insert(" [SIMULATED USER EDIT] ", into: kept, replaceAll: false)
                    try require(edit.outcome == .inserted, "Simulated user edit not confirmed")
                }
            }
            if scenario == "caret-guarded", os.selection(body) != kept.selection {
                failures.append("harnessCaretGuard"); break
            }
            starts.append(os.uptime); attempted += 1
            let result = ComposerInserter().insert(piece, into: kept, replaceAll: index == 0)
            durations.append(Int((os.uptime - starts.last!) * 1000))
            if let restored = result.clipboardRestored { clipboardRestored = clipboardRestored && restored }
            output(["event": "chunk", "name": name, "index": index, "characters": piece.count,
                    "outcome": result.outcome.rawValue, "failure": result.failure?.rawValue ?? "",
                    "detail": result.detail ?? "",
                    "totalCallMS": durations.last!, "insertMS": result.durationMS,
                    "relativeStartMS": Int((starts.last! - started) * 1000)])
            if result.outcome == .failed { failures.append(result.failure?.rawValue ?? "unknown"); break }
            if result.outcome == .unconfirmed { failures.append("unconfirmed"); break }
            guard let refreshed = result.refreshed else { failures.append("noRefreshedTarget"); break }
            kept = refreshed; delivered += 1; inserted += piece
        }
        let streamingMS = Int((os.uptime - started) * 1000)
        let ax = text(body, kAXValueAttribute)
        let copied = try copyBody()
        clipboardRestored = clipboardRestored && copied.1
        let expected = scenario == "focus" || scenario == "caret-guarded" ? inserted
            : scenario == "edit" ? inserted + " [SIMULATED USER EDIT] " : payload
        let exact = copied.0 == expected
        let nbspExact = copied.0.replacingOccurrences(of: "\u{00a0}", with: " ") == expected
        let nonWhitespace: (String) -> String = { String($0.filter { !$0.isWhitespace }) }
        let nonWhitespaceEqual = nonWhitespace(copied.0) == nonWhitespace(expected)
        let sameCharacters = nonWhitespace(copied.0).unicodeScalars.map(\.value).sorted()
            == nonWhitespace(payload).unicodeScalars.map(\.value).sorted()
        let gaps = zip(starts.dropFirst(), starts).map { Int(($0 - $1) * 1000) }
        output(["event": "result", "name": name, "scenario": scenario, "unicode": unicode,
                "plannedChunks": pieces.count, "attemptedChunks": attempted, "deliveredChunks": delivered,
                "requestedIntervalMS": gap, "observedStartGapsMS": gaps, "chunkCharacters": size,
                "streamingMS": streamingMS, "callDurationsMS": durations, "failures": failures,
                "copyExactExpected": exact, "copyExactFullPayload": copied.0 == payload,
                "wordBoundary": wordBoundary, "copyNBSPNormalizedExpected": nbspExact,
                "copyNonWhitespaceExpected": nonWhitespaceEqual,
                "copySameNonWhitespaceCharacters": sameCharacters,
                "copyDifference": copyDifference(actual: copied.0, expected: expected),
                "axExactFullPayload": ax == payload, "expectedUTF16": expected.utf16.count,
                "copiedUTF16": copied.0.utf16.count, "clipboardRestored": clipboardRestored,
                "interventionApplied": interventionApplied, "actualSHA256": digest(Data(copied.0.utf8))])
        // Corruption is a failure. Matching the supplied non-whitespace character
        // set identifies the synthetic draft we own and may replace next.
        try require(exact || nonWhitespaceEqual || sameCharacters,
                    "Unexpected text; only lengths/hashes retained, draft left untouched")
        try copied.0.write(to: ownershipURL, atomically: true, encoding: .utf8)
        try payload.write(to: directory.appendingPathComponent(name + ".expected.txt"), atomically: true, encoding: .utf8)
        try copied.0.write(to: directory.appendingPathComponent(name + ".actual.txt"), atomically: true, encoding: .utf8)
    }
    func inspect() throws {
        try discover(allowEmpty: true)
        output(["event": "inspect", "windowID": expectedWindowID,
                "subjectEmpty": (text(subject, kAXValueAttribute) ?? "").isEmpty,
                "ownedSubject": text(subject, kAXValueAttribute) == subjectTag,
                "bodyReadable": text(body, kAXValueAttribute) != nil,
                "bodyUTF16": (text(body, kAXValueAttribute) ?? "").utf16.count,
                "selection": os.selection(body).map { ["location": $0.location, "length": $0.length] } ?? [:]])
    }
    func discard() throws {
        try discover()
        let copied = try copyBody()
        let owned = try String(contentsOf: directory.appendingPathComponent("owned-body.txt"), encoding: .utf8)
        try require(copied.0 == owned, "Draft changed after verification; no discard")
        let controls = search(window) { node in
            text(node, kAXRoleAttribute) == "AXButton" && [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                .compactMap { text(node, $0) }.contains { $0.hasPrefix("Discard draft") }
        }
        try require(controls.count == 1, "Expected exactly one owned compose discard button; got \(controls.count)")
        try checkWindow()
        try require(AXUIElementPerformAction(controls[0], kAXPressAction as CFString) == .success, "Discard action refused")
        os.wait(0.5)
        let remaining = search(window) { named($0, role: "AXTextArea", name: "Message Body") }
        output(["event": "cleanup", "ownedDraftDiscarded": remaining.isEmpty,
                "remainingComposers": remaining.count, "clipboardRestored": copied.1, "messagesSent": 0])
    }
}

@main struct ProbeCLI {
    @MainActor static func main() {
        let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".", isDirectory: true)
        let probe = GmailStreamingProbe(directory: directory)
        output(["event": "ready", "accessibility": AXIsProcessTrusted(), "eventPosting": CGPreflightPostEventAccess(),
                "permissionsChanged": false, "inputSource": "unchanged production ComposerInserter + NativeComposerInsertOS"])
        while let line = readLine() {
            do {
                guard let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let command = request["command"] as? String else { throw ProbeFailure(description: "Invalid request") }
                switch command {
                case "inspect": try probe.inspect()
                case "setup": try probe.setup()
                case "verify": try probe.verify(request)
                case "discard": try probe.discard()
                case "run": try probe.run(request)
                case "quit": return
                default: throw ProbeFailure(description: "Unknown command")
                }
            } catch { output(["event": "error", "message": String(describing: error)]) }
        }
    }
}
