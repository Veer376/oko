import Foundation
import ApplicationServices
import XCTest
@testable import Oko

private func invocationSource(_ pid: Int32 = 42) -> WindowContextSource {
    .init(application: "Fixture", bundleID: "fixture.app", processID: pid, launchedAt: Date(timeIntervalSince1970: 10))
}
private struct FixedInvocationCapture: WindowContextCapturing {
    var image = true
    var status = "captured"
    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        var packet = WindowContextPacket(source: source, invokedAt: invokedAt)
        packet.axStatus = status; packet.focusQueryStatus = "available"; packet.windowMembershipStatus = "ancestorWindow"
        packet.focusedField = .init(signature: .init(role: "AXTextArea", identifier: "fixture.editor"),
            text: .init(status: "available", text: "Original selection", startUTF16: 0),
            selection: .init(status: "selected", startUTF16: 9, lengthUTF16: 9, text: "selection"))
        packet.axStartedAt = WindowContextPacket.timestamp(invokedAt); packet.axEndedAt = packet.axStartedAt
        packet.screenshotStatus = image ? "captured" : "permissionDenied"
        return .init(packet: packet, image: image ? .init(png: Data([1,2,3]), width: 800, height: 600, capturedAt: invokedAt) : nil)
    }
}
private struct FailedInvocationCapture: WindowContextCapturing {
    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        throw CocoaError(.fileReadUnknown)
    }
}

private actor HeldInvocationCapture: WindowContextCapturing {
    private var waiter: CheckedContinuation<WindowContextCapture, Error>?
    private var source: WindowContextSource?
    private var date = Date(timeIntervalSince1970: 0)
    var started: Bool { waiter != nil }
    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        self.source = source; date = invokedAt
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func complete() async throws {
        let result = try await FixedInvocationCapture().capture(source, invokedAt: date)
        waiter?.resume(returning: result); waiter = nil
    }
}

/// Fake OS responses, not a preconstructed capture: the production reader must
/// query focus, prove membership, extract UTF-16 selection and reject changes.
private final class FixtureContextAXAccess: ContextAXAccess {
    let app = AXUIElementCreateApplication(4200)
    let window = AXUIElementCreateApplication(4201)
    let editor = AXUIElementCreateApplication(4202)
    let otherWindow = AXUIElementCreateApplication(4203)
    let selectedDocumentText = AXUIElementCreateApplication(4204)
    var isTrusted = true
    var uptime: TimeInterval = 0
    var processAlive = true
    var quartzStates = ["unchanged"]
    var title = "New Tab - Google Chrome - Profile"
    var bounds = CGRect(x: 109, y: 29, width: 1171, height: 803)
    var value = "Context probe: replace these words."
    var selectedText = "replace these words."
    var range = NSRange(location: 15, length: 20)
    var focusAvailable = true
    var windowFallback = false
    var duplicateWindow = false
    var foreignMembership = false
    var missingWindowRelationship = false
    var missingParentRelationship = false
    var protectedField = false
    var editorRole = "AXTextArea"
    var nestedReadOnlySelection = false
    var partialTree = false
    var changeSelection = false
    var selectionAvailable = true
    var selectedTextAvailable = true
    var manualEnabled = false
    var manualResult = AXError.attributeUnsupported
    var onWait: (() -> Void)?
    private(set) var waits = 0
    private(set) var optIns = 0
    private(set) var focusReads = 0
    private(set) var selectionReads = 0
    private(set) var editorTextReads = 0

    func source() -> WindowContextSource {
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10), bundleID: "com.google.Chrome",
                                 application: "Google Chrome", windowID: 370, title: "New Tab", bounds: .init(x: 109, y: 29, width: 1171, height: 803))
        return .init(application: "Google Chrome", bundleID: "com.google.Chrome", processID: 42,
                     launchedAt: target.processLaunchedAt, screenshotTarget: target)
    }
    func processMatches(_ source: WindowContextSource) -> Bool { processAlive }
    func application(_ processID: Int32) -> AXUIElement { app }
    func invocationWindowStatus(_ target: SceneTarget) -> String {
        if quartzStates.count > 1 { return quartzStates.removeFirst() }
        return quartzStates[0]
    }
    func settable(_ node: AXUIElement, _ name: String) -> Bool? { CFEqual(node, editor) ? true : nil }
    func requestManualAccessibility(_ app: AXUIElement) -> AXError { optIns += 1; return manualResult }
    func waitForAccessibility() { waits += 1; uptime += 0.05; onWait?() }

    func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
        func available(_ value: CFTypeRef) -> (value: CFTypeRef?, error: AXError) { (value, .success) }
        if CFEqual(node, app) {
            switch name {
            case kAXRoleAttribute: return available("AXApplication" as CFString)
            case "AXManualAccessibility": return manualEnabled ? available(kCFBooleanTrue) : (nil, .attributeUnsupported)
            case kAXFocusedWindowAttribute: return available(window)
            case kAXWindowsAttribute: return available((duplicateWindow ? [window, otherWindow] : [window]) as CFArray)
            case kAXFocusedUIElementAttribute:
                focusReads += 1
                return focusAvailable && !windowFallback ? available(editor) : (nil, .noValue)
            default: return (nil, .attributeUnsupported)
            }
        }
        if CFEqual(node, window) || CFEqual(node, otherWindow) {
            switch name {
            case kAXRoleAttribute: return available("AXWindow" as CFString)
            case kAXTitleAttribute: return available(title as CFString)
            case kAXPositionAttribute:
                var point = bounds.origin
                return available(AXValueCreate(.cgPoint, &point)!)
            case kAXSizeAttribute:
                var size = bounds.size
                return available(AXValueCreate(.cgSize, &size)!)
            case kAXChildrenAttribute: return partialTree ? (nil, .cannotComplete) : available([editor] as CFArray)
            case kAXFocusedUIElementAttribute: return focusAvailable && windowFallback ? available(editor) : (nil, .noValue)
            default: return (nil, .attributeUnsupported)
            }
        }
        if CFEqual(node, editor) {
            switch name {
            case kAXRoleAttribute: return available((protectedField ? "AXSecureTextField" : nestedReadOnlySelection ? "AXWebArea" : editorRole) as CFString)
            case kAXPlaceholderValueAttribute: return available("Ask Google" as CFString)
            case kAXWindowAttribute: return missingWindowRelationship ? (nil, .noValue) : available(foreignMembership ? otherWindow : window)
            case kAXParentAttribute: return missingParentRelationship ? (nil, .noValue) : available(window)
            case kAXValueAttribute: editorTextReads += 1; return available(value as CFString)
            case kAXChildrenAttribute: return nestedReadOnlySelection ? available([selectedDocumentText] as CFArray) : (nil, .attributeUnsupported)
            case kAXSelectedTextAttribute:
                editorTextReads += 1
                if nestedReadOnlySelection { return (nil, .noValue) }
                guard selectedTextAvailable else { return (nil, .noValue) }
                return available((changeSelection && selectionReads > 1 ? "Context" : selectedText) as CFString)
            case kAXSelectedTextRangeAttribute:
                selectionReads += 1
                if nestedReadOnlySelection { return (nil, .noValue) }
                guard selectionAvailable else { return (nil, .noValue) }
                var selectedRange = changeSelection && selectionReads > 1 ? CFRange(location: 0, length: 7) : CFRange(location: range.location, length: range.length)
                return available(AXValueCreate(.cfRange, &selectedRange)!)
            default: return (nil, .attributeUnsupported)
            }
        }
        if CFEqual(node, selectedDocumentText), nestedReadOnlySelection {
            switch name {
            case kAXRoleAttribute: return available("AXStaticText" as CFString)
            case kAXValueAttribute: return available("Deep quote" as CFString)
            case kAXSelectedTextAttribute: return available("Deep quote" as CFString)
            case kAXWindowAttribute: return available(window)
            case kAXParentAttribute: return available(editor)
            case kAXChildrenAttribute: return available([] as CFArray)
            default: return (nil, .attributeUnsupported)
            }
        }
        return (nil, .attributeUnsupported)
    }
}

@MainActor
final class WindowContextTests: XCTestCase {
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("invocation-context-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func settle(_ predicate: @escaping @MainActor () async -> Bool) async {
        for _ in 0..<300 {
            if await predicate() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Context fixture did not settle")
    }
    private func contents(_ root: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
    }
    func testCanonicalPacketAgreesWithPreviewAndAttachesTheSavedWindowImage() async throws {
        let root = try directory(), store = AttachmentStore(root: root)
        let attachment = try await store.stageContext(invocationSource(), invokedAt: Date(timeIntervalSince1970: 20), capturer: FixedInvocationCapture())
        let packet = try XCTUnwrap(attachment.context)
        let saved = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: URL(fileURLWithPath: attachment.path)))
        XCTAssertEqual(saved, packet.json)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: Data(packet.prettyJSON.utf8)), saved)
        let wire = AgentAttachment.inputItems([attachment])
        XCTAssertEqual(wire.map { $0["type"].string }, ["text", "localImage"])
        XCTAssertEqual(wire.last?["path"].string, packet.screenshotPath)
        let text = try XCTUnwrap(wire[0]["text"].string)
        let metadata = try JSONDecoder().decode(JSONValue.self, from: Data(text.dropFirst(AgentAttachment.metadataPrefix.count).utf8))
        XCTAssertEqual(metadata.array[0]["context"], saved)
        XCTAssertEqual(saved["app"]["bundle"].string, "fixture.app")
        XCTAssertEqual(saved["app"]["pid"], .integer(42))
        XCTAssertEqual(saved["app"]["windowId"], .null, "Fixture had no exact window target")
        XCTAssertEqual(saved["live"], .null); XCTAssertEqual(saved["actionAuthority"], .null)
        XCTAssertEqual(saved["invokedAt"], .null)
        let restored = try JSONDecoder().decode([AgentAttachment].self, from: Data(text.dropFirst(AgentAttachment.metadataPrefix.count).utf8))
        XCTAssertEqual(restored.first?.id, attachment.id)
        XCTAssertEqual(restored.first?.context?.json, packet.json)
        let diagnosticsPath = URL(fileURLWithPath: attachment.path).deletingLastPathComponent().appendingPathComponent("diagnostics.json").path
        let diagnostics = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: URL(fileURLWithPath: diagnosticsPath)))
        XCTAssertEqual(diagnostics["focusQueryStatus"].string, "available")
        XCTAssertEqual(saved["focusQueryStatus"], .null)
        XCTAssertEqual(saved["durationMS"], .null)
        XCTAssertEqual(saved["focusedField"]["selected"].string, "selection")
        XCTAssertEqual(saved["focusedField"]["id"].string, "fixture.editor")
        XCTAssertEqual(saved["focusedField"]["text"].string, "Original selection")
        XCTAssertEqual(saved["focusedField"]["partial"], .null)
        XCTAssertEqual(saved["screenshot"]["scope"].string, "window")
        XCTAssertEqual(saved["screenshot"]["path"].string, packet.screenshotPath)
        XCTAssertEqual(saved["screenshot"]["pixels"].array, [.integer(800), .integer(600)])
        for path in [attachment.path, try XCTUnwrap(packet.screenshotPath), diagnosticsPath] {
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o600)
        }
        print("Invocation fixture model metadata: \(text.utf8.count) UTF-8 bytes; not a token measurement")
        await store.discard(attachment.id); XCTAssertTrue(contents(root).isEmpty)
    }
    func testSlimProjectionPreservesMeaningAndKeepsDiagnosticsLocal() throws {
        var packet = WindowContextPacket(source: invocationSource(), invokedAt: Date())
        packet.focusedField = .init(signature: .init(role: "AXTextArea", label: "", identifier: "editor"),
            ancestors: [.init(role: "AXGroup", label: ""), .init(role: "AXGroup", label: "Reply composer")],
            snapshotLocalID: "96", text: .init(status: "available", text: "abc", startUTF16: 0),
            selection: .init(status: "selected", startUTF16: 1, lengthUTF16: 1, text: "b"),
            valueSettable: true, selectionTextSettable: true)
        packet.compactAX = "unrelated tabs and suggestions"; packet.screenshotWindowID = 370
        packet.invocationWindowTitle = "Quartz title"; packet.snapshotPath = "/snapshot.json"
        let json = packet.json, field = json["focusedField"]
        XCTAssertEqual(json["schemaVersion"], .null)
        for key in ["snapshotLocalID", "valueSettable", "selectionTextSettable"] { XCTAssertEqual(field[key], .null) }
        XCTAssertEqual(field["name"], .null)
        XCTAssertEqual(field["id"].string, "editor")
        XCTAssertEqual(field["within"], .null)
        XCTAssertEqual(field["selected"].string, "b")
        XCTAssertEqual(field["text"].string, "abc")
        XCTAssertEqual(json["ax"], .null)
        XCTAssertEqual(json["screenshot"], .null)
        XCTAssertEqual(json["snapshotPath"], .null)
        let raw = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(packet))
        XCTAssertEqual(raw["compactAX"].string, packet.compactAX)
        XCTAssertEqual(raw["focusedField"]["valueSettable"], .bool(true))
        packet.focusedField?.ancestors = [.init(role: "AXGroup")]
        XCTAssertEqual(packet.json["focusedField"]["within"], .null)
        packet.focusedField?.signature.identifier = nil
        packet.focusedField?.ancestors = [.init(role: "AXGroup", label: "Reply"),
                                          .init(role: "AXGroup", label: "Compose")]
        XCTAssertEqual(packet.json["focusedField"]["within"].string, "Compose > Reply")
        // Version-2 model metadata remains readable and projects to the slim contract.
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(packet.evidence)) as? [String: Any])
        legacy["schemaVersion"] = 2; legacy["snapshotPath"] = "/old/snapshot.json"
        var ax = try XCTUnwrap(legacy["ax"] as? [String: Any]); ax["excerpt"] = "old tree"; legacy["ax"] = ax
        let restored = try JSONDecoder().decode(WindowContextEvidence.self, from: JSONSerialization.data(withJSONObject: legacy)).packet
        XCTAssertEqual(restored.json, packet.json)
    }

    func testCompactContextOmitsFalseAndUnavailableFieldsAndPreservesCaret() throws {
        var packet = WindowContextPacket(source: invocationSource(), invokedAt: Date())
        packet.focusedField = .init(signature: .init(role: "AXTextArea", label: "Note body"),
            text: .init(status: "available", text: "Hello world", startUTF16: 0),
            selection: .init(status: "caret", startUTF16: 6, lengthUTF16: 0, text: ""))
        let json = packet.json, field = json["focusedField"]
        XCTAssertEqual(field["name"].string, "Note body")
        XCTAssertEqual(field["caret"], .integer(6))
        XCTAssertEqual(field["selected"], .null)
        XCTAssertEqual(field["partial"], .null)
        XCTAssertEqual(json["selection"], .null)
        let compact = try JSONDecoder().decode(ScreenContextModel.self, from: JSONEncoder().encode(json))
        XCTAssertEqual(compact.displayPacket.json, json)
        packet.focusedField?.text = .init(status: "available", text: "Hello", startUTF16: 0, truncated: true,
                                         afterText: "world", afterStartUTF16: 8000)
        XCTAssertEqual(packet.json["focusedField"]["partial"], .bool(true))
        XCTAssertEqual(packet.json["focusedField"]["text"].string, "Helloworld")
    }

    func testFrontWindowTitleAndOpenFileReachTheModel() throws {
        var packet = WindowContextPacket(source: invocationSource(), invokedAt: Date())
        XCTAssertEqual(packet.json["window"], .null)
        packet.windowTitle = "Paper One.pdf – Page 4 of 23"
        packet.document = "file:///Users/me/Downloads/Paper%20One.pdf"
        let json = packet.json
        XCTAssertEqual(json["window"]["title"].string, "Paper One.pdf – Page 4 of 23")
        XCTAssertEqual(json["window"]["document"].string, "/Users/me/Downloads/Paper One.pdf")
        let compact = try JSONDecoder().decode(ScreenContextModel.self, from: JSONEncoder().encode(json))
        XCTAssertEqual(compact.displayPacket.json, json)
        packet.document = "https://example.com/page"
        XCTAssertEqual(packet.json["window"]["document"].string, "https://example.com/page")
        packet.invocationWindowStatus = "changed"
        XCTAssertEqual(packet.json["window"], .null)
    }

    func testOutsideSelectionExcludesFocusedFieldAndProtectedContent() throws {
        var packet = WindowContextPacket(source: invocationSource(), invokedAt: Date())
        packet.focusedField = .init(signature: .init(role: "AXTextArea", identifier: "other-editor"),
            text: .init(status: "available", text: "Some draft"),
            selection: .init(status: "caret", startUTF16: 2, lengthUTF16: 0))
        packet.outsideSelection = .init(text: "Read-only PDF passage", role: "AXPDFDocument")
        let json = packet.json
        XCTAssertEqual(json["focusedField"], .null)
        XCTAssertEqual(json["selection"]["text"].string, "Read-only PDF passage")
        XCTAssertEqual(json["selection"]["role"].string, "AXPDFDocument")
        XCTAssertEqual(json["selection"]["partial"], .null)
        let compact = try JSONDecoder().decode(ScreenContextModel.self, from: JSONEncoder().encode(json))
        XCTAssertEqual(compact.displayPacket.json, json)
        packet.outsideSelection = nil
        packet.focusedField?.protectedContent = true
        XCTAssertEqual(packet.json["focusedField"], .null)
        XCTAssertEqual(packet.json["selection"], .null)
        XCTAssertEqual(packet.json["app"]["bundle"].string, "fixture.app")
    }

    func testExactWindowIdentityIsIncludedButInvalidatedOnWindowSwitch() {
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10),
            bundleID: "fixture.app", application: "Fixture", windowID: 370,
            title: "Original", bounds: .init(x: 0, y: 0, width: 800, height: 600))
        let source = WindowContextSource(application: "Fixture", bundleID: "fixture.app",
            processID: 42, launchedAt: target.processLaunchedAt, screenshotTarget: target)
        var packet = WindowContextPacket(source: source, invokedAt: Date())
        XCTAssertEqual(packet.json["app"]["windowId"], .integer(370))
        packet.invocationWindowStatus = "changed"
        XCTAssertEqual(packet.json["app"]["windowId"], .null)
    }

    func testSelectionBeyondPrefixPreservesOffsetsAndBothContextSides() {
        let prefix = String(repeating: "a", count: 4000) + "😀", selected = "नमस्ते selection"
        let text = prefix + selected + String(repeating: "z", count: 4000)
        let range = NSRange(location: prefix.utf16.count, length: selected.utf16.count)
        let selection = ContextTextFormatting.selection(value: text, selected: selected, range: range, protected: false)
        XCTAssertEqual(selection.text, selected); XCTAssertEqual(selection.startUTF16, 4002)
        let surrounding = ContextTextFormatting.surrounding(text, range: range, protected: false)
        XCTAssertEqual(surrounding.text?.count, 1000); XCTAssertEqual(surrounding.afterText?.count, 1000)
        XCTAssertEqual(surrounding.afterStartUTF16, prefix.utf16.count + selected.utf16.count)
        XCTAssertTrue(surrounding.truncated)
        XCTAssertTrue(surrounding.text?.hasSuffix("😀") == true)
    }
    func testSelectionStatesUnicodeAndProtectedContent() {
        XCTAssertEqual(ContextTextFormatting.selection(value: "abc", selected: nil, range: nil, protected: false).status, "unavailable")
        let caret = ContextTextFormatting.selection(value: "😀x", selected: nil, range: NSRange(location: 2, length: 0), protected: false)
        XCTAssertEqual(caret.status, "caret"); XCTAssertEqual(caret.text, ""); XCTAssertEqual(caret.startUTF16, 2)
        XCTAssertEqual(ContextTextFormatting.selection(value: "😀x", selected: nil, range: NSRange(location: 1, length: 1), protected: false).status, "invalidRange")
        XCTAssertEqual(ContextTextFormatting.selection(value: nil, selected: nil, range: NSRange(location: NSNotFound, length: 0), protected: false).status, "invalidRange")
        XCTAssertEqual(ContextTextFormatting.selection(value: "abc", selected: "z", range: NSRange(location: 0, length: 1), protected: false).status, "inconsistent")
        XCTAssertNil(ContextTextFormatting.selection(value: "secret", selected: "secret", range: NSRange(location: 0, length: 6), protected: true).text)
        XCTAssertNil(ContextTextFormatting.surrounding("secret", range: nil, protected: true).text)
        let big = String(repeating: "😀", count: 7000)
        let bounded = ContextTextFormatting.selection(value: big, selected: big, range: NSRange(location: 0, length: big.utf16.count), protected: false)
        XCTAssertEqual(bounded.text?.count, 6000); XCTAssertEqual(bounded.lengthUTF16, 14000); XCTAssertTrue(bounded.truncated)
    }
    func testInvocationWindowComparisonTreatsTitleDifferencesAsInconclusive() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(), bundleID: "fixture.app", application: "Fixture",
                                 windowID: 1, title: "Original", bounds: bounds)
        XCTAssertNil(ContextTextFormatting.matchesInvocationWindow(target, title: "Different", bounds: bounds))
        XCTAssertEqual(ContextTextFormatting.matchesInvocationWindow(target, title: "Original", bounds: bounds.offsetBy(dx: 1, dy: 0)), false)
        XCTAssertEqual(ContextTextFormatting.matchesInvocationWindow(target, title: "Original", bounds: bounds), true)
        XCTAssertNil(ContextTextFormatting.matchesInvocationWindow(nil, title: "Original", bounds: bounds))
        XCTAssertNil(ContextTextFormatting.matchesInvocationWindow(target, title: "Original", bounds: nil))
        let source = WindowContextSource(application: "Fixture", bundleID: "fixture.app", processID: 42,
                                         launchedAt: Date(timeIntervalSince1970: 10), screenshotTarget: target)
        let denied = WindowContextPacket(source: source, invokedAt: Date())
        XCTAssertNil(denied.windowTitle); XCTAssertEqual(denied.screenshotWindowID, 1)
        XCTAssertEqual(denied.json["app"]["windowId"], .integer(1))
        XCTAssertEqual(denied.json["screenshot"], .null)
        XCTAssertEqual(denied.invocationWindowTitle, "Original")
        XCTAssertEqual(denied.screenshotWindowAssociation, "unverified")
        XCTAssertEqual(denied.json["source"], .null, "Internal acquisition source is not a model action handle")
    }

    private func readAX(_ fixture: FixtureContextAXAccess, cancellation: ContextCancellation = .init()) throws -> WindowContextCapture {
        try ContextAXCaptureReader(access: fixture).read(fixture.source(), invokedAt: Date(timeIntervalSince1970: 20), cancellation: cancellation)
    }
    func testAXReaderCapturesChromeSelectionDespiteDifferentQuartzAndAXTitleForms() throws {
        let fixture = FixtureContextAXAccess(), capture = try readAX(fixture), packet = capture.packet
        XCTAssertEqual(packet.axStatus, "captured")
        XCTAssertEqual(packet.focusedField?.signature.role, "AXTextArea")
        XCTAssertEqual(packet.focusedField?.signature.placeholder, "Ask Google")
        XCTAssertEqual(packet.focusedField?.selection.text, "replace these words.")
        XCTAssertEqual(packet.focusedField?.selection.startUTF16, 15)
        XCTAssertEqual(packet.focusedField?.selection.lengthUTF16, 20)
        XCTAssertEqual(packet.windowTitle, fixture.title)
        XCTAssertEqual(packet.invocationWindowTitle, "New Tab")
        XCTAssertEqual(packet.screenshotWindowAssociation, "boundsMatchTitleDiffers")
        XCTAssertEqual(packet.windowMembershipStatus, "windowAttribute")
        XCTAssertGreaterThan(fixture.focusReads, 1)
        XCTAssertFalse(capture.nodes.isEmpty)
    }
    func testAXReaderKeepsLiveComposerHandleOnlyForAnEditableUnprotectedField() throws {
        let fixture = FixtureContextAXAccess(), capture = try readAX(fixture)
        let composer = try XCTUnwrap(capture.composer)
        XCTAssertTrue(CFEqual(composer.element, fixture.editor))
        XCTAssertEqual(composer.value, fixture.value); XCTAssertEqual(composer.selection, fixture.range)
        XCTAssertEqual(composer.signature, capture.packet.focusedField?.signature)
        XCTAssertEqual(composer.source, fixture.source())
        XCTAssertFalse(composer.web); XCTAssertNil(capture.composerSkip)
        let readOnly = FixtureContextAXAccess(); readOnly.editorRole = "AXWebArea"
        let refused = try readAX(readOnly)
        XCTAssertNil(refused.composer); XCTAssertEqual(refused.composerSkip, "notEditable:AXWebArea")
        let secure = FixtureContextAXAccess(); secure.protectedField = true
        let protected = try readAX(secure)
        XCTAssertNil(protected.composer); XCTAssertEqual(protected.composerSkip, "protected")
        let unfocused = FixtureContextAXAccess(); unfocused.focusAvailable = false
        let none = try readAX(unfocused)
        XCTAssertNil(none.composer); XCTAssertEqual(none.composerSkip, "noFocus")
    }
    func testAXReaderCapturesReadOnlyExternalSelectionWithoutFocusedField() throws {
        let fixture = FixtureContextAXAccess()
        fixture.editorRole = "AXWebArea"
        let packet = try readAX(fixture).packet
        XCTAssertEqual(packet.outsideSelection?.role, "AXWebArea")
        XCTAssertEqual(packet.outsideSelection?.text, "replace these words.")
        XCTAssertNil(packet.focusedField)
        XCTAssertEqual(packet.json["focusedField"], .null)
        XCTAssertEqual(packet.json["selection"]["text"].string, "replace these words.")
        let denied = FixtureContextAXAccess()
        denied.focusAvailable = false
        denied.editorRole = "AXWebArea"
        let missing = try readAX(denied).packet
        XCTAssertNil(missing.outsideSelection, "A stale text selection without focus must not be attributed to the user")
    }
    func testAXReaderFindsSelectionInFocusedDocumentDescendant() throws {
        let fixture = FixtureContextAXAccess()
        fixture.nestedReadOnlySelection = true
        let packet = try readAX(fixture).packet
        XCTAssertEqual(packet.outsideSelection?.role, "AXStaticText")
        XCTAssertEqual(packet.outsideSelection?.text, "Deep quote")
        XCTAssertNil(packet.focusedField)
        XCTAssertEqual(packet.json["selection"]["text"].string, "Deep quote")
        XCTAssertEqual(packet.json["focusedField"], .null)
    }
    func testAXReaderRejectsActualInvocationWindowSwitchBeforeOrDuringAcquisition() throws {
        let before = FixtureContextAXAccess(); before.quartzStates = ["changed"]
        let declined = try readAX(before), rejected = declined.packet
        XCTAssertEqual(rejected.axStatus, "windowChanged"); XCTAssertNil(rejected.focusedField)
        XCTAssertTrue(declined.nodes.isEmpty, "The model is shown no field and no tree")
        // The composer is still the focused editable field of the invoked app.
        XCTAssertTrue(CFEqual(try XCTUnwrap(declined.composer).element, before.editor)); XCTAssertNil(declined.composerSkip)
        let readOnly = FixtureContextAXAccess(); readOnly.quartzStates = ["changed"]; readOnly.editorRole = "AXWebArea"
        let none = try readAX(readOnly)
        XCTAssertNil(none.composer); XCTAssertEqual(none.composerSkip, "notEditable:AXWebArea")
        XCTAssertEqual(rejected.windowTitle, before.title, "Do not overwrite the AX observation with Quartz metadata")
        let during = FixtureContextAXAccess(); during.quartzStates = ["unchanged", "changed"]
        let changed = try readAX(during)
        XCTAssertEqual(changed.packet.axStatus, "sourceChanged"); XCTAssertNil(changed.packet.focusedField); XCTAssertTrue(changed.nodes.isEmpty)
    }
    func testAXReaderRejectsBoundsMismatchAndAmbiguousWindowsWithoutInferringFieldMembership() throws {
        let mismatch = FixtureContextAXAccess(); mismatch.bounds.origin.x += 10
        let unmatched = try readAX(mismatch), packet = unmatched.packet
        XCTAssertEqual(packet.focusQueryStatus, "notQueried:boundsMismatch"); XCTAssertNil(packet.focusedField)
        XCTAssertEqual(packet.windowBounds?.first, 119); XCTAssertEqual(packet.invocationWindowBounds?.first, 109)
        // The model is shown no field, but the composer is the app's focused field, not a guess from geometry.
        XCTAssertTrue(CFEqual(try XCTUnwrap(unmatched.composer).element, mismatch.editor)); XCTAssertTrue(unmatched.nodes.isEmpty)
        let ambiguous = FixtureContextAXAccess(); ambiguous.duplicateWindow = true
        let twoWindows = try readAX(ambiguous)
        XCTAssertEqual(twoWindows.packet.focusQueryStatus, "notQueried:ambiguousWindow"); XCTAssertNil(twoWindows.packet.focusedField)
        XCTAssertNotNil(twoWindows.composer); XCTAssertTrue(twoWindows.nodes.isEmpty)
        let unverified = FixtureContextAXAccess(); unverified.missingWindowRelationship = true; unverified.missingParentRelationship = true
        let noMembership = try readAX(unverified).packet
        XCTAssertNil(noMembership.focusedField); XCTAssertEqual(noMembership.axStatus, "partial")
        XCTAssertEqual(unverified.selectionReads, 0)
        let foreign = FixtureContextAXAccess(); foreign.foreignMembership = true
        XCTAssertEqual(try readAX(foreign).packet.windowMembershipStatus, "differentWindow")
        XCTAssertEqual(foreign.selectionReads, 0)
    }
    func testAXReaderReportsMissingFocusAsPartialAndRestoresExplicitUnavailableReason() throws {
        let fixture = FixtureContextAXAccess(); fixture.focusAvailable = false
        let packet = try readAX(fixture).packet
        XCTAssertEqual(packet.axStatus, "partial"); XCTAssertNil(packet.focusedField)
        XCTAssertTrue(packet.warnings.contains { $0.contains("selected text was not captured") })
        XCTAssertEqual(packet.json["focusedField"], .null)
        let restored = try JSONDecoder().decode(WindowContextEvidence.self, from: JSONEncoder().encode(packet.evidence)).packet
        XCTAssertEqual(restored.json["app"]["bundle"], packet.json["app"]["bundle"])
        XCTAssertEqual(restored.json["app"]["pid"], packet.json["app"]["pid"])
        XCTAssertEqual(restored.json["app"]["windowId"], .null,
                       "Historical evidence lacks an exact window binding and must not invent one")
        XCTAssertEqual(fixture.waits, 0, "Unsupported opt-in must not add a materialization delay")
    }
    func testAXReaderRequestsModernAccessibilityAndWaitsForLazyFocusWithinBudget() throws {
        let fixture = FixtureContextAXAccess(); fixture.focusAvailable = false; fixture.manualResult = .success
        fixture.onWait = { [weak fixture] in fixture?.focusAvailable = true }
        let packet = try readAX(fixture).packet
        XCTAssertEqual(packet.accessibilityStatus, "requested"); XCTAssertEqual(fixture.optIns, 1); XCTAssertEqual(fixture.waits, 1)
        XCTAssertEqual(packet.focusedField?.selection.text, "replace these words.")
        let unavailable = FixtureContextAXAccess(); unavailable.focusAvailable = false; unavailable.manualResult = .success
        let timedOut = try readAX(unavailable).packet
        XCTAssertNil(timedOut.focusedField); XCTAssertEqual(timedOut.axStatus, "partial")
        XCTAssertLessThanOrEqual(unavailable.waits, 21)
        let enabled = FixtureContextAXAccess(); enabled.manualEnabled = true
        _ = try readAX(enabled)
        XCTAssertEqual(enabled.optIns, 0); XCTAssertEqual(enabled.waits, 0)
    }
    func testAXReaderCancellationStopsMaterializationAndNoPermissionsDoNotQueryAX() throws {
        let fixture = FixtureContextAXAccess(), cancellation = ContextCancellation()
        fixture.focusAvailable = false; fixture.manualResult = .success
        fixture.onWait = { cancellation.cancel() }
        XCTAssertThrowsError(try readAX(fixture, cancellation: cancellation)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(fixture.waits, 1); XCTAssertEqual(fixture.focusReads, 1)
        let denied = FixtureContextAXAccess(); denied.isTrusted = false
        XCTAssertEqual(try readAX(denied).packet.axStatus, "permissionDenied")
        XCTAssertEqual(denied.optIns, 0); XCTAssertEqual(denied.focusReads, 0)
    }
    func testAXReaderWindowFallbackAncestorMembershipProtectedAndChangedSelections() throws {
        let fallback = FixtureContextAXAccess(); fallback.windowFallback = true; fallback.missingWindowRelationship = true
        let packet = try readAX(fallback).packet
        XCTAssertEqual(packet.focusQuerySource, "window"); XCTAssertEqual(packet.windowMembershipStatus, "ancestorWindow")
        XCTAssertEqual(packet.focusedField?.selection.text, "replace these words.")
        let protected = FixtureContextAXAccess(); protected.protectedField = true
        let secured = try readAX(protected).packet
        XCTAssertEqual(secured.focusedField?.selection.status, "protected"); XCTAssertNil(secured.focusedField?.text.text)
        XCTAssertEqual(protected.editorTextReads, 0)
        let changed = FixtureContextAXAccess(); changed.changeSelection = true
        let rejected = try readAX(changed)
        XCTAssertEqual(rejected.packet.axStatus, "fieldChanged"); XCTAssertNil(rejected.packet.focusedField); XCTAssertTrue(rejected.nodes.isEmpty)
        let partial = FixtureContextAXAccess(); partial.partialTree = true
        let truncated = try readAX(partial).packet
        XCTAssertEqual(truncated.axStatus, "partial"); XCTAssertTrue(truncated.truncated)
        XCTAssertEqual(truncated.focusedField?.selection.text, "replace these words.")
    }
    func testAXReaderExtractsUnicodeBeyondPrefixAndDistinguishesCaretFromUnavailableSelection() throws {
        let unicode = FixtureContextAXAccess(), prefix = String(repeating: "a", count: 4000) + "😀"
        unicode.value = prefix + "नमस्ते selection" + String(repeating: "z", count: 4000)
        unicode.selectedText = "नमस्ते selection"; unicode.range = .init(location: prefix.utf16.count, length: unicode.selectedText.utf16.count)
        unicode.selectedTextAvailable = false // Derive from the exact native range/value.
        let field = try XCTUnwrap(readAX(unicode).packet.focusedField)
        XCTAssertEqual(field.selection.text, unicode.selectedText); XCTAssertEqual(field.selection.startUTF16, 4002)
        XCTAssertEqual(field.text.text?.count, 1000); XCTAssertEqual(field.text.afterText?.count, 1000)
        let caret = FixtureContextAXAccess(); caret.range = .init(location: 15, length: 0); caret.selectedText = ""
        XCTAssertEqual(try readAX(caret).packet.focusedField?.selection.status, "caret")
        let unavailable = FixtureContextAXAccess(); unavailable.selectionAvailable = false; unavailable.selectedTextAvailable = false
        let readable = try XCTUnwrap(readAX(unavailable).packet.focusedField)
        XCTAssertEqual(readable.text.text, unavailable.value); XCTAssertEqual(readable.selection.status, "unavailable")
        XCTAssertNil(readable.selection.text)
    }
    func testAXReaderRecoversUniqueSelectionWithoutRangeButRejectsAmbiguousText() throws {
        let unique = FixtureContextAXAccess()
        unique.selectionAvailable = false
        let field = try XCTUnwrap(readAX(unique).packet.focusedField)
        XCTAssertEqual(field.selection.status, "selected")
        XCTAssertEqual(field.selection.text, "replace these words.")
        XCTAssertEqual(field.selection.startUTF16, 15)
        let repeated = FixtureContextAXAccess()
        repeated.selectionAvailable = false
        repeated.value = "abc abc"
        repeated.selectedText = "abc"
        let ambiguous = try XCTUnwrap(readAX(repeated).packet.focusedField)
        XCTAssertEqual(ambiguous.selection.status, "unavailable")
        XCTAssertNil(ambiguous.selection.text)
    }
    func testLegacyContextAttachmentStillDecodesAndNewMetadataRestoresTimelineContext() async throws {
        let root = try directory(), store = AttachmentStore(root: root)
        let attachment = try await store.stageContext(invocationSource(), invokedAt: Date(timeIntervalSince1970: 20), capturer: FixedInvocationCapture())
        // Local manifest/history still carries acquisition data; old contexts have
        // none of the new optional diagnostic fields and remain decodable.
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(attachment)) as? [String: Any])
        var packet = try XCTUnwrap(legacy["context"] as? [String: Any])
        for key in ["focusQuerySource", "focusQueryAttempts", "accessibilityStatus", "invocationWindowStatus", "invocationWindowTitle", "invocationWindowBounds", "restoredFocusReason"] { packet.removeValue(forKey: key) }
        legacy["context"] = packet
        let restoredLegacy = try JSONDecoder().decode(AgentAttachment.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(restoredLegacy.context?.focusedField?.selection.text, "selection")
        let item: JSONValue = .object(["id": .string("context-message"), "type": .string("userMessage"), "content": .array(AgentAttachment.inputItems([attachment]))])
        let row = try XCTUnwrap(AgentTimelineProjection.item(item, turnID: "context-turn"))
        XCTAssertEqual(row.attachments.map(\.id), [attachment.id], "The localImage echo must not add a second chip to the context bundle")
        XCTAssertEqual(row.attachments.first?.context?.json, attachment.context?.json)
        await store.discard(attachment.id)
    }

    func testExcerptUsesUTF8BudgetAndSnapshotLocalIDs() {
        let node = ContextAXNode(snapshotLocalID: "5", parentLocalID: nil, depth: 0, signature: .init(role: "AXTextArea"),
                                 text: .init(status: "available", text: String(repeating: "न", count: 20)))
        let result = ContextTextFormatting.excerpt([node], budget: 20)
        XCTAssertTrue(result.1); XCTAssertLessThanOrEqual(result.0.utf8.count, 20)
        XCTAssertTrue(ContextTextFormatting.excerpt([node]).0.contains("[snapshot:5]"))
    }
    func testCaptureGestureBlocksSendBeforeTheCaptureTaskStarts() async throws {
        let root = try directory(), model = ComposerModel(store: AttachmentStore(root: root)), held = HeldInvocationCapture()
        model.text = "Request"
        let task = model.beginContextCapture(invocationSource(), capturer: held)
        XCTAssertTrue(model.isPreparing); XCTAssertNil(model.takeSubmission())
        await settle { await held.started }
        try await held.complete(); await task.value
        XCTAssertTrue(model.canSend)
        model.reset(); await settle { self.contents(root).isEmpty }
    }

    func testNewestRefreshWinsAndResetDropsLateCapture() async throws {
        let root = try directory(), model = ComposerModel(store: AttachmentStore(root: root))
        let first = HeldInvocationCapture(), second = HeldInvocationCapture()
        let a = Task { await model.stageContext(invocationSource(1), capturer: first) }
        await settle { await first.started }
        let b = Task { await model.stageContext(invocationSource(2), capturer: second) }
        await settle { await second.started }
        try await second.complete(); await b.value
        try await first.complete(); await a.value
        XCTAssertEqual(model.attachments.count, 1); XCTAssertEqual(model.attachments[0].context?.source?.processID, 2)
        XCTAssertEqual(contents(root).count, 1)
        let held = HeldInvocationCapture()
        let late = Task { await model.stageContext(invocationSource(3), capturer: held) }
        await settle { await held.started }
        model.reset(); model.text = "New draft"
        try await held.complete(); await late.value
        await settle { self.contents(root).isEmpty }
        XCTAssertTrue(model.attachments.isEmpty); XCTAssertEqual(model.text, "New draft"); XCTAssertFalse(model.isPreparing)
    }
    func testVoiceLeaseTransfersOnceAndRejectsCancelledLatePublication() async throws {
        let root = try directory(), store = AttachmentStore(root: root), held = HeldInvocationCapture()
        var publications = 0, composerReports: [String?] = []
        let lease = InvocationContextLease(source: invocationSource(), store: store, capturer: held) { _, _ in publications += 1 }
            onComposer: { target, skipped in XCTAssertNil(target); composerReports.append(skipped) }
        await settle { await held.started }
        lease.discard(); try await held.complete()
        let cancelled = await lease.take(); XCTAssertNil(cancelled); XCTAssertEqual(publications, 0)
        XCTAssertEqual(composerReports, ["captureCancelled"], "A dropped capture still says why no composer was kept")
        await settle { self.contents(root).isEmpty }
        let accepted = InvocationContextLease(source: invocationSource(), store: store, capturer: FixedInvocationCapture())
        let attachment = await accepted.take(); XCTAssertNotNil(attachment)
        let repeatTake = await accepted.take(); XCTAssertNil(repeatTake)
        accepted.discard(); XCTAssertTrue(FileManager.default.fileExists(atPath: attachment!.attachment.path))
        attachment?.discard(); await settle { self.contents(root).isEmpty }
    }
    func testRecordingIdentityDoesNotConsumeAnotherInvocationsContext() {
        let binding = RecordingContextBinding(), a = UUID(), b = UUID(), invocation = UUID()
        binding.bind(a, invocationID: invocation, context: nil, trace: nil)
        XCTAssertNil(binding.take(b)); XCTAssertEqual(binding.take(a)?.invocationID, invocation); XCTAssertNil(binding.take(a))
    }
    func testANewerLookAtTheScreenReplacesTheEarlierOneAndDeletesIt() async throws {
        let root = try directory(), store = AttachmentStore(root: root), binding = RecordingContextBinding()
        let recording = UUID(), invocation = UUID()
        func look(_ pid: Int32) -> InvocationContextLease {
            .init(source: invocationSource(pid), store: store, capturer: FixedInvocationCapture())
        }
        let first = look(1), second = look(2)
        binding.bind(recording, invocationID: invocation, context: first, trace: nil)
        await settle { self.contents(root).count == 2 }
        XCTAssertEqual(binding.latestContext, first.id)
        binding.replaceContext(second)
        XCTAssertEqual(binding.latestContext, second.id)
        await settle { self.contents(root).count == 1 }
        let request = try XCTUnwrap(binding.take(recording))
        XCTAssertEqual(request.invocationID, invocation, "The recording goes on")
        XCTAssertEqual(binding.latestContext, second.id, "Its capture still counts while the words are being sent")
        let sent = await request.context?.take()
        XCTAssertEqual(sent?.attachment.context?.source?.processID, 2)
        sent?.discard()
        // With no recording to belong to, a look leaves nothing behind.
        binding.replaceContext(look(3))
        await settle { self.contents(root).isEmpty }
        XCTAssertTrue(contents(root).isEmpty)
        XCTAssertNil(binding.capturedAt)
    }
    func testACaptureThatTakesTooLongIsGivenUpAndDeleted() async throws {
        let root = try directory(), store = AttachmentStore(root: root), held = HeldInvocationCapture()
        let late = InvocationContextLease(source: invocationSource(), store: store, capturer: held)
        await settle { await held.started }
        let asked = ContinuousClock.now
        let nothing = await late.take(within: .milliseconds(80))
        XCTAssertNil(nothing)
        XCTAssertLessThan(ContinuousClock.now - asked, .milliseconds(600), "It does not wait for a capture that is stuck")
        try await held.complete()
        await settle { self.contents(root).isEmpty }
        XCTAssertTrue(contents(root).isEmpty)

        let ready = InvocationContextLease(source: invocationSource(), store: store, capturer: FixedInvocationCapture())
        let sent = await ready.take(within: .seconds(5))
        XCTAssertNotNil(sent)
        sent?.discard()
        await settle { self.contents(root).isEmpty }
    }
    func testAcquisitionFailureIsNewEmptyEvidenceAndExpiredFilesStayUnavailable() async throws {
        let root = try directory(), store = AttachmentStore(root: root), model = ComposerModel(store: store)
        await model.stageContext(invocationSource(1), capturer: FixedInvocationCapture())
        let oldPath = model.attachments[0].path
        await model.stageContext(invocationSource(2), capturer: FailedInvocationCapture())
        let current = try XCTUnwrap(model.attachments.first)
        XCTAssertEqual(current.context?.axStatus, "captureFailed")
        XCTAssertEqual(current.context?.source?.processID, 2)
        XCTAssertNil(current.context?.focusedField)
        XCTAssertEqual(AgentAttachment.inputItems([current]).map { $0["type"].string }, ["text"])
        await settle { !FileManager.default.fileExists(atPath: oldPath) }
        let submission = try XCTUnwrap(model.takeSubmission())
        submission.attachments.forEach { $0.retainForHistory() }
        await settle { self.contents(root).count == 1 }
        await settle {
            await store.prune(now: current.createdAt.addingTimeInterval(AttachmentStore.retention + 1))
            return !FileManager.default.fileExists(atPath: current.path)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
        XCTAssertEqual(submission.attachments[0].attachment.context, current.context)
    }

    func testPartialAXDoesNotDiscardIndependentImageAndQueueKeepsPacket() async throws {
        let root = try directory(), store = AttachmentStore(root: root), model = ComposerModel(store: store)
        await model.stageContext(invocationSource(), capturer: FixedInvocationCapture(status: "permissionDenied"))
        let submission = try XCTUnwrap(model.takeSubmission())
        model.reset()
        let attachment = try XCTUnwrap(submission.attachments.first)
        XCTAssertEqual(attachment.attachment.context?.axStatus, "permissionDenied")
        XCTAssertNotNil(attachment.attachment.context?.screenshotPath)
        XCTAssertEqual(AgentAttachment.inputItems([attachment.attachment]).last?["type"].string, "localImage")
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachment.attachment.path))
        attachment.discard(); await settle { self.contents(root).isEmpty }
    }

    func testHiddenAutomaticContextRemainsOnWireWhenExplicitFileIsRemoved() async throws {
        let root = try directory(), model = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        model.text = "Keep this draft"
        await model.stageContext(invocationSource(), capturer: FixedInvocationCapture())
        XCTAssertFalse(model.hasVisibleAttachments)
        XCTAssertTrue(model.explicitAttachments.isEmpty)
        let context = try XCTUnwrap(model.attachments.first)
        let source = root.appendingPathComponent("build.log")
        try Data("Fixture error".utf8).write(to: source)
        await model.stageFiles([source], draftID: model.draftID)
        let file = try XCTUnwrap(model.explicitAttachments.first)
        XCTAssertTrue(model.hasVisibleAttachments)
        XCTAssertEqual(model.attachments.count, 2)
        let message = AgentTimelineItem(id: "fixture", itemID: "fixture", kind: .user,
            text: model.text, attachments: model.attachments)
        XCTAssertEqual(IslandConversationProjection.conversation([message]).first?.detail, "build.log")
        model.removeAttachment(file.id)
        XCTAssertEqual(model.text, "Keep this draft")
        XCTAssertFalse(model.hasVisibleAttachments)
        XCTAssertEqual(model.attachments, [context])
        let submission = try XCTUnwrap(model.takeSubmission())
        let inputs = AgentAttachment.inputItems(submission.attachments.map(\.attachment))
        XCTAssertEqual(inputs.last?["type"].string, "localImage")
        XCTAssertEqual(inputs.last?["path"].string, context.context?.capturedScreenshot?.path)
        submission.attachments.forEach { $0.discard() }
    }
}
