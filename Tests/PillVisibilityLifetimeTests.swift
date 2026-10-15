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

final class PillIdlePolicyTests: XCTestCase {
    func testHiddenUntilInteractionAndBusyWorkRestartsEightSecondGrace() {
        var policy = PillIdlePolicy()
        XCTAssertFalse(policy.update(now: 100, busy: false, protected: false))
        XCTAssertFalse(policy.isVisible)
        policy.beginInteraction()
        XCTAssertFalse(policy.update(now: 100, busy: true, protected: false))
        XCTAssertNil(policy.deadline)
        XCTAssertFalse(policy.update(now: 150, busy: false, protected: false))
        XCTAssertEqual(policy.deadline, 158)
        XCTAssertFalse(policy.update(now: 157.99, busy: false, protected: false))
        XCTAssertTrue(policy.update(now: 158, busy: false, protected: false))
        XCTAssertFalse(policy.isVisible)
        XCTAssertFalse(policy.update(now: 200, busy: false, protected: false))
        XCTAssertFalse(policy.isVisible, "Pointer sampling cannot revive the companion")
    }
    func testHoverPausesAndNewInteractionInvalidatesAnOldDeadline() {
        var policy = PillIdlePolicy()
        policy.beginInteraction(); policy.update(now: 0, busy: false, protected: false)
        policy.update(now: 7, busy: false, protected: true)
        XCTAssertNil(policy.deadline)
        policy.update(now: 50, busy: false, protected: false)
        XCTAssertEqual(policy.deadline, 58)
        policy.beginInteraction(); policy.update(now: 57, busy: true, protected: false)
        XCTAssertFalse(policy.update(now: 58, busy: true, protected: false))
        policy.update(now: 60, busy: false, protected: false)
        XCTAssertEqual(policy.deadline, 68)
        XCTAssertTrue(policy.isVisible)
    }
}
