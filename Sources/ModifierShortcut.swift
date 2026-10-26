import AppKit
import CoreGraphics
import Foundation

enum ModifierHotkeyEvent: Equatable {
    case pressed // First observed exact chord; capture has not started.
    case down // Hold threshold crossed; start capture.
    case up
    case none
}

/// Generic (left- or right-hand) Command + Option, with no event tap,
/// global keyboard monitor or TCC permission dependency.
///
/// The initial press can interrupt an answer; only a sustained hold starts capture.
/// Using a monotonic clock makes press/release and sleep timing deterministic.
struct ModifierHotkeyLatch {
    private(set) var held = false
    private var requireNeutral = true
    private var requirePairBreak = false
    private var candidateSince: TimeInterval?

    static let command = CGEventFlags.maskCommand.rawValue
    static let option = CGEventFlags.maskAlternate.rawValue
    static let forbidden = CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
    static let holdThreshold: TimeInterval = 0.12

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
        let both = flags & (Self.command | Self.option) == (Self.command | Self.option)

        if requireNeutral {
            if !Self.isEitherHeld(flags) { requireNeutral = false }
            return .none
        }
        if requirePairBreak {
            if !both { requirePairBreak = false }
            return .none
        }

        if held {
            guard !exact else { return .none }
            held = false
            candidateSince = nil
            // Shift/Control joining an otherwise held chord must not restart
            // recording simply because that extra modifier was released.
            requirePairBreak = both
            return .up
        }

        guard exact else {
            candidateSince = nil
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
        let wasHeld = held
        held = false
        candidateSince = nil
        requirePairBreak = false
        requireNeutral = Self.isEitherHeld(currentFlags)
        return wasHeld
    }
}

enum ModifierHotkeyStatus: Equatable {
    case ready
    case unavailable

    var title: String {
        switch self {
        case .ready: "Command + Option active — no keyboard permission required"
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
/// The operating system maintains the flags state globally. No text, key
/// codes, mouse activity or user input contents are requested or recorded.
/// Polling uses a cancellable task rather than a default-mode Timer so it
/// continues to work while an AppKit menu is tracking.
@MainActor
final class ModifierHotkeyMonitor {
    private var pollingTask: Task<Void, Never>?
    private var latch = ModifierHotkeyLatch()
    private var sampleCount = 0
    private let readFlags: @Sendable () -> UInt64
    private let clock: @Sendable () -> TimeInterval
    private let onDown: @MainActor () -> Void
    private let onUp: @MainActor () -> Void
    private let onPress: @MainActor () -> Void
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
        onCancelled: @escaping @MainActor () -> Void,
        onStatus: @escaping @MainActor (ModifierHotkeyStatus) -> Void,
        onDiagnostics: @escaping @MainActor (ModifierHotkeyDiagnostics) -> Void = { _ in }
    ) {
        self.readFlags = readFlags
        self.clock = clock
        self.onDown = onDown
        self.onUp = onUp
        self.onPress = onPress
        self.onCancelled = onCancelled
        self.onStatus = onStatus
        self.onDiagnostics = onDiagnostics
    }

    func start() {
        stop()
        let initialFlags = readFlags()
        _ = latch.cancel(currentFlags: initialFlags)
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
        _ = latch.cancel(currentFlags: readFlags())
    }

    func stop() {
        let wasHeld = latch.cancel(currentFlags: readFlags())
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
        let next = latch.sample(flags: flags, at: clock())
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
            diagnostics.lastTransition = "Shortcut pressed; waiting for hold"
            onPress()
        case .down:
            diagnostics.recognizedChords += 1
            diagnostics.lastTransition = "Shortcut pressed"
            onDown()
        case .up:
            diagnostics.lastTransition = "Shortcut released"
            onUp()
        case .none: break
        }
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
        dispatch(latch.sample(flags: flags, at: time))
    }
    #endif
}
