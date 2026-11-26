import Foundation
import Synchronization
import XCTest
@testable import Oko

extension ModelClientTests {
    func testTransientOutageRecoversWithTheExactRequestAndReportsBackoff() async throws {
        let requests = Mutex<[Data]>([]), sleeps = Mutex<[Duration]>([])
        let body = Data(#"{"model":"fixture","input":[]}"#.utf8)
        let inspect: @Sendable (URLRequest) -> Void = { request in
            if let data = StubModelProtocol.postedBody(request) { requests.withLock { $0.append(data) } }
        }
        let client = retryClient([
            .init(networkError: .notConnectedToInternet, inspect: inspect),
            .init(networkError: .networkConnectionLost, inspect: inspect),
            .init(body: ModelStreamParserTests.sse(ModelStreamParserTests.completed), inspect: inspect)
        ], policy: .init(delays: [.milliseconds(10), .milliseconds(20)]), sleep: { delay in
            sleeps.withLock { $0.append(delay) }; try Task.checkCancellation()
        })
        let events = try await client.stream(body: body).reduce(into: [ModelEvent]()) { $0.append($1) }
        XCTAssertEqual(Array(events.prefix(2)), [.retrying(.init(attempt: 1, delayMS: 10, code: -1009)),
                                                .retrying(.init(attempt: 2, delayMS: 20, code: -1005))])
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(requests.withLock { $0 }, Array(repeating: body, count: 3))
        XCTAssertEqual(sleeps.withLock { $0 }, [.milliseconds(10), .milliseconds(20)])
    }

    func testPersistentOutageStopsAtTheBoundAndPreservesItsError() async {
        let client = retryClient(Array(repeating: .init(networkError: .notConnectedToInternet), count: 3),
                                 policy: .init(delays: [.zero, .zero]))
        var events: [ModelEvent] = []
        do {
            for try await event in client.stream(body: Data()) { events.append(event) }
            XCTFail("Persistent outage completed")
        } catch { XCTAssertEqual(error as? ModelError, .transport(code: -1009)) }
        XCTAssertEqual(events, [.retrying(.init(attempt: 1, delayMS: 0, code: -1009)),
                                .retrying(.init(attempt: 2, delayMS: 0, code: -1009))])
    }

    func testStartedResponsesTextAndFunctionCallsAreNeverReplayed() async {
        let frames = [#"{"type":"response.created","response":{"id":"r"}}"#,
            #"{"type":"response.output_text.delta","item_id":"m","delta":"Already shown"}"#,
            #"{"type":"response.output_item.done","item":{"type":"function_call","call_id":"c","name":"exec_command","arguments":"{}"}}"#]
        for frame in frames {
            let requests = Mutex(0)
            let connection = Mutex<StubModelProtocol.Handle?>(nil)
            let inspect: @Sendable (URLRequest) -> Void = { _ in requests.withLock { $0 += 1 } }
            let client = retryClient([.init(body: ModelStreamParserTests.sse(frame), keepOpen: true, inspect: inspect,
                                           onStart: { value in connection.withLock { $0 = value } }),
                .init(body: ModelStreamParserTests.sse(ModelStreamParserTests.completed), inspect: inspect)], policy: .init(delays: [.zero]))
            var events: [ModelEvent] = []
            do {
                for try await event in client.stream(body: Data()) {
                    events.append(event)
                    // Fail only after the consumer received the event, not before URLSession forwards its buffered body.
                    connection.withLock { $0 }?.fail(with: .notConnectedToInternet)
                }
                XCTFail("Partial response completed")
            } catch { XCTAssertEqual(error as? ModelError, .transport(code: -1009)) }
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(requests.withLock { $0 }, 1)
        }
    }

    @MainActor
    func testCancellationDuringBackoffStopsWithoutAnotherAttempt() async throws {
        let sleeping = expectation(description: "backoff started"), cancelled = expectation(description: "backoff cancelled")
        let requests = Mutex(0)
        let client = retryClient([.init(networkError: .notConnectedToInternet, inspect: { _ in requests.withLock { $0 += 1 } })],
            policy: .init(delays: [.seconds(30)]), sleep: { _ in
                sleeping.fulfill()
                do { try await Task.sleep(for: .seconds(30)) }
                catch { cancelled.fulfill(); throw error }
            })
        let task = Task { for try await _ in client.stream(body: Data()) {} }
        await fulfillment(of: [sleeping], timeout: 2)
        task.cancel()
        do { try await task.value; XCTFail("Cancelled retry completed") }
        catch { XCTAssertTrue(error is CancellationError) }
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertEqual(requests.withLock { $0 }, 1)
    }

    func testRetryEligibilityExcludesProtocolAccountAndExpiredWindowFailures() {
        let policy = ModelRetryPolicy(delays: [.seconds(2)])
        for error: Error in [ModelError.http(status: 400, message: nil), ModelError.http(status: 503, message: nil),
            ModelError.signInExpired, ModelError.rateLimited(retryAt: nil), ModelError.malformedEvent,
            ModelError.streamEndedEarly, ModelError.failed(code: "invalid_field", message: nil),
            CancellationError(), URLError(.cancelled), URLError(.secureConnectionFailed)] {
            XCTAssertNil(policy.next(error: error, retries: 0, elapsed: .zero, responseStarted: false))
        }
        let offline = ModelError.transport(code: -1009)
        XCTAssertNotNil(policy.next(error: offline, retries: 0, elapsed: .zero, responseStarted: false))
        XCTAssertNil(policy.next(error: offline, retries: 1, elapsed: .zero, responseStarted: false))
        XCTAssertNil(policy.next(error: offline, retries: 0, elapsed: .seconds(44), responseStarted: false))
        XCTAssertNil(policy.next(error: offline, retries: 0, elapsed: .zero, responseStarted: true))
    }

    private func retryClient(_ replies: [StubModelProtocol.Reply], policy: ModelRetryPolicy,
                             sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in try Task.checkCancellation() }) -> ModelClient {
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [StubModelProtocol.self]
        return ModelClient(authorizer: RetryEndpoints(replies.map(StubModelProtocol.register)), configuration: configuration,
                           retry: policy, sleep: sleep)
    }
}

private actor RetryEndpoints: ModelAuthorizing {
    var urls: [URL]
    init(_ urls: [URL]) { self.urls = urls }
    func authorization() throws -> ModelAuthorization {
        guard !urls.isEmpty else { throw ModelError.invalidResponse }
        return .init(endpoint: urls.removeFirst(), headers: [:])
    }
}
