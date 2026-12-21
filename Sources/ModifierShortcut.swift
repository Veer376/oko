import AppKit
import CoreGraphics
import Foundation

enum ModifierHotkeyRelease: Equatable {
    case tap // Released within `tapLimit` of chord start.
    case hold // Held for `tapLimit` or longer.
}

enum ModifierHotkeyEvent: Equatable {
    case down // Start confirmation crossed; capture active while either key remains held.
    case up(ModifierHotkeyRelease) // Both Command and Option released; reports tap or hold.
    case invalidated // Extra modifier or non-modifier key cancels this capture without submitting.
    case none
}

/// Generic (left- or right-hand) Command + Option, with no event tap,
/// global keyboard monitor or TCC permission dependency.
///
/// Hold-to-talk, double-tap for hands-free and tap-to-stop on one chord: both Command and Option must be
/// held for `startConfirmation` to emit `.down`; once active, capture continues
/// as long as either key stays held and ends only when both are released,
/// reporting `.up(.tap)` if released within `tapLimit` of chord start or
/// `.up(.hold)` otherwise. An extra modifier or non-modifier key press during
/// the chord invalidates it.
///
/// A press that starts within `doubleTapWindow` of a tap's release sets `pressFollowsTap`.
/// Fingers are quick and uneven, so the first tap may be too brief to start anything alone,
/// and one key may stay down between the two:
///
///   both ▔▔▔▁▁▁▔▔▔   .down .up(.tap) .down .up(.tap)
///   both ▔▔▔▂▂▂▔▔▔   the same: together again before `tapLimit`
///   both ▔▁▁▁▔▔▔     .down .up(.tap), and that press follows a tap
///
/// They also add a tap: presses within `extraTapWindow` of a double tap set `pressIsExtraTap`.
///
/// Using a monotonic clock makes press/release and sleep timing deterministic.
struct ModifierHotkeyLatch {
    private(set) var held = false
    /// True for a press that began within `doubleTapWindow` of a tap's release.
    private(set) var pressFollowsTap = false
    /// True for a press so soon after a double tap that it belongs to it, not to what it started.
    private(set) var pressIsExtraTap = false
    private var doubleTapAt: TimeInterval?
    private var requireNeutral = true
    private var candidateSince: TimeInterval?
    private var pressedAt: TimeInterval?
    /// One key came up while the other stayed down.
    private var parted = false
    private var chordKeyDownCount: UInt32?
    private var lastTap: Tap?

    private struct Tap {
        let releasedAt: TimeInterval
        /// A key typed after the tap makes the next press a new one.
        let keyDownCount: UInt32
    }

    static let command = CGEventFlags.maskCommand.rawValue
    static let option = CGEventFlags.maskAlternate.rawValue
    static let forbidden = CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
    static let startConfirmation: TimeInterval = 0.04
    /// Right after a tap a second press is hardly in doubt: two readings of the keys confirm it.
    static let secondPressConfirmation: TimeInterval = 0.01
    static let tapLimit: TimeInterval = 0.25
    /// From a tap's release to the next press, for the two to count as a double tap.
    static let doubleTapWindow: TimeInterval = 0.4
    /// From a double tap's second press. Nobody has asked for anything and pressed again by then.
    static let extraTapWindow: TimeInterval = 1.5

    static func isExactChord(_ flags: UInt64) -> Bool {
        let pair = command | option
        return flags & pair == pair && flags & forbidden == 0
    }

    static func isEitherHeld(_ flags: UInt64) -> Bool {
        flags & (command | option) != 0
    }

    /// Samples the login session's aggregate modifier flags and session key-down counter.
    mutating func sample(flags: UInt64, at time: TimeInterval, keyDownCount: UInt32 = 0) -> ModifierHotkeyEvent {
        if requireNeutral {
            if !Self.isEitherHeld(flags) { requireNeutral = false }
            return .none
        }
        if held {
            if flags & Self.forbidden != 0 || (chordKeyDownCount != nil && keyDownCount != chordKeyDownCount) {
                held = false
                pressedAt = nil
                chordKeyDownCount = nil
                requireNeutral = Self.isEitherHeld(flags)
                lastTap = nil
                return .invalidated
            }
            let stillATap = pressedAt.map { time - $0 < Self.tapLimit } ?? false
            // A double tap is two taps; a tap that itself finished a double tap starts no third.
            let tap = stillATap && !pressFollowsTap ? Tap(releasedAt: time, keyDownCount: keyDownCount) : nil
            if !Self.isEitherHeld(flags) {
                lastTap = tap
                held = false
                pressedAt = nil
                chordKeyDownCount = nil
                return .up(stillATap ? .tap : .hold)
            }
            guard Self.isExactChord(flags) else { parted = true; return .none }
            guard parted else { return .none }
            parted = false
            // Together again: the second tap if the first press is still short, a finger that slipped if not.
            guard let tap else { return .none }
            lastTap = tap
            held = false
            pressedAt = nil
            candidateSince = time
            return .up(.tap)
        }
        if Self.isExactChord(flags) {
            guard let since = candidateSince else {
                candidateSince = time
                chordKeyDownCount = keyDownCount
                return .none
            }
            if chordKeyDownCount != nil && keyDownCount != chordKeyDownCount {
                candidateSince = nil
                chordKeyDownCount = nil
                requireNeutral = true
                lastTap = nil
                return .none
            }
            let followsTap = lastTap.map {
                since - $0.releasedAt <= Self.doubleTapWindow && $0.keyDownCount == keyDownCount
            } ?? false
            guard time - since >= (followsTap ? Self.secondPressConfirmation : Self.startConfirmation) else { return .none }
            candidateSince = nil
            pressedAt = since
            pressFollowsTap = followsTap
            pressIsExtraTap = doubleTapAt.map { since - $0 <= Self.extraTapWindow } ?? false
            if followsTap, !pressIsExtraTap { doubleTapAt = since }
            parted = false
            lastTap = nil
            held = true
            return .down
        }
        if candidateSince != nil {
            let untouched = keyDownCount == chordKeyDownCount && flags & Self.forbidden == 0
            lastTap = untouched ? Tap(releasedAt: time, keyDownCount: keyDownCount) : nil
            candidateSince = nil
            chordKeyDownCount = nil
            requireNeutral = Self.isEitherHeld(flags)
            return .none
        }
        if flags & (Self.command | Self.option) == (Self.command | Self.option) {
            requireNeutral = true
        }
        return .none
    }

    /// Gives up the press in progress. A tap that has ended still counts as the first of two:
    /// it may have stopped an answer, which cancels its own recording.
    @discardableResult
    mutating func cancel(currentFlags: UInt64) -> Bool {
        let wasHeld = held || candidateSince != nil
        if wasHeld { lastTap = nil }
        held = false
        candidateSince = nil
        pressedAt = nil
        pressFollowsTap = false
        pressIsExtraTap = false
        chordKeyDownCount = nil
        requireNeutral = Self.isEitherHeld(currentFlags)
        return wasHeld
    }
}

enum ModifierHotkeyStatus: Equatable {
    case ready
    case unavailable

    var title: String {
        switch self {
        case .ready: "Hold ⌘⌥ to talk · Double-tap ⌘⌥ to talk hands-free · Tap ⌘⌥ while working to stop — no keyboard permission required"
        case .unavailable: "Shortcut polling unavailable"
        }
    }
}

struct ModifierHotkeyDiagnostics: Equatable {
    var backend = "System modifier state"
    var samples = 0
    var recognizedChords = 0
    var lastTransition = "Waiting for Command + Option"
    var heldModifiers = "None"
    var lastEventAt: Date?

    var summary: String {
        "Modifiers: \(heldModifiers) · chords: \(recognizedChords) · polls: \(samples)"
    }
}

/// Polling avoids the authorization race that prevented NSEvent global and
/// CGEvent taps from ever delivering modifier events after a TCC prompt.
///
/// The operating system maintains the flags state and key-down counter globally.
/// No text, key codes, mouse activity or user input contents are requested or recorded.
///
/// The keys are read off the main actor, each reading with its time. A press starts the
/// microphone, which holds the main actor for about 0.1 s, just when the second press of a
/// double tap comes: the main actor may hear of a press late, but never misses one.
///
///   any thread, every 15 ms: flags, key count, time ─► stream ─► main actor: latch ─► callbacks
@MainActor
final class ModifierHotkeyMonitor {
    private struct Reading: Sendable {
        let flags: UInt64
        let keyDownCount: UInt32
        let time: TimeInterval
        let number: Int
    }

    private var pollingTask: Task<Void, Never>?
    private var latch = ModifierHotkeyLatch()
    private var latestFlags: UInt64 = 0
    private let readFlags: @Sendable () -> UInt64
    private let readKeyDownCount: @Sendable () -> UInt32
    private let clock: @Sendable () -> TimeInterval
    private let onDown: @MainActor () -> Void
    private let onDoubleTap: (@MainActor () -> Void)?
    private let onUp: @MainActor (ModifierHotkeyRelease) -> Void
    private let onInvalidated: @MainActor () -> Void
    private let onCancelled: @MainActor () -> Void
    private let onStatus: @MainActor (ModifierHotkeyStatus) -> Void
    private let onDiagnostics: @MainActor (ModifierHotkeyDiagnostics) -> Void

    private(set) var diagnostics = ModifierHotkeyDiagnostics() {
        didSet { if oldValue != diagnostics { onDiagnostics(diagnostics) } }
    }
    private(set) var status: ModifierHotkeyStatus = .unavailable {
        didSet { if oldValue != status { onStatus(status) } }
    }

    init(
        readFlags: @escaping @Sendable () -> UInt64 = {
            CGEventSource.flagsState(.combinedSessionState).rawValue
        },
        readKeyDownCount: @escaping @Sendable () -> UInt32 = {
            CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
        },
        clock: @escaping @Sendable () -> TimeInterval = {
            ProcessInfo.processInfo.systemUptime
        },
        onDown: @escaping @MainActor () -> Void,
        onDoubleTap: (@MainActor () -> Void)? = nil,
        onUp: @escaping @MainActor (ModifierHotkeyRelease) -> Void,
        onInvalidated: @escaping @MainActor () -> Void = {},
        onCancelled: @escaping @MainActor () -> Void,
        onStatus: @escaping @MainActor (ModifierHotkeyStatus) -> Void,
        onDiagnostics: @escaping @MainActor (ModifierHotkeyDiagnostics) -> Void = { _ in }
    ) {
        self.readFlags = readFlags
        self.readKeyDownCount = readKeyDownCount
        self.clock = clock
        self.onDown = onDown
        self.onDoubleTap = onDoubleTap
        self.onUp = onUp
        self.onInvalidated = onInvalidated
        self.onCancelled = onCancelled
        self.onStatus = onStatus
        self.onDiagnostics = onDiagnostics
    }

    func start() {
        stop()
        let initialFlags = readFlags()
        latestFlags = initialFlags
        _ = latch.cancel(currentFlags: initialFlags)
        diagnostics = ModifierHotkeyDiagnostics()
        status = .ready
        // Starts asynchronously; first sample establishes a neutral state.
        let readings = Self.readings(flags: readFlags, keyDownCount: readKeyDownCount, clock: clock)
        pollingTask = Task { [weak self] in
            for await reading in readings {
                guard let self else { return }
                self.receive(reading)
            }
        }
    }

    /// Ends when its reader stops. While neither key is down and nothing changes, only every
    /// 40th reading is sent, as a sign of life.
    private nonisolated static func readings(
        flags readFlags: @escaping @Sendable () -> UInt64,
        keyDownCount readKeyDownCount: @escaping @Sendable () -> UInt32,
        clock: @escaping @Sendable () -> TimeInterval
    ) -> AsyncStream<Reading> {
        AsyncStream { continuation in
            let polling = Task.detached(priority: .high) {
                var number = 0
                var sent: UInt64?
                while !Task.isCancelled {
                    let flags = readFlags()
                    number += 1
                    if flags != sent || ModifierHotkeyLatch.isEitherHeld(flags) || number.isMultiple(of: 40) {
                        continuation.yield(Reading(flags: flags, keyDownCount: readKeyDownCount(), time: clock(), number: number))
                        sent = flags
                    }
                    do { try await Task.sleep(for: .milliseconds(15), tolerance: .milliseconds(1)) }
                    catch { return }
                }
            }
            continuation.onTermination = { _ in polling.cancel() }
        }
    }

    /// Recheck without interrupting a recording or restarting the listener.
    func refreshAuthorization() {
        if status != .ready || pollingTask == nil { start() }
    }

    /// Whether the press in progress is one tap too many after a double tap.
    var pressIsExtraTap: Bool { latch.pressIsExtraTap }

    func resetHeldState() {
        _ = latch.cancel(currentFlags: latestFlags)
    }

    func stop() {
        let wasHeld = latch.cancel(currentFlags: readFlags())
        pollingTask?.cancel()
        pollingTask = nil
        status = .unavailable
        if wasHeld { onCancelled() }
    }

    private func receive(_ reading: Reading) {
        if reading.number.isMultiple(of: 40) { diagnostics.samples = reading.number }
        let next = sample(flags: reading.flags, at: reading.time, keyDownCount: reading.keyDownCount)
        let label = Self.describe(flags: reading.flags)
        if diagnostics.heldModifiers != label || next != .none {
            diagnostics.heldModifiers = label
            diagnostics.lastEventAt = Date()
        }
        dispatch(next)
    }

    private func dispatch(_ next: ModifierHotkeyEvent) {
        switch next {
        case .down:
            diagnostics.recognizedChords += 1
            diagnostics.lastTransition = latch.pressFollowsTap ? "Command + Option double-tapped" : "Command + Option held"
            if latch.pressFollowsTap, let onDoubleTap { onDoubleTap() } else { onDown() }
        case .up(let release):
            diagnostics.lastTransition = release == .tap ? "Command + Option tapped" : "Command + Option released"
            onUp(release)
        case .invalidated:
            diagnostics.lastTransition = "Command + Option cancelled by another key"
            onInvalidated()
        case .none: break
        }
    }

    private func sample(flags: UInt64, at time: TimeInterval, keyDownCount: UInt32) -> ModifierHotkeyEvent {
        latestFlags = flags
        return latch.sample(flags: flags, at: time, keyDownCount: keyDownCount)
    }

    private static func describe(flags: UInt64) -> String {
        var held = [String]()
        if flags & ModifierHotkeyLatch.command != 0 { held.append("Command") }
        if flags & ModifierHotkeyLatch.option != 0 { held.append("Option") }
        if flags & CGEventFlags.maskShift.rawValue != 0 { held.append("Shift") }
        if flags & CGEventFlags.maskControl.rawValue != 0 { held.append("Control") }
        return held.isEmpty ? "None" : held.joined(separator: " + ")
    }

    #if DEBUG
    /// End-to-end monitor→latch→callback simulation, no real keyboard input.
    func testSample(flags: UInt64, at time: TimeInterval, keyDownCount: UInt32 = 0) {
        dispatch(sample(flags: flags, at: time, keyDownCount: keyDownCount))
    }
    #endif
}
