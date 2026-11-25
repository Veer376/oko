import CoreGraphics
import AppKit
import XCTest
@testable import Oko

final class ModifierShortcutTests: XCTestCase {
    private let cmd = CGEventFlags.maskCommand.rawValue
    private let opt = CGEventFlags.maskAlternate.rawValue
    private let shift = CGEventFlags.maskShift.rawValue
    private let control = CGEventFlags.maskControl.rawValue

    func testCommandOptionStartsAfterConfirmationAndStaysHeldUntilBothReleased() {
        for first in [cmd, opt] {
            var latch = ModifierHotkeyLatch()
            XCTAssertEqual(latch.sample(flags: 0, at: 0), .none)
            XCTAssertEqual(latch.sample(flags: first, at: 0.01), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.03), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.06), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.07), .down)
            XCTAssertTrue(latch.held)
            // Dropping one key keeps capture active until both keys are released.
            XCTAssertEqual(latch.sample(flags: first, at: 0.20), .none)
            XCTAssertTrue(latch.held)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.35), .none)
            XCTAssertTrue(latch.held)
            XCTAssertEqual(latch.sample(flags: 0, at: 0.5), .up)
            XCTAssertFalse(latch.held)
        }
    }

    func testBriefChordUnderConfirmationIsIgnoredWithoutStarting() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.00), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.02), .none)
        XCTAssertEqual(latch.sample(flags: cmd, at: 1.03), .none)
        XCTAssertEqual(latch.sample(flags: 0, at: 1.05), .none)
        XCTAssertFalse(latch.held)
    }

    func testExtraModifiersInvalidateWithoutSendingAndRequireFullNeutral() {
        for extra in [shift, control] {
            var latch = ModifierHotkeyLatch()
            _ = latch.sample(flags: 0, at: 0)
            XCTAssertEqual(latch.sample(flags: cmd | opt | extra, at: 1), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 2), .none)
            _ = latch.sample(flags: 0, at: 2.1)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 3.00), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 3.05), .down)
            XCTAssertEqual(latch.sample(flags: cmd | opt | extra, at: 3.4), .invalidated)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 3.5), .none)
            XCTAssertEqual(latch.sample(flags: cmd, at: 3.6), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 3.7), .none)
            _ = latch.sample(flags: 0, at: 3.8)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 4.00), .none)
            XCTAssertEqual(latch.sample(flags: cmd | opt, at: 4.05), .down)
        }
    }

    func testAbortedCandidatePartialReleaseCannotRearmUntilBothKeysReleased() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.00), .none)
        XCTAssertEqual(latch.sample(flags: opt, at: 1.02), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.05), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 2), .none)
        _ = latch.sample(flags: 0, at: 2.1)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 3.00), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 3.05), .down)
        XCTAssertEqual(latch.sample(flags: 0, at: 3.4), .up)
    }

    func testMissedReleaseIsHandledByNextFlagsSample() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        _ = latch.sample(flags: cmd | opt, at: 0.1)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.15), .down)
        XCTAssertEqual(latch.sample(flags: 0, at: 0.5), .up)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.6), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.65), .down)
    }

    func testResetDuringHoldRequiresBothModifiersToBeReleased() {
        var latch = ModifierHotkeyLatch()
        _ = latch.sample(flags: 0, at: 0)
        _ = latch.sample(flags: cmd | opt, at: 0.1)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.15), .down)
        XCTAssertTrue(latch.cancel(currentFlags: cmd | opt))
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.6), .none)
        XCTAssertEqual(latch.sample(flags: cmd, at: 0.7), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 0.9), .none)
        XCTAssertEqual(latch.sample(flags: 0, at: 1.0), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.2), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1.25), .down)
    }

    func testChordAlreadyHeldAtLaunchIsIgnoredUntilNeutral() {
        var latch = ModifierHotkeyLatch()
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 1), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 10), .none)
        XCTAssertEqual(latch.sample(flags: 0, at: 11), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 12.00), .none)
        XCTAssertEqual(latch.sample(flags: cmd | opt, at: 12.05), .down)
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
                (cmd | opt, time + 0.30),
                (cmd | opt, time + 0.31), (cmd, time + 0.32), (0, time + 0.34)
            ]
            for (flags, instant) in transitions {
                switch latch.sample(flags: flags, at: instant) {
                case .down: starts += 1
                case .up: ends += 1
                case .invalidated, .stop, .none: break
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
    func testControlOptionStopIsOneShotUntilBothKeysAreReleased() {
        let ctrl = CGEventFlags.maskControl.rawValue, opt = CGEventFlags.maskAlternate.rawValue
        let cmd = CGEventFlags.maskCommand.rawValue, shift = CGEventFlags.maskShift.rawValue
        var stops = 0, sends = 0
        let monitor = ModifierHotkeyMonitor(onDown: {}, onUp: { sends += 1 }, onStop: { stops += 1 }, onCancelled: {}, onStatus: { _ in })
        monitor.testSample(flags: ctrl | opt, at: 0) // Held at launch: never stop.
        monitor.testSample(flags: ctrl | opt, at: 1)
        XCTAssertEqual(stops, 0)
        monitor.testSample(flags: 0, at: 2)
        monitor.testSample(flags: ctrl | opt | cmd, at: 3)
        monitor.testSample(flags: ctrl | opt | shift, at: 4)
        XCTAssertEqual(stops, 0)
        monitor.testSample(flags: ctrl | opt, at: 5)
        monitor.testSample(flags: ctrl | opt, at: 6)
        monitor.testSample(flags: opt, at: 7)
        monitor.testSample(flags: ctrl | opt, at: 8)
        XCTAssertEqual(stops, 1)
        monitor.testSample(flags: 0, at: 9)
        monitor.testSample(flags: cmd | opt, at: 10)
        monitor.testSample(flags: cmd | opt, at: 10.3)
        monitor.testSample(flags: ctrl | opt, at: 10.4)
        XCTAssertEqual(stops, 2)
        XCTAssertEqual(sends, 0, "Stop must preempt a held release")
        XCTAssertEqual(monitor.diagnostics.recognizedStops, 2)
    }

    func testMonitorCancellationIncludesProvisionalCapture() {
        let flags = LockedFlagSource()
        let pair = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
        var cancellations = 0
        let monitor = ModifierHotkeyMonitor(readFlags: { flags.get() }, onDown: {}, onUp: {},
            onCancelled: { cancellations += 1 }, onStatus: { _ in })
        monitor.testSample(flags: 0, at: 0)
        monitor.testSample(flags: pair, at: 1)
        flags.set(pair); monitor.stop()
        monitor.testSample(flags: pair, at: 2)
        monitor.testSample(flags: 0, at: 2.1)
        XCTAssertEqual(cancellations, 1)
    }

    func testBriefBrushIsIgnoredAndConfirmedHoldReleasesOnlyWhenBothKeysUp() {
        let pair = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
        var events = [String]()
        let monitor = ModifierHotkeyMonitor(onDown: { events.append("capture") },
            onUp: { events.append("release") }, onCancelled: {}, onStatus: { _ in })
        monitor.testSample(flags: 0, at: 0)
        monitor.testSample(flags: pair, at: 1.00)
        monitor.testSample(flags: pair, at: 1.02)
        monitor.testSample(flags: 0, at: 1.03)
        XCTAssertTrue(events.isEmpty, "Brief brush under 40ms must not trigger capture")
        monitor.testSample(flags: pair, at: 2.00)
        monitor.testSample(flags: pair, at: 2.05)
        monitor.testSample(flags: CGEventFlags.maskCommand.rawValue, at: 2.20)
        XCTAssertEqual(events, ["capture"], "Dropping one key must keep capture active")
        monitor.testSample(flags: 0, at: 2.40)
        XCTAssertEqual(events, ["capture", "release"])
    }

    func testResetAndExtraModifiersDoNotGenerateInterruptions() {
        let pair = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
        let flags = LockedFlagSource()
        var starts = 0
        let monitor = ModifierHotkeyMonitor(readFlags: { flags.get() }, onDown: { starts += 1 }, onUp: {},
            onCancelled: {}, onStatus: { _ in })
        monitor.testSample(flags: 0, at: 0)
        monitor.testSample(flags: pair | CGEventFlags.maskShift.rawValue, at: 1)
        monitor.testSample(flags: pair | CGEventFlags.maskControl.rawValue, at: 2)
        XCTAssertEqual(starts, 0)
        monitor.testSample(flags: 0, at: 2.5)
        monitor.testSample(flags: pair, at: 3)
        monitor.testSample(flags: pair, at: 3.05)
        XCTAssertEqual(starts, 1)
        flags.set(pair)
        monitor.resetHeldState()
        monitor.testSample(flags: pair, at: 4)
        monitor.testSample(flags: CGEventFlags.maskCommand.rawValue, at: 5)
        monitor.testSample(flags: pair, at: 6)
        monitor.testSample(flags: pair, at: 6.05)
        XCTAssertEqual(starts, 1)
        monitor.testSample(flags: 0, at: 7)
        monitor.testSample(flags: pair, at: 8)
        monitor.testSample(flags: pair, at: 8.05)
        XCTAssertEqual(starts, 2)
    }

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
        monitor.testSample(flags: pair, at: 1.3)
        monitor.testSample(flags: pair, at: 1.35)
        monitor.testSample(flags: 0, at: 1.4)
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
        try? await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(monitor.diagnostics.heldModifiers, "Command + Option")
        flagSource.set(0)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(stops, 1)
        monitor.stop()
    }

    @MainActor
    func testShortcutSoundPlayerPreloadsCachesAndRespectsEnabledFlag() {
        var requested: [NSSound.Name] = []
        let disabled = ShortcutSoundPlayer(enabled: false, preload: true) { name in
            requested.append(name)
            return nil
        }
        XCTAssertTrue(requested.isEmpty)
        XCTAssertFalse(disabled.play(.press))

        let missing = ShortcutSoundPlayer(enabled: true, preload: true) { name in
            requested.append(name)
            return nil
        }
        XCTAssertEqual(
            requested,
            [NSSound.Name("Tink"), NSSound.Name("Pop"), NSSound.Name("Bottle")]
        )
        XCTAssertFalse(missing.play(.release))

        // Verify real built-in macOS system sounds resolve on this host.
        for cue in ShortcutSoundPlayer.Cue.allCases {
            if let name = cue.systemSoundName {
                XCTAssertNotNil(NSSound(named: name), "Missing system sound \(name)")
            }
        }
    }
}

private final class LockedFlagSource: @unchecked Sendable {
    private let lock = NSLock()
    private var flags: UInt64 = 0
    func set(_ next: UInt64) { lock.withLock { flags = next } }
    func get() -> UInt64 { lock.withLock { flags } }
}
