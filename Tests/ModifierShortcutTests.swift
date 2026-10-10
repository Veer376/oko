import CoreGraphics
import XCTest
@testable import MacVoiceCompanion

final class ModifierShortcutTests: XCTestCase {
    private let cmd = CGEventFlags.maskCommand.rawValue
    private let opt = CGEventFlags.maskAlternate.rawValue
    private let shift = CGEventFlags.maskShift.rawValue
    private let control = CGEventFlags.maskControl.rawValue

    func testBothPressOrdersAndBothPhysicalSidesTrigger() {
        for cmdKey: UInt16 in [54, 55] {
            for optKey: UInt16 in [58, 61] {
                var latch = ModifierHotkeyLatch()
                XCTAssertEqual(latch.observe(keyCode: cmdKey, flags: cmd), .none)
                XCTAssertEqual(latch.observe(keyCode: optKey, flags: cmd | opt), .down)
                XCTAssertEqual(latch.observe(keyCode: cmdKey, flags: opt), .up)

                latch = ModifierHotkeyLatch()
                XCTAssertEqual(latch.observe(keyCode: optKey, flags: opt), .none)
                XCTAssertEqual(latch.observe(keyCode: cmdKey, flags: cmd | opt), .down)
                XCTAssertEqual(latch.observe(keyCode: optKey, flags: cmd), .up)
            }
        }
    }

    func testNeitherModifierAloneTriggersAndUnrelatedFlagsDoNotTrigger() {
        var latch = ModifierHotkeyLatch()
        XCTAssertEqual(latch.observe(keyCode: 54, flags: cmd), .none)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: opt), .none)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: cmd | opt | shift), .none)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: cmd | opt | control), .none)
        XCTAssertEqual(latch.observe(keyCode: 0, flags: cmd | opt), .none)
    }

    func testReleaseOnEitherModifierAndNoDuplicateStart() {
        var latch = ModifierHotkeyLatch()
        XCTAssertEqual(latch.observe(keyCode: 54, flags: cmd), .none)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: cmd | opt), .down)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: cmd | opt), .none)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: cmd), .up)
        XCTAssertEqual(latch.observe(keyCode: 54, flags: 0), .none)
        XCTAssertFalse(latch.held)
    }

    func testAddingShiftOrControlWhileHeldEndsSession() {
        for extra in [shift, control] {
            var latch = ModifierHotkeyLatch()
            _ = latch.observe(keyCode: 55, flags: cmd)
            XCTAssertEqual(latch.observe(keyCode: 58, flags: cmd | opt), .down)
            XCTAssertEqual(latch.observe(keyCode: 56, flags: cmd | opt | extra), .up)
            XCTAssertFalse(latch.held)
            XCTAssertEqual(latch.observe(keyCode: 56, flags: cmd | opt), .none)
        }
    }

    func testCancellationWhileBothKeysHeldRequiresNeutralBeforeRearming() {
        var latch = ModifierHotkeyLatch()
        _ = latch.observe(keyCode: 55, flags: cmd)
        XCTAssertEqual(latch.observe(keyCode: 58, flags: cmd | opt), .down)
        XCTAssertTrue(latch.cancel(currentFlags: cmd | opt))
        XCTAssertEqual(latch.observe(keyCode: 58, flags: cmd | opt), .none)
        XCTAssertEqual(latch.observe(keyCode: 55, flags: opt), .none)
        XCTAssertEqual(latch.observe(keyCode: 58, flags: 0), .none)
        XCTAssertEqual(latch.observe(keyCode: 54, flags: cmd), .none)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: cmd | opt), .down)
    }

    func testMissedReleaseIsRecoveredAndNextChordWorks() {
        var latch = ModifierHotkeyLatch()
        _ = latch.observe(keyCode: 55, flags: cmd)
        XCTAssertEqual(latch.observe(keyCode: 58, flags: cmd | opt), .down)
        XCTAssertEqual(latch.recover(currentFlags: cmd | opt), .none)
        XCTAssertEqual(latch.recover(currentFlags: 0), .up)
        XCTAssertEqual(latch.observe(keyCode: 54, flags: cmd), .none)
        XCTAssertEqual(latch.observe(keyCode: 61, flags: cmd | opt), .down)
    }

    func testTwoHundredRapidCyclesProduceOneDownAndUpEach() {
        var latch = ModifierHotkeyLatch()
        var started = 0
        var ended = 0
        for _ in 0..<200 {
            for (key, flag): (UInt16, UInt64) in [(55, cmd), (58, cmd | opt),
                                                  (58, cmd | opt), (58, cmd), (55, 0)] {
                switch latch.observe(keyCode: key, flags: flag) {
                case .down: started += 1
                case .up: ended += 1
                case .none: break
                }
            }
        }
        XCTAssertEqual(started, 200)
        XCTAssertEqual(ended, 200)
    }
}
