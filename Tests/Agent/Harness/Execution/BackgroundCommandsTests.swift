import Darwin
import XCTest
@testable import Oko

@MainActor
final class BackgroundCommandsTests: XCTestCase {
    private var fixture: CommandTestFixture!
    private var jobs: BackgroundCommands!
    private let chat = UUID()

    override func setUp() async throws {
        fixture = try await CommandTestFixture.make()
        jobs = BackgroundCommands(home: fixture.root)
    }

    override func tearDown() async throws {
        await jobs?.shutdown()
        jobs = nil
        fixture = nil
    }

    @discardableResult private func start(_ script: String, lifetime: Duration = .seconds(30),
                                          lease: ResourcePermissionLease? = nil) async -> HarnessCommandOutput {
        var request = fixture.request(["/bin/sh", "-c", script], timeout: lifetime, cap: HarnessCommandTool.captureBytes)
        request.authority = lease
        return await jobs.start(request, command: script, description: "Building the app", conversation: chat)
    }

    func testCompletionPublishesExitAndLineAlignedTailAndReadingReportsIt() async throws {
        let ended = expectation(description: "end recorded")
        jobs.onEnded = { ended.fulfill() }
        let reply = await start("printf '%05000d\\n' 1; echo final-line")
        XCTAssertNotNil(reply.processID)
        XCTAssertTrue(reply.text.hasPrefix("Started in the background as job 1"))
        await fulfillment(of: [ended], timeout: 5)
        let job = try XCTUnwrap(jobs.unreported(in: chat).first)
        XCTAssertEqual(job.status, .finished)
        XCTAssertEqual(job.exitCode, 0)
        XCTAssertEqual(job.outputTail, "final-line\n")
        let read = await jobs.read(job.id, in: chat, stop: false, outputTokens: 2000)
        XCTAssertTrue(read.text.contains("exit code 0"))
        XCTAssertTrue(read.text.contains(String(repeating: "0", count: 4999)))
        XCTAssertTrue(jobs.unreported(in: chat).isEmpty)
    }

    func testFailureSignalAndSpawnFailureRemainDistinct() async throws {
        let ended = expectation(description: "all outcomes"); ended.expectedFulfillmentCount = 3
        jobs.onEnded = { ended.fulfill() }
        await start("echo bad >&2; exit 3")
        await start("kill -TERM $$")
        let missing = await jobs.start(fixture.request(["/absent-oko-program"]), command: "missing",
                                       description: "Checking availability", conversation: chat)
        XCTAssertNil(missing.processID)
        XCTAssertTrue(missing.text.contains("could not start"))
        await fulfillment(of: [ended], timeout: 5)
        let records = jobs.unreported(in: chat)
        XCTAssertEqual(records.map(\.status), [.failed, .failed, .couldNotStart])
        XCTAssertEqual(records.map(\.exitCode), [3, nil, nil])
        XCTAssertEqual(records.map(\.signal), [nil, Int(SIGTERM), nil])
        XCTAssertEqual(records.first?.outputTail, "bad\n")
    }

    func testReadingLiveOutputAndStoppingOnlyFromOwningChat() async throws {
        var wakes = 0
        jobs.onEnded = { wakes += 1 }
        await start("printf 'ready\\n'; exec sleep 30")
        let deadline = ContinuousClock.now + .seconds(4)
        var live: String
        repeat {
            live = await jobs.read(1, in: chat, stop: false, outputTokens: 2000).text
            if live.contains("ready\n") { break }
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < deadline
        XCTAssertTrue(live.contains("running")); XCTAssertTrue(live.contains("ready\n"))
        let foreign = await jobs.read(1, in: UUID(), stop: true, outputTokens: 2000)
        XCTAssertTrue(foreign.text.contains("No job")); XCTAssertFalse(foreign.text.contains("ready"))
        let stopped = await jobs.read(1, in: chat, stop: true, outputTokens: 1)
        XCTAssertTrue(stopped.text.contains("stopped")); XCTAssertTrue(stopped.text.hasSuffix("ady\n"))
        XCTAssertEqual(jobs.job(1, in: chat)?.reason, "Stopped by the agent")
        XCTAssertTrue(jobs.unreported(in: chat).isEmpty); XCTAssertEqual(wakes, 0)
    }

    func testFourConcurrentJobsAndRefusalUntilASlotIsFree() async {
        for id in 1...4 {
            let started = await start("exec sleep 30")
            XCTAssertTrue(started.text.contains("as job \(id):"))
        }
        XCTAssertEqual((1...4).map { jobs.job($0, in: chat)?.status }, Array(repeating: .running, count: 4))
        let refused = await start("touch fifth")
        XCTAssertTrue(refused.text.contains("Stop one or wait"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.work.appendingPathComponent("fifth").path))
        _ = await jobs.read(2, in: chat, stop: true, outputTokens: 0)
        let next = await start("exec sleep 30")
        XCTAssertTrue(next.text.contains("as job 5:"))
    }

    func testLifetimeAndAccessChangeWakeWithTheActualCause() async throws {
        let ended = expectation(description: "timeout and revoke"); ended.expectedFulfillmentCount = 2
        jobs.onEnded = { ended.fulfill() }
        await start("printf waiting; exec sleep 30", lifetime: .milliseconds(350))
        let lease = ResourcePermissionLease()
        await start("exec sleep 30", lease: lease)
        lease.invalidate()
        await fulfillment(of: [ended], timeout: 5)
        let records = jobs.unreported(in: chat)
        XCTAssertEqual(records.map(\.status), [.timedOut, .stopped])
        XCTAssertEqual(records.first?.outputTail, "waiting")
        XCTAssertEqual(records.last?.reason, "Access changed")
        XCTAssertTrue(records.allSatisfy { $0.exitCode == nil && $0.signal == nil })
    }

    func testQuitReapsProcessGroupAndNextLaunchDeliversLostJobOnce() async throws {
        let path = fixture.work.appendingPathComponent("ready")
        _ = await start("exec ./probe tree ready")
        let pids = try await fixture.waitForFile(path).split(separator: " ").compactMap { Int32($0) }
        XCTAssertEqual(pids.count, 3)
        await jobs.shutdown()
        for pid in pids {
            XCTAssertEqual(kill(pid, 0), -1); XCTAssertEqual(errno, ESRCH)
        }
        let refused = await start("touch after-quit")
        XCTAssertTrue(refused.text.contains("unavailable"))
        jobs = BackgroundCommands(home: fixture.root)
        let job = try XCTUnwrap(jobs.unreported(in: chat).first)
        XCTAssertEqual(job.status, .lost); XCTAssertEqual(job.reason, "Oko quit")
        XCTAssertTrue(job.outputTail.contains("ready-output"))
        let delivered = expectation(description: "lost-at-quit delivery")
        let wakes = BackgroundCommandWakeups(source: jobs, quietPeriod: .zero, isQuiet: { true },
            currentConversation: { self.chat }, submit: { event in
                XCTAssertEqual(event.payload["jobs"]?.array.first?["status"].string, "lost")
                delivered.fulfill(); return true
            })
        wakes.poke()
        await fulfillment(of: [delivered], timeout: 5)
        await jobs.shutdown()
        jobs = BackgroundCommands(home: fixture.root)
        XCTAssertTrue(jobs.unreported(in: chat).isEmpty)
        let next = await start("true")
        XCTAssertTrue(next.text.contains("as job 2:"))
    }

    func testRunningRecordAtLaunchBecomesLostAndIsSaved() async throws {
        await start("exec sleep 30")
        let file = fixture.root.appendingPathComponent("background-commands.json")
        // Restore the last durable state a crash would leave; reap the fixture before reopening its ledger.
        let beforeExit = try Data(contentsOf: file)
        await jobs.shutdown()
        try beforeExit.write(to: file, options: .atomic)
        jobs = BackgroundCommands(home: fixture.root)
        let lost = try XCTUnwrap(jobs.unreported(in: chat).first)
        XCTAssertEqual(lost.status, .lost); XCTAssertEqual(lost.reason, "Oko stopped while it ran")
        let disk = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
        XCTAssertEqual(disk["jobs"].array.first?["status"].string, "lost")
        let next = await start("true")
        XCTAssertTrue(next.text.contains("as job 2:"))
    }

    func testOverlappingLaunchCannotClaimALiveLedgerOrReuseItsNumber() async {
        await start("exec sleep 30")
        let other = BackgroundCommands(home: fixture.root)
        let refused = await other.start(fixture.request(["/usr/bin/true"]), command: "true", description: "Checking", conversation: chat)
        XCTAssertTrue(refused.text.contains("unavailable"))
        XCTAssertTrue(other.unreported(in: chat).isEmpty)
        XCTAssertEqual(jobs.job(1, in: chat)?.status, .running)
        await jobs.shutdown()
        jobs = BackgroundCommands(home: fixture.root)
        let next = await start("true")
        XCTAssertTrue(next.text.contains("as job 2:"))
    }
}
