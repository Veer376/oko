import AppKit
import XCTest
@testable import MacVoiceCompanion

final class InteractionStateTests: XCTestCase {
    func testPressReleaseFinish() {
        var state = InteractionState()
        let token = state.press()
        XCTAssertNotNil(token)
        XCTAssertEqual(state.phase, .held)
        XCTAssertEqual(state.release(), token)
        XCTAssertEqual(state.phase, .released)
        XCTAssertTrue(state.finish(expected: token!))
        XCTAssertEqual(state.phase, .hidden)
    }

    func testRepeatedPressDoesNotCreateNewInteraction() {
        var state = InteractionState()
        let first = state.press()
        XCTAssertNil(state.press())
        XCTAssertEqual(state.generation, first)
        XCTAssertEqual(state.phase, .held)
    }

    func testRapidRepressInvalidatesOldCompletion() {
        var state = InteractionState()
        let first = state.press()!
        state.release()
        let second = state.press()!
        XCTAssertGreaterThan(second, first)
        XCTAssertFalse(state.finish(expected: first))
        XCTAssertEqual(state.phase, .held)
        XCTAssertEqual(state.release(), second)
        XCTAssertTrue(state.finish(expected: second))
    }

    func testOldTimeoutNeverCancelsNewInteraction() {
        var state = InteractionState()
        let old = state.press()!
        state.release()
        let current = state.press()!
        XCTAssertFalse(state.cancel(expected: old))
        XCTAssertEqual(state.generation, current)
        XCTAssertEqual(state.phase, .held)
    }

    func testReleaseWithoutPressIsIgnored() {
        var state = InteractionState()
        XCTAssertNil(state.release())
        XCTAssertEqual(state.phase, .hidden)
    }
}

final class PillPlacementTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 0, width: 1024, height: 768)

    func testNearRightAndBottomEdgesFlipsAndClamps() {
        for point in [
            NSPoint(x: 1021, y: 750),
            NSPoint(x: 1021, y: 10),
            NSPoint(x: 5, y: 5),
            NSPoint(x: 5, y: 760)
        ] {
            let frame = PillPlacement.frame(at: point, within: visible)
            XCTAssertGreaterThanOrEqual(frame.minX, visible.minX + 12)
            XCTAssertGreaterThanOrEqual(frame.minY, visible.minY + 12)
            XCTAssertLessThanOrEqual(frame.maxX, visible.maxX - 12)
            XCTAssertLessThanOrEqual(frame.maxY, visible.maxY - 12)
        }
    }

    func testSecondaryDisplayWithNegativeOrigin() {
        let display = NSRect(x: -1440, y: -200, width: 1440, height: 900)
        let frame = PillPlacement.frame(at: NSPoint(x: -20, y: -190), within: display)
        XCTAssertGreaterThanOrEqual(frame.minX, display.minX + 12)
        XCTAssertGreaterThanOrEqual(frame.minY, display.minY + 12)
        XCTAssertLessThanOrEqual(frame.maxX, display.maxX - 12)
    }
}

@MainActor
final class PillSafetyTests: XCTestCase {
    func testPassivePanelCannotInterceptClicksOrBecomeKey() {
        let panel = PillPanelController()
        let properties = panel.safetyProperties()
        XCTAssertTrue(properties.clickThrough)
        XCTAssertFalse(properties.canBecomeKey)
        XCTAssertFalse(properties.canBecomeMain)
        XCTAssertTrue(properties.nonactivating)
    }
}
