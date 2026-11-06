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
    func testDuckingFailureAndPreferenceTransitionsPersistWithoutAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = DiagnosticStore(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeDuckingRuntime()
        let retiring = expectation(description: "retiring"), replaced = expectation(description: "replaced")
        fake.onFinish = { retiring.fulfill() }
        var report: (@MainActor (String) -> Void)?
        let owner = AudioDuckingCoordinator(enabled: true, makeRuntime: { callback in
            report = callback; return fake
        }, diagnostics: store, onWarning: { _ in })
        let id = UUID()
        owner.acquire(id, reason: .recording)
        report?("synthetic native failure")
        await fulfillment(of: [retiring], timeout: 2)
        owner.release(id)
        fake.complete()
        // Re-enable during retirement; replacement must wait for actual cleanup.
        fake.onAcquire = { replaced.fulfill() }
        owner.acquire(UUID(), reason: .playback)
        owner.setEnabled(true)
        await fulfillment(of: [replaced], timeout: 2)
        await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        XCTAssertTrue(rows.contains { $0.event == "audioDucking_suspended" && $0.details.ducking?.cause == "nativeFailure" && $0.details.ducking?.enabled == true })
        XCTAssertTrue(rows.contains { $0.event == "audioDucking_retired" && $0.details.ducking?.cause == "resourcesReleased" })
        XCTAssertTrue(rows.contains { $0.event == "audioDucking_leaseAcquired" && $0.details.ducking?.cause == "playback" })
    }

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
    func testNativeFailureWaitsForNewLeaseAndRetriesAfterCleanup() async {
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

        })
        let recording = UUID()
        owner.acquire(recording, reason: .recording)
        report?("HAL refused tap")
        await fulfillment(of: [retiring], timeout: 2)
        XCTAssertEqual(creations, 1)
        XCTAssertEqual(warnings.last!, "Couldn’t lower other audio. HAL refused tap")
        owner.release(recording)
        first.complete()
        XCTAssertEqual(creations, 1, "The failed lease must not loop on retry")
        let replaced = expectation(description: "next lease retries after cleanup")
        next.onAcquire = { replaced.fulfill() }
        owner.acquire(UUID(), reason: .recording)
        await fulfillment(of: [replaced], timeout: 2)
        XCTAssertEqual(creations, 2)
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
