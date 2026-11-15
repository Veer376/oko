import AppKit
import SwiftUI
import IslandCore
import XCTest
@testable import IslandUI

/// Opt-in native window lifecycle regression.
@MainActor
final class IslandBurstMotionTests: XCTestCase {
    func testPreparationHostRetainsOpeningFade() async throws {
        guard ProcessInfo.processInfo.environment["OKO_RUN_NATIVE_UI_TESTS"] == "1" else {
            throw XCTSkip("Run scripts/test-integration.sh native-ui for visible window lifecycle checks")
        }
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let existing = Set(NSApplication.shared.windows.map(\.windowNumber))
        let controller = IslandController(eventSource: BurstFixtureSource()) { _ in }
        controller.start(observeDesktop: false)
        controller.dispatch(.interaction(.displayChanged(.physicalNotch)))
        controller.dispatch(.agent(.snapshotChanged(.init(id: "startup", revision: 1, phase: .preparingMicrophone))))
        let surface = NotchSurface(controller: controller)
        defer { surface.stop(); controller.stop() }
        await surface.display(controller.state, on: screen)
        let window = try XCTUnwrap(NSApplication.shared.windows.first { !existing.contains($0.windowNumber) && $0.isVisible })
        XCTAssertLessThan(window.alphaValue, 1)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(window.alphaValue, 1, accuracy: 0.01)
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertEqual(controller.state.liveActivity?.kind, .preparingMicrophone)
    }
}

private struct BurstFixtureSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
}
