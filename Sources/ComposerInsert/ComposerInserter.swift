import ApplicationServices
import Foundation

enum ComposerInsertMethod: String, Codable, Sendable, Equatable { case accessibility, paste }

/// Where the paste key goes. `system` exists only to measure against `process`.
enum ComposerPasteDelivery: String, Codable, Sendable, Equatable { case process, system }

struct ComposerInsertResult: Sendable {
    enum Outcome: String, Codable, Sendable, Equatable { case inserted, unconfirmed, failed }
    var outcome: Outcome
    var failure: ComposerInsertFailure?
    var method: ComposerInsertMethod?
    /// The accessibility write was tried first and changed nothing.
    var fellBack = false
    var delivery: ComposerPasteDelivery?
    var clipboardRestored: Bool?
    var replaceAll: Bool
    var application: String
    var bundleID: String
    var role: String
    var characterCount: Int
    var targetAgeMS: Int
    /// Time to put the text in, not counting the settling read afterwards.
    var durationMS = 0
    /// Which part of a check differed (sizes and positions only), a difference that
    /// was tolerated, or how replace-all selected. Never content.
    var detail: String?
    /// The same field with its text after the insert, for the next insert into it.
    var refreshed: ComposerTarget?

    /// What the host tells the user. The draft and Copy are added by the caller.
    var message: String {
        switch outcome {
        case .inserted: "Inserted in \(application)"
        case .unconfirmed: "Inserted in \(application), please check"
        case .failed: "Couldn't insert"
        }
    }
}

/// Puts text into a captured composer. It never activates an app, never sends,
/// and never presses Return.
struct ComposerInserter: Sendable {
    var os: any ComposerInsertOS = NativeComposerInsertOS()
    var delivery = ComposerPasteDelivery.process

    func insert(_ text: String, into target: ComposerTarget, replaceAll: Bool) -> ComposerInsertResult {
        let started = os.uptime
        var result = ComposerInsertResult(
            outcome: .failed, replaceAll: replaceAll, application: target.source.application,
            bundleID: target.source.bundleID, role: target.signature.role, characterCount: text.count,
            targetAgeMS: max(0, Int(os.now.timeIntervalSince(target.capturedAt) * 1000)))
        run(text, target, &result)
        result.durationMS = max(0, Int((os.uptime - started) * 1000))
        if result.outcome != .failed {
            let element = target.element
            var value = os.text(element, kAXValueAttribute), selection = os.selection(element)
            if result.method == .paste {
                // Web editors publish the new text and cursor a little after the paste
                // lands. The next insert compares against this reading, so wait for two
                // readings that agree.
                let deadline = os.uptime + 0.8
                while os.uptime < deadline {
                    os.wait(0.1)
                    let next = (os.text(element, kAXValueAttribute), os.selection(element))
                    if next.0 == value, next.1 == selection { break }
                    (value, selection) = next
                }
            }
            result.refreshed = .init(element: element, source: target.source, signature: target.signature,
                                     value: value, selection: selection, capturedAt: os.now, web: target.web,
                                     afterInsert: true)
        }
        return result
    }

    private func run(_ text: String, _ target: ComposerTarget, _ result: inout ComposerInsertResult) {
        guard !text.isEmpty else { result.failure = .emptyText; return }
        let check = target.check(os)
        result.detail = check.detail
        if let failure = check.failure { result.failure = failure; return }
        let element = target.element, processID = target.source.processID
        // The field as it reads now. After an earlier insert it can differ from the
        // kept text in spacing, and its cursor may have moved.
        let before = os.text(element, kAXValueAttribute), original = os.selection(element)
        // Replace-all selects the whole field first. `selected` is true once the field
        // confirms it; a failed insert puts the user's selection back.
        var selected = !result.replaceAll, touchedSelection = false
        // When the text cannot be read, the character count or the cursor is the only
        // sign that a write landed. They are read just before each write. The cursor is
        // not used after Command-A, which moves it by itself.
        var count: Int?, cursor: NSRange?, keyed = false
        func mark() {
            guard before == nil else { return }
            count = os.characterCount(element); cursor = keyed ? nil : os.selection(element)
        }
        func observable() -> Bool { before != nil || count != nil || cursor != nil }
        func selectRange() -> Bool {
            guard let length = before?.utf16.count ?? os.characterCount(element) else { return false }
            let all = NSRange(location: 0, length: length)
            touchedSelection = true
            guard os.setSelection(element, all) == .success else { return false }
            // Web content applies a selection a moment after accepting it.
            let deadline = os.uptime + 0.3
            while os.selection(element) != all, os.uptime < deadline { os.wait(0.02) }
            return os.selection(element) == all
        }
        func fail(_ reason: ComposerInsertFailure) {
            if touchedSelection, let original { _ = os.setSelection(element, original) }
            result.failure = reason
        }
        func changed() -> Bool {
            if before != nil { return os.text(element, kAXValueAttribute) != before }
            if let count { return os.characterCount(element) != count }
            if let cursor { return os.selection(element) != cursor }
            return false
        }
        func conclude(_ method: ComposerInsertMethod) {
            result.method = method
            let after = os.text(element, kAXValueAttribute)
            guard let after, before != nil else {
                // Unreadable text cannot be compared. A count or cursor that did not move
                // shows that nothing went in; a count that grew by the length of the
                // text confirms it.
                if observable(), !changed() { fail(.writeIgnored); return }
                result.outcome = .unconfirmed
                if let count, let now = os.characterCount(element) {
                    let wanted = text.utf16.count
                    let expected = result.replaceAll ? wanted : count - (cursor?.length ?? 0) + wanted
                    if abs(now - expected) <= max(4, wanted / 10) { result.outcome = .inserted }
                }
                return
            }
            guard after != before else { fail(.writeIgnored); return }
            let confirmed = ComposerInsertVerification.contains(after, inserted: text)
                && (!result.replaceAll || ComposerInsertVerification.isOnly(after, inserted: text))
            result.outcome = confirmed ? .inserted : .unconfirmed
        }

        // A field that says its selected text cannot be set is pasted into directly.
        if !target.web, !os.pastesFirst(target.source), os.settable(element, kAXSelectedTextAttribute) != false {
            selected = selected || selectRange()
            if selected {
                mark()
                if os.set(element, kAXSelectedTextAttribute, text as CFString) == .success {
                    // With nothing to compare, pasting on top of a write that may have
                    // worked could insert the text twice.
                    if !observable() { result.method = .accessibility; result.outcome = .unconfirmed; return }
                    let deadline = os.uptime + 0.3
                    while !changed(), os.uptime < deadline { os.wait(0.02) }
                    if changed() { conclude(.accessibility); return }
                }
                result.fellBack = true
            }
        }

        // Paste lands on whatever is focused, so prove the composer is the focused
        // element of the frontmost app before any key is posted.
        guard os.frontmostProcessID == processID,
              let focused = os.focusedElement(processID), CFEqual(focused, element) else {
            fail(result.fellBack ? .writeIgnored : touchedSelection ? .selectionRefused : .notFocused); return
        }
        if !selected, !touchedSelection { selected = selectRange() }
        if result.replaceAll {
            result.detail = [result.detail, selected ? "selectAll:range" : "selectAll:key"].compactMap { $0 }.joined(separator: " ")
        }
        if !selected {
            // Some web editors never report the range back. The composer is focused, so
            // Command-A selects its contents.
            guard os.selectAllKey(processID: processID, delivery: delivery) else { fail(.selectionRefused); return }
            keyed = true
            os.wait(0.05)
        }
        mark()
        result.delivery = delivery
        switch os.paste(text, processID: processID, delivery: delivery, consumed: changed) {
        case .unavailable: fail(.clipboard)
        case .posted(let restored): result.clipboardRestored = restored; conclude(.paste)
        }
    }
}

/// Some editors do not read back the inserted text character for character, so
/// confirmation compares letters and digits only, at the start and end of the text.
enum ComposerInsertVerification {
    static func contains(_ value: String, inserted: String) -> Bool {
        let wanted = letters(inserted)
        guard !wanted.isEmpty else { return true }
        let found = String(String.UnicodeScalarView(letters(value)))
        let head = String(String.UnicodeScalarView(wanted.prefix(24)))
        let tail = String(String.UnicodeScalarView(wanted.suffix(24)))
        return found.contains(head) && found.contains(tail)
    }
    /// After a replace-all the field should hold little beyond the inserted text.
    static func isOnly(_ value: String, inserted: String) -> Bool {
        let wanted = letters(inserted).count
        return letters(value).count <= wanted + max(8, wanted / 10)
    }
    /// Two readings of a field hold the same text when their letters and digits match.
    static func sameLetters(_ one: String?, _ other: String?) -> Bool {
        guard let one, let other else { return one == nil && other == nil }
        return letters(one) == letters(other)
    }
    private static func letters(_ text: String) -> [Unicode.Scalar] {
        text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
    }
}

struct ComposerInsertDiagnostic: Codable, Sendable, Equatable {
    var outcome: ComposerInsertResult.Outcome
    var failure: ComposerInsertFailure?
    var detail: String?
    var method: ComposerInsertMethod?
    var fellBack: Bool
    var delivery: ComposerPasteDelivery?
    var clipboardRestored: Bool?
    var replaceAll: Bool
    var bundleID: String
    var role: String
    var characterCount: Int
    var targetAgeMS: Int
}

extension ComposerInsertResult {
    var diagnostic: ComposerInsertDiagnostic {
        .init(outcome: outcome, failure: failure, detail: detail, method: method, fellBack: fellBack, delivery: delivery,
              clipboardRestored: clipboardRestored, replaceAll: replaceAll, bundleID: bundleID, role: role,
              characterCount: characterCount, targetAgeMS: targetAgeMS)
    }
    /// Reason, app and counts only. No field text, inserted text or clipboard content.
    func record() {
        var details = DiagnosticDetails()
        details.outcome = outcome == .failed ? .failed : .completed
        details.durationMS = durationMS
        details.composerInsert = diagnostic
        DiagnosticStore.shared.emit("composerInsert", subsystem: .control, details: details)
    }
}
