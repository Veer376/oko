import XCTest
@testable import AudioDucking

final class DuckingOwnershipTests: XCTestCase {
    func testOverlappingRecordingAndPlaybackShareOneRuntime() {
        var state = DuckingOwnership()
        let recording = DuckingOwnership.Token(.recording), playback = DuckingOwnership.Token(.playback)
        XCTAssertEqual(state.acquire(recording), [.start(1)])
        XCTAssertEqual(state.acquire(playback), [])
        XCTAssertEqual(state.didStart(1), [.attenuate(1)])
        XCTAssertEqual(state.release(recording), [])
        XCTAssertEqual(state.release(playback), [.restore(1, 1)])
        XCTAssertEqual(state.didRestore(1, 1), [.stop(1)])
        XCTAssertEqual(state.didStop(1, clean: true), [])
        XCTAssertEqual(state.phase, .idle)
    }
    func testCancellationDuringStartupAndLateCallback() {
        var state = DuckingOwnership()
        let old = DuckingOwnership.Token(.recording), next = DuckingOwnership.Token(.recording)
        XCTAssertEqual(state.acquire(old), [.start(1)])
        XCTAssertEqual(state.release(old), [.stop(1)])
        XCTAssertEqual(state.acquire(next), [])
        XCTAssertEqual(state.didStart(1), [])
        XCTAssertEqual(state.didStop(1, clean: true), [.start(2)])
        XCTAssertEqual(state.didStart(1), [])
        XCTAssertEqual(state.didStop(1, clean: true), [])
        XCTAssertEqual(state.didFail(1), [])
        XCTAssertEqual(state.didStart(2), [.attenuate(2)])
    }
    func testAcquireDuringRestorationRejectsOldTimer() {
        var state = DuckingOwnership()
        let old = DuckingOwnership.Token(.playback), next = DuckingOwnership.Token(.recording)
        _ = state.acquire(old); _ = state.didStart(1)
        XCTAssertEqual(state.release(old), [.restore(1, 1)])
        XCTAssertEqual(state.acquire(next), [.attenuate(1)])
        XCTAssertEqual(state.didRestore(1, 1), [])
        XCTAssertEqual(state.release(old), [])
        XCTAssertEqual(state.phase, .active(1))
    }
    func testRouteChangeDisposesBeforeStartingReplacement() {
        var state = DuckingOwnership()
        let token = DuckingOwnership.Token(.recording)
        _ = state.acquire(token); _ = state.didStart(1)
        XCTAssertEqual(state.routeChanged(), [.stop(1)])
        XCTAssertEqual(state.routeChanged(), [])
        XCTAssertEqual(state.didStop(1, clean: true), [.start(2)])
        XCTAssertEqual(state.didStart(2), [.attenuate(2)])
        XCTAssertEqual(state.didRestore(1, 1), [])
    }
    func testEarlierFadeCannotStopALaterFadeInSameNativeGeneration() {
        var state = DuckingOwnership()
        let old = DuckingOwnership.Token(.playback), next = DuckingOwnership.Token(.recording)
        _ = state.acquire(old); _ = state.didStart(1)
        XCTAssertEqual(state.release(old), [.restore(1, 1)])
        _ = state.acquire(next)
        XCTAssertEqual(state.release(next), [.restore(1, 2)])
        XCTAssertEqual(state.didRestore(1, 1), [])
        XCTAssertEqual(state.phase, .restoring(1, 2))
        XCTAssertEqual(state.didRestore(1, 2), [.stop(1)])
    }
    func testNativeFailureDoesNotRetryWithHeldOwner() {
        var state = DuckingOwnership()
        _ = state.acquire(.init(.recording))
        XCTAssertEqual(state.didFail(1), [.stop(1)])
        XCTAssertEqual(state.didStop(1, clean: true), [])
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.acquire(.init(.playback)), [])
        XCTAssertEqual(state.setEnabled(true), [.start(2)])
    }
    func testCleanupFailureBlocksReplacement() {
        var state = DuckingOwnership()
        _ = state.acquire(.init(.recording)); _ = state.didStart(1)
        _ = state.routeChanged()
        XCTAssertEqual(state.didStop(1, clean: false), [])
        XCTAssertEqual(state.phase, .failed)
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.acquire(.init(.playback)), [])
    }
    func testDisableAndResetCancelStartupWithoutRestart() {
        var state = DuckingOwnership()
        _ = state.acquire(.init(.recording))
        XCTAssertEqual(state.reset(), [.stop(1)])
        XCTAssertTrue(state.tokens.isEmpty)
        XCTAssertEqual(state.didStart(1), [])
        XCTAssertEqual(state.didStop(1, clean: true), [])
        XCTAssertEqual(state.phase, .idle)
        XCTAssertFalse(state.enabled)
    }
    func testDisableThenReenableWaitsForOldStop() {
        var state = DuckingOwnership()
        _ = state.acquire(.init(.playback)); _ = state.didStart(1)
        XCTAssertEqual(state.setEnabled(false), [.stop(1)])
        XCTAssertEqual(state.setEnabled(true), [])
        XCTAssertEqual(state.didStop(1, clean: true), [.start(2)])
    }
    func testUnknownAndDuplicateReleasesCannotRestore() {
        var state = DuckingOwnership()
        let token = DuckingOwnership.Token(.recording)
        _ = state.acquire(token); _ = state.didStart(1)
        XCTAssertEqual(state.acquire(token), [])
        XCTAssertEqual(state.release(.init(.recording)), [])
        XCTAssertEqual(state.phase, .active(1))
        XCTAssertEqual(state.release(token), [.restore(1, 1)])
        XCTAssertEqual(state.release(token), [])
    }
    func testReleaseDuringRouteStopDoesNotRestart() {
        var state = DuckingOwnership()
        let token = DuckingOwnership.Token(.recording)
        _ = state.acquire(token); _ = state.didStart(1); _ = state.routeChanged()
        XCTAssertEqual(state.release(token), [])
        XCTAssertEqual(state.didStop(1, clean: true), [])
    }
    func testSilenceNeverAcquiresOwnershipByItself() {
        var state = DuckingOwnership()
        XCTAssertEqual(state.didStart(1), [])
        XCTAssertEqual(state.didRestore(1, 1), [])
        XCTAssertEqual(state.didFail(1), [])
        XCTAssertTrue(state.tokens.isEmpty)
        XCTAssertEqual(state.phase, .idle)
    }
    func testRapidDistinctSessionsRejectAllPriorCallbacks() {
        var state = DuckingOwnership()
        for id in UInt64(1)...100 {
            let token = DuckingOwnership.Token(.recording)
            XCTAssertEqual(state.acquire(token), [.start(id)])
            XCTAssertEqual(state.didStart(id), [.attenuate(id)])
            _ = state.release(token); _ = state.didRestore(id, id)
            XCTAssertEqual(state.didStop(id, clean: true), [])
            XCTAssertEqual(state.didStart(id), [])
            XCTAssertEqual(state.didFail(id), [])
        }
    }
}
