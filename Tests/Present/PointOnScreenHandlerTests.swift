import XCTest
@testable import Oko

@MainActor
final class PointOnScreenHandlerTests: XCTestCase {
    private final class MockPresenter: ScreenPointerPresenting {
        struct Shown {
            let point: DisplayCoordinateMapper.MappedPoint
            let label: String?
            let signature: DisplaySignature
        }
        var shown: [Shown] = []
        var dismissals: [ScreenPointerStaleWatch.Reason] = []

        func show(point: DisplayCoordinateMapper.MappedPoint, label: String?, signature: DisplaySignature) {
            shown.append(.init(point: point, label: label, signature: signature))
        }
        func dismiss(reason: ScreenPointerStaleWatch.Reason) {
            dismissals.append(reason)
        }
    }

    private struct StaticProbe: DisplayEnvironmentProbing {
        var env: LiveDisplayEnvironment
        @MainActor func probe(windowID: UInt32?) -> LiveDisplayEnvironment { env }
    }

    private func makeFixture(liveEnv: LiveDisplayEnvironment? = nil)
    -> (router: AgentBlockRouter, store: DisplaySnapshotStore, presenter: MockPresenter, ledger: HostActionLedger, snap: DisplaySnapshot) {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let sig = DisplaySignature(
            displayID: 1,
            displayBoundsCG: bounds,
            displayFrameAppKit: bounds,
            backingScaleFactor: 2.0,
            frontmostPID: 100,
            frontmostBundleID: "com.apple.systempreferences",
            frontmostWindowID: 77,
            frontmostWindowBounds: CGRect(x: 80, y: 60, width: 800, height: 600)
        )
        let snap = DisplaySnapshot(
            invokedAt: Date(),
            capturedAt: Date(),
            signature: sig,
            encodedWidth: 1280,
            encodedHeight: 831,
            imagePath: "/tmp/screen.png"
        )
        let store = DisplaySnapshotStore()
        store.replace(snap)
        let env = liveEnv ?? LiveDisplayEnvironment(
            onlineDisplays: [1: .init(boundsCG: bounds, scale: 2.0)],
            frontmostPID: 100,
            frontmostBundleID: "com.apple.systempreferences",
            frontmostWindowBounds: CGRect(x: 80, y: 60, width: 800, height: 600)
        )
        let presenter = MockPresenter()
        let ledger = HostActionLedger()
        let handler = PointOnScreenHandler(snapshots: store, presenter: presenter, probe: StaticProbe(env: env), ledger: ledger, diagnostics: nil)
        let callBlock = OkoCallBlockHandler(diagnostics: nil)
        callBlock.register(handler)
        let router = AgentBlockRouter(diagnostics: nil)
        router.register(callBlock)
        return (router, store, presenter, ledger, snap)
    }

    func testDispatchesValidPointOnScreenAndCapsToOnePerTurn() {
        let (router, _, presenter, _, snap) = makeFixture()
        let submission = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        router.turnStarted(submission)

        let block1 = AgentBlock(kind: "", body: "point_on_screen(x: 500, y: 250, label: \"Enable Access\", id: \"\(snap.shortID)\")", closed: true)
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .finished, source: .answer, block: block1), identity: submission)

        XCTAssertEqual(presenter.shown.count, 1)
        XCTAssertEqual(presenter.shown[0].label, "Enable Access")
        XCTAssertEqual(presenter.shown[0].point.localPoint.x, 756, accuracy: 0.1)
        XCTAssertEqual(presenter.shown[0].point.localPoint.y, 245.5, accuracy: 0.1)

        // Second block in same turn is ignored
        let block2 = AgentBlock(kind: "", body: "point_on_screen(x: 100, y: 100, label: \"Second\")", closed: true)
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 1, stage: .finished, source: .answer, block: block2), identity: submission)
        XCTAssertEqual(presenter.shown.count, 1)

        // New turn dismisses previous pointer and allows pointing again
        let nextSubmission = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        router.turnStarted(nextSubmission)
        XCTAssertTrue(presenter.dismissals.contains(.superseded))
        router.dispatch(.init(turnID: "t2", itemID: "m2", position: 0, stage: .finished, source: .answer, block: block2), identity: nextSubmission)
        XCTAssertEqual(presenter.shown.count, 2)
    }

    func testRejectsStaleSceneWithoutShowingOverlay() {
        let movedEnv = LiveDisplayEnvironment(
            onlineDisplays: [1: .init(boundsCG: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2.0)],
            frontmostPID: 100,
            frontmostBundleID: "com.apple.systempreferences",
            frontmostWindowBounds: CGRect(x: 300, y: 60, width: 800, height: 600) // moved > 8pt
        )
        let (router, _, presenter, _, _) = makeFixture(liveEnv: movedEnv)
        let submission = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        router.turnStarted(submission)

        let block = AgentBlock(kind: "", body: "point_on_screen(x: 500, y: 500, label: \"Stale Target\")", closed: true)
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .finished, source: .answer, block: block), identity: submission)
        XCTAssertTrue(presenter.shown.isEmpty)
    }
}
