import XCTest
@testable import MacVoiceCompanion

final class PillVisibilityLifetimeTests: XCTestCase {
    func testDefaultHiddenUntilInteractionAndAutoDismissedAfterIdle() {
        var lifetime = PillVisibilityLifetime()
        XCTAssertFalse(lifetime.isVisible)

        lifetime.beginInteraction()
        let session = lifetime.generation
        XCTAssertTrue(lifetime.isVisible)
        XCTAssertFalse(lifetime.needsIdleDismissal(isBusy: true))
        XCTAssertTrue(lifetime.needsIdleDismissal(isBusy: false))

        lifetime.dismissIdleInteraction(expectedGeneration: session, isBusy: true)
        XCTAssertTrue(lifetime.isVisible, "An active recording must not disappear")
        lifetime.dismissIdleInteraction(expectedGeneration: session, isBusy: false)
        XCTAssertFalse(lifetime.isVisible)
    }

    func testPersistentCompanionSurvivesIdleAndReset() {
        var lifetime = PillVisibilityLifetime(keepVisible: true)
        XCTAssertTrue(lifetime.isVisible)
        lifetime.beginInteraction()
        lifetime.resetTransient()
        XCTAssertTrue(lifetime.isVisible)
        XCTAssertFalse(lifetime.needsIdleDismissal(isBusy: false))
    }

    func testDisablingPersistenceIsImmediateWhenIdleButNotDuringWork() {
        var lifetime = PillVisibilityLifetime(keepVisible: true)
        lifetime.setKeepVisible(false, isBusy: false)
        XCTAssertFalse(lifetime.isVisible)

        lifetime.setKeepVisible(true, isBusy: false)
        lifetime.setKeepVisible(false, isBusy: true)
        XCTAssertTrue(lifetime.isVisible)
        XCTAssertTrue(lifetime.needsIdleDismissal(isBusy: false))
        lifetime.dismissIdleInteraction(expectedGeneration: lifetime.generation, isBusy: false)
        XCTAssertFalse(lifetime.isVisible)
    }

    func testOldIdleTimeoutCannotHideANewerInteraction() {
        var lifetime = PillVisibilityLifetime()
        lifetime.beginInteraction()
        let oldGeneration = lifetime.generation
        lifetime.beginInteraction()
        lifetime.dismissIdleInteraction(expectedGeneration: oldGeneration, isBusy: false)
        XCTAssertTrue(lifetime.isVisible)

        lifetime.setKeepVisible(true, isBusy: false)
        lifetime.dismissIdleInteraction(expectedGeneration: lifetime.generation, isBusy: false)
        XCTAssertTrue(lifetime.isVisible)
    }

    func testResetHidesOnlyTemporaryPresentation() {
        var lifetime = PillVisibilityLifetime()
        lifetime.beginInteraction()
        lifetime.resetTransient()
        XCTAssertFalse(lifetime.isVisible)
    }
}
