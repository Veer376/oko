import AppKit
import Combine
import KeyboardShortcuts

/// The only owner of the hotkey interaction lifecycle.
@MainActor
final class AppCoordinator: NSObject, ObservableObject {
    @Published private(set) var phase: InteractionState.Phase = .hidden
    @Published private(set) var lastEvent = "Waiting for a shortcut"

    private var machine = InteractionState()
    private let pill = PillPanelController()
    private var completionTask: Task<Void, Never>?
    private var holdSafetyTask: Task<Void, Never>?

    override init() {
        super.init()
        KeyboardShortcuts.onKeyDown(for: .pushToTalk) { [weak self] in
            self?.keyDown()
        }
        KeyboardShortcuts.onKeyUp(for: .pushToTalk) { [weak self] in
            self?.keyUp()
        }
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.didWakeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    func keyDown() {
        guard let token = machine.press() else { return }
        completionTask?.cancel()
        holdSafetyTask?.cancel()
        phase = machine.phase
        lastEvent = "Shortcut pressed"
        pill.show(phase)

        // If macOS/another app swallows the release, never leave the pill stuck forever.
        holdSafetyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            self?.cancelTimedOutPress(token)
        }
    }

    func keyUp() {
        guard let token = machine.release() else { return }
        holdSafetyTask?.cancel()
        phase = machine.phase
        lastEvent = "Shortcut released successfully"
        pill.show(phase)

        completionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self?.finish(token)
        }
    }

    /// Allows verifying the overlay without capturing any real keyboard events.
    func preview() {
        keyDown()
        keyUp()
    }

    func reset() {
        completionTask?.cancel()
        holdSafetyTask?.cancel()
        machine.cancel()
        phase = machine.phase
        pill.hide()
        lastEvent = "Reset — ready for shortcut"
    }

    private func finish(_ token: UInt64) {
        guard machine.finish(expected: token) else { return }
        phase = machine.phase
        pill.hide()
    }

    private func cancelTimedOutPress(_ token: UInt64) {
        guard machine.phase == .held, machine.cancel(expected: token) else { return }
        phase = machine.phase
        pill.hide()
        lastEvent = "Release not received; reset after 20 seconds"
    }

    @objc private func resetAfterSleep() {
        reset()
    }
}
