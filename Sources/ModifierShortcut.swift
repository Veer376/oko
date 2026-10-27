import AppKit
import CoreGraphics
import Foundation

enum ModifierHotkeyEvent: Equatable {
    case pressed // Begin provisional capture immediately.
    case down // Hold threshold crossed; release will submit.
    case tapped // Short release latches capture on.
    case up // Hold release submits.
    case invalidated // Extra modifier cancels this capture without submitting.
    case stop // Control + Option cancels the whole interaction.
    case none
}

/// Generic (left- or right-hand) Command + Option, with no event tap,
/// global keyboard monitor or TCC permission dependency.
///
/// A short chord toggles listening; a sustained chord retains hold-to-talk.
/// Using a monotonic clock makes press/release and sleep timing deterministic.
struct ModifierHotkeyLatch {
    private(set) var held = false
    private var requireNeutral = true
    private var candidateSince: TimeInterval?

    static let command = CGEventFlags.maskCommand.rawValue
    static let option = CGEventFlags.maskAlternate.rawValue
    static let forbidden = CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
    static let holdThreshold: TimeInterval = 0.25

    static func isExactChord(_ flags: UInt64) -> Bool {
        let pair = command | option
        return flags & pair == pair && flags & forbidden == 0
    }

    static func isEitherHeld(_ flags: UInt64) -> Bool {
        flags & (command | option) != 0
    }

    /// Samples the login session's aggregate modifier flags, not keystrokes.
    mutating func sample(flags: UInt64, at time: TimeInterval) -> ModifierHotkeyEvent {
        let exact = Self.isExactChord(flags)
        if requireNeutral {
            if !Self.isEitherHeld(flags) { requireNeutral = false }
            return .none
        }
        if !exact, held || candidateSince != nil {
            let wasHold = held || time - (candidateSince ?? time) >= Self.holdThreshold
            held = false
            candidateSince = nil
            requireNeutral = Self.isEitherHeld(flags)
            if flags & Self.forbidden != 0 { return .invalidated }
            return wasHold ? .up : .tapped
        }
        if held { return .none }
        guard exact else {
            if flags & (Self.command | Self.option) == (Self.command | Self.option) {
                requireNeutral = true
            }
            return .none
        }
        guard let since = candidateSince else {
            candidateSince = time
            return .pressed
        }
        guard time - since >= Self.holdThreshold else { return .none }
        candidateSince = nil
        held = true
        return .down
    }

    @discardableResult
    mutating func cancel(currentFlags: UInt64) -> Bool {
        let wasHeld = held || candidateSince != nil
        held = false
        candidateSince = nil
        requireNeutral = Self.isEitherHeld(currentFlags)
        return wasHeld
    }
}

/// Separate press latch for the Stop chord, sampled by the same polling owner.
/// Neither startup-held keys nor dropping another modifier can retrigger a stop.
private struct StopModifierLatch {
    private var requiresNeutral = true
    private var fired = false
    private let pair = CGEventFlags.maskControl.rawValue | CGEventFlags.maskAlternate.rawValue
    mutating func sample(flags: UInt64) -> Bool {
        if requiresNeutral || fired {
            if flags & pair == 0 { requiresNeutral = false; fired = false }
            return false
        }
        guard flags & pair == pair,
              flags & (CGEventFlags.maskCommand.rawValue | CGEventFlags.maskShift.rawValue) == 0 else { return false }
        fired = true
        return true
    }
    mutating func reset(flags: UInt64) { requiresNeutral = flags & pair != 0; fired = false }
}

enum ModifierHotkeyStatus: Equatable {
    case ready
    case unavailable

    var title: String {
        switch self {
        case .ready: "Talk ⌘⌥ · Stop ⌃⌥ — no keyboard permission required"
        case .unavailable: "Shortcut polling unavailable"
        }
    }
}

struct ModifierHotkeyDiagnostics: Equatable {
    var backend = "System modifier state"
    var samples = 0
    var recognizedChords = 0
    var recognizedStops = 0
    var lastTransition = "Waiting for Command + Option"
    var heldModifiers = "None"
    var lastEventAt: Date?

    var summary: String {
        "Modifiers: \(heldModifiers) · talk: \(recognizedChords) · stop: \(recognizedStops) · polls: \(samples)"
    }
}

/// Polling avoids the authorization race that prevented NSEvent global and
/// CGEvent taps from ever delivering modifier events after a TCC prompt.
///
/// The operating system maintains the flags state globally. No text, key
/// codes, mouse activity or user input contents are requested or recorded.
/// Polling uses a cancellable task rather than a default-mode Timer so it
/// continues to work while an AppKit menu is tracking.
@MainActor
final class ModifierHotkeyMonitor {
    private var pollingTask: Task<Void, Never>?
    private var latch = ModifierHotkeyLatch()
    private var stopLatch = StopModifierLatch()
    private var sampleCount = 0
    private var latestFlags: UInt64 = 0
    private let readFlags: @Sendable () -> UInt64
    private let clock: @Sendable () -> TimeInterval
    private let onDown: @MainActor () -> Void
    private let onUp: @MainActor () -> Void
    private let onPress: @MainActor () -> Void
    private let onTap: @MainActor () -> Void
    private let onInvalidated: @MainActor () -> Void
    private let onStop: @MainActor () -> Void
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
        clock: @escaping @Sendable () -> TimeInterval = {
            ProcessInfo.processInfo.systemUptime
        },
        onDown: @escaping @MainActor () -> Void,
        onUp: @escaping @MainActor () -> Void,
        onPress: @escaping @MainActor () -> Void = {},
        onTap: @escaping @MainActor () -> Void = {},
        onInvalidated: @escaping @MainActor () -> Void = {},
        onStop: @escaping @MainActor () -> Void = {},
        onCancelled: @escaping @MainActor () -> Void,
        onStatus: @escaping @MainActor (ModifierHotkeyStatus) -> Void,
        onDiagnostics: @escaping @MainActor (ModifierHotkeyDiagnostics) -> Void = { _ in }
    ) {
        self.readFlags = readFlags
        self.clock = clock
        self.onDown = onDown
        self.onUp = onUp
        self.onPress = onPress
        self.onTap = onTap
        self.onInvalidated = onInvalidated
        self.onStop = onStop
        self.onCancelled = onCancelled
        self.onStatus = onStatus
        self.onDiagnostics = onDiagnostics
    }

    func start() {
        stop()
        let initialFlags = readFlags()
        latestFlags = initialFlags
        _ = latch.cancel(currentFlags: initialFlags)
        stopLatch.reset(flags: initialFlags)
        sampleCount = 0
        diagnostics = ModifierHotkeyDiagnostics()
        status = .ready
        // Starts asynchronously; first sample establishes a neutral state.
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.poll()
                do { try await Task.sleep(for: .milliseconds(25)) }
                catch { return }
            }
        }
    }

    /// Recheck without interrupting a recording or restarting the listener.
    func refreshAuthorization() {
        if status != .ready || pollingTask == nil { start() }
    }

    func resetHeldState() {
        _ = latch.cancel(currentFlags: latestFlags)
    }

    func stop() {
        let wasHeld = latch.cancel(currentFlags: readFlags())
        stopLatch.reset(flags: readFlags())
        pollingTask?.cancel()
        pollingTask = nil
        status = .unavailable
        if wasHeld { onCancelled() }
    }

    private func poll() {
        let flags = readFlags()
        sampleCount += 1
        if sampleCount.isMultiple(of: 40) {
            diagnostics.samples = sampleCount
        }
        let next = sample(flags: flags, at: clock())
        let label = Self.describe(flags: flags)
        if diagnostics.heldModifiers != label || next != .none {
            diagnostics.heldModifiers = label
            diagnostics.lastEventAt = Date()
        }
        dispatch(next)
    }

    private func dispatch(_ next: ModifierHotkeyEvent) {
        switch next {
        case .pressed:
            diagnostics.recognizedChords += 1
            diagnostics.lastTransition = "Talk pressed; tap or hold"
            onPress()
        case .down:
            diagnostics.lastTransition = "Hold-to-talk recognized"
            onDown()
        case .up:
            diagnostics.lastTransition = "Shortcut released"
            onUp()
        case .tapped:
            diagnostics.lastTransition = "Tap released; toggle listening"
            onTap()
        case .invalidated:
            diagnostics.lastTransition = "Talk chord cancelled by extra modifier"
            onInvalidated()
        case .stop:
            diagnostics.recognizedStops += 1
            diagnostics.lastTransition = "Control + Option: Stop"
            onStop()
        case .none: break
        }
    }

    private func sample(flags: UInt64, at time: TimeInterval) -> ModifierHotkeyEvent {
        latestFlags = flags
        if stopLatch.sample(flags: flags) {
            _ = latch.cancel(currentFlags: flags)
            return .stop
        }
        return latch.sample(flags: flags, at: time)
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
    func testSample(flags: UInt64, at time: TimeInterval) {
        dispatch(sample(flags: flags, at: time))
    }
    #endif
}
