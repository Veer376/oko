import AppKit
import ApplicationServices
import CoreGraphics

/// Physical left/right key location deliberately does not matter.
/// NSEvent's generic modifiers handle either Command and either Option.
enum ModifierHotkeyEvent: Equatable {
    case down
    case up
    case none
}

struct ModifierHotkeyLatch {
    private(set) var held = false
    private var mustReleaseFirst = false

    private static let command = CGEventFlags.maskCommand.rawValue
    private static let option = CGEventFlags.maskAlternate.rawValue
    private static let forbidden = CGEventFlags.maskShift.rawValue
        | CGEventFlags.maskControl.rawValue
        | CGEventFlags.maskSecondaryFn.rawValue

    static func isExactChord(_ flags: UInt64) -> Bool {
        let pair = command | option
        return flags & pair == pair && flags & forbidden == 0
    }

    static func isEitherHeld(_ flags: UInt64) -> Bool {
        flags & (command | option) != 0
    }

    static func isChordModifier(_ keyCode: UInt16) -> Bool {
        // Carbon HIToolbox: left/right Command 55/54, Option 58/61.
        [54, 55, 58, 61].contains(keyCode)
    }

    mutating func observe(keyCode: UInt16, flags: UInt64) -> ModifierHotkeyEvent {
        if mustReleaseFirst {
            if !Self.isEitherHeld(flags) { mustReleaseFirst = false }
            return .none
        }
        let active = Self.isExactChord(flags)
        if held {
            guard !active else { return .none }
            held = false
            return .up
        }
        guard active, Self.isChordModifier(keyCode) else { return .none }
        held = true
        return .down
    }

    mutating func recover(currentFlags: UInt64) -> ModifierHotkeyEvent {
        guard held, !Self.isExactChord(currentFlags) else { return .none }
        return cancel(currentFlags: currentFlags) ? .up : .none
    }

    @discardableResult
    mutating func cancel(currentFlags: UInt64) -> Bool {
        let previous = held
        held = false
        mustReleaseFirst = Self.isEitherHeld(currentFlags)
        return previous
    }
}

enum ModifierHotkeyStatus: Equatable {
    case ready
    case accessibilityNeeded
    case unavailable

    var title: String {
        switch self {
        case .ready: "Command + Option monitor ready"
        case .accessibilityNeeded: "Allow Accessibility to use global shortcut"
        case .unavailable: "Shortcut monitor unavailable — retry"
        }
    }
}

/// AppKit global/local monitors observe only modifier state changes; unlike
/// CGEvent taps they don't require Input Monitoring and cannot intercept keys.
/// Apple's global keyboard-event monitor requires Accessibility trust.
@MainActor
final class ModifierHotkeyMonitor {
    private var globalToken: Any?
    private var localToken: Any?
    private var latch = ModifierHotkeyLatch()
    private var watchdog: Task<Void, Never>?
    private let onDown: @MainActor () -> Void
    private let onUp: @MainActor () -> Void
    private let onCancelled: @MainActor () -> Void
    private let onStatus: @MainActor (ModifierHotkeyStatus) -> Void

    private(set) var status: ModifierHotkeyStatus = .unavailable {
        didSet { onStatus(status) }
    }

    init(
        onDown: @escaping @MainActor () -> Void,
        onUp: @escaping @MainActor () -> Void,
        onCancelled: @escaping @MainActor () -> Void,
        onStatus: @escaping @MainActor (ModifierHotkeyStatus) -> Void
    ) {
        self.onDown = onDown
        self.onUp = onUp
        self.onCancelled = onCancelled
        self.onStatus = onStatus
    }

    func start() {
        stop()
        guard AXIsProcessTrusted() else {
            status = .accessibilityNeeded
            return
        }
        globalToken = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let keyCode = event.keyCode
            let flags = UInt64(event.modifierFlags.rawValue)
            // Main queue preserves rapid modifier event ordering.
            DispatchQueue.main.async { [weak self] in
                self?.observe(keyCode: keyCode, flags: flags)
            }
        }
        localToken = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let keyCode = event.keyCode
            let flags = UInt64(event.modifierFlags.rawValue)
            DispatchQueue.main.async { [weak self] in
                self?.observe(keyCode: keyCode, flags: flags)
            }
            return event
        }
        status = globalToken == nil || localToken == nil ? .unavailable : .ready
        if status == .unavailable { stop() }
    }

    /// No permissions are requested during app launch. User presses the
    /// menu button to open the standard macOS Accessibility authorization.
    func requestAccessibility() {
        let options: CFDictionary = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { start() }
    }

    func resetHeldState() {
        watchdog?.cancel()
        watchdog = nil
        latch.cancel(currentFlags: CGEventSource.flagsState(.combinedSessionState).rawValue)
    }

    func stop() {
        let wasHeld = latch.held
        resetHeldState()
        if let globalToken { NSEvent.removeMonitor(globalToken) }
        if let localToken { NSEvent.removeMonitor(localToken) }
        globalToken = nil
        localToken = nil
        if wasHeld { onCancelled() }
    }

    private func observe(keyCode: UInt16, flags: UInt64) {
        guard status == .ready else { return }
        switch latch.observe(keyCode: keyCode, flags: flags) {
        case .down:
            onDown()
            startWatchdog()
        case .up:
            watchdog?.cancel()
            watchdog = nil
            onUp()
        case .none: break
        }
    }

    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, latch.held else { return }
                if latch.recover(currentFlags: CGEventSource.flagsState(.combinedSessionState).rawValue) == .up {
                    onUp()
                    return
                }
            }
        }
    }
}
