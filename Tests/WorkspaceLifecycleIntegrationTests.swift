import AppKit
import XCTest
@testable import MacVoiceCompanion

/// Exercises the production notification observer against a private center.
/// Posting these events must never sleep, wake, or affect the real Mac session.
@MainActor
final class WorkspaceLifecycleIntegrationTests: XCTestCase {
    func testSleepWakeAndSessionDeactivationResetExactlyOncePerEvent() {
        let center = NotificationCenter()
        var resets = 0
        var wakeRearms = 0
        let monitor = WorkspaceLifecycleMonitor(center: center, onReset: {
            resets += 1
        }, onWake: {
            wakeRearms += 1
        })
        withExtendedLifetime(monitor) {
            center.post(name: NSWorkspace.willSleepNotification, object: nil)
            XCTAssertEqual(resets, 1)
            XCTAssertEqual(wakeRearms, 0)

            center.post(name: NSWorkspace.didWakeNotification, object: nil)
            XCTAssertEqual(resets, 2)
            XCTAssertEqual(wakeRearms, 1, "Only wake may rearm the shortcut")

            center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
            XCTAssertEqual(resets, 3)
            XCTAssertEqual(wakeRearms, 1)

            center.post(name: Notification.Name("unrelated-app-event"), object: nil)
            XCTAssertEqual(resets, 3)
            XCTAssertEqual(wakeRearms, 1)
        }
    }

    func testReleasedObserverDoesNotReceiveOldNotifications() {
        let center = NotificationCenter()
        var resets = 0
        do {
            let monitor = WorkspaceLifecycleMonitor(center: center, onReset: {
                resets += 1
            }, onWake: {})
            center.post(name: NSWorkspace.willSleepNotification, object: nil)
            XCTAssertEqual(resets, 1)
            withExtendedLifetime(monitor) {}
        }
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(resets, 1, "A disposed observer must not see notifications")
    }
}
