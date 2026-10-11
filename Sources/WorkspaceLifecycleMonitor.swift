import AppKit

/// Owns the system session notifications separately from the application state.
/// The same callbacks can be exercised with an isolated NotificationCenter in tests;
/// tests never post fake sleep or wake events to the real NSWorkspace center.
@MainActor
final class WorkspaceLifecycleMonitor: NSObject {
    private let center: NotificationCenter
    private let onReset: @MainActor () -> Void
    private let onWake: @MainActor () -> Void

    init(
        center: NotificationCenter = NSWorkspace.shared.notificationCenter,
        onReset: @escaping @MainActor () -> Void,
        onWake: @escaping @MainActor () -> Void
    ) {
        self.center = center
        self.onReset = onReset
        self.onWake = onWake
        super.init()
        for name in [NSWorkspace.willSleepNotification,
                     NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(handleNotification(_:)), name: name, object: nil)
        }
    }

    @objc private func handleNotification(_ notification: Notification) {
        onReset()
        if notification.name == NSWorkspace.didWakeNotification { onWake() }
    }

    deinit { center.removeObserver(self) }
}
