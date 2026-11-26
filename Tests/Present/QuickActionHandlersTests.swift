import CoreGraphics
import XCTest
@testable import Oko

@MainActor
final class QuickActionHandlersTests: XCTestCase {
    private final class MockPresenter: ScreenPointerPresenting {
        var shown: [(point: DisplayCoordinateMapper.MappedPoint, label: String?)] = []
        var flights: [(point: DisplayCoordinateMapper.MappedPoint, label: String?, mode: ScreenPointerActionMode)] = []
        var flightResult = true
        var dismissCount = 0

        func show(point: DisplayCoordinateMapper.MappedPoint, label: String?, signature: DisplaySignature) {
            shown.append((point, label))
        }

        func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                                 label: String?,
                                 signature: DisplaySignature,
                                 mode: ScreenPointerActionMode) async -> Bool {
            flights.append((point, label, mode))
            return flightResult
        }

        func dismiss(reason: ScreenPointerStaleWatch.Reason) {
            dismissCount += 1
        }
    }

    private final class MockInjector: InputInjecting {
        var trusted = true
        var clicks: [(point: CGPoint, button: QuickClickButton)] = []
        var typed: [(text: String, submit: Bool)] = []
        var pressed: [ParsedKeyCombo] = []

        func isAccessibilityTrusted() -> Bool { trusted }
        func click(at cgPoint: CGPoint, button: QuickClickButton) async {
            clicks.append((cgPoint, button))
        }
        func typeText(_ text: String, submit: Bool) async {
            typed.append((text, submit))
        }
        func pressKey(_ combo: ParsedKeyCombo) {
            pressed.append(combo)
        }
    }

    private struct MockProbe: DisplayEnvironmentProbing {
        var live: LiveDisplayEnvironment
        func probe(windowID: UInt32?) -> LiveDisplayEnvironment { live }
    }

    private final class MockFieldVerifier: QuickActionFieldVerifying {
        var sequence: [FocusedFieldState?] = []
        private var index = 0
        func focusedField(pid: Int32?) -> FocusedFieldState? {
            guard !sequence.isEmpty else { return nil }
            let value = sequence[min(index, sequence.count - 1)]
            index += 1
            return value
        }
    }

    private func makeFixture() -> (DisplaySnapshot, LiveDisplayEnvironment) {
        let sig = DisplaySignature(
            displayID: 1,
            displayBoundsCG: CGRect(x: 0, y: 0, width: 1000, height: 800),
            displayFrameAppKit: CGRect(x: 0, y: 0, width: 1000, height: 800),
            backingScaleFactor: 2.0,
            frontmostPID: 42,
            frontmostBundleID: "com.example.app",
            frontmostWindowID: 99,
            frontmostWindowBounds: CGRect(x: 100, y: 100, width: 800, height: 600)
        )
        let now = Date()
        let snap = DisplaySnapshot(
            invokedAt: now,
            capturedAt: now,
            signature: sig,
            encodedWidth: 1280,
            encodedHeight: 1024,
            imagePath: "/tmp/snap-qa.jpg"
        )
        let live = LiveDisplayEnvironment(
            onlineDisplays: [1: .init(boundsCG: sig.displayBoundsCG, scale: 2.0)],
            frontmostPID: 42,
            frontmostBundleID: "com.example.app",
            frontmostWindowBounds: sig.frontmostWindowBounds
        )
        return (snap, live)
    }

    private func makeContext(submission: AgentSubmissionIdentity) -> OkoActionContext {
        OkoActionContext(submission: submission, turnID: "turn-1", itemID: "item-1", position: 0, diagnosticContext: nil)
    }

    func testClickFliesCursorAndInjectsClick() async {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        let injector = MockInjector()
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), diagnostics: nil)
        let handler = ClickActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        handler.turnStarted(sub)
        let call = OkoAction(name: "click", arguments: [
            .init(name: "x", value: .integer(250)),
            .init(name: "y", value: .integer(500)),
            .init(name: "button", value: .string("double")),
            .init(name: "label", value: .string("New chat"))
        ])
        handler.run(call, context: makeContext(submission: sub))
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(presenter.flights.count, 1)
        XCTAssertEqual(injector.clicks.count, 1)
        XCTAssertEqual(injector.clicks.first?.point, CGPoint(x: 250, y: 400))
        XCTAssertEqual(injector.clicks.first?.button, .double)
    }

    func testClickAbortsWhenUserInterruptsFlight() async {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        presenter.flightResult = false
        let injector = MockInjector()
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), diagnostics: nil)
        let handler = ClickActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        handler.turnStarted(sub)
        let call = OkoAction(name: "click", arguments: [
            .init(name: "x", value: .integer(250)),
            .init(name: "y", value: .integer(500))
        ])
        handler.run(call, context: makeContext(submission: sub))
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(presenter.flights.count, 1)
        XCTAssertTrue(injector.clicks.isEmpty, "No CGEvent click may fire when user interrupts flight")
    }

    func testClickFallsBackToPointWhenAccessibilityDenied() async {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        let injector = MockInjector()
        injector.trusted = false
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), diagnostics: nil)
        let handler = ClickActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        handler.turnStarted(sub)
        let call = OkoAction(name: "click", arguments: [
            .init(name: "x", value: .integer(180)),
            .init(name: "y", value: .integer(229)),
            .init(name: "label", value: .string("New chat"))
        ])
        handler.run(call, context: makeContext(submission: sub))
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(presenter.shown.count, 1)
        XCTAssertTrue(injector.clicks.isEmpty)
    }

    func testTypeTextWithCoordinatesClicksVerifiesFocusTypesAndSubmits() async {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        let injector = MockInjector()
        let fieldVerifier = MockFieldVerifier()
        fieldVerifier.sequence = [
            FocusedFieldState(isEditable: true, value: ""),
            FocusedFieldState(isEditable: true, value: "quarterly report"),
            FocusedFieldState(isEditable: true, value: "")
        ]
        let ledger = HostActionLedger()
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), fieldVerifier: fieldVerifier, ledger: ledger, diagnostics: nil)
        let clickHandler = ClickActionHandler(coordinator: coordinator)
        let typeHandler = TypeTextActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        clickHandler.turnStarted(sub)
        let call = OkoAction(name: "type_text", arguments: [
            .init(name: "text", value: .string("quarterly report")),
            .init(name: "x", value: .integer(400)),
            .init(name: "y", value: .integer(100)),
            .init(name: "submit", value: .bool(true))
        ])
        typeHandler.run(call, context: makeContext(submission: sub))
        try? await Task.sleep(for: .milliseconds(600))

        XCTAssertEqual(injector.clicks.count, 1)
        XCTAssertEqual(injector.typed.count, 1)
        XCTAssertEqual(injector.typed.first?.text, "quarterly report")
        XCTAssertEqual(injector.typed.first?.submit, false)
        XCTAssertEqual(injector.pressed.count, 1)
        XCTAssertEqual(injector.pressed.first?.displayLabel, "Return")
    }

    func testTypeTextAbortsWhenFocusNeverLandsOnEditableField() async {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        let injector = MockInjector()
        let fieldVerifier = MockFieldVerifier()
        fieldVerifier.sequence = [FocusedFieldState(isEditable: false, value: nil)]
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), fieldVerifier: fieldVerifier, diagnostics: nil)
        let clickHandler = ClickActionHandler(coordinator: coordinator)
        let typeHandler = TypeTextActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        clickHandler.turnStarted(sub)
        let call = OkoAction(name: "type_text", arguments: [
            .init(name: "text", value: .string("hello")),
            .init(name: "x", value: .integer(400)),
            .init(name: "y", value: .integer(100)),
            .init(name: "submit", value: .bool(true))
        ])
        typeHandler.run(call, context: makeContext(submission: sub))
        try? await Task.sleep(for: .milliseconds(700))

        XCTAssertEqual(injector.clicks.count, 2, "Should retry click once before aborting")
        XCTAssertTrue(injector.typed.isEmpty, "Must not type into non-editable focus")
        XCTAssertTrue(injector.pressed.isEmpty, "Must not press Return when typing aborted")
    }

    func testTypeTextSkipsSubmitWhenTypedTextDidNotLand() async {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        let injector = MockInjector()
        let fieldVerifier = MockFieldVerifier()
        fieldVerifier.sequence = [
            FocusedFieldState(isEditable: true, value: "old"),
            FocusedFieldState(isEditable: true, value: "old")
        ]
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), fieldVerifier: fieldVerifier, diagnostics: nil)
        let clickHandler = ClickActionHandler(coordinator: coordinator)
        let typeHandler = TypeTextActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        clickHandler.turnStarted(sub)
        let call = OkoAction(name: "type_text", arguments: [
            .init(name: "text", value: .string("new")),
            .init(name: "x", value: .integer(400)),
            .init(name: "y", value: .integer(100)),
            .init(name: "submit", value: .bool(true))
        ])
        typeHandler.run(call, context: makeContext(submission: sub))
        try? await Task.sleep(for: .milliseconds(350))

        XCTAssertEqual(injector.typed.count, 1)
        XCTAssertTrue(injector.pressed.isEmpty, "Must not press Return when typed text did not appear")
    }

    func testPressKeyAndTwoActionPerTurnCap() {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        let injector = MockInjector()
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), diagnostics: nil)
        let clickHandler = ClickActionHandler(coordinator: coordinator)
        let pressHandler = PressKeyActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        clickHandler.turnStarted(sub)
        let first = OkoAction(name: "press_key", arguments: [.init(name: "keys", value: .string("cmd+k"))])
        let second = OkoAction(name: "press_key", arguments: [.init(name: "keys", value: .string("return"))])
        let third = OkoAction(name: "press_key", arguments: [.init(name: "keys", value: .string("escape"))])

        pressHandler.run(first, context: makeContext(submission: sub))
        pressHandler.run(second, context: makeContext(submission: sub))
        pressHandler.run(third, context: makeContext(submission: sub))

        XCTAssertEqual(injector.pressed.map(\.displayLabel), ["⌘K", "Return"])
    }

    func testPressKeyFollowedByTypeTextRunsInOrderWithinTwoActionCap() async {
        let (snap, live) = makeFixture()
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let presenter = MockPresenter()
        let injector = MockInjector()
        let fieldVerifier = MockFieldVerifier()
        fieldVerifier.sequence = [
            FocusedFieldState(isEditable: true, value: ""),
            FocusedFieldState(isEditable: true, value: "echo hello")
        ]
        let coordinator = QuickActionCoordinator(snapshots: store, presenter: presenter, injector: injector, probe: MockProbe(live: live), fieldVerifier: fieldVerifier, diagnostics: nil)
        let clickHandler = ClickActionHandler(coordinator: coordinator)
        let pressHandler = PressKeyActionHandler(coordinator: coordinator)
        let typeHandler = TypeTextActionHandler(coordinator: coordinator)

        let sub = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        clickHandler.turnStarted(sub)
        let clearLine = OkoAction(name: "press_key", arguments: [.init(name: "keys", value: .string("ctrl+u"))])
        let typeCommand = OkoAction(name: "type_text", arguments: [.init(name: "text", value: .string("echo hello"))])
        let thirdAction = OkoAction(name: "press_key", arguments: [.init(name: "keys", value: .string("return"))])

        pressHandler.run(clearLine, context: makeContext(submission: sub))
        typeHandler.run(typeCommand, context: makeContext(submission: sub))
        pressHandler.run(thirdAction, context: makeContext(submission: sub))

        try? await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(injector.pressed.map(\.displayLabel), ["⌃U"])
        XCTAssertEqual(injector.typed.count, 1)
        XCTAssertEqual(injector.typed.first?.text, "echo hello")
    }
}
