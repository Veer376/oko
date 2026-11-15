import ApplicationServices
import Foundation

/// The composer the user invoked Oko on: a live handle and what it held at capture.
/// The text lives in memory only. It is never logged and never sent to the model from here.
struct ComposerTarget: @unchecked Sendable {
    let element: AXUIElement
    let source: WindowContextSource
    let signature: ContextElementSignature
    let value: String?
    let selection: NSRange?
    let capturedAt: Date
    /// The field sits inside web content, which accepts an accessibility write and ignores it.
    var web = false
    /// The text was read back after Oko's own insert, not captured at invocation.
    var afterInsert = false
}

/// Why an insert did not happen. Raw values are the diagnostic vocabulary.
enum ComposerInsertFailure: String, Codable, Sendable, Equatable {
    case emptyText, permissionDenied
    case composerGone, composerChanged, textChanged
    case notEditable, protectedField
    case notFocused, selectionRefused, writeIgnored, clipboard
}

extension ComposerTarget {
    /// The checks made at the moment of insertion: the composer exists, still matches
    /// its captured description and is editable, and its text and selection are unchanged.
    /// `detail` names which part differed, with sizes and positions but never content.
    ///
    /// Editors tidy spacing, quotes and line breaks and publish the cursor some time
    /// after an insert. So after Oko's own insert the text check passes while the
    /// letters and digits are the same, and the cursor is not compared. Against the
    /// capture at invocation both must match exactly.
    func check(_ os: any ComposerInsertOS) -> (failure: ComposerInsertFailure?, detail: String?) {
        guard os.isTrusted else { return (.permissionDenied, nil) }
        guard os.processMatches(source) else { return (.composerGone, "process") }
        guard os.attribute(element, kAXRoleAttribute).error == .success else { return (.composerGone, "element") }
        let text: (String) -> String? = { os.text(element, $0) }
        if ContextAXCaptureReader.isProtected(text: text) { return (.protectedField, nil) }
        let now = ContextAXCaptureReader.signature(protected: false, text: text)
        if now != signature {
            let parts = [("role", now.role != signature.role), ("subrole", now.subrole != signature.subrole),
                         ("label", now.label != signature.label), ("identifier", now.identifier != signature.identifier),
                         ("placeholder", now.placeholder != signature.placeholder)]
            // A placeholder shows only while a field is empty, so it goes once Oko has inserted.
            let differing = parts.filter(\.1).map(\.0).filter { !(afterInsert && $0 == "placeholder") }
            if !differing.isEmpty { return (.composerChanged, differing.joined(separator: "+")) }
        }
        if os.settable(element, kAXValueAttribute) == false,
           os.settable(element, kAXSelectedTextAttribute) == false { return (.notEditable, nil) }
        let live = os.text(element, kAXValueAttribute), cursor = os.selection(element)
        let sameLetters = ComposerInsertVerification.sameLetters(live, value)
        var parts: [String] = []
        if live != value {
            let growth = live.flatMap { now in value.map { now.utf16.count - $0.utf16.count } }
            let size = growth.map { "\(sameLetters ? "same letters, " : "")\($0 < 0 ? "" : "+")\($0)" }
            parts.append("value(\(live == nil ? "unreadable" : size ?? "was unreadable"))")
        }
        if cursor != selection {
            let place: (NSRange?) -> String = { $0.map { "\($0.location),\($0.length)" } ?? "none" }
            parts.append("selection(\(place(selection))→\(place(cursor)))")
        }
        guard !parts.isEmpty else { return (nil, nil) }
        let detail = parts.joined(separator: "+")
        if afterInsert, sameLetters { return (nil, "tolerated:" + detail) }
        return (.textChanged, detail)
    }
}

/// What a capture produced: the field's role and which readings and writes it offers.
/// Never content.
struct ComposerCaptureDiagnostic: Codable, Sendable, Equatable {
    var captured: Bool
    /// Why no composer was kept: no focus, not editable (with the role), protected,
    /// or the capture was cancelled or failed.
    var reason: String?
    var bundleID: String
    var role: String?
    var web: Bool?
    var valueReadable: Bool?
    var countReadable: Bool?
    var selectionReadable: Bool?
    var valueSettable: Bool?
    var selectedTextSettable: Bool?
}

/// Holds the composer of the latest invocation and performs inserts into it.
@MainActor
final class ComposerTargetStore {
    private static let lane = DispatchQueue(label: "oko.composer-insert.ax", qos: .userInitiated)
    private(set) var current: ComposerTarget?
    /// The voice invocation the target belongs to. A debug capture has none.
    private(set) var invocation: UUID?
    private var generation = 0
    var makeInserter: @Sendable () -> ComposerInserter = { ComposerInserter() }

    /// A new invocation replaces the target, including with none.
    func replace(_ target: ComposerTarget?, invocation: UUID? = nil) {
        generation += 1; current = target; self.invocation = invocation
    }

    /// Records what the latest capture produced, as the `composerCapture` event.
    func recordCapture(bundleID: String?, skipped: String?) {
        let target = current, os = makeInserter().os
        Self.lane.async {
            var capture = ComposerCaptureDiagnostic(captured: target != nil, reason: target == nil ? skipped ?? "unknown" : nil,
                                                    bundleID: target?.source.bundleID ?? bundleID ?? "")
            if let target {
                capture.role = target.signature.role; capture.web = target.web
                capture.valueReadable = target.value != nil; capture.selectionReadable = target.selection != nil
                capture.countReadable = os.characterCount(target.element) != nil
                capture.valueSettable = os.settable(target.element, kAXValueAttribute)
                capture.selectedTextSettable = os.settable(target.element, kAXSelectedTextAttribute)
            }
            var details = DiagnosticDetails()
            details.outcome = capture.captured ? .completed : .failed
            details.composerCapture = capture
            DiagnosticStore.shared.emit("composerCapture", subsystem: .control, details: details)
        }
    }

    /// With an `invocation`, inserts only into the composer captured for it.
    func insert(_ text: String, replaceAll: Bool, invocation: UUID? = nil) async -> ComposerInsertResult? {
        guard let target = current, invocation == nil || invocation == self.invocation else { return nil }
        let inserter = makeInserter(), generation = generation
        let result = await withCheckedContinuation { continuation in
            Self.lane.async { continuation.resume(returning: inserter.insert(text, into: target, replaceAll: replaceAll)) }
        }
        // The captured text is stale after an insert, so keep the field as it reads now.
        if generation == self.generation, result.outcome != .failed { current = result.refreshed }
        result.record()
        return result
    }
}
