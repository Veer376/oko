import CoreGraphics
import XCTest
@testable import MacVoiceCompanion

final class ModifierShortcutTests: XCTestCase {
    private let cmd = CGEventFlags.maskCommand.rawValue
    private let opt = CGEventFlags.maskAlternate.rawValue
    private let shift = CGEventFlags.maskShift.rawValue
    private let control = CGEventFlags.maskControl.rawValue

    func testCommandOptionEitherSideAndEitherOrder() {
        for first in [cmd, opt] {
            var latch = ModifierHotkeyLatch()
            XCTAssertEqual(latch.sample(flags: 0, at: 0), .none)
            XCTAssertEqual(latch.sample(flags: first, at: 0.01), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.03), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.16), .down)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.2), .none)
            XCTAssertEqual(latch.sample(flags: first, at: 0.21), .up)
            XCTAssertFalse(latch.held)
        }
    }

    func testTooBriefModifierCombinationDoesNotActivateMicrophone() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.08), .none)
        XCTAssertEqual(latch.sample(flags: cmd, at: 1.09), .none)
        XCTAssertFalse(latch.held)
    }

    func testShiftOrControlPreventsStartAndInterruptsActiveRecording() {
        for extra in [shift, control] {
            var latch = ModifierHotkeyLatch()
            _ = latch.sample(flags: 0, at: 0)
            _ = latch.sample(flags: cmd | opt | extra, at: 1)
            XCTAssertEqual(latch.sample(flags: cmd | opt | extra, at: 2), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 2.01), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 2.15), .down)
            XCTAssertEqual(latch.sample(flags: cmd | opt | extra, at: 2.2), .up)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 2.4), .none)
            XCTAssertFalse(latch.held)
            _ = latch.sample(flags: cmd, at: 2.5)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 2.6), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 2.75), .down)
        }
    }

    func testMissedReleaseIsHandledByNextFlagsSample() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        _ = latch.sample(flags: cmd | opt, at: 0.1)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.25), .down)
        XCTAssertEqual(latch.sample(flags: 0, at: 0.4), .up)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.6), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.75), .down)
    }

    func testResetDuringHoldRequiresBothModifiersToBeReleased() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        _ = latch.sample(flags: cmd | opt, at: 0.1)
        _ = latch.sample(flags: cmd | opt, at: 0.25)
        XCTAssertTrue(latch.cancel(currentFlags: cmd | opt))
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.6), .none)
        XCTAssertEqual(latch.sample(flags: cmd, at: 0.7), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.9), .none)
        XCTAssertEqual(latch.sample(flags: 0, at: 1.0), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.2), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.34), .down)
    }

    func testChordAlreadyHeldAtLaunchIsIgnoredUntilNeutral() {
        var latch = ModifierHotkeyLatch()
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 10), .none)
        XCTAssertEqual(latch.sample(flags: 0, at: 11), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 12), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 12.2), .down)
    }

    func testTwoHundredRapidValidCycles() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        var starts = 0
        var ends = 0
        for index in 0..<200 {
            let time = Double(index + 1)
            let transitions: [(UInt64, Double)] = [
                (cmd, time), (cmd | opt, time + 0.02),
                (cmd | opt, time + 0.16),
                (cmd | opt, time + 0.20), (cmd, time + 0.22), (0, time + 0.24)
            ]
            for (flags, instant) in transitions {
                switch latch.sample(flags: flags, at: instant) {
                case .down: starts += 1
                case .up: ends += 1
                case .none: break
                }
            }
        }
        XCTAssertEqual(starts, 200)
        XCTAssertEqual(ends, 200)
        XCTAssertFalse(latch.held)
    }
}

@MainActor
final class ModifierHotkeyMonitorTests: XCTestCase {
    func testActualMonitorCallbackWiringUsingInjectedModifierState() {
        let pair = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
        var starts = 0
        var stops = 0
        let monitor = ModifierHotkeyMonitor(
            onDown: { starts += 1 },
            onUp: { stops += 1 },
            onCancelled: {},
            onStatus: { _ in }
        )
        monitor.testSample(flags: 0, at: 0)
        monitor.testSample(flags: pair, at: 1)
        monitor.testSample(flags: pair, at: 1.14)
        monitor.testSample(flags: pair, at: 1.15)
        monitor.testSample(flags: 0, at: 1.3)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(monitor.diagnostics.recognizedChords, 1)
        monitor.stop()
    }

    func testMenuDiagnosticsReflectCurrentFlagsWithoutPermission() async {
        let pair = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
        let flagSource = LockedFlagSource()
        var starts = 0
        var stops = 0
        let monitor = ModifierHotkeyMonitor(
            readFlags: { flagSource.get() },
            onDown: { starts += 1 },
            onUp: { stops += 1 },
            onCancelled: {},
            onStatus: { _ in }
        )
        monitor.start()
        try? await Task.sleep(for: .milliseconds(80))
        flagSource.set(pair)
        try? await Task.sleep(for: .milliseconds(240))
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(monitor.diagnostics.heldModifiers, "Command + Option")
        flagSource.set(0)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(stops, 1)
        monitor.stop()
    }
}

private final class LockedFlagSource: @unchecked Sendable {
    private let lock = NSLock()
    private var flags: UInt64 = 0
    func set(_ next: UInt64) { lock.withLock { flags = next } }
    func get() -> UInt64 { lock.withLock { flags } }
}
