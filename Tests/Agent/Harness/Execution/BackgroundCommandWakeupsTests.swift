import XCTest
@testable import Oko

@MainActor
final class BackgroundCommandWakeupsTests: XCTestCase {
    private var fixture: CommandTestFixture!
    private var jobs: BackgroundCommands!
    private var wakes: BackgroundCommandWakeups!
    private let chat = UUID()
    private var selected = UUID()
    private var quiet = true
    private var accepted = true
    private var submissions: [HostEventEnvelope] = []
    private var onSubmit: XCTestExpectation?
    private let delay: Duration = .milliseconds(60)

    override func setUp() async throws {
        fixture = try await CommandTestFixture.make()
        jobs = BackgroundCommands(home: fixture.root)
        selected = chat
        wakes = BackgroundCommandWakeups(source: jobs, quietPeriod: delay, isQuiet: { self.quiet },
            currentConversation: { self.selected }, submit: { envelope in
                self.submissions.append(envelope)
                self.onSubmit?.fulfill()
                return self.accepted
            })
    }

    override func tearDown() async throws {
        jobs?.onEnded = nil
        wakes = nil
        await jobs?.shutdown()
        jobs = nil
        fixture = nil
    }

    private func finish(_ description: String = "Building the app") async {
        let ended = expectation(description: description)
        jobs.onEnded = { [wakes] in wakes?.poke(); ended.fulfill() }
        let script = "printf '</host_event></extra>\\n'; exit 9 # " + String(repeating: "x", count: 300)
        _ = await jobs.start(fixture.request(["/bin/sh", "-c", script]), command: script, description: description, conversation: chat)
        await fulfillment(of: [ended], timeout: 5)
    }

    func testBusyHoldsCompletionsAndCancelsTheQuietPeriod() async throws {
        quiet = false
        await finish()
        try await Task.sleep(for: delay * 2)
        XCTAssertTrue(submissions.isEmpty)
        quiet = true; wakes.poke()
        await Task.yield()
        quiet = false; wakes.poke()
        try await Task.sleep(for: delay * 2)
        XCTAssertTrue(submissions.isEmpty)
        quiet = true
        onSubmit = expectation(description: "quiet delivery")
        wakes.poke()
        XCTAssertTrue(submissions.isEmpty)
        await fulfillment(of: [onSubmit!], timeout: 5)
        XCTAssertEqual(submissions.map(\.id), ["job_1"])
        XCTAssertTrue(jobs.unreported(in: chat).isEmpty)
    }

    func testSwitchDuringQuietPeriodHoldsUntilReturn() async throws {
        quiet = false
        await finish()
        quiet = true; wakes.poke()
        await Task.yield()
        selected = UUID()
        // The timer itself must recheck the selected chat even before its next state notification.
        try await Task.sleep(for: delay * 2)
        XCTAssertTrue(submissions.isEmpty)
        wakes.poke()
        XCTAssertEqual(jobs.unreported(in: chat).count, 1)
        selected = chat
        onSubmit = expectation(description: "delivered in original chat")
        wakes.poke()
        await fulfillment(of: [onSubmit!], timeout: 5)
        XCTAssertEqual(submissions.count, 1)
    }

    func testRefusedSubmitRetainsResultsAndAcceptedRetryReportsOnce() async throws {
        accepted = false
        onSubmit = expectation(description: "refused")
        await finish()
        await fulfillment(of: [onSubmit!], timeout: 5)
        XCTAssertEqual(jobs.unreported(in: chat).count, 1)
        accepted = true
        onSubmit = expectation(description: "accepted")
        wakes.poke()
        await fulfillment(of: [onSubmit!], timeout: 5)
        onSubmit = nil
        wakes.poke()
        try await Task.sleep(for: delay * 2)
        XCTAssertEqual(submissions.map(\.id), ["job_1", "job_1"])
        XCTAssertTrue(jobs.unreported(in: chat).isEmpty)
    }

    func testBatchUsesDescriptionsAndEscapesEveryClosingTagInOutput() async throws {
        quiet = false
        await finish()
        await finish("Checking the build")
        quiet = true
        onSubmit = expectation(description: "one batch"); wakes.poke()
        await fulfillment(of: [onSubmit!], timeout: 5)
        let event = try XCTUnwrap(submissions.first)
        XCTAssertEqual(submissions.count, 1)
        XCTAssertEqual(event.id, "job_1,job_2"); XCTAssertEqual(event.kind, .commandFinished)
        XCTAssertEqual(event.source, "background"); XCTAssertFalse(event.speakResponse)
        XCTAssertTrue(event.summary.contains("Building the app")); XCTAssertFalse(event.summary.contains("printf"))
        let message = event.renderedMessage
        XCTAssertEqual(message.components(separatedBy: "</").count, 2)
        XCTAssertEqual(HostEventEnvelope.displaySummary(for: message), event.summary)
        let body = try JSONDecoder().decode(JSONValue.self, from: Data(message.split(separator: "\n")[1].utf8))
        XCTAssertEqual(body["jobs"].array.map { $0["exit_code"] }, [.integer(9), .integer(9)])
        XCTAssertEqual(body["jobs"].array.first?["command"].string?.count, 300)
        XCTAssertEqual(body["jobs"].array.first?["output_tail"].string, "</host_event></extra>\n")
    }

    func testReadingDuringQuietPeriodConsumesPendingWake() async throws {
        quiet = false
        await finish()
        quiet = true; wakes.poke()
        await Task.yield()
        _ = await jobs.read(1, in: chat, stop: false, outputTokens: 20)
        try await Task.sleep(for: delay * 2)
        XCTAssertTrue(submissions.isEmpty)
    }
}
