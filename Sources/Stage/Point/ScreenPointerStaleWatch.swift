import AppKit
import Foundation

/// Dismisses an active on-screen pointer as soon as the user interacts with the screen
/// (click, scroll >= 24pt, app switch, Space change, display reconfiguration, or timeout).
@MainActor
final class ScreenPointerStaleWatch {
    enum Reason: String, Sendable {
        case click
        case scroll
        case appSwitch
        case spaceChange
        case displayChange
        case timeout
        case superseded
    }

    static let scrollThreshold: CGFloat = 24.0
    static let defaultTimeout: TimeInterval = 6.0

    private var eventMonitors: [Any] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var timeoutTask: Task<Void, Never>?
    private var scrolledDistance: CGFloat = 0
    private var hasFired = false
    private var onStale: ((Reason) -> Void)?
    /// Suppresses `.click` invalidation while a guided `wait_for(event: "click")` is armed.
    var suppressClicks = false

    func start(timeout: TimeInterval = ScreenPointerStaleWatch.defaultTimeout,
               onStale: @escaping @MainActor (Reason) -> Void) {
        stop()
        self.onStale = onStale
        self.hasFired = false
        self.scrolledDistance = 0

        let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: clickMask, handler: { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.suppressClicks else { return }
                self.fire(.click)
            }
        }) {
            eventMonitors.append(clickMonitor)
        }

        if let scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            let delta = (abs(event.scrollingDeltaX) + abs(event.scrollingDeltaY)) * scale
            Task { @MainActor in
                guard let self, !self.hasFired else { return }
                self.scrolledDistance += delta
                if self.scrolledDistance >= Self.scrollThreshold {
                    self.fire(.scroll)
                }
            }
        }) {
            eventMonitors.append(scrollMonitor)
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
            MainActor.assumeIsolated { self?.fire(.appSwitch) }
        })
        workspaceObservers.append(wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire(.spaceChange) }
        })

        appObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire(.displayChange) }
        })

        if timeout > 0 {
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                guard !Task.isCancelled else { return }
                self?.fire(.timeout)
            }
        }
    }

    func stop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors.removeAll()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()
        for obs in appObservers { NotificationCenter.default.removeObserver(obs) }
        appObservers.removeAll()
        onStale = nil
    }

    private func fire(_ reason: Reason) {
        guard !hasFired else { return }
        hasFired = true
        let handler = onStale
        stop()
        handler?(reason)
    }
}
