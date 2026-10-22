import Foundation
import CoreGraphics

/// Historical observation, never an actionable backend element/window handle.
struct WindowContextSource: Codable, Equatable, Sendable {
    let application: String
    let bundleID: String
    let processID: Int32
    let processLaunchedAt: String
    var screenshotTarget: SceneTarget? = nil
    private enum CodingKeys: String, CodingKey { case application, bundleID, processID, processLaunchedAt }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.application == rhs.application && lhs.bundleID == rhs.bundleID && lhs.processID == rhs.processID && lhs.processLaunchedAt == rhs.processLaunchedAt
    }

    init(application: String, bundleID: String, processID: Int32, launchedAt: Date, screenshotTarget: SceneTarget? = nil) {
        self.application = application; self.bundleID = bundleID; self.processID = processID
        processLaunchedAt = launchedAt.ISO8601Format(.init(includingFractionalSeconds: true))
        self.screenshotTarget = screenshotTarget
    }
}

struct ContextText: Codable, Equatable, Sendable {
    var status: String
    var text: String?
    var startUTF16: Int?
    var truncated = false
    var afterText: String?
    var afterStartUTF16: Int?
}

struct ContextSelection: Codable, Equatable, Sendable {
    var status: String // selected, caret, unavailable, protected, invalidRange
    var startUTF16: Int?
    var lengthUTF16: Int?
    var text: String?
    var truncated = false
}

struct ContextElementSignature: Codable, Equatable, Sendable {
    var role: String
    var subrole: String?
    var label: String?
    var identifier: String?
    var placeholder: String?
}

struct ContextFocusedField: Codable, Equatable, Sendable {
    var signature: ContextElementSignature
    var ancestors: [ContextElementSignature] = []
    var snapshotLocalID: String?
    var protectedContent = false
    var text: ContextText
    var selection: ContextSelection
    var valueSettable: Bool?
    var selectionTextSettable: Bool?
}

struct ContextAXNode: Codable, Equatable, Sendable {
    let snapshotLocalID: String
    let parentLocalID: String?
    let depth: Int
    let signature: ContextElementSignature
    let text: ContextText
}

struct WindowContextPacket: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var kind = "invocation_context"
    var live = false
    var actionAuthority = false
    let source: WindowContextSource?
    let invokedAt: String
    var axStartedAt: String?
    var axEndedAt: String?
    var durationMS = 0
    var axStatus = "unavailable"
    var windowQueryStatus = "notQueried"
    var focusQueryStatus = "notQueried"
    var windowMembershipStatus = "notQueried"
    var focusQuerySource: String?
    var focusQueryAttempts: Int? = nil
    var accessibilityStatus: String? = nil
    var invocationWindowStatus: String? = nil
    var invocationWindowTitle: String? = nil
    var invocationWindowBounds: [Double]? = nil
    var restoredFocusReason: String? = nil
    var windowTitle: String?
    var document: String?
    var windowBounds: [Double]?
    var focusedField: ContextFocusedField?
    var compactAX = ""
    var nodeCount = 0
    var truncated = false
    var warnings: [String] = []
    var snapshotPath: String?
    var nodesPath: String?
    var screenshotPath: String?
    var screenshotStatus = "unavailable"
    var screenshotWindowID: UInt32?
    var screenshotWindowAssociation = "unverified"
    var imageWidth: Int?
    var imageHeight: Int?
    var imageCapturedAt: String?

    init(source: WindowContextSource?, invokedAt: Date) {
        self.init(source: source, invokedAt: Self.timestamp(invokedAt))
        if let target = source?.screenshotTarget {
            screenshotWindowID = target.windowID
            invocationWindowTitle = target.title
            invocationWindowBounds = [target.bounds.minX, target.bounds.minY, target.bounds.width, target.bounds.height]
        }
    }
    fileprivate init(source: WindowContextSource?, invokedAt: String) {
        self.source = source; self.invokedAt = invokedAt
    }
    static func timestamp(_ date: Date) -> String {
        date.ISO8601Format(.init(includingFractionalSeconds: true))
    }
    /// Only this projection is sent, saved as snapshot.json and shown in preview.
    /// Acquisition diagnostics remain local to diagnostics.json and the manifest.
    var evidence: WindowContextEvidence { .init(self) }
    var json: CodexJSON {
        guard let data = try? JSONEncoder().encode(evidence), let value = try? JSONDecoder().decode(CodexJSON.self, from: data) else { return .null }
        return value
    }
    var prettyJSON: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: encoder.encode(json), as: UTF8.self)) ?? "{}"
    }
    var summary: String {
        let focus = focusedField.map { $0.protectedContent ? "protected field" : $0.selection.status == "selected" ? "selection captured" : "focus captured" } ?? "focus unavailable"
        return "Context: \(source?.application ?? "unavailable") · \(focus) · AX \(axStatus)"
    }
}

/// Versioned model/preview contract, separate from acquisition bookkeeping.
struct WindowContextEvidence: Codable, Equatable, Sendable {
    struct Window: Codable, Equatable, Sendable {
        var status: String
        var title: String?
        var document: String?
        var bounds: [Double]?
    }
    struct Focus: Codable, Equatable, Sendable {
        var status: String
        var reason: String?
        var field: Field?
    }
    /// Slim field projection; raw capabilities and node links remain local.
    struct Field: Codable, Equatable, Sendable {
        var signature: ContextElementSignature
        var ancestors: [ContextElementSignature]?
        var protectedContent: Bool
        var text: ContextText
        var selection: ContextSelection

        init(_ field: ContextFocusedField) {
            signature = Self.cleaned(field.signature)
            let useful = field.ancestors.map(Self.cleaned).filter {
                $0.label != nil || $0.identifier != nil || $0.placeholder != nil
            }
            ancestors = useful.isEmpty ? nil : useful
            protectedContent = field.protectedContent; text = field.text; selection = field.selection
        }
        private static func cleaned(_ value: ContextElementSignature) -> ContextElementSignature {
            var result = value
            func nonblank(_ text: String?) -> String? {
                text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            }
            result.label = nonblank(value.label); result.identifier = nonblank(value.identifier)
            result.placeholder = nonblank(value.placeholder); result.subrole = nonblank(value.subrole)
            return result
        }
        var observation: ContextFocusedField {
            .init(signature: signature, ancestors: ancestors ?? [], protectedContent: protectedContent,
                  text: text, selection: selection)
        }
    }
    struct AX: Codable, Equatable, Sendable {
        var status: String
        var startedAt: String?
        var endedAt: String?
        var excerpt: String?
        var truncated: Bool
        var nodesPath: String?
    }
    struct Screenshot: Codable, Equatable, Sendable {
        var status: String
        var path: String?
        var capturedAt: String?
        var width: Int?
        var height: Int?
        var windowID: UInt32?
        var window: Window?
        var association: String
    }
    var schemaVersion = 3
    var kind = "invocation_context"
    var live = false
    var actionAuthority = false
    var source: WindowContextSource?
    var invokedAt: String
    var window: Window
    var focusedField: Focus
    var ax: AX
    var screenshot: Screenshot
    var snapshotPath: String?
    var warnings: [String]

    init(_ packet: WindowContextPacket) {
        source = packet.source; invokedAt = packet.invokedAt
        window = .init(status: packet.windowQueryStatus == "available" ? "observed" : "unavailable",
                       title: packet.windowTitle, document: packet.document, bounds: packet.windowBounds)
        focusedField = .init(status: packet.focusedField == nil ? "unavailable" : "available",
                            reason: packet.focusedField == nil ? packet.restoredFocusReason ?? "\(packet.axStatus); focus=\(packet.focusQueryStatus); membership=\(packet.windowMembershipStatus)" : nil,
                            field: packet.focusedField.map(Field.init))
        ax = .init(status: packet.axStatus, startedAt: packet.axStartedAt, endedAt: packet.axEndedAt,
                   excerpt: nil, truncated: packet.truncated, nodesPath: packet.nodesPath)
        screenshot = .init(status: packet.screenshotStatus, path: packet.screenshotPath, capturedAt: packet.imageCapturedAt,
                           width: packet.imageWidth, height: packet.imageHeight, windowID: nil, window: nil,
                           association: packet.screenshotWindowAssociation)
        snapshotPath = nil; warnings = packet.warnings
    }

    /// History can restore the display contract without manufacturing lost diagnostics.
    var packet: WindowContextPacket {
        var result = WindowContextPacket(source: source, invokedAt: invokedAt)
        result.windowQueryStatus = window.status == "observed" ? "available" : "notQueried"
        result.axStartedAt = ax.startedAt; result.axEndedAt = ax.endedAt
        result.windowTitle = window.title; result.document = window.document; result.windowBounds = window.bounds
        result.focusedField = focusedField.field?.observation; result.axStatus = ax.status; result.compactAX = ax.excerpt ?? ""; result.truncated = ax.truncated
        result.nodesPath = ax.nodesPath; result.snapshotPath = snapshotPath; result.warnings = warnings
        result.screenshotStatus = screenshot.status; result.screenshotPath = screenshot.path; result.imageCapturedAt = screenshot.capturedAt
        result.imageWidth = screenshot.width; result.imageHeight = screenshot.height; result.screenshotWindowID = screenshot.windowID
        result.invocationWindowTitle = screenshot.window?.title; result.invocationWindowBounds = screenshot.window?.bounds
        result.screenshotWindowAssociation = screenshot.association
        result.restoredFocusReason = focusedField.reason
        return result
    }
}

struct WindowContextCapture: Sendable {
    var packet: WindowContextPacket
    var nodes: [ContextAXNode] = []
    var image: SceneImage?
}

protocol WindowContextCapturing: Sendable {
    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture
}

/// All slicing uses Swift character boundaries; offsets remain native UTF-16.
enum ContextTextFormatting {
    /// Title forms differ between AX and Quartz (e.g. Chrome app/profile suffixes).
    /// A title difference is inconclusive, even when geometry agrees.
    static func matchesInvocationWindow(_ target: SceneTarget?, title: String?, bounds: CGRect?) -> Bool? {
        guard let target, let bounds else { return nil }
        guard bounds == target.bounds else { return false }
        guard !target.title.isEmpty, target.title != "Untitled window", let title else { return nil }
        return title == target.title ? true : nil
    }
    static func selection(value: String?, selected: String?, range: NSRange?, protected: Bool) -> ContextSelection {
        if protected { return .init(status: "protected") }
        guard let range else { return .init(status: "unavailable") }
        guard range.location >= 0, range.location != NSNotFound, range.length >= 0, range.location <= Int.max - range.length else { return .init(status: "invalidRange") }
        if let value, !valid(range, in: value) { return .init(status: "invalidRange") }
        if range.length == 0 { return .init(status: "caret", startUTF16: range.location, lengthUTF16: 0, text: "") }
        let text = selected ?? value.flatMap { full in Range(range, in: full).map { String(full[$0]) } }
        guard let text, text.utf16.count == range.length else {
            return .init(status: "unavailable", startUTF16: range.location, lengthUTF16: range.length)
        }
        if let value, let slice = Range(range, in: value), !value[slice].utf16.elementsEqual(text.utf16) {
            return .init(status: "inconsistent", startUTF16: range.location, lengthUTF16: range.length)
        }
        return .init(status: "selected", startUTF16: range.location, lengthUTF16: range.length,
                     text: String(text.prefix(6000)), truncated: text.count > 6000)
    }

    static func surrounding(_ value: String?, range: NSRange?, protected: Bool) -> ContextText {
        if protected { return .init(status: "protected") }
        guard let value else { return .init(status: "unavailable") }
        if value.count <= 3000 { return .init(status: "available", text: value, startUTF16: 0) }
        guard let range, valid(range, in: value), let selected = Range(range, in: value) else {
            return .init(status: "selectionUnavailable", text: String(value.prefix(1000)), startUTF16: 0, truncated: true)
        }
        let start = value.index(selected.lowerBound, offsetBy: -1000, limitedBy: value.startIndex) ?? value.startIndex
        // Selected text has its own bound; do not duplicate a huge selection.
        let end = value.index(selected.upperBound, offsetBy: 1000, limitedBy: value.endIndex) ?? value.endIndex
        return .init(status: "available", text: String(value[start..<selected.lowerBound]),
                     startUTF16: start.utf16Offset(in: value), truncated: true,
                     afterText: String(value[selected.upperBound..<end]), afterStartUTF16: selected.upperBound.utf16Offset(in: value))
    }
    private static func valid(_ range: NSRange, in value: String) -> Bool {
        let units = value.utf16, count = units.count
        guard range.location >= 0, range.length >= 0, range.location <= count, range.length <= count - range.location else { return false }
        for offset in [range.location, range.location + range.length] where offset > 0 && offset < count {
            let index = units.index(units.startIndex, offsetBy: offset)
            if (0xD800...0xDBFF).contains(units[units.index(before: index)]) && (0xDC00...0xDFFF).contains(units[index]) { return false }
        }
        return Range(range, in: value) != nil
    }
    static func excerpt(_ nodes: [ContextAXNode], budget: Int = 10_000) -> (String, Bool) {
        var text = ""
        for node in nodes {
            let line = "[snapshot:\(node.snapshotLocalID)] \(node.signature.role) \(node.signature.label ?? "")" +
                (node.text.text.map { " = " + $0 } ?? "") + "\n"
            if text.utf8.count + line.utf8.count > budget { return (text, true) }
            text += line
        }
        return (text, false)
    }
}
