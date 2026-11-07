import AppKit
import ApplicationServices
import XCTest
@testable import MacVoiceCompanion

/// Synthetic AX nodes only. Tests never inspect a real browser or URL.
@MainActor
private final class BrowserInvocationFixture: BrowserInvocationAXAccess {
    let applicationNode = AXUIElementCreateApplication(9101)
    let firstWindow = AXUIElementCreateApplication(9102)
    let secondWindow = AXUIElementCreateApplication(9103)
    var isTrusted = true
    var process = BrowserForegroundProcess(bundleID: "com.google.Chrome", processID: 9101,
                                           launchedAt: Date(timeIntervalSince1970: 1234))
    var changedForeground: BrowserForegroundProcess?
    var foregroundReads = 0
    var attributeReads = 0
    var focusedWindowReads = 0
    var selectedWindow = 1
    var windowOnSecondRead: Int?
    var firstDocument = "https://example.test/first"
    var secondDocument = "https://example.test/second"
    var secondDocumentOnRecheck: String?
    var documentReads = 0
    var missingDocument = false

    func foreground() -> BrowserForegroundProcess? {
        foregroundReads += 1
        return foregroundReads > 1 ? (changedForeground ?? process) : process
    }
    func application(_ processID: Int32) -> AXUIElement { applicationNode }
    func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        attributeReads += 1
        if CFEqual(node, applicationNode), name == kAXFocusedWindowAttribute {
            focusedWindowReads += 1
            let id = focusedWindowReads > 1 ? (windowOnSecondRead ?? selectedWindow) : selectedWindow
            return (id == 1 ? firstWindow : secondWindow) as CFTypeRef
        }
        if name == kAXDocumentAttribute {
            documentReads += 1
            if missingDocument { return nil }
            if documentReads > 1, let secondDocumentOnRecheck { return secondDocumentOnRecheck as CFTypeRef }
            return (CFEqual(node, firstWindow) ? firstDocument : secondDocument) as CFTypeRef
        }
        if name == kAXTitleAttribute { return "Same window title" as CFTypeRef }
        if name == kAXIdentifierAttribute { return "window-identifier" as CFTypeRef }
        return nil
    }
}

@MainActor
final class BrowserInvocationCaptureTests: XCTestCase {
    func testNonChromeDoesNotQueryAXEvenIfTrusted() {
        let fixture = BrowserInvocationFixture()
        fixture.process = .init(bundleID: "com.apple.Safari", processID: 9101, launchedAt: fixture.process.launchedAt)
        XCTAssertNil(BrowserInvocationCaptureReader(access: fixture).read(invocationID: UUID()))
        XCTAssertEqual(fixture.attributeReads, 0)
        fixture.process = .init(bundleID: "com.google.Chrome", processID: 9101, launchedAt: fixture.process.launchedAt)
        fixture.isTrusted = false
        XCTAssertNil(BrowserInvocationCaptureReader(access: fixture).read(invocationID: UUID()))
        XCTAssertEqual(fixture.attributeReads, 0, "No Accessibility prompt or read on denied permission")
    }

    func testStalePIDOrProcessLaunchIsRejected() {
        let fixture = BrowserInvocationFixture()
        fixture.changedForeground = .init(bundleID: fixture.process.bundleID, processID: fixture.process.processID,
                                          launchedAt: fixture.process.launchedAt.addingTimeInterval(1))
        XCTAssertNil(BrowserInvocationCaptureReader(access: fixture).read(invocationID: UUID()))
        XCTAssertEqual(fixture.foregroundReads, 2)
    }

    func testIdenticalWindowTitlesSelectOnlyFocusedChromeWindow() throws {
        let fixture = BrowserInvocationFixture()
        fixture.selectedWindow = 2
        let invocationID = UUID()
        let snapshot = try XCTUnwrap(BrowserInvocationCaptureReader(access: fixture).read(invocationID: invocationID))
        XCTAssertEqual(snapshot.invocationID, invocationID)
        XCTAssertEqual(snapshot.url, fixture.secondDocument)
        XCTAssertEqual(snapshot.windowTitle, "Same window title")
        XCTAssertEqual(snapshot.windowIdentifier, "window-identifier")
        XCTAssertEqual(snapshot.processID, fixture.process.processID)
        XCTAssertEqual(fixture.documentReads, 2)
    }

    func testSwitchOfSelectedTabDuringAXReadFailsClosed() {
        let fixture = BrowserInvocationFixture()
        fixture.secondDocumentOnRecheck = "https://example.test/new-selected-tab"
        XCTAssertNil(BrowserInvocationCaptureReader(access: fixture).read(invocationID: UUID()))
    }

    func testSwitchOfFocusedWindowDuringAXReadFailsClosed() {
        let fixture = BrowserInvocationFixture()
        fixture.windowOnSecondRead = 2
        XCTAssertNil(BrowserInvocationCaptureReader(access: fixture).read(invocationID: UUID()))
    }

    func testCaptureIsImmutableAfterTabChangesAndRequiresBothOwnerIDs() throws {
        let fixture = BrowserInvocationFixture(), owner = BrowserInvocationCapture()
        owner.reader = .init(access: fixture)
        let invocationID = UUID(), turnID = UUID()
        owner.capture(invocationID: invocationID)
        XCTAssertNil(owner.snapshot(invocationID: invocationID, forTurn: turnID), "Not submitted yet")
        owner.accept(invocationID: invocationID, turnID: turnID)
        fixture.firstDocument = "https://example.test/new-tab-after-shortcut"
        XCTAssertEqual(try XCTUnwrap(owner.snapshot(invocationID: invocationID, forTurn: turnID)).url,
                       "https://example.test/first", "Snapshot must not follow later tab changes")
        XCTAssertNil(owner.snapshot(invocationID: UUID(), forTurn: turnID))
        XCTAssertNil(owner.snapshot(invocationID: invocationID, forTurn: UUID()))
        owner.retire(turnID: UUID())
        XCTAssertNotNil(owner.snapshot(invocationID: invocationID, forTurn: turnID))
        owner.retire(turnID: turnID)
        XCTAssertNil(owner.snapshot(invocationID: invocationID, forTurn: turnID))
    }

    func testStopNewInvocationAndUnsubmittedFailureDiscardCapture() {
        let fixture = BrowserInvocationFixture(), owner = BrowserInvocationCapture()
        owner.reader = .init(access: fixture)
        let first = UUID(), turn = UUID()
        owner.capture(invocationID: first)
        owner.discardIfUnsubmitted(invocationID: UUID())
        owner.accept(invocationID: first, turnID: turn)
        owner.discardIfUnsubmitted(invocationID: first)
        XCTAssertNotNil(owner.snapshot(invocationID: first, forTurn: turn))
        let second = UUID()
        owner.capture(invocationID: second)
        XCTAssertNotNil(owner.snapshot(invocationID: first, forTurn: turn), "An active turn survives a new steering shortcut")
        owner.discardIfUnsubmitted(invocationID: second)
        owner.accept(invocationID: second, turnID: turn)
        XCTAssertNil(owner.snapshot(invocationID: second, forTurn: turn))
        owner.discard()
        XCTAssertNil(owner.snapshot(invocationID: first, forTurn: turn), "Stop revokes immediately")
    }

    func testSteeringCreatesDistinctImmutableObservationsAndTurnRetirementClearsBoth() throws {
        let fixture = BrowserInvocationFixture(), owner = BrowserInvocationCapture()
        owner.reader = .init(access: fixture)
        let first = UUID(), second = UUID(), turnID = UUID()
        owner.capture(invocationID: first)
        owner.accept(invocationID: first, turnID: turnID)
        fixture.firstDocument = "https://example.test/steering-tab"
        owner.capture(invocationID: second)
        owner.accept(invocationID: second, turnID: turnID)
        XCTAssertEqual(try XCTUnwrap(owner.snapshot(invocationID: first, forTurn: turnID)).url,
                       "https://example.test/first")
        XCTAssertEqual(try XCTUnwrap(owner.snapshot(invocationID: second, forTurn: turnID)).url,
                       "https://example.test/steering-tab")
        owner.retire(turnID: turnID)
        XCTAssertNil(owner.snapshot(invocationID: first, forTurn: turnID))
        XCTAssertNil(owner.snapshot(invocationID: second, forTurn: turnID))
    }

    func testUnavailableDocumentOrNonURLDoesNotGuessFromTitle() {
        let fixture = BrowserInvocationFixture()
        fixture.missingDocument = true
        XCTAssertNil(BrowserInvocationCaptureReader(access: fixture).read(invocationID: UUID()))
        fixture.missingDocument = false
        fixture.firstDocument = "a selected tab title, not a URL"
        XCTAssertNil(BrowserInvocationCaptureReader(access: fixture).read(invocationID: UUID()))
    }
}
