import AppKit
import XCTest
@testable import MacVoiceCompanion

final class PillFollowGeometryTests: XCTestCase {
    func testPeekDismissesOnlyAfterDeliberatePointerMotion() {
        let state = PillMotionDismissal(origin: NSPoint(x: -420, y: 240))
        XCTAssertFalse(state.shouldCollapse(at: NSPoint(x: -420, y: 240)))
        XCTAssertFalse(state.shouldCollapse(at: NSPoint(x: -400, y: 222))) // tiny jitter
        XCTAssertTrue(state.shouldCollapse(at: NSPoint(x: -392, y: 240)))
        XCTAssertTrue(state.shouldCollapse(at: NSPoint(x: -390, y: 250)))
        XCTAssertTrue(state.shouldCollapse(at: NSPoint(x: -420, y: -120)))
    }

    func testEveryPointerMovementUpdatesFollowerWithoutDeadZone() {
        var geometry = PillFollowGeometry(pointer: NSPoint(x: 500, y: 400))
        XCTAssertTrue(geometry.advance(toward: NSPoint(x: 501, y: 400)))
        XCTAssertEqual(geometry.pointer, NSPoint(x: 501, y: 400))
        XCTAssertTrue(geometry.advance(toward: NSPoint(x: 501, y: 401)))
        XCTAssertEqual(geometry.pointer, NSPoint(x: 501, y: 401))
        XCTAssertFalse(geometry.advance(toward: NSPoint(x: 501, y: 401)))
    }

    func testTrackingDoesNotLagBehindOrWaitForBoundary() {
        var geometry = PillFollowGeometry(pointer: .zero)
        XCTAssertTrue(geometry.advance(toward: NSPoint(x: 245, y: 0)))
        XCTAssertEqual(geometry.pointer.x, 245, accuracy: 0.01)
        XCTAssertFalse(geometry.advance(toward: NSPoint(x: 245, y: 0)))
        XCTAssertTrue(geometry.advance(toward: NSPoint(x: 400, y: 0)))
        XCTAssertEqual(geometry.pointer.x, 400, accuracy: 0.01)
    }

    func testCompactPillPrefersLowerRightWithComfortableDiagonalGap() {
        let pointer = NSPoint(x: 500, y: 400)
        var geometry = PillFollowGeometry(pointer: pointer)
        let frame = geometry.compactFrame(in: NSRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(frame.size, NSSize(width: 56, height: 30))
        XCTAssertEqual(frame.minX, pointer.x + 18)
        XCTAssertEqual(frame.maxY, pointer.y - 18)
    }

    func testEdgeAwarePlacementFlipsSidesRatherThanCoveringPointer() {
        let screen = NSRect(x: -1440, y: -200, width: 1440, height: 900)
        let points = [
            (NSPoint(x: -700, y: 300), PillFollowGeometry.HorizontalSide.right, PillFollowGeometry.VerticalSide.below),
            (NSPoint(x: -5, y: 300), .left, .below),
            (NSPoint(x: -700, y: -195), .right, .above),
            (NSPoint(x: -5, y: -195), .left, .above)
        ]
        for (pointer, horizontal, vertical) in points {
            var geometry = PillFollowGeometry(pointer: pointer)
            let frame = geometry.compactFrame(in: screen)
            XCTAssertEqual(geometry.horizontalSide, horizontal)
            XCTAssertEqual(geometry.verticalSide, vertical)
            if horizontal == .right { XCTAssertGreaterThan(frame.minX, pointer.x) }
            else { XCTAssertLessThan(frame.maxX, pointer.x) }
            if vertical == .below { XCTAssertLessThan(frame.maxY, pointer.y) }
            else { XCTAssertGreaterThan(frame.minY, pointer.y) }
        }
    }

    func testEdgeFlipHasHysteresisButTrackingDoesNot() {
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 700)
        var geometry = PillFollowGeometry(pointer: NSPoint(x: 990, y: 5))
        _ = geometry.compactFrame(in: screen)
        XCTAssertEqual(geometry.horizontalSide, .left)
        XCTAssertEqual(geometry.verticalSide, .above)

        // Moving several points away from the edge still tracks immediately,
        // but doesn't cause the pill to flicker between quadrants.
        XCTAssertTrue(geometry.advance(toward: NSPoint(x: 912, y: 75)))
        let frame = geometry.compactFrame(in: screen)
        XCTAssertEqual(geometry.pointer, NSPoint(x: 912, y: 75))
        XCTAssertEqual(geometry.horizontalSide, .left)
        XCTAssertEqual(geometry.verticalSide, .above)
        XCTAssertEqual(frame.maxX, 912 - PillFollowGeometry.cursorGap)

        XCTAssertTrue(geometry.advance(toward: NSPoint(x: 880, y: 105)))
        _ = geometry.compactFrame(in: screen)
        XCTAssertEqual(geometry.horizontalSide, .right)
        XCTAssertEqual(geometry.verticalSide, .below)
    }

    func testCompactCapsuleStaysWithinAllScreenEdges() {
        let screens = [
            NSRect(x: 0, y: 0, width: 1280, height: 800),
            NSRect(x: -1728, y: -350, width: 1728, height: 1117),
            NSRect(x: 1280, y: 500, width: 900, height: 600)
        ]
        for screen in screens {
            for p in [
                NSPoint(x: screen.minX + 1, y: screen.minY + 1),
                NSPoint(x: screen.maxX - 1, y: screen.minY + 1),
                NSPoint(x: screen.maxX - 1, y: screen.maxY - 1),
                NSPoint(x: screen.minX + 1, y: screen.maxY - 1)
            ] {
                var geometry = PillFollowGeometry(pointer: p)
                let frame = geometry.compactFrame(in: screen)
                XCTAssertGreaterThanOrEqual(frame.minX, screen.minX + 12)
                XCTAssertGreaterThanOrEqual(frame.minY, screen.minY + 12)
                XCTAssertLessThanOrEqual(frame.maxX, screen.maxX - 12)
                XCTAssertLessThanOrEqual(frame.maxY, screen.maxY - 12)
            }
        }
    }

    func testExpandedPanelClampsToScreenIncludingSmallScreen() {
        for screen in [
            NSRect(x: 0, y: 0, width: 1280, height: 800),
            NSRect(x: -1280, y: -100, width: 1280, height: 700),
            NSRect(x: 0, y: 0, width: 380, height: 300)
        ] {
            for p in [
                NSPoint(x: screen.minX, y: screen.minY),
                NSPoint(x: screen.maxX, y: screen.maxY)
            ] {
                var geometry = PillFollowGeometry(pointer: p)
                let compact = geometry.compactFrame(in: screen)
                let full = PillFollowGeometry.expandedFrame(
                    from: compact, in: screen,
                    requestedSize: NSSize(width: 430, height: 440))
                XCTAssertGreaterThanOrEqual(full.minX, screen.minX + 12)
                XCTAssertGreaterThanOrEqual(full.minY, screen.minY + 12)
                XCTAssertLessThanOrEqual(full.maxX, screen.maxX - 12)
                XCTAssertLessThanOrEqual(full.maxY, screen.maxY - 12)
            }
        }
    }
}
