import XCTest
@testable import Oko

@MainActor
final class StageCoordinatorTests: XCTestCase {
    private final class MockPresenter: StageMarksPresenting {
        var shown: [ReleasedStageMark] = []
        var opacities: [(Int, Double)] = []
        var clears: [Double] = []
        var clearReasons: [StageClearReason] = []
        var scrollSlips: [CGSize] = []
        var activeWaits: [StageWaitSpec?] = []
        var waitOutcomes: [StageWaitFinishOutcome] = []
        var heldModifiers: [NSEvent.ModifierFlags] = []
        var immediateDismisses = 0

        func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature) {
            shown.append(mark)
        }
        func setActiveWait(_ spec: StageWaitSpec?, displaySignature: DisplaySignature?) {
            activeWaits.append(spec)
        }
        func updateHeldModifiers(_ flags: NSEvent.ModifierFlags) {
            heldModifiers.append(flags)
        }
        func finishWait(outcome: StageWaitFinishOutcome) {
            waitOutcomes.append(outcome)
        }
        func setScrollSlip(_ offset: CGSize) {
            scrollSlips.append(offset)
        }
        func updateBeatOpacity(beat: Int, opacity: Double) {
            opacities.append((beat, opacity))
        }
        func clearMarks(fadeDuration: Double) {
            clears.append(fadeDuration)
        }
        func clearMarks(reason: StageClearReason) {
            clearReasons.append(reason)
            clears.append(reason.duration)
        }
        func dismissImmediately() {
            immediateDismisses += 1
        }
    }

    private final class InstantClock: StageClock {
        final class Token: StageTimerToken {
            var cancelled = false
            func cancel() { cancelled = true }
        }
        var pending: [(Token, @MainActor () -> Void)] = []
        @discardableResult
        func schedule(after seconds: Double, action: @escaping @MainActor () -> Void) -> any StageTimerToken {
            let token = Token()
            pending.append((token, action))
            return token
        }
        func flushAll() {
            while !pending.isEmpty {
                let batch = pending
                pending.removeAll()
                for (token, action) in batch where !token.cancelled {
                    action()
                }
            }
        }
    }

    private func makeSnapshot() -> DisplaySnapshot {
        let sig = DisplaySignature(
            displayID: 1,
            displayBoundsCG: CGRect(x: 0, y: 0, width: 1440, height: 900),
            displayFrameAppKit: CGRect(x: 0, y: 0, width: 1440, height: 900),
            backingScaleFactor: 2.0,
            frontmostPID: 1234,
            frontmostBundleID: "com.apple.dt.Xcode",
            frontmostWindowID: 42,
            frontmostWindowBounds: CGRect(x: 100, y: 100, width: 1000, height: 700)
        )
        let now = Date()
        return DisplaySnapshot(
            invokedAt: now,
            capturedAt: now,
            signature: sig,
            encodedWidth: 2880,
            encodedHeight: 1800,
            imagePath: "/tmp/snap.jpg"
        )
    }

    func testEndToEndStreamingStageThroughActionRouterAndPacer() {
        let snapshots = DisplaySnapshotStore()
        let invocationID = UUID()
        snapshots.replace(makeSnapshot(), invocation: invocationID)

        let clock = InstantClock()
        let pacer = StagePacer(clock: clock)
        let presenter = MockPresenter()
        let coordinator = StageCoordinator(
            snapshots: snapshots,
            pacer: pacer,
            presenter: presenter,
            diagnostics: nil
        )

        var spokenBeats: [(Int, String)] = []
        coordinator.onEnqueueSpeechBeat = { spokenBeats.append(($0, $1)) }

        let router = OkoActionRouter(diagnostics: nil)
        for adapter in coordinator.makeHandlers() { router.register(adapter) }

        let identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(invocationID))
        coordinator.configureSpeechActive(true)
        router.turnStarted(identity)

        let rawCalls = [
            "say(\"First look here.\")",
            "ring(x: 200, y: 200, w: 180, h: 90, label: \"Step 1\")",
            "say(\"Then follow this flow.\")",
            "arrow(from: [290, 290], to: [500, 420])",
            "frame(x: 480, y: 400, w: 260, h: 120, label: \"Step 2\")",
        ]
        for (idx, raw) in rawCalls.enumerated() {
            router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .call(index: idx), source: .answer,
                                  block: .init(body: raw, closed: false)), identity: identity)
        }

        // Replay full block on .finished -> must NOT double-enqueue speech or marks
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .finished, source: .answer,
                              block: .init(body: rawCalls.joined(separator: "\n"), closed: true)), identity: identity)

        XCTAssertEqual(spokenBeats.count, 2)
        XCTAssertTrue(presenter.shown.isEmpty, "Marks wait for audio beat clock")

        coordinator.onBeatStarted(0, estimatedDuration: 1.8)
        clock.flushAll()
        XCTAssertEqual(presenter.shown.count, 1)

        coordinator.onBeatStarted(1, estimatedDuration: 2.4)
        clock.flushAll()
        XCTAssertEqual(presenter.shown.count, 3)
        XCTAssertTrue(presenter.opacities.contains { $0.0 == 0 && abs($0.1 - 0.84) < 0.001 })

        coordinator.stop()
        XCTAssertEqual(presenter.clears.count, 1)
    }

    func testMissingSnapshotSafelySkipsOverlayWithoutCrashing() {
        let snapshots = DisplaySnapshotStore()
        let clock = InstantClock()
        let pacer = StagePacer(clock: clock)
        let presenter = MockPresenter()
        let coordinator = StageCoordinator(
            snapshots: snapshots,
            pacer: pacer,
            presenter: presenter,
            diagnostics: nil
        )
        coordinator.configureSpeechActive(false)
        let identity = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        coordinator.turnStarted(identity)
        let ctx = OkoActionContext(submission: identity, turnID: "t2", itemID: "m2", position: 0)
        coordinator.handle(OkoAction(name: "ring", arguments: [
            .init(name: "x", value: .integer(100)),
            .init(name: "y", value: .integer(100)),
            .init(name: "w", value: .integer(150)),
            .init(name: "h", value: .integer(80)),
        ]), context: ctx)
        clock.flushAll()
        XCTAssertTrue(presenter.shown.isEmpty)
    }

    func testStreamsCursorPointHighlightAndLineEndToEnd() {
        let snapshots = DisplaySnapshotStore()
        let invocationID = UUID()
        snapshots.replace(makeSnapshot(), invocation: invocationID)

        let clock = InstantClock()
        let pacer = StagePacer(clock: clock)
        let presenter = MockPresenter()
        let coordinator = StageCoordinator(
            snapshots: snapshots,
            pacer: pacer,
            presenter: presenter,
            diagnostics: nil
        )

        let router = OkoActionRouter(diagnostics: nil)
        for adapter in coordinator.makeHandlers() { router.register(adapter) }

        let identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(invocationID))
        coordinator.configureSpeechActive(false)
        router.turnStarted(identity)

        let rawCalls = [
            "say(\"Check these controls.\")",
            "point_cursor(x: 240, y: 310, label: \"Run\")",
            "point(x: 640, y: 180, label: \"Pin\")",
            "highlight(x: 120, y: 220, w: 300, h: 48, label: \"Row\")",
            "line(from: [100, 424], to: [360, 424], style: \"dotted\", label: \"Total\")",
        ]
        for (idx, raw) in rawCalls.enumerated() {
            router.dispatch(.init(turnID: "t3", itemID: "m3", position: 0, stage: .call(index: idx), source: .answer,
                                  block: .init(body: raw, closed: false)), identity: identity)
        }
        clock.flushAll()

        XCTAssertEqual(presenter.shown.map(\.mark), [
            .cursor(x: 240, y: 310, label: "Run"),
            .point(x: 640, y: 180, label: "Pin"),
            .highlight(x: 120, y: 220, w: 300, h: 48, label: "Row"),
            .line(fromX: 100, fromY: 424, toX: 360, toY: 424, style: .dotted, label: "Total"),
        ])
    }

    func testWaitForArmsWatcherEmitsHostEventAndSuppressesClicks() {
        final class MockWatcher: StageActionWatching {
            var armed: [(spec: StageWaitSpec, speakResponse: Bool)] = []
            var cancelCount = 0
            private var handler: (@MainActor (StageWaitOutcome) -> Void)?

            func start(spec: StageWaitSpec, displaySignature: DisplaySignature, speakResponse: Bool,
                       onOutcome: @escaping @MainActor (StageWaitOutcome) -> Void) {
                armed.append((spec, speakResponse))
                handler = onOutcome
            }
            func cancel() { cancelCount += 1; handler = nil }
            func trigger(_ outcome: StageWaitOutcome) {
                let cb = handler; handler = nil; cb?(outcome)
            }
        }

        let snapshots = DisplaySnapshotStore()
        let invocationID = UUID()
        snapshots.replace(makeSnapshot(), invocation: invocationID)

        let clock = InstantClock()
        let presenter = MockPresenter()
        let staleWatch = ScreenPointerStaleWatch()
        let watcher = MockWatcher()
        let coordinator = StageCoordinator(
            snapshots: snapshots,
            pacer: StagePacer(clock: clock),
            presenter: presenter,
            staleWatch: staleWatch,
            watcher: watcher,
            diagnostics: nil
        )

        var receivedEvents: [HostEventEnvelope] = []
        var waitStatuses: [String?] = []
        coordinator.onHostEvent = { receivedEvents.append($0) }
        coordinator.onWaitStatusChanged = { waitStatuses.append($0) }

        let router = OkoActionRouter(diagnostics: nil)
        for adapter in coordinator.makeHandlers() { router.register(adapter) }

        let identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(invocationID))
        coordinator.configureSpeechActive(false)
        router.turnStarted(identity)

        let rawCalls = [
            "ring(x: 800, y: 100, w: 120, h: 40, label: \"Step 1\")",
            "wait_for(event: \"click\", region: [800, 100, 120, 40], id: \"step_1\", timeout: 25, label: \"Click New\")",
        ]
        for (idx, raw) in rawCalls.enumerated() {
            router.dispatch(.init(turnID: "t4", itemID: "m4", position: 0, stage: .call(index: idx), source: .answer,
                                  block: .init(body: raw, closed: false)), identity: identity)
        }
        clock.flushAll()

        XCTAssertEqual(watcher.armed.count, 1)
        XCTAssertEqual(watcher.armed[0].spec.id, "step_1")
        XCTAssertTrue(staleWatch.suppressClicks, "Click invalidation must be suppressed while wait_for(click) is armed")
        XCTAssertEqual(waitStatuses.last ?? nil, "Waiting: Click New · Esc to cancel")

        let envelope = HostEventEnvelope(
            kind: .stepWatch,
            id: "step_1",
            source: "stage",
            summary: "Click New clicked",
            speakResponse: true,
            payload: ["event": .string("click"), "status": .string("matched")]
        )
        watcher.trigger(.matched(envelope))

        XCTAssertFalse(staleWatch.suppressClicks)
        XCTAssertNil(waitStatuses.last ?? "non-nil")
        XCTAssertEqual(receivedEvents, [envelope])
        XCTAssertEqual(presenter.activeWaits.compactMap(\.?.id), ["step_1"])
        XCTAssertEqual(presenter.waitOutcomes, [.matched])
        XCTAssertTrue(envelope.renderedMessage.hasPrefix("<host_event kind=\"step_watch\" id=\"step_1\" source=\"stage\">\n"))
        XCTAssertEqual(HostEventEnvelope.displaySummary(for: envelope.renderedMessage), "Click matched")

        // Verify pure coordinate & tolerance math
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let norm = StageActionWatcher.normalizedPoint(forAppKitMouseLocation: CGPoint(x: 500, y: 600), in: frame)
        XCTAssertEqual(norm, CGPoint(x: 500, y: 250))
        XCTAssertTrue(StageActionWatcher.isClickInRegion(
            point: CGPoint(x: 785, y: 110),
            region: CGRect(x: 800, y: 100, width: 120, height: 40),
            displaySize: CGSize(width: 1000, height: 800),
            tolerancePoints: 24
        ))
        XCTAssertFalse(StageActionWatcher.isClickInRegion(
            point: CGPoint(x: 200, y: 500),
            region: CGRect(x: 800, y: 100, width: 120, height: 40),
            displaySize: CGSize(width: 1000, height: 800),
            tolerancePoints: 24
        ))

        // Verify ConversationSpeechPolicy allows speakable hostEvent turns
        let policy = ConversationSpeechPolicy()
        let hostIdentity = AgentSubmissionIdentity(id: UUID(), origin: .hostEvent(envelope.makeOrigin()))
        XCTAssertTrue(policy.canStart(hostIdentity, microphoneBlocked: false))
        XCTAssertFalse(policy.canStart(hostIdentity, microphoneBlocked: true))
    }

    func testClearReasonsAndSignedScrollSlipPropagateToPresenter() {
        let snapshots = DisplaySnapshotStore()
        let invocationID = UUID()
        snapshots.replace(makeSnapshot(), invocation: invocationID)

        let clock = InstantClock()
        let presenter = MockPresenter()
        let staleWatch = ScreenPointerStaleWatch()
        let coordinator = StageCoordinator(
            snapshots: snapshots,
            pacer: StagePacer(clock: clock),
            presenter: presenter,
            staleWatch: staleWatch,
            diagnostics: nil
        )
        let identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(invocationID))
        coordinator.configureSpeechActive(false)
        coordinator.turnStarted(identity)
        let ctx = OkoActionContext(submission: identity, turnID: "t5", itemID: "m5", position: 0)
        coordinator.handle(OkoAction(name: "ring", arguments: [
            .init(name: "x", value: .integer(100)),
            .init(name: "y", value: .integer(100)),
            .init(name: "w", value: .integer(120)),
            .init(name: "h", value: .integer(60)),
        ]), context: ctx)
        clock.flushAll()

        staleWatch.recordScrollDelta(dx: 0, dy: -10)
        XCTAssertEqual(presenter.scrollSlips.last, CGSize(width: 0, height: -10))

        coordinator.handle(OkoAction(name: "clear", arguments: []), context: ctx)
        clock.flushAll()
        XCTAssertEqual(presenter.clearReasons.last, .retract)

        coordinator.stop()
        XCTAssertEqual(presenter.clearReasons.last, .freeze)
    }
}
