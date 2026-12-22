import Foundation
import Synchronization
import XCTest
@testable import Oko

final class ModelClientTests: XCTestCase {
    func testInitializationPreservesCallerConfiguration() {
        let configuration = URLSessionConfiguration.ephemeral
        let cache = URLCache(memoryCapacity: 1024, diskCapacity: 0)
        configuration.urlCache = cache
        configuration.httpShouldSetCookies = true
        configuration.timeoutIntervalForRequest = 17
        let client = ModelClient(authorizer: StubAuthorizer(url: URL(string: "https://model.invalid")!), configuration: configuration)
        withExtendedLifetime(client) {
            XCTAssertTrue(configuration.urlCache === cache)
            XCTAssertTrue(configuration.httpShouldSetCookies)
            XCTAssertEqual(configuration.timeoutIntervalForRequest, 17)
        }
    }

    func testPostsReplayBytesAndStreamsText() async throws {
        let request = Data(#"{ "model": "fixture", "input": [] }"#.utf8)
        let client = Self.client(.init(body: ModelStreamParserTests.sse(
            #"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"Hi"}"#, ModelStreamParserTests.completed), inspect: {
                XCTAssertEqual($0.httpMethod, "POST")
                XCTAssertEqual($0.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-secret")
                XCTAssertEqual($0.value(forHTTPHeaderField: "Accept"), "text/event-stream")
                XCTAssertEqual(StubModelProtocol.postedBody($0), request)
            }))
        let events = try await client.stream(body: request).reduce(into: [ModelEvent]()) { $0.append($1) }
        XCTAssertEqual(events, [.textDelta(itemID: "msg_fixture", phase: .unspecified, text: "Hi"), .finished(.init(inputTokens: 24, cachedInputTokens: 8, reasoningTokens: 2, outputTokens: 6))])
    }

    func testHTTPFailuresAndRedaction() async {
        await Self.assertError(.init(status: 401), .signInExpired)
        await Self.assertError(.init(status: 429, headers: ["Retry-After": "Wed, 21 Oct 2037 07:28:00 GMT"]),
                               .rateLimited(retryAt: ISO8601DateFormatter().date(from: "2037-10-21T07:28:00Z")))
        await Self.assertError(.init(status: 429, body: Data(#"{"error":{"resets_at":2000000000}}"#.utf8)),
                               .rateLimited(retryAt: Date(timeIntervalSince1970: 2_000_000_000)))
        await Self.assertError(.init(status: 429), .rateLimited(retryAt: nil))
        await Self.assertError(.init(status: 429, body: Data(#"{"error":{"code":"insufficient_quota","message":"You exceeded your current quota."}}"#.utf8)),
                               .http(status: 429, message: "You exceeded your current quota."))
        await Self.assertError(.init(status: 403, body: Data(#"{"detail":"Rejected fixture-secret"}"#.utf8)),
                               .http(status: 403, message: "Rejected [redacted]"))
        await Self.assertError(.init(status: 503, body: Data(#"{"error":{"message":"Unavailable"}}"#.utf8)),
                               .http(status: 503, message: "Unavailable"))
    }

    func testStreamFailuresAndPrematureEOF() async {
        await Self.assertError(.init(body: ModelStreamParserTests.sse(#"{"type":"response.failed","response":{"error":{"code":"denied","message":"Bearer fixture-secret"}}}"#)),
                               .failed(code: "denied", message: "[redacted]"))
        await Self.assertError(.init(body: ModelStreamParserTests.sse(#"{"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}"#)),
                               .incomplete(reason: "max_output_tokens"))
        await Self.assertError(.init(body: Data("data: {\"type\":\"response.comp".utf8)), .streamEndedEarly)
    }

    @MainActor
    func testCancellingConsumerCancelsInFlightRequest() async {
        let received = expectation(description: "received a text delta")
        let stopped = expectation(description: "URLProtocol stopped")
        let client = Self.client(.init(body: ModelStreamParserTests.sse(#"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"Hi"}"#),
                                      keepOpen: true, onStop: { stopped.fulfill() }))
        let task = Task {
            for try await event in client.stream(body: Data()) {
                if event == .textDelta(itemID: "msg_fixture", phase: .unspecified, text: "Hi") { received.fulfill() }
            }
        }
        await fulfillment(of: [received], timeout: 2)
        task.cancel()
        do { try await task.value; XCTFail("Cancellation returned a normal end of stream") }
        catch { XCTAssertTrue(error is CancellationError) }
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testInitialResponseTimeoutFailsBeforeHeadersAndBeforeFirstByte() async {
        let headerStopped = expectation(description: "pre-header request stopped")
        let preHeader = Self.client(.init(sendHeaders: false, keepOpen: true, onStop: { headerStopped.fulfill() }),
                                    initialTimeout: 0.08, retry: .init(delays: []))
        do {
            for try await _ in preHeader.stream(body: Data()) {}
            XCTFail("Expected pre-header timeout")
        } catch { XCTAssertEqual(error as? ModelError, .transport(code: URLError.timedOut.rawValue)) }
        await fulfillment(of: [headerStopped], timeout: 2)

        let bodyStopped = expectation(description: "post-header empty body request stopped")
        let postHeader = Self.client(.init(body: Data(), sendHeaders: true, keepOpen: true, onStop: { bodyStopped.fulfill() }),
                                     initialTimeout: 0.08, retry: .init(delays: []))
        do {
            for try await _ in postHeader.stream(body: Data()) {}
            XCTFail("Expected pre-first-byte timeout")
        } catch { XCTAssertEqual(error as? ModelError, .transport(code: URLError.timedOut.rawValue)) }
        await fulfillment(of: [bodyStopped], timeout: 2)
    }

    func testQuietReasoningAfterFirstByteDoesNotTimeOutAndTCPCloseStillEndsStream() async throws {
        let connection = Mutex<StubModelProtocol.Handle?>(nil)
        let started = expectation(description: "first byte arrived")
        let client = Self.client(.init(body: ModelStreamParserTests.sse(#"{"type":"response.created","response":{"id":"resp_fixture"}}"#),
                                       keepOpen: true, onStart: { proto in connection.withLock { $0 = proto } }),
                                 initialTimeout: 0.05, retry: .init(delays: []))
        let task = Task {
            var events: [ModelEvent] = []
            for try await event in client.stream(body: Data()) {
                events.append(event)
                if case .started = event { started.fulfill() }
            }
            return events
        }
        await fulfillment(of: [started], timeout: 2)
        try await Task.sleep(for: .milliseconds(200))
        connection.withLock { $0 }?.send(ModelStreamParserTests.sse(
            #"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"Done"}"#, ModelStreamParserTests.completed))
        connection.withLock { $0 }?.finish()
        let events = try await task.value
        XCTAssertEqual(events, [
            .started(responseID: "resp_fixture"),
            .textDelta(itemID: "msg_fixture", phase: .unspecified, text: "Done"),
            .finished(.init(inputTokens: 24, cachedInputTokens: 8, reasoningTokens: 2, outputTokens: 6))
        ])

        let dropConnection = Mutex<StubModelProtocol.Handle?>(nil)
        let dropStarted = expectation(description: "drop stream first byte arrived")
        let dropping = Self.client(.init(body: ModelStreamParserTests.sse(#"{"type":"response.created","response":{"id":"resp_drop"}}"#),
                                         keepOpen: true, onStart: { proto in dropConnection.withLock { $0 = proto } }),
                                   initialTimeout: 0.05, retry: .init(delays: []))
        let dropTask = Task {
            for try await event in dropping.stream(body: Data()) {
                if case .started = event { dropStarted.fulfill() }
            }
        }
        await fulfillment(of: [dropStarted], timeout: 2)
        try await Task.sleep(for: .milliseconds(150))
        dropConnection.withLock { $0 }?.fail(with: .networkConnectionLost)
        do {
            try await dropTask.value
            XCTFail("Expected TCP drop to fail stream")
        } catch { XCTAssertEqual(error as? ModelError, .streamEndedEarly) }
    }

    private static func assertError(_ reply: StubModelProtocol.Reply, _ expected: ModelError, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            for try await _ in client(reply).stream(body: Data()) {}
            XCTFail("Expected an error", file: file, line: line)
        } catch { XCTAssertEqual(error as? ModelError, expected, file: file, line: line) }
    }

    private static func client(_ reply: StubModelProtocol.Reply,
                               initialTimeout: TimeInterval = ModelClient.initialResponseTimeout,
                               retry: ModelRetryPolicy = .init()) -> ModelClient {
        let url = StubModelProtocol.register(reply)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubModelProtocol.self]
        configuration.timeoutIntervalForRequest = 5
        return ModelClient(authorizer: StubAuthorizer(url: url), configuration: configuration, retry: retry, initialTimeout: initialTimeout)
    }
}

private struct StubAuthorizer: ModelAuthorizing {
    let url: URL
    func authorization() async throws -> ModelAuthorization { .init(endpoint: url, headers: ["Authorization": "Bearer fixture-secret"]) }
}
