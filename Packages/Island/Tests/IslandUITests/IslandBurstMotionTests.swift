import AppKit
import SwiftUI
import IslandCore
import XCTest
@testable import IslandUI

@MainActor
final class IslandBurstMotionTests: XCTestCase {
    func testEventBandRendersOnlyEyesOnTheLeftAndStatusBeforeTheIconOnTheRight() throws {
        let controller = IslandController(eventSource: BurstFixtureSource()) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }
        let cameraWidth: CGFloat = 184, width = IslandLayout.width
        func render() throws -> NSBitmapImageRep {
            let renderer = ImageRenderer(content: IslandTopBand(controller: controller, cameraWidth: cameraWidth, height: 32).background(.black))
            renderer.scale = 2
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        func ink(_ bitmap: NSBitmapImageRep, _ start: CGFloat, _ end: CGFloat) -> Int {
            var count = 0
            for x in Int(start * 2)..<Int(end * 2) {
                for y in 0..<bitmap.pixelsHigh where (bitmap.colorAt(x: x, y: y)?.redComponent ?? 0) > 0.4 { count += 1 }
            }
            return count
        }
        controller.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 1, phase: .listening, microphoneActive: true))))
        let listening = try render()
        XCTAssertGreaterThan(ink(listening, 16, 40), 0, "Listening keeps the eyes at the leading inset")
        XCTAssertGreaterThan(ink(listening, width - 36, width - 16), 0, "Live activity stays in the right slot")

        controller.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 2, phase: .completed))))
        let idle = try render()
        XCTAssertGreaterThan(ink(idle, 16, 40), 0, "An empty right slot must not shift the eyes inward")
        XCTAssertEqual(ink(idle, 44, width), 0)

        controller.dispatch(.agent(.notificationReceived(.init(id: "insert", interactionID: "turn", title: "Inserted",
            detail: "Inserted in the editor", severity: .completion, indicator: .symbol("arrow.down")))))
        let cue = try render()
        XCTAssertGreaterThan(ink(cue, 16, 40), 0, "A cue keeps the eyes at the leading inset")
        XCTAssertEqual(ink(cue, 44, (width + cameraWidth) / 2), 0, "No text or icon belongs beside the eyes or in the camera band")
        XCTAssertGreaterThan(ink(cue, (width + cameraWidth) / 2, width - 45), 0, "The right shoulder holds the status text")
        XCTAssertGreaterThan(ink(cue, width - 36, width - 16), 0, "The icon is at the outer edge")
    }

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
