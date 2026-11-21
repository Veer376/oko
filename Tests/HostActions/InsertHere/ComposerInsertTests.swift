import ApplicationServices
import IslandCore
import XCTest
import os
@testable import Oko

/// One text field behind a fake OS. `webLike` reproduces Chrome: an accessibility
/// write reports success and changes nothing.
private final class FixtureComposerOS: ComposerInsertOS, @unchecked Sendable {
    let field = AXUIElementCreateApplication(5201)
    let other = AXUIElementCreateApplication(5202)
    var value: String? = "before  after"
    var range: NSRange? = NSRange(location: 7, length: 0)
    var role = "AXTextArea"
    var label = "Message Body"
    var placeholder: String?
    /// The field holds text that accessibility does not read back, as some chat apps do.
    var valueHidden = false
    var countReadable = false
    var selectedTextUnsettable = false
    var isTrusted = true
    var processAlive = true
    var elementAlive = true
    var webLike = false
    var pasteFirst = false
    var readOnly = false
    var frontmost: Int32? = 42
    var focusOnField = true
    var clipboardAvailable = true
    var clipboardChangedByOther = false
    var pasteIgnored = false
    /// Chrome-like: a selection range is accepted and never reported back.
    var selectionIgnored = false
    var selectAllKeyIgnored = false
    /// The cursor is published one wait after the text, as web editors do.
    var lateCursor = false
    private var pendingRange: NSRange?
    private(set) var selectAllKeys = 0
    var readBack: ((String) -> String)?
    var uptime: TimeInterval = 0
    var now = Date(timeIntervalSince1970: 100)
    private(set) var pastes: [(text: String, delivery: ComposerPasteDelivery, processID: Int32)] = []
    private(set) var writes = 0

    var frontmostProcessID: Int32? { frontmost }
    func processMatches(_ source: WindowContextSource) -> Bool { processAlive }
    func pastesFirst(_ source: WindowContextSource) -> Bool { pasteFirst }
    func focusedElement(_ processID: Int32) -> AXUIElement? { focusOnField ? field : other }
    func wait(_ seconds: TimeInterval) {
        uptime += seconds
        if let pendingRange { range = pendingRange; self.pendingRange = nil }
    }
    func selectAllKey(processID: Int32, delivery: ComposerPasteDelivery) -> Bool {
        selectAllKeys += 1
        if !selectAllKeyIgnored, let value { range = NSRange(location: 0, length: value.utf16.count) }
        return true
    }
    func settable(_ node: AXUIElement, _ name: String) -> Bool? {
        name == kAXSelectedTextAttribute && selectedTextUnsettable ? false : !readOnly
    }

    func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
        guard elementAlive, CFEqual(node, field) else { return (nil, .invalidUIElement) }
        switch name {
        case kAXRoleAttribute: return (role as CFString, .success)
        case kAXDescriptionAttribute: return (label as CFString, .success)
        case kAXPlaceholderValueAttribute: return placeholder.map { (($0 as CFString) as CFTypeRef, AXError.success) } ?? (nil, .noValue)
        case kAXValueAttribute:
            return valueHidden ? (nil, .noValue) : value.map { (($0 as CFString) as CFTypeRef, AXError.success) } ?? (nil, .noValue)
        case kAXNumberOfCharactersAttribute:
            guard countReadable, let value else { return (nil, .attributeUnsupported) }
            return (value.utf16.count as CFNumber, .success)
        case kAXSelectedTextRangeAttribute:
            guard let range else { return (nil, .noValue) }
            var raw = CFRange(location: range.location, length: range.length)
            return (AXValueCreate(.cfRange, &raw), .success)
        default: return (nil, .attributeUnsupported)
        }
    }
    func set(_ node: AXUIElement, _ name: String, _ new: CFTypeRef) -> AXError {
        guard elementAlive, CFEqual(node, field) else { return .invalidUIElement }
        if name == kAXSelectedTextRangeAttribute {
            if selectionIgnored { return .success }
            var raw = CFRange()
            AXValueGetValue(new as! AXValue, .cfRange, &raw)
            range = NSRange(location: raw.location, length: raw.length)
            return .success
        }
        writes += 1
        if !webLike, let text = new as? String { replaceSelection(text) }
        return .success
    }
    func paste(_ text: String, processID: Int32, delivery: ComposerPasteDelivery, consumed: () -> Bool) -> ComposerPasteResult {
        guard clipboardAvailable else { return .unavailable }
        pastes.append((text, delivery, processID))
        if !pasteIgnored { replaceSelection(text) }
        _ = consumed()
        return .posted(restored: !clipboardChangedByOther)
    }
    private func replaceSelection(_ text: String) {
        guard let current = value, let range, let slice = Range(range, in: current) else { return }
        let inserted = readBack?(text) ?? text
        value = current.replacingCharacters(in: slice, with: inserted)
        let cursor = NSRange(location: range.location + inserted.utf16.count, length: 0)
        if lateCursor { pendingRange = cursor } else { self.range = cursor }
    }

    func target(web: Bool = false) -> ComposerTarget {
        .init(element: field,
              source: .init(application: "Fixture", bundleID: "fixture.app", processID: 42, launchedAt: Date(timeIntervalSince1970: 10)),
              signature: .init(role: role, label: label, placeholder: placeholder), value: valueHidden ? nil : value, selection: range,
              capturedAt: Date(timeIntervalSince1970: 70), web: web)
    }
}

final class ComposerInsertTests: XCTestCase {
    private func insert(_ os: FixtureComposerOS, _ text: String = "NEW", into target: ComposerTarget? = nil,
                        replaceAll: Bool = false, delivery: ComposerPasteDelivery = .process) -> ComposerInsertResult {
        ComposerInserter(os: os, delivery: delivery).insert(text, into: target ?? os.target(), replaceAll: replaceAll)
    }

    func testNativeFieldIsWrittenThroughAccessibilityAtTheCursorWithoutFocus() {
        let os = FixtureComposerOS()
        os.frontmost = 7; os.focusOnField = false
        let result = insert(os)
        XCTAssertEqual(result.outcome, .inserted); XCTAssertEqual(result.method, .accessibility)
        XCTAssertEqual(os.value, "before NEW after"); XCTAssertTrue(os.pastes.isEmpty)
        XCTAssertEqual(result.targetAgeMS, 30_000)
        XCTAssertEqual(result.refreshed?.value, "before NEW after")
        XCTAssertEqual(result.message, "Inserted in Fixture")
    }

    func testSelectionIsReplacedAndReplaceAllRewritesTheField() {
        let selected = FixtureComposerOS()
        selected.value = "one two three"; selected.range = NSRange(location: 4, length: 3)
        XCTAssertEqual(insert(selected).outcome, .inserted)
        XCTAssertEqual(selected.value, "one NEW three")
        let all = FixtureComposerOS()
        XCTAssertEqual(insert(all, replaceAll: true).outcome, .inserted)
        XCTAssertEqual(all.value, "NEW")
    }

    func testWebComposerIsPastedIntoItsProcessWithoutAnAccessibilityWrite() {
        let os = FixtureComposerOS(); os.webLike = true; os.pasteFirst = true
        let result = insert(os)
        XCTAssertEqual(result.outcome, .inserted); XCTAssertEqual(result.method, .paste)
        XCTAssertEqual(result.delivery, .process); XCTAssertEqual(result.clipboardRestored, true)
        XCTAssertEqual(os.writes, 0); XCTAssertEqual(os.pastes.count, 1)
        XCTAssertEqual(os.pastes.first?.processID, 42); XCTAssertEqual(os.value, "before NEW after")
    }

    func testFieldCapturedInsideWebContentIsPastedWhateverItsApp() {
        let os = FixtureComposerOS(); os.webLike = true
        let result = insert(os, into: os.target(web: true))
        XCTAssertEqual(result.outcome, .inserted); XCTAssertEqual(result.method, .paste); XCTAssertFalse(result.fellBack)
        XCTAssertEqual(os.writes, 0); XCTAssertEqual(result.refreshed?.web, true)
    }

    func testReplaceAllUsesTheSelectAllKeyOnlyWhenAFocusedFieldDoesNotReportTheRange() {
        let reported = FixtureComposerOS(); reported.pasteFirst = true
        let ranged = insert(reported, replaceAll: true)
        XCTAssertEqual(ranged.outcome, .inserted); XCTAssertEqual(ranged.detail, "selectAll:range")
        XCTAssertEqual(reported.value, "NEW"); XCTAssertEqual(reported.selectAllKeys, 0)

        let silent = FixtureComposerOS(); silent.pasteFirst = true; silent.selectionIgnored = true
        let keyed = insert(silent, replaceAll: true)
        XCTAssertEqual(keyed.outcome, .inserted); XCTAssertEqual(keyed.detail, "selectAll:key")
        XCTAssertEqual(silent.value, "NEW"); XCTAssertEqual(silent.selectAllKeys, 1)

        let away = FixtureComposerOS(); away.pasteFirst = true; away.selectionIgnored = true; away.frontmost = 7
        XCTAssertEqual(insert(away, replaceAll: true).failure, .notFocused)
        XCTAssertEqual(away.selectAllKeys, 0); XCTAssertTrue(away.pastes.isEmpty)

        // A select-all that did not take leaves the old text around the new, which is not confirmed.
        let partial = FixtureComposerOS(); partial.pasteFirst = true; partial.selectionIgnored = true
        partial.selectAllKeyIgnored = true
        XCTAssertEqual(insert(partial, replaceAll: true).outcome, .unconfirmed)
        XCTAssertEqual(partial.value, "before NEW after")
    }

    @MainActor func testSecondInsertWorksWhenTheCursorIsPublishedAfterThePaste() async {
        let os = FixtureComposerOS(), store = ComposerTargetStore()
        os.pasteFirst = true; os.lateCursor = true
        store.makeInserter = { ComposerInserter(os: os) }
        store.replace(os.target())
        let first = await store.insert("NEW", replaceAll: false)
        XCTAssertEqual(first?.outcome, .inserted)
        let second = await store.insert(" AGAIN", replaceAll: false)
        XCTAssertEqual(second?.outcome, .inserted)
        XCTAssertEqual(os.value, "before NEW AGAIN after")
    }

    func testWebComposerRefusesPasteUnlessItIsFrontmostAndFocused() {
        for unfocus in [{ (os: FixtureComposerOS) in os.frontmost = 7 }, { os in os.focusOnField = false }] {
            let os = FixtureComposerOS(); os.webLike = true; os.pasteFirst = true
            os.range = NSRange(location: 2, length: 3)
            unfocus(os)
            let result = insert(os, replaceAll: true)
            XCTAssertEqual(result.failure, .notFocused); XCTAssertEqual(result.outcome, .failed)
            XCTAssertTrue(os.pastes.isEmpty); XCTAssertEqual(os.value, "before  after")
            XCTAssertEqual(os.range, NSRange(location: 2, length: 3), "A refused replace-all restores the selection")
            XCTAssertNil(result.refreshed); XCTAssertEqual(result.message, "Couldn't insert")
        }
    }

    func testIgnoredAccessibilityWriteFallsBackToPasteOnlyWhenFocused() {
        let focused = FixtureComposerOS(); focused.webLike = true
        let pasted = insert(focused)
        XCTAssertEqual(pasted.outcome, .inserted); XCTAssertEqual(pasted.method, .paste); XCTAssertTrue(pasted.fellBack)
        XCTAssertEqual(focused.value, "before NEW after")
        let away = FixtureComposerOS(); away.webLike = true; away.frontmost = 7
        let refused = insert(away)
        XCTAssertEqual(refused.failure, .writeIgnored); XCTAssertTrue(away.pastes.isEmpty)
    }

    func testEveryPreCheckRefusesWithoutWritingOrPasting() {
        let cases: [(ComposerInsertFailure, (FixtureComposerOS) -> Void)] = [
            (.permissionDenied, { $0.isTrusted = false }), (.composerGone, { $0.processAlive = false }),
            (.composerGone, { $0.elementAlive = false }), (.composerChanged, { $0.label = "Search mail" }),
            (.protectedField, { $0.role = "AXSecureTextField" }), (.notEditable, { $0.readOnly = true }),
            (.textChanged, { $0.value = "before edited after" }), (.textChanged, { $0.range = NSRange(location: 0, length: 0) }),
        ]
        for (expected, change) in cases {
            let os = FixtureComposerOS(), target = os.target()
            change(os)
            let before = os.value
            let result = insert(os, into: target)
            XCTAssertEqual(result.failure, expected); XCTAssertEqual(result.outcome, .failed)
            XCTAssertEqual(os.writes, 0); XCTAssertTrue(os.pastes.isEmpty); XCTAssertEqual(os.value, before)
        }
        XCTAssertEqual(insert(FixtureComposerOS(), "").failure, .emptyText)
        let details: [(String, (FixtureComposerOS) -> Void)] = [
            ("label", { $0.label = "Search mail" }), ("value(+6)", { $0.value = "before edited after" }),
            ("selection(7,0→0,0)", { $0.range = NSRange(location: 0, length: 0) }),
            ("value(-12)+selection(7,0→1,0)", { $0.value = "x"; $0.range = NSRange(location: 1, length: 0) }),
            ("value(unreadable)+selection(7,0→none)", { $0.value = nil; $0.range = nil }),
            // Against the capture at invocation even a spacing change refuses.
            ("value(same letters, +1)", { $0.value = "before   after" }),
        ]
        for (expected, change) in details {
            let os = FixtureComposerOS(), target = os.target()
            change(os)
            let result = insert(os, into: target)
            XCTAssertEqual(result.detail, expected); XCTAssertEqual(result.outcome, .failed)
        }
    }

    @MainActor func testInsertAfterAnInsertToleratesTidiedSpacingAndAMovedCursorButNotNewWords() async {
        let os = FixtureComposerOS(), store = ComposerTargetStore()
        store.makeInserter = { ComposerInserter(os: os) }
        store.replace(os.target())
        let first = await store.insert("NEW", replaceAll: false)
        XCTAssertEqual(first?.outcome, .inserted); XCTAssertNil(first?.detail)
        // The editor tidies its text and moves the cursor after the first insert was read back.
        os.value = "before NEW after\n"; os.range = NSRange(location: 17, length: 0)
        let second = await store.insert("AGAIN", replaceAll: false)
        XCTAssertEqual(second?.outcome, .inserted)
        XCTAssertEqual(second?.detail, "tolerated:value(same letters, +1)+selection(10,0→17,0)")
        XCTAssertEqual(os.value, "before NEW after\nAGAIN")
        os.range = NSRange(location: 0, length: 0)
        let all = await store.insert("ONLY", replaceAll: true)
        XCTAssertEqual(all?.outcome, .inserted); XCTAssertEqual(os.value, "ONLY")
        XCTAssertEqual(all?.detail, "tolerated:selection(22,0→0,0)")
        os.value = "ONLY typed by the user"
        let refused = await store.insert("NEW", replaceAll: false)
        XCTAssertEqual(refused?.failure, .textChanged); XCTAssertEqual(refused?.detail, "value(+18)")
        XCTAssertEqual(os.value, "ONLY typed by the user"); XCTAssertEqual(os.writes, 3)
    }

    func testPasteFailuresAreReportedAndNeverConfirmed() {
        let clipboard = FixtureComposerOS(); clipboard.pasteFirst = true; clipboard.clipboardAvailable = false
        XCTAssertEqual(insert(clipboard).failure, .clipboard)
        let ignored = FixtureComposerOS(); ignored.pasteFirst = true; ignored.pasteIgnored = true
        XCTAssertEqual(insert(ignored).failure, .writeIgnored)
        let taken = FixtureComposerOS(); taken.pasteFirst = true; taken.clipboardChangedByOther = true
        let result = insert(taken)
        XCTAssertEqual(result.outcome, .inserted); XCTAssertEqual(result.clipboardRestored, false)
    }

    func testReadBackIsComparedLooselyAndUnreadableFieldsStayUnconfirmed() {
        let text = "Hi Priya,\n\nThanks for the \"notes\" 🙂.\n\nनमस्ते, see you Monday."
        let gmail = FixtureComposerOS(); gmail.pasteFirst = true
        gmail.readBack = { $0.replacingOccurrences(of: "\n\n", with: "\n").replacingOccurrences(of: "🙂", with: "") }
        XCTAssertEqual(insert(gmail, text).outcome, .inserted)
        let garbled = FixtureComposerOS(); garbled.pasteFirst = true
        garbled.readBack = { _ in "something else entirely" }
        let unconfirmed = insert(garbled, text)
        XCTAssertEqual(unconfirmed.outcome, .unconfirmed); XCTAssertEqual(unconfirmed.message, "Inserted in Fixture, please check")
        let unreadable = FixtureComposerOS(); unreadable.value = nil; unreadable.range = nil
        let blind = insert(unreadable)
        XCTAssertEqual(blind.outcome, .unconfirmed); XCTAssertEqual(blind.method, .accessibility)
        XCTAssertTrue(unreadable.pastes.isEmpty, "An unverifiable write is never followed by a paste")
        // With nothing to select by range, a focused field gets Command-A and a paste.
        let all = insert(unreadable, replaceAll: true)
        XCTAssertEqual(all.outcome, .unconfirmed); XCTAssertEqual(all.method, .paste)
        XCTAssertEqual(unreadable.selectAllKeys, 1); XCTAssertEqual(unreadable.pastes.count, 1)
    }

    func testFieldWithUnreadableTextIsJudgedByItsCursorOrCount() {
        let written = FixtureComposerOS(); written.valueHidden = true
        let wrote = insert(written)
        XCTAssertEqual(wrote.outcome, .unconfirmed); XCTAssertEqual(wrote.method, .accessibility)
        XCTAssertEqual(written.value, "before NEW after"); XCTAssertTrue(written.pastes.isEmpty)

        // The write reports success and the cursor does not move, so the text is pasted.
        let ignoring = FixtureComposerOS(); ignoring.valueHidden = true; ignoring.webLike = true
        let pasted = insert(ignoring)
        XCTAssertEqual(pasted.outcome, .unconfirmed); XCTAssertEqual(pasted.method, .paste); XCTAssertTrue(pasted.fellBack)
        XCTAssertEqual(ignoring.value, "before NEW after")

        let dead = FixtureComposerOS(); dead.valueHidden = true; dead.webLike = true; dead.pasteIgnored = true
        let nothing = insert(dead)
        XCTAssertEqual(nothing.failure, .writeIgnored); XCTAssertEqual(nothing.message, "Couldn't insert")
        XCTAssertEqual(dead.value, "before  after")

        let counted = FixtureComposerOS(); counted.valueHidden = true; counted.countReadable = true
        let all = insert(counted, replaceAll: true)
        XCTAssertEqual(all.outcome, .inserted, "A count that matches the inserted length confirms it")
        XCTAssertEqual(counted.value, "NEW"); XCTAssertEqual(counted.selectAllKeys, 0)

        // A chat field like WhatsApp's: text unreadable, selected text not settable.
        let chat = FixtureComposerOS(); chat.valueHidden = true; chat.countReadable = true; chat.selectedTextUnsettable = true
        let sent = insert(chat)
        XCTAssertEqual(sent.outcome, .inserted); XCTAssertEqual(sent.method, .paste); XCTAssertFalse(sent.fellBack)
        XCTAssertEqual(chat.writes, 0); XCTAssertEqual(chat.value, "before NEW after")
        let away = FixtureComposerOS(); away.valueHidden = true; away.selectedTextUnsettable = true; away.frontmost = 7
        XCTAssertEqual(insert(away).failure, .notFocused); XCTAssertEqual(away.writes, 0)
    }

    @MainActor func testPlaceholderThatGoesAfterAnInsertDoesNotRefuseTheNextOne() async {
        let os = FixtureComposerOS(), store = ComposerTargetStore()
        os.value = ""; os.range = NSRange(location: 0, length: 0); os.placeholder = "Reply…"; os.pasteFirst = true
        store.makeInserter = { ComposerInserter(os: os) }
        store.replace(os.target())
        let first = await store.insert("NEW", replaceAll: false)
        XCTAssertEqual(first?.outcome, .inserted)
        os.placeholder = nil
        let second = await store.insert(" AGAIN", replaceAll: false)
        XCTAssertEqual(second?.outcome, .inserted); XCTAssertEqual(os.value, "NEW AGAIN")
        // Against the capture at invocation a changed placeholder still refuses.
        let fresh = FixtureComposerOS(); fresh.placeholder = "Reply…"
        let target = fresh.target(); fresh.placeholder = "Search"
        let refused = insert(fresh, into: target)
        XCTAssertEqual(refused.failure, .composerChanged); XCTAssertEqual(refused.detail, "placeholder")
    }

    func testDiagnosticCarriesReasonAndCountsButNoText() throws {
        let os = FixtureComposerOS(), target = os.target()
        os.value = "private words the user typed"
        let result = insert(os, "secret draft body", into: target)
        let json = String(decoding: try JSONEncoder().encode(result.diagnostic), as: UTF8.self)
        XCTAssertTrue(json.contains("textChanged")); XCTAssertTrue(json.contains("fixture.app"))
        XCTAssertEqual(result.diagnostic.characterCount, 17)
        for leaked in ["secret", "private", "before", "Message Body"] { XCTAssertFalse(json.contains(leaked)) }
    }

    @MainActor func testStoreKeepsTheRefreshedFieldAndDropsItOnANewInvocation() async {
        let os = FixtureComposerOS(), store = ComposerTargetStore()
        store.makeInserter = { ComposerInserter(os: os) }
        let none = await store.insert("NEW", replaceAll: false)
        XCTAssertNil(none)
        store.replace(os.target())
        let first = await store.insert("NEW", replaceAll: false)
        XCTAssertEqual(first?.outcome, .inserted)
        let second = await store.insert(" AGAIN", replaceAll: false)
        XCTAssertEqual(second?.outcome, .inserted)
        XCTAssertEqual(os.value, "before NEW AGAIN after")
        store.replace(nil)
        let dropped = await store.insert("NEW", replaceAll: false)
        XCTAssertNil(dropped)
    }
}

/// `insert_here` end to end below the agent: the block, the turn it belongs to and the
/// composer of the invocation behind that turn.
@MainActor
final class InsertHereHandlerTests: XCTestCase {
    private let os = FixtureComposerOS()
    private let store = ComposerTargetStore()
    private let ledger = HostActionLedger()
    @MainActor private final class Log { var entries: [(row: String, outcome: HostActionOutcome, announce: AgentSubmissionIdentity?)] = [] }
    private let log = Log()
    private var reported: [(row: String, outcome: HostActionOutcome, announce: AgentSubmissionIdentity?)] { log.entries }
    private lazy var handler: InsertHereHandler = {
        let os = os, log = log
        store.makeInserter = { ComposerInserter(os: os) }
        ledger.onRecord = { row, outcome, announce in log.entries.append((row, outcome, announce)) }
        return InsertHereHandler(targets: store, ledger: ledger, diagnostics: nil)
    }()

    /// A voice invocation that kept the fixture field, and the turn started from it.
    private func voiceTurn(composer: Bool = true) -> (identity: AgentSubmissionIdentity, invocation: UUID) {
        let invocation = UUID(), identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(invocation))
        store.replace(composer ? os.target() : nil, invocation: invocation)
        handler.turnStarted(identity)
        return (identity, invocation)
    }
    private func run(_ identity: AgentSubmissionIdentity, body: String = "Hi Priya,", options: [String: String] = [:],
                     item: String = "answer", position: Int = 0) {
        var args: [OkoCallArgument] = [.init(name: "text", value: .string(body))]
        for (key, value) in options.sorted(by: { $0.key < $1.key }) {
            args.append(.init(name: key, value: .string(value)))
        }
        handler.run(.init(name: "insert_here", arguments: args),
                    context: .init(submission: identity, turnID: "turn", itemID: item, position: position))
    }
    private func settle(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where reported.count < count { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(reported.count, count, file: file, line: line)
    }

    func testVoiceTurnInsertsIntoItsComposerAndTheRowCarriesTheOutcome() async {
        let turn = voiceTurn()
        run(turn.identity)
        await settle(1)
        XCTAssertEqual(os.value, "before Hi Priya, after")
        XCTAssertEqual(reported.first?.row, "turn:answer")
        XCTAssertEqual(reported.first?.outcome.state, .done)
        XCTAssertEqual(reported.first?.outcome.message, "Inserted in Fixture")
        XCTAssertEqual(reported.first?.announce, turn.identity)
        XCTAssertEqual(reported.first?.outcome.application?.bundleID, os.target().source.bundleID)

        var row = AgentTimelineItem(id: "turn:answer", turnID: "turn", itemID: "answer", kind: .assistant, text: "Here's a draft.")
        row.blocks = [.init(kind: "", body: "insert_here(text: \"Hi Priya,\")"), .init(kind: "", body: "insert_here(text: \"Second\")")]
        let other = AgentTimelineItem(id: "turn:other", turnID: "turn", itemID: "other", kind: .assistant, text: "Plain answer.")
        let shown = ledger.annotated(.init(items: [row, other])).items
        XCTAssertEqual(shown[0].insertOutcome?.message, "Inserted in Fixture"); XCTAssertEqual(shown[0].draft, "Hi Priya,")
        XCTAssertNil(shown[1].insertOutcome); XCTAssertNil(shown[1].draft)
        let message = IslandConversationProjection.conversation(shown)
        XCTAssertEqual(message.first?.draft, .init(text: "Hi Priya,", status: "Inserted in Fixture", outcome: .inserted))
        XCTAssertNil(message.last?.draft)
    }

    func testReplaceAllRewritesTheFieldAndOtherOptionsInsertAtTheCursor() async {
        run(voiceTurn().identity, options: ["replace": "all"])
        await settle(1)
        XCTAssertEqual(os.value, "Hi Priya,")

        os.value = "one two"; os.range = NSRange(location: 4, length: 3)
        run(voiceTurn().identity, body: "NEW", options: ["replace": "selection", "tone": "warm"])
        await settle(2)
        XCTAssertEqual(os.value, "one NEW"); XCTAssertEqual(reported.last?.outcome.state, .done)
    }

    func testTypedTurnMissingComposerAndEmptyTextInsertNothing() async {
        // A composer left over from an earlier invocation is not the typed request's target.
        store.replace(os.target(), invocation: UUID())
        let typed = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        handler.turnStarted(typed); run(typed)
        XCTAssertEqual(reported.last?.outcome, .couldNotInsert)

        run(voiceTurn(composer: false).identity)
        XCTAssertEqual(reported.last?.outcome, .couldNotInsert)

        run(voiceTurn().identity, body: " \n")
        XCTAssertEqual(reported.last?.outcome, .couldNotInsert)

        // A block of a turn the handler was never told about.
        _ = voiceTurn()
        run(.init(id: UUID(), origin: .voice(UUID())))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(reported.count, 4); XCTAssertEqual(reported.last?.outcome, .couldNotInsert)
        XCTAssertEqual(os.value, "before  after"); XCTAssertEqual(os.writes, 0); XCTAssertTrue(os.pastes.isEmpty)
    }

    func testNewInvocationBeforeTheBlockClosesInsertsNothing() async {
        let turn = voiceTurn()
        // The shortcut is pressed again while the draft is still being written.
        let next = UUID()
        store.replace(nil, invocation: next)
        run(turn.identity)
        XCTAssertEqual(reported.last?.outcome, .couldNotInsert)
        // Its capture finishing does not hand the new composer to the old turn.
        store.replace(os.target(), invocation: next)
        handler.turnSteered(.init(id: UUID(), origin: .composer), by: .init(id: UUID(), origin: .voice(next)))
        run(turn.identity, item: "later")
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(os.value, "before  after"); XCTAssertEqual(os.writes, 0)
        XCTAssertEqual(reported.map(\.outcome.message), ["Couldn't insert", "Not inserted"])
    }

    func testInsertFinishingAfterTheNextCaptureKeepsItsRowButDoesNotAnnounce() async throws {
        let turn = voiceTurn()
        let started = OSAllocatedUnfairLock(initialState: false), finish = DispatchSemaphore(value: 0)
        os.readBack = { text in
            started.withLock { $0 = true }
            _ = finish.wait(timeout: .now() + 3)
            return text
        }
        defer { finish.signal() }
        run(turn.identity)
        for _ in 0..<200 where !started.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(started.withLock { $0 }, "The fixture must replace the capture after the write has started")
        store.replace(nil, invocation: UUID())
        finish.signal()
        await settle(1)
        XCTAssertEqual(reported.first?.outcome.state, .done)
        XCTAssertNil(reported.first?.announce)
    }

    func testOnlyTheFirstBlockSinceTheLatestInputRuns() async {
        let turn = voiceTurn()
        run(turn.identity, body: "ONE")
        run(turn.identity, body: "TWO", position: 1)
        run(turn.identity, body: "THREE", item: "second")
        await settle(2)
        XCTAssertEqual(os.value, "before ONE after")
        XCTAssertEqual(Set(reported.map(\.row)), ["turn:answer", "turn:second"])
        XCTAssertEqual(reported.first { $0.row == "turn:second" }?.outcome, .notInserted)
        XCTAssertNil(reported.first { $0.row == "turn:second" }?.announce)
        XCTAssertEqual(reported.first { $0.row == "turn:answer" }?.outcome.state, .done)

        // A spoken follow-up taken into the running turn brings its own capture of the composer.
        let invocation = UUID()
        store.replace(os.target(), invocation: invocation)
        handler.turnSteered(turn.identity, by: .init(id: UUID(), origin: .voice(invocation)))
        run(turn.identity, body: "Rewritten.", options: ["replace": "all"], item: "third")
        await settle(3)
        XCTAssertEqual(os.value, "Rewritten."); XCTAssertEqual(reported.last?.row, "turn:third")

        // A typed follow-up keeps the composer the turn already had.
        handler.turnSteered(turn.identity, by: .init(id: UUID(), origin: .composer))
        run(turn.identity, body: " More.", item: "fourth")
        await settle(4)
        XCTAssertEqual(os.value, "Rewritten. More."); XCTAssertEqual(reported.last?.outcome.state, .done)
    }

    func testRefusedInsertReportsCouldNotInsertAndKeepsTheDraftForCopy() async {
        let turn = voiceTurn()
        os.value = "the user kept typing"
        run(turn.identity)
        await settle(1)
        XCTAssertEqual(reported.first?.outcome, .couldNotInsert)
        XCTAssertEqual(os.value, "the user kept typing")
        var row = AgentTimelineItem(id: "turn:answer", turnID: "turn", itemID: "answer", kind: .assistant)
        row.blocks = [.init(kind: "", body: "insert_here(text: \"Hi Priya,\")")]
        let message = IslandConversationProjection.conversation(ledger.annotated(.init(items: [row])).items)
        XCTAssertEqual(message.first?.draft, .init(text: "Hi Priya,", status: "Couldn't insert", outcome: .failed))
    }
}
