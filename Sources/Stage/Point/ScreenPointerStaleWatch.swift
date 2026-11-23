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

    nonisolated static let scrollThreshold: CGFloat = 24.0
    nonisolated static let defaultTimeout: TimeInterval = 6.0

    private var eventMonitors: [Any] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var timeoutTask: Task<Void, Never>?
    private var scrollOffset: CGSize = .zero
    private var hasFired = false
    private var onStale: ((Reason) -> Void)?
    private var onScrollProgress: ((CGSize) -> Void)?
    /// Suppresses `.click` invalidation while a guided `wait_for(event: "click")` is armed.
    var suppressClicks = false

    func start(timeout: TimeInterval = ScreenPointerStaleWatch.defaultTimeout,
               onScrollProgress: (@MainActor (CGSize) -> Void)? = nil,
               onStale: @escaping @MainActor (Reason) -> Void) {
        stop()
        self.onStale = onStale
        self.onScrollProgress = onScrollProgress
        self.hasFired = false
        self.scrollOffset = .zero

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
            let dx = event.scrollingDeltaX * scale
            let dy = event.scrollingDeltaY * scale
            Task { @MainActor in
                guard let self, !self.hasFired else { return }
                self.recordScrollDelta(dx: dx, dy: dy)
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
        onScrollProgress = nil
    }

    /// Accumulates signed scroll offset and fires `.scroll` once vector travel reaches `scrollThreshold`.
    func recordScrollDelta(dx: CGFloat, dy: CGFloat) {
        guard !hasFired else { return }
        scrollOffset.width += dx
        scrollOffset.height += dy
        onScrollProgress?(scrollOffset)
        if hypot(scrollOffset.width, scrollOffset.height) >= Self.scrollThreshold {
            fire(.scroll)
        }
    }

    private func fire(_ reason: Reason) {
        guard !hasFired else { return }
        hasFired = true
        let handler = onStale
        stop()
        handler?(reason)
    }
}
