import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class VoiceCaptureLifecycleTests: XCTestCase {
    func testReleaseAndRepressBeforeScheduledStartRunsOnlyStartsCurrentSession() async {
        let mic = LifecycleTestMicrophone()
        let capture = VoiceCaptureLifecycle(recorder: mic)
        let old = capture.begin()
        capture.start(id: old, onEvent: { _ in XCTFail("Old audio") },
                      onReady: { XCTFail("Old readiness") }, onFailure: { _ in XCTFail("Old failure") })
        XCTAssertFalse(capture.release(id: old))
        let current = capture.begin()
        capture.start(id: current, onEvent: { _ in capture.markFrames(id: current) },
                      onReady: {}, onFailure: { _ in XCTFail("Current startup failed") })
        await wait { capture.isReady }
        XCTAssertEqual(mic.startAttempts, 1, "Cancelled scheduled work must not acquire the microphone")
        mic.emit(.frames(duration: 0.2, rms: 0.2, hasSignal: true), for: current)
        XCTAssertTrue(capture.hasFrames)
        XCTAssertEqual(capture.sessionID, current)
        capture.cancel()
    }

    func testRecoveryRearmsFramesWatchdogAndReleaseInvalidatesOldEvents() async {
        let mic = LifecycleTestMicrophone()
        let capture = VoiceCaptureLifecycle(recorder: mic)
        let id = capture.begin()
        var failures = [MicrophoneError]()
        capture.start(id: id, onEvent: { event in
            if case .frames = event { capture.markFrames(id: id) }
        }, onReady: {}, onFailure: { failures.append($0) })
        await wait { capture.isReady }
        mic.emit(.frames(duration: 0.3, rms: 0.1, hasSignal: true), for: id)
        XCTAssertTrue(capture.hasFrames)
        capture.recoverStarted(id: id, onFailure: { failures.append($0) })
        XCTAssertTrue(capture.isHeld)
        XCTAssertFalse(capture.hasFrames)
        mic.emit(.frames(duration: 0.5, rms: 0.1, hasSignal: true), for: id)
        XCTAssertTrue(capture.hasFrames)
        XCTAssertTrue(capture.release(id: id))
        capture.recoverStarted(id: id, onFailure: { failures.append($0) })
        XCTAssertFalse(capture.isHeld)
        XCTAssertTrue(failures.isEmpty)
        capture.cancel()
    }

    func testReleaseStopsHardwareSynchronouslyAndRejectsLateFrames() async {
        let mic = LifecycleTestMicrophone()
        let capture = VoiceCaptureLifecycle(recorder: mic)
        let id = capture.begin()
        var delivered = 0
        capture.start(id: id, onEvent: { event in
            if case .frames = event {
                delivered += 1
                capture.markFrames(id: id)
            }
        }, onReady: {}, onFailure: { _ in XCTFail("Unexpected startup failure") })
        await wait { capture.isReady }

        mic.emit(.frames(duration: 0.2, rms: 0.3, hasSignal: true), for: id)
        XCTAssertEqual(delivered, 1)
        XCTAssertTrue(capture.hasFrames)
        XCTAssertTrue(capture.release(id: id))
        XCTAssertTrue(mic.halted)
        XCTAssertFalse(capture.isHeld)
        mic.emit(.frames(duration: 0.3, rms: 0.3, hasSignal: true), for: id)
        XCTAssertEqual(delivered, 1, "No frames may arrive in the released session")
        capture.cancel()
    }

    func testCancellationWhileMicrophonePermissionIsPendingCannotReopenOldSession() async {
        let mic = LifecycleTestMicrophone()
        mic.delayStart = true
        let capture = VoiceCaptureLifecycle(recorder: mic)
        let old = capture.begin()
        var readyCount = 0
        capture.start(id: old, onEvent: { _ in XCTFail("Stale callback") },
                      onReady: { readyCount += 1 },
                      onFailure: { _ in XCTFail("Stale error") })
        await wait { mic.startAttempts == 1 }
        capture.cancel()
        mic.completeStart()
        await wait { mic.completedStarts == 1 && mic.halted }
        XCTAssertNil(capture.sessionID)
        XCTAssertFalse(capture.isReady)
        XCTAssertEqual(readyCount, 0)
    }

    func testFailureAndNextPressInvalidatePreviousSessionEvents() async {
        let mic = LifecycleTestMicrophone()
        let capture = VoiceCaptureLifecycle(recorder: mic)
        let old = capture.begin()
        var accepted = [UUID]()
        capture.start(id: old, onEvent: { _ in accepted.append(old) },
                      onReady: {}, onFailure: { _ in })
        await wait { capture.isReady }
        XCTAssertTrue(capture.fail(id: old))
        XCTAssertFalse(capture.fail(id: old), "Terminal failure must be idempotent")
        XCTAssertTrue(mic.abortedSessions.contains(old))

        let current = capture.begin()
        capture.start(id: current, onEvent: { _ in
            accepted.append(current)
            capture.markFrames(id: current)
        }, onReady: {}, onFailure: { _ in XCTFail("Unexpected error") })
        await wait { capture.isReady }
        mic.emit(.frames(duration: 0.1, rms: 0.1, hasSignal: true), for: old)
        mic.emit(.frames(duration: 0.2, rms: 0.1, hasSignal: true), for: current)
        XCTAssertEqual(accepted, [current])
        XCTAssertTrue(capture.hasFrames)
        capture.cancel()
    }

    func testMissingFirstFramesFailsOnceAndStopsCapture() async {
        let mic = LifecycleTestMicrophone()
        let capture = VoiceCaptureLifecycle(recorder: mic)
        let id = capture.begin()
        var failures = [MicrophoneError]()
        capture.start(id: id, onEvent: { _ in }, onReady: {},
                      onFailure: { error in
            failures.append(error)
            capture.fail(id: id)
        })
        await wait { capture.isReady }
        await wait(timeoutIterations: 200) { !failures.isEmpty }
        XCTAssertEqual(failures, [.noSamples])
        XCTAssertEqual(mic.abortedSessions.filter { $0 == id }.count, 1)
        XCTAssertFalse(capture.isHeld)
        capture.cancel()
    }

    private func wait(
        timeoutIterations: Int = 200,
        _ condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<timeoutIterations {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for lifecycle state", file: file, line: line)
    }
}

@MainActor
private final class LifecycleTestMicrophone: VoiceCapturing {
    var delayStart = false
    var startAttempts = 0
    var completedStarts = 0
    var halted = false
    var abortedSessions: [UUID] = []
    private var waitingStart: CheckedContinuation<Void, Never>?
    private var activeID: UUID?
    private var callbacks = [UUID: @MainActor @Sendable (MicrophoneEvent) -> Void]()

    func start(
        sessionID: UUID,
        onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void
    ) async throws {
        startAttempts += 1
        callbacks[sessionID] = onEvent
        if delayStart {
            await withCheckedContinuation { continuation in waitingStart = continuation }
        }
        // Simulate a permission API that returns after cancellation; the owner
        // must still discard the obsolete recording and stop its hardware.
        activeID = sessionID
        completedStarts += 1
    }

    func completeStart() {
        waitingStart?.resume()
        waitingStart = nil
    }
    func emit(_ event: MicrophoneEvent, for id: UUID) { callbacks[id]?(event) }
    func snapshot(lastSeconds: Double?) async -> AudioClip? { nil }
    func halt(sessionID: UUID) {
        if activeID == sessionID { halted = true }
    }
    func stop(sessionID: UUID) async -> AudioClip? {
        if activeID == sessionID { activeID = nil }
        return nil
    }
    func abort(sessionID: UUID) {
        abortedSessions.append(sessionID)
        if activeID == sessionID {
            halted = true
            activeID = nil
        }
    }
}
