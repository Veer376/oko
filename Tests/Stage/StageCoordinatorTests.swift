import XCTest
@testable import Oko

@MainActor
final class StageCoordinatorTests: XCTestCase {
    private final class MockPresenter: StageMarksPresenting {
        var shown: [ReleasedStageMark] = []
        var opacities: [(Int, Double)] = []
        var clears: [Double] = []
        var immediateDismisses = 0

        func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature) {
            shown.append(mark)
        }
        func updateBeatOpacity(beat: Int, opacity: Double) {
            opacities.append((beat, opacity))
        }
        func clearMarks(fadeDuration: Double) {
            clears.append(fadeDuration)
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
            "cursor(x: 240, y: 310, label: \"Run\")",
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
}
