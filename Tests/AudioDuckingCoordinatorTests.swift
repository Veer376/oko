import AudioDucking
import XCTest
@testable import MacVoiceCompanion

@MainActor
private final class FakeDuckingRuntime: AudioDuckingRunning {
    var acquired: [DuckingOwnership.Token] = []
    var released: [DuckingOwnership.Token] = []
    var finishing: CheckedContinuation<Bool, Never>?
    var onFinish: (() -> Void)?
    var onAcquire: (() -> Void)?
    func acquire(_ token: DuckingOwnership.Token) { acquired.append(token); onAcquire?() }
    func release(_ token: DuckingOwnership.Token) { released.append(token) }
    func finish() async -> Bool { await withCheckedContinuation { finishing = $0; onFinish?() } }
    func complete(_ clean: Bool = true) { let pending = finishing; finishing = nil; pending?.resume(returning: clean) }
}

@MainActor
final class AudioDuckingCoordinatorTests: XCTestCase {
    func testOverlapSharesRuntimeAndDuplicateReleaseIsIgnored() {
        let fake = FakeDuckingRuntime()
        var creations = 0
        let owner = AudioDuckingCoordinator(enabled: true, makeRuntime: { _ in creations += 1; return fake }, onWarning: { _ in })
        let recording = UUID(), playback = UUID()
        owner.acquire(recording, reason: .recording); owner.acquire(playback, reason: .playback)
        owner.release(recording); owner.release(recording)
        XCTAssertEqual(creations, 1); XCTAssertEqual(fake.acquired.count, 2); XCTAssertEqual(fake.released.count, 1)
        XCTAssertEqual(fake.released.first, fake.acquired.first)
        owner.release(playback); XCTAssertEqual(fake.released.last, fake.acquired.last)
    }
    func testEnablingReplaysOnlyActiveLease() {
        let fake = FakeDuckingRuntime()
        var creations = 0
        let owner = AudioDuckingCoordinator(enabled: false, makeRuntime: { _ in creations += 1; return fake }, onWarning: { _ in })
        let ended = UUID()
        owner.acquire(ended, reason: .recording); owner.release(ended)
        owner.acquire(UUID(), reason: .playback)
        XCTAssertEqual(creations, 0)
        owner.setEnabled(true)
        XCTAssertEqual(creations, 1); XCTAssertEqual(fake.acquired.count, 1)
        XCTAssertEqual(fake.acquired.first?.reason, .playback)
    }
    func testResetAwaitsCleanupAndRejectsLateWarning() async {
        let old = FakeDuckingRuntime(), next = FakeDuckingRuntime()
        var creations = 0, warning: (@MainActor (String) -> Void)?
        var warnings: [String?] = []
        let retiring = expectation(description: "retiring"), replaced = expectation(description: "replacement")
        old.onFinish = { retiring.fulfill() }; next.onAcquire = { replaced.fulfill() }
        let owner = AudioDuckingCoordinator(enabled: true, makeRuntime: { callback in
            creations += 1
            if creations == 1 { warning = callback; return old }; return next
        }, onWarning: { warnings.append($0) })
        let ended = UUID()
        owner.acquire(ended, reason: .recording); owner.reset()
        owner.acquire(UUID(), reason: .playback); owner.release(ended)
        await fulfillment(of: [retiring], timeout: 2)
        XCTAssertEqual(creations, 1); warning?("late"); XCTAssertTrue(warnings.isEmpty)
        old.complete(); await fulfillment(of: [replaced], timeout: 2)
        XCTAssertEqual(creations, 2); XCTAssertEqual(next.acquired.count, 1)
    }
    func testDisableThenReenableWaitsForRetirement() async {
        let old = FakeDuckingRuntime(), next = FakeDuckingRuntime()
        var creations = 0
        let retiring = expectation(description: "retiring"), replaced = expectation(description: "replacement")
        old.onFinish = { retiring.fulfill() }; next.onAcquire = { replaced.fulfill() }
        let owner = AudioDuckingCoordinator(enabled: true, makeRuntime: { _ in
            creations += 1; return creations == 1 ? old : next
        }, onWarning: { _ in })
        owner.acquire(UUID(), reason: .recording); owner.setEnabled(false); owner.setEnabled(true)
        await fulfillment(of: [retiring], timeout: 2); XCTAssertEqual(creations, 1)
        old.complete(); await fulfillment(of: [replaced], timeout: 2); XCTAssertEqual(creations, 2)
    }
    func testFailedCleanupRetainsOwnerAndBlocksReplacement() async {
        let old = FakeDuckingRuntime()
        var creations = 0
        let retiring = expectation(description: "retiring"), warned = expectation(description: "failure")
        old.onFinish = { retiring.fulfill() }
        let owner = AudioDuckingCoordinator(enabled: true, makeRuntime: { _ in creations += 1; return old }, onWarning: { if $0 != nil { warned.fulfill() } })
        owner.acquire(UUID(), reason: .recording); owner.reset()
        await fulfillment(of: [retiring], timeout: 2)
        old.complete(false); await fulfillment(of: [warned], timeout: 2)
        owner.acquire(UUID(), reason: .playback); owner.setEnabled(true)
        XCTAssertEqual(creations, 1)
    }
    func testNativeFailureTurnsOffDuckingUntilExplicitRetry() async {
        let first = FakeDuckingRuntime(), next = FakeDuckingRuntime()
        let retiring = expectation(description: "failed runtime retiring")
        first.onFinish = { retiring.fulfill() }
        var creations = 0, warnings: [String?] = []
        var owner: AudioDuckingCoordinator!
        var report: (@MainActor (String) -> Void)?
        owner = AudioDuckingCoordinator(enabled: true, makeRuntime: { callback in
            creations += 1
            if creations == 1 { report = callback; return first }
            return next
        }, onWarning: { warning in
            warnings.append(warning)
            // Same policy as AppCoordinator: surface the native failure by turning
            // off the user's switch, not by silently remaining apparently enabled.
            if warning != nil { owner.setEnabled(false) }
        })
        let recording = UUID()
        owner.acquire(recording, reason: .recording)
        report?("HAL refused tap")
        await fulfillment(of: [retiring], timeout: 2)
        XCTAssertEqual(creations, 1)
        XCTAssertEqual(warnings.last!, "Couldn’t lower other audio. HAL refused tap")
        owner.release(recording)
        first.complete()
        await Task.yield()
        let secondRecording = UUID()
        owner.acquire(secondRecording, reason: .recording)
        XCTAssertEqual(creations, 1, "Failure must not silently retry")
        owner.setEnabled(true)
        XCTAssertEqual(creations, 2, "Explicit retry may start a fresh runtime after cleanup")
        XCTAssertEqual(next.acquired.count, 1)
    }
    func testShutdownWaitsAndNeverRestartsForHeldLease() async {
        let fake = FakeDuckingRuntime()
        let retiring = expectation(description: "retiring")
        fake.onFinish = { retiring.fulfill() }
        var creations = 0, done = false
        let owner = AudioDuckingCoordinator(enabled: true, makeRuntime: { _ in creations += 1; return fake }, onWarning: { _ in })
        owner.acquire(UUID(), reason: .playback)
        let task = Task { await owner.shutdown(); done = true }
        await fulfillment(of: [retiring], timeout: 2); XCTAssertFalse(done)
        fake.complete(); await task.value
        XCTAssertTrue(done); owner.acquire(UUID(), reason: .recording); XCTAssertEqual(creations, 1)
    }
}
