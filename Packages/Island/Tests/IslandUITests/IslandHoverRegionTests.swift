import AppKit
import IslandCore
import XCTest
@testable import IslandUI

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
    func testReadingHeightSurvivesNewTurnUntilInactiveExit() {
        let controller = IslandController(eventSource: IdleIslandSource()) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }
        controller.dispatch(.agent(.snapshotChanged(.init(id: "first", revision: 1, phase: .working, conversationID: "chat"))))
        controller.measureReader(210)
        controller.dispatch(.agent(.snapshotChanged(.init(id: "second", revision: 2, phase: .listening, conversationID: "chat"))))
        controller.measureReader(80)
        XCTAssertEqual(controller.readerViewportHeight, 210)
        controller.dispatch(.agent(.snapshotChanged(.init(id: "second", revision: 3, phase: .completed, conversationID: "chat"))))
        XCTAssertEqual(controller.readerViewportHeight, IslandLayout.minimumReaderHeight)
    }
    func testCapturePreparationStagesColdHostAndKeepsGeometryWhenReady() async throws {
        let motion = CompactWingAnimationState()
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(id: "capture", revision: 1, phase: .preparingMicrophone)
        motion.update(from: state, deferInitialReveal: true)
        XCTAssertFalse(motion.expanded)
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertTrue(motion.expanded)
        XCTAssertEqual(motion.activity?.kind, .preparingMicrophone)
        let width = motion.shoulderWidth
        state.snapshot = .init(id: "capture", revision: 2, phase: .listening, microphoneActive: true)
        motion.update(from: state)
        XCTAssertTrue(motion.expanded)
        XCTAssertEqual(motion.shoulderWidth, width)
        XCTAssertEqual(motion.activity?.kind, .listening)
        motion.stop()
        XCTAssertFalse(motion.expanded)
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

    func testPendingCompactRevealCannotReturnAfterHoverExpansionOrStop() async throws {
        let motion = CompactWingAnimationState()
        var state = IslandViewState(displayKind: .physicalNotch)
        state.presentation = .compact
        state.snapshot = .init(id: "capture", revision: 1, phase: .working)
        motion.update(from: state)
        state.presentation = .details
        motion.update(from: state)
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertFalse(motion.expanded)
        state.presentation = .compact
        motion.update(from: state)
        motion.stop()
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertFalse(motion.expanded)
    }

    func testCompactCueExpiryRetainsContentAndCanBeInterruptedByNextCue() {
        let motion = CompactWingAnimationState()
        var visibility: [Bool] = []
        motion.expansionChanged = { visibility.append($0) }
        var state = IslandViewState(displayKind: .physicalNotch)
        state.presentation = .compact
        state.snapshot = .init(id: "capture", revision: 1, phase: .listening, microphoneActive: true)
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertEqual(visibility, [true])
        let outgoing = motion.content

        state.snapshot = .init(id: "capture", revision: 2, phase: .transcribing)
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertEqual(visibility, [true, false])
        XCTAssertEqual(motion.content, outgoing, "Closing must retain its content while the persistent native host narrows")

        state.snapshot = .init(id: "capture", revision: 3, phase: .speaking)
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertEqual(visibility, [true, false, true], "A new cue must immediately reverse a closing transition")
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertEqual(visibility.count, 3, "The dispatch/render update pair cannot restart an unchanged reveal")
        motion.stop()
    }

    func testCompactShouldersFitTheStatusAndIconWithoutWideningForContext() {
        let access = IslandHeaderCue(id: "access", title: "Access", detail: String(repeating: "Long path ", count: 20),
                                     indicator: .symbol("lock.shield"), requiresAttention: true)
        let voice = IslandHeaderCue(id: "voice", title: "Voice unavailable", indicator: .symbol("mic.slash"), severity: .failure)
        XCTAssertEqual(CompactWingMotion.shoulderWidth(for: access), 84)
        XCTAssertGreaterThan(CompactWingMotion.shoulderWidth(for: voice), CompactWingMotion.shoulderWidth(for: access))
        let long = IslandHeaderCue(id: "failure", title: String(repeating: "Long failure ", count: 20),
                                  detail: String(repeating: "Long factual detail ", count: 20),
                                  indicator: .symbol("exclamationmark.circle"), severity: .failure)
        XCTAssertEqual(CompactWingMotion.shoulderWidth(for: long), 148)
    }

    func testMissingDestinationDoesNotBorrowTheIconOfAnUnrelatedProcess() async {
        let indicator = IslandCueIndicator.application(bundleID: "dev.oko.\(UUID().uuidString)",
            processID: ProcessInfo.processInfo.processIdentifier, launchedAt: "")
        let icon = await IslandApplicationIcons.image(for: indicator)
        XCTAssertNil(icon)
        XCTAssertEqual(indicator.fallbackSymbol, "arrow.down")
    }

    func testRepeatedSnapshotCannotBypassFirstHostStartingFrame() async throws {
        let motion = CompactWingAnimationState()
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(id: "turn", revision: 1, phase: .working)
        motion.update(from: state, deferInitialReveal: true)
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertFalse(motion.expanded, "Creating the native host cannot cancel its pending first rendered frame")
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertTrue(motion.expanded)
        motion.stop()
    }

    func testLiveToolReplacementKeepsShoulderWidthAndDoesNotRestartReveal() {
        let motion = CompactWingAnimationState()
        var visibility: [Bool] = []
        motion.expansionChanged = { visibility.append($0) }
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(id: "turn", revision: 1, phase: .working,
            work: [.init(id: "command", title: "Running command", symbol: "terminal")])
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertEqual(motion.shoulderWidth, CompactWingMotion.liveWidth)
        XCTAssertEqual(motion.activity?.symbol, "terminal")
        state.snapshot = .init(id: "turn", revision: 2, phase: .working,
            work: [.init(id: "search", title: "Searching the web", symbol: "magnifyingglass")])
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertEqual(motion.shoulderWidth, CompactWingMotion.liveWidth)
        XCTAssertEqual(motion.activity?.symbol, "magnifyingglass")
        XCTAssertNil(motion.cue)
        XCTAssertEqual(visibility, [true], "Tool changes replace only the right glyph, without shell collapse/reveal")
        motion.stop()
    }

    func testBurstExpiryRestoresLatestLiveActivityWithoutHidingTheWings() {
        let motion = CompactWingAnimationState()
        var visibility: [Bool] = []
        motion.expansionChanged = { visibility.append($0) }
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(id: "turn", revision: 1, phase: .working)
        motion.update(from: state, deferInitialReveal: false)
        state.attention = .init(id: "notice", interactionID: "turn", title: "Access requested",
            detail: "Safari", severity: .progress, requiresAttention: true)
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertNotNil(motion.cue)
        XCTAssertGreaterThan(motion.shoulderWidth, CompactWingMotion.liveWidth)
        state.snapshot = .init(id: "turn", revision: 2, phase: .working,
            work: [.init(id: "search", title: "Searching", symbol: "magnifyingglass")])
        motion.update(from: state, deferInitialReveal: false)
        state.attention = nil
        motion.update(from: state, deferInitialReveal: false)
        XCTAssertNil(motion.cue)
        XCTAssertEqual(motion.activity?.symbol, "magnifyingglass")
        XCTAssertEqual(motion.shoulderWidth, CompactWingMotion.liveWidth)
        XCTAssertEqual(visibility, [true], "Expiry narrows to current live activity instead of hiding")
        motion.stop()
    }

    func testRepeatedCommandIdentityKeepsOneGlyphMeaningAndReduceMotionUsesNoCustomAnimation() {
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(id: "turn", revision: 1, phase: .working,
            work: [.init(id: "one", title: "First command", symbol: "terminal")])
        let first = IslandLiveGlyph(state.liveActivity!)
        state.snapshot = .init(id: "turn", revision: 2, phase: .working,
            work: [.init(id: "two", title: "Second command", symbol: "terminal")])
        XCTAssertEqual(first, IslandLiveGlyph(state.liveActivity!), "Output and repeated commands do not churn the same glyph")
        XCTAssertNil(CompactWingMotion.shape(reduceMotion: true))
        XCTAssertNil(CompactWingMotion.text(isAttention: true, reduceMotion: true))
    }

    func testNotchlessTeardownReleasesTheHostedController() async throws {
        guard ProcessInfo.processInfo.environment["OKO_RUN_NATIVE_UI_TESTS"] == "1" else {
            throw XCTSkip("Run scripts/test-integration.sh native-ui for visible window lifecycle checks")
        }
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        var controller: IslandController? = IslandController(eventSource: IdleIslandSource()) { _ in }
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
