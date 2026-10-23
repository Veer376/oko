import AppKit
import MVCIslandCore
import XCTest
@testable import MVCIslandUI

final class IslandHoverRegionTests: XCTestCase {
    func testWiderBurstKeepsAContinuousApproachIntoTheNarrowerHoverCard() {
        let burst = CGRect(x: 400, y: 968, width: 500, height: 32)
        let card = CGRect(x: 450, y: 800, width: 400, height: 200)
        let outerWing = CGPoint(x: 420, y: 984)
        XCTAssertFalse(IslandHoverRegion.contains(outerWing, visibleFrame: card, expanded: true))
        XCTAssertTrue(IslandHoverRegion.contains(outerWing, visibleFrame: card, expanded: true, approachFrame: burst))
        XCTAssertTrue(IslandHoverRegion.contains(CGPoint(x: 440, y: 950), visibleFrame: card, expanded: true, approachFrame: burst))
        XCTAssertFalse(IslandHoverRegion.contains(CGPoint(x: 380, y: 960), visibleFrame: card, expanded: true, approachFrame: burst))
    }
    func testMeasuredRegionAndApproachCorridorUseRealDisplayCoordinates() {
        let frame = CGRect(x: -800, y: 850, width: 390, height: 200)
        XCTAssertTrue(IslandHoverRegion.contains(CGPoint(x: -805, y: 900), visibleFrame: frame, expanded: true))
        XCTAssertFalse(IslandHoverRegion.contains(CGPoint(x: -805, y: 900), visibleFrame: frame, expanded: false))
        XCTAssertFalse(IslandHoverRegion.contains(CGPoint(x: -820, y: 900), visibleFrame: frame, expanded: true))
        XCTAssertFalse(IslandHoverRegion.contains(.zero, visibleFrame: nil, expanded: true))
    }
}

@MainActor
final class IslandNativeLifecycleTests: XCTestCase {
    func testReadingExpansionSurvivesStreamingAndResetsForNewInteraction() {
        let controller = MVCIslandController(eventSource: IdleIslandSource()) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }
        controller.dispatch(.agent(.snapshotChanged(.init(id: "first", revision: 1, phase: .working, responseText: "Initial"))))
        controller.setReadingExpanded(true)
        controller.dispatch(.agent(.snapshotChanged(.init(id: "first", revision: 2, phase: .working, responseText: "Initial response grows"))))
        XCTAssertTrue(controller.readingExpanded)
        controller.dispatch(.agent(.snapshotChanged(.init(id: "second", revision: 3))))
        XCTAssertFalse(controller.readingExpanded)
        XCTAssertGreaterThanOrEqual(controller.readingHeight, 82)
    }
    func testBurstRetainsItsOwnMeaningAcrossLiveUpdatesAndPreemption() async throws {
        let motion = CompactWingAnimationState()
        var state = IslandViewState(displayKind: .physicalNotch)
        state.presentation = .attention
        state.snapshot = .init(id: "request", revision: 1, phase: .speaking)
        state.attention = .init(id: "audio-failure", interactionID: "request", title: "Couldn’t speak",
                                detail: "Read answer", severity: .failure)
        motion.update(from: state)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(motion.expanded)
        state.snapshot = .init(id: "request", revision: 2, phase: .completed)
        motion.update(from: state)
        XCTAssertEqual(motion.title, "Couldn’t speak")
        XCTAssertEqual(motion.severity, .failure, "Live completion cannot turn an audio error into success")
        state.attention = .init(id: "connection-failure", interactionID: "request", title: "Couldn’t connect",
                                detail: "Local proxy offline", severity: .failure)
        motion.update(from: state)
        XCTAssertTrue(motion.expanded, "Replacing attention must not restart the wing reveal")
        XCTAssertEqual(motion.title, "Couldn’t connect")
        XCTAssertEqual(motion.detail, "Local proxy offline")
        motion.stop()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(motion.expanded)
    }

    func testNotchlessTeardownReleasesTheHostedController() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        var controller: MVCIslandController? = MVCIslandController(eventSource: IdleIslandSource()) { _ in }
        weak var retiredController = controller
        var surface: FloatingEventSurface? = FloatingEventSurface(controller: controller!)
        surface?.display(.compact, on: screen)
        XCTAssertNotNil(surface?.visibleFrame)
        surface?.dismiss(); surface = nil; controller = nil
        for _ in 0..<4 { await Task.yield() }
        XCTAssertNil(retiredController, "A retired native panel cannot retain the activity controller")
    }
}
private struct IdleIslandSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
}
