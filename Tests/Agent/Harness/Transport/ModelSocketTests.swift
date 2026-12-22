import Foundation
import Synchronization
import XCTest
@testable import Oko

final class ModelSocketTests: XCTestCase {
    private static let created = #"{"type":"response.created","response":{"id":"resp_fixture"}}"#
    private static let delta = #"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"Hi"}"#
    private static let body = Data(#"{"model":"fixture","input":[],"stream":true}"#.utf8)
    private static let finished = ModelEvent.finished(.init(inputTokens: 24, cachedInputTokens: 8, reasoningTokens: 2, outputTokens: 6))
    private static let answer: [ModelEvent] = [.started(responseID: "resp_fixture"),
                                               .textDelta(itemID: "msg_fixture", phase: .unspecified, text: "Hi"), finished]
    private static let httpEvents: [ModelEvent] = [.textDelta(itemID: "msg_fixture", phase: .unspecified, text: "Hi"), finished]
    private static var turn: [FakeSocket.Step] { [.frame(created), .frame(delta), .frame(ModelStreamParserTests.completed)] }
    private static var httpAnswer: StubModelProtocol.Reply { .init(body: ModelStreamParserTests.sse(delta, ModelStreamParserTests.completed)) }

    func testRequestsShareOneSocketAsResponseCreateEvents() async throws {
        let sockets = FakeSockets([[Self.turn, Self.turn]])
        let client = Self.client(sockets)
        let first = try await Self.collect(client)
        let second = try await Self.collect(client)
        XCTAssertEqual(first.events, Self.answer)
        XCTAssertEqual(second.events, Self.answer)
        XCTAssertEqual(sockets.requests.count, 1)
        XCTAssertEqual(sockets.requests.first?.url?.scheme, "wss")
        XCTAssertEqual(sockets.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-secret")
        XCTAssertEqual(first.connections.map(\.transport), [.socket])
        XCTAssertEqual(first.connections.first?.reused, false)
        XCTAssertEqual(second.connections, [.init(transport: .socket, reused: true)])
        let sent = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(sockets.opened.first?.sent.first))
        XCTAssertEqual(sent["type"], .string("response.create"))
        XCTAssertEqual(sent["stream"], .null)
        XCTAssertEqual(sent["model"], .string("fixture"))
    }

    func testSocketTimingIsRequestScopedAndDoesNotChangeModelEvents() async throws {
        let metadata = #"{"type":"codex.response.metadata","headers":{"private":"fixture-secret"}}"#
        let timing = #"{"type":"responsesapi.websocket_timing","timing_metrics":{"pre_inference_ms":486.7,"server_timing_total_ms":2600,"unknown":99}}"#
        let first: [FakeSocket.Step] = [.frame(metadata), .frame(Self.created), .frame(Self.delta),
                                      .frame(timing), .frame(ModelStreamParserTests.completed)]
        let sockets = FakeSockets([[first, [.frame(timing)] + Self.turn]])
        let client = Self.client(sockets)
        var diagnostics = HarnessTurnDiagnostics(diagnostics: nil, context: nil)

        func run(_ stamp: HarnessTurnDiagnostics.ConnectionStamp) async throws -> ModelSocketTiming {
            var events: [ModelEvent] = []
            for try await event in client.stream(body: Self.body, onConnection: stamp.record,
                                                 onSocketTiming: stamp.recordSocketTiming) { events.append(event) }
            XCTAssertEqual(events, Self.answer)
            return try XCTUnwrap(stamp.snapshot.socketTiming)
        }

        let observed = try await run(diagnostics.begin(history: [], body: Self.body))
        XCTAssertNotNil(observed.sentMS)
        XCTAssertEqual(observed.firstFrameMS, try XCTUnwrap(observed.metadataMS))
        XCTAssertEqual(observed.lastFrameBeforeCreatedMS, observed.metadataMS)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(observed.createdMS), try XCTUnwrap(observed.metadataMS))
        XCTAssertEqual(observed.provider?.preInferenceMS, 486.7)
        XCTAssertEqual(observed.provider?.totalMS, 2600)
        let encoded = String(decoding: try JSONEncoder().encode(observed), as: UTF8.self)
        XCTAssertFalse(encoded.contains("fixture-secret"))
        XCTAssertFalse(encoded.contains("unknown"))

        let next = try await run(diagnostics.begin(history: [], body: Self.body))
        XCTAssertNotNil(next.lastFrameBeforeCreatedMS)
        XCTAssertNil(next.metadataMS)
        XCTAssertNil(next.provider, "Timing received before response.created must not carry over from the previous response")
        XCTAssertEqual(sockets.opened.count, 1)
    }

    /// Each piece must come out before the next one goes in, so a piece that waits for the end never gets out.
    func testEachPieceOfTextLeavesTheSocketBeforeTheNextArrives() async throws {
        let sockets = FakeSockets([[[.frame(Self.created)]]])
        var diagnostics = HarnessTurnDiagnostics(diagnostics: nil, context: nil)
        let stamp = diagnostics.begin(history: [], body: Self.body)
        let heard = Recorded<String>()
        let listening = Task {
            for try await event in Self.client(sockets).stream(body: Self.body, onSocketTiming: stamp.recordSocketTiming) {
                if case .textDelta(_, _, let text) = event { heard.append(text) }
            }
        }
        try await Self.until { sockets.opened.first?.sent.count == 1 }
        let socket = try XCTUnwrap(sockets.opened.first)
        let pieces = ["Once ", "upon ", "a ", "time."]
        for (index, piece) in pieces.enumerated() {
            socket.feed(.frame(#"{"type":"response.output_text.delta","item_id":"msg_fixture","delta":"\#(piece)"}"#))
            try await Self.until { heard.all.count == index + 1 }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(heard.all, pieces)
        socket.feed(.frame(ModelStreamParserTests.completed))
        try await listening.value
        let timing = try XCTUnwrap(stamp.snapshot.socketTiming)
        XCTAssertEqual(timing.textFrames, pieces.count)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(timing.lastTextMS) - XCTUnwrap(timing.firstTextMS), 60,
                                    "The journal must show when each piece arrived, not when the answer ended")
    }

    func testAHeldAnswerIsMarkedInTheJournalWithoutChangingItsEvents() async throws {
        func timing(_ created: String, _ delta: String) async throws -> ModelSocketTiming {
            let sockets = FakeSockets([[[.frame(created), .frame(delta), .frame(ModelStreamParserTests.completed)]]])
            var diagnostics = HarnessTurnDiagnostics(diagnostics: nil, context: nil)
            let stamp = diagnostics.begin(history: [], body: Self.body)
            var events: [ModelEvent] = []
            for try await event in Self.client(sockets).stream(body: Self.body, onSocketTiming: stamp.recordSocketTiming) { events.append(event) }
            XCTAssertEqual(events, Self.answer)
            return try XCTUnwrap(stamp.snapshot.socketTiming)
        }
        func marked(_ frame: String, _ field: String) -> String { frame.dropLast() + #","safety_buffering":"# + field + "}" }
        let notice = #"{"use_cases":["cyber"],"reasons":["user_risk","A whole sentence."],"retry_model":"gpt-fixture"}"#

        let held = try await timing(marked(Self.created, notice), marked(Self.delta, notice))
        XCTAssertEqual(held.held?.useCases, ["cyber"])
        XCTAssertEqual(held.held?.reasons, ["user_risk", "other"])
        XCTAssertEqual(held.textFrames, 1)
        XCTAssertEqual(held.firstTextMS, held.lastTextMS)
        // The notice can also start with the text, and `false` on every frame means the answer streams.
        let late = try await timing(marked(Self.created, "false"), marked(Self.delta, notice))
        XCTAssertNotNil(late.held)
        let free = try await timing(marked(Self.created, "false"), marked(Self.delta, "false"))
        XCTAssertNil(free.held)
    }

    func testPrepareOpensTheSocketBeforeTheRequest() async throws {
        let sockets = FakeSockets([[Self.turn]])
        let client = Self.client(sockets)
        await client.prepareConnection()
        try await Self.until { sockets.requests.count == 1 }
        let result = try await Self.collect(client)
        XCTAssertEqual(result.events, Self.answer)
        XCTAssertEqual(sockets.requests.count, 1)
        XCTAssertEqual(result.connections.map(\.transport), [.socket])
    }

    func testPreparationSendsNoModelRequestAndRepeatedPressesReuseTheReadySocket() async throws {
        let sockets = FakeSockets([[Self.turn]])
        let client = Self.client(sockets)
        await client.prepareConnection()
        try await Self.until { sockets.requests.count == 1 }
        // A second press checks the connection with a ping, without a response.create.
        for _ in 0..<200 {
            await client.prepareConnection()
            if (sockets.opened.first?.pings ?? 0) > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertGreaterThan(sockets.opened.first?.pings ?? 0, 0)
        XCTAssertTrue(sockets.opened.first?.sent.isEmpty == true)
        XCTAssertEqual(sockets.requests.count, 1)
        let result = try await Self.collect(client)
        XCTAssertEqual(result.events, Self.answer)
        XCTAssertEqual(result.connections, [.init(transport: .socket, reused: true)])
        XCTAssertEqual(sockets.opened.first?.sent.count, 1)
        await client.closeConnection()
    }

    func testPreparationForAProviderWithoutASocketOpensItsHTTPConnectionWithoutCredentials() async throws {
        let sockets = FakeSockets([])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WarmUpProtocol.self]
        WarmUpProtocol.requests.withLock { $0 = [] }
        let client = ModelClient(authorizer: HTTPOnlyCredentials(), configuration: configuration,
                                 socket: ModelSocket(connector: sockets.connector))
        await client.prepareConnection()
        try await Self.until { !WarmUpProtocol.requests.withLock(\.isEmpty) }
        let warm = try XCTUnwrap(WarmUpProtocol.requests.withLock(\.first))
        XCTAssertEqual(warm.httpMethod, "HEAD")
        XCTAssertEqual(warm.url?.absoluteString, "https://warm.invalid/")
        XCTAssertNil(warm.value(forHTTPHeaderField: "x-api-key"), "Warming the connection never sends the key")
        XCTAssertTrue(sockets.requests.isEmpty)
    }

    func testClosingWhilePreparationAuthorizesCannotReopenTheSocket() async throws {
        let sockets = FakeSockets([[Self.turn]])
        let authorization = HeldPreparationAuthorization()
        let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: sockets.connector))
        await client.prepareConnection()
        for _ in 0..<200 {
            if await authorization.waiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let waiting = await authorization.waiting
        XCTAssertTrue(waiting)
        await client.prepareConnection(); await client.prepareConnection()
        try await Task.sleep(for: .milliseconds(10))
        let calls = await authorization.calls
        XCTAssertEqual(calls, 1, "Repeated presses coalesce preparation while authorization is pending")
        await client.closeConnection()
        await authorization.release()
        // Allow the deliberately cancellation-insensitive authorizer to return after close.
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(sockets.requests.isEmpty, "Late authentication must not resurrect a retired connection")
        await client.closeConnection()
    }

    func testPreparationOpeningFailureStillAllowsTheRealRequestOverHTTP() async throws {
        let sockets = FakeSockets([], failing: true)
        let client = Self.client(sockets, http: [nil, Self.httpAnswer])
        await client.prepareConnection()
        try await Self.until { sockets.requests.count == 1 }
        let result = try await Self.collect(client)
        XCTAssertEqual(result.events, Self.httpEvents)
        XCTAssertEqual(result.connections.map(\.transport), [.http])
        XCTAssertTrue([ModelConnection.Fallback.openFailed, .coolingDown].contains(result.connections.first?.fallback ?? .busy))
        XCTAssertEqual(sockets.requests.count, 1)
        await client.closeConnection()
    }

    func testClosingDuringHandshakeClosesLateConnectionAndNextPressCanPrepare() async throws {
        let sockets = FakeSockets([[Self.turn], [Self.turn]])
        let gate = PreparationHandshakeGate()
        let connector = sockets.connector
        let socket = ModelSocket(connector: { request in
            let connection = try await connector(request)
            await gate.wait()
            return connection
        })
        let client = ModelClient(authorizer: Credentials(endpoints: [], tokens: ["fixture"]), socket: socket)
        await client.prepareConnection()
        for _ in 0..<200 {
            if await gate.waiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let waiting = await gate.waiting; XCTAssertTrue(waiting)
        await client.closeConnection()
        await gate.release()
        try await Self.until { sockets.opened.first?.closed == true }
        XCTAssertTrue(sockets.opened.first?.sent.isEmpty == true)
        await client.prepareConnection()
        try await Self.until { sockets.requests.count == 2 }
        let result = try await Self.collect(client)
        XCTAssertEqual(result.events, Self.answer)
        XCTAssertEqual(result.connections.map(\.transport), [.socket])
        await client.closeConnection()
    }

    func testSocketThatCannotOpenFallsBackToHTTPAndRestsBeforeRetrying() async throws {
        let sockets = FakeSockets([], failing: true)
        let client = Self.client(sockets, http: [Self.httpAnswer, Self.httpAnswer])
        let first = try await Self.collect(client)
        let second = try await Self.collect(client)
        XCTAssertEqual(first.events, Self.httpEvents)
        XCTAssertEqual(second.events, Self.httpEvents)
        XCTAssertEqual(first.connections, [.init(transport: .http, fallback: .openFailed)])
        XCTAssertEqual(second.connections, [.init(transport: .http, fallback: .coolingDown)])
        XCTAssertEqual(sockets.requests.count, 1)
    }

    func testOfflineSocketAndHTTPRecoverWithinTheSameTurn() async throws {
        let sockets = FakeSockets([], failing: true)
        let client = Self.client(sockets, http: [.init(networkError: .notConnectedToInternet), Self.httpAnswer],
                                 retry: .init(delays: [.zero]))
        let result = try await Self.collect(client)
        XCTAssertEqual(result.events, [.retrying(.init(attempt: 1, delayMS: 0, code: -1009))] + Self.httpEvents)
        XCTAssertEqual(result.connections.map(\.transport), [.http, .http])
        XCTAssertEqual(result.connections.map(\.fallback), [.openFailed, .coolingDown])
        XCTAssertEqual(sockets.requests.count, 1, "Socket cooldown does not prevent the HTTP recovery")
        await client.closeConnection()
    }

    func testRejectionBeforeTheResponseStartsRetriesOverHTTP() async throws {
        let refusal = #"{"type":"error","status":400,"error":{"code":"websocket_connection_limit_reached","message":"limit"}}"#
        let sockets = FakeSockets([[[.frame(refusal)]]])
        let result = try await Self.collect(Self.client(sockets, http: [Self.httpAnswer]))
        XCTAssertEqual(result.events, Self.httpEvents)
        XCTAssertEqual(result.connections.map(\.transport), [.socket, .http])
        XCTAssertEqual(result.connections.last?.fallback, .rejected)
        XCTAssertEqual(sockets.opened.first?.closed, true)
    }

    func testServerCloseIsNoticedAtOnceAndTheNextRequestOpensAFreshSocket() async throws {
        let sockets = FakeSockets([[Self.turn], [Self.turn]])
        let client = Self.client(sockets)
        _ = try await Self.collect(client)
        sockets.opened.first?.close() // The server closes the idle socket; the pending receive fails.
        // A request racing the close falls back to HTTP; this one comes after the reader noticed.
        try await Task.sleep(for: .milliseconds(100))
        let next = try await Self.collect(client)
        XCTAssertEqual(next.events, Self.answer)
        XCTAssertEqual(next.connections.map(\.transport), [.socket])
        XCTAssertEqual(next.connections.first?.reused, false)
        XCTAssertEqual(sockets.requests.count, 2)
    }

    func testHalfOpenSocketUsesHTTPWithoutRestingTheSocketPath() async throws {
        let sockets = FakeSockets([[Self.turn], [Self.turn]])
        let client = Self.client(sockets, http: [nil, Self.httpAnswer, nil])
        _ = try await Self.collect(client)
        sockets.opened.first?.breakSending() // Looks open, but nothing gets through.
        let fallback = try await Self.collect(client)
        XCTAssertEqual(fallback.events, Self.httpEvents)
        XCTAssertEqual(fallback.connections, [.init(transport: .socket, reused: true),
            .init(transport: .http, fallback: .dropped, failureCode: URLError.networkConnectionLost.rawValue)])
        let next = try await Self.collect(client)
        XCTAssertEqual(next.events, Self.answer)
        XCTAssertEqual(sockets.requests.count, 2)
    }

    func testPrepareReplacesASocketThatStoppedAnsweringPings() async throws {
        let sockets = FakeSockets([[Self.turn], [Self.turn]])
        let client = Self.client(sockets)
        _ = try await Self.collect(client)
        sockets.opened.first?.breakPings()
        await client.prepareConnection() // The talk key goes down.
        try await Self.until { sockets.requests.count == 2 }
        let next = try await Self.collect(client)
        XCTAssertEqual(next.events, Self.answer)
        XCTAssertEqual(next.connections.map(\.transport), [.socket])
        XCTAssertEqual(sockets.opened.first?.closed, true)
    }

    func testDropAfterTheResponseStartsEndsTheStreamEarly() async {
        // No HTTP reply is registered, so a wrong retry would fail differently.
        let sockets = FakeSockets([[[.frame(Self.created), .frame(Self.delta), .drop]]])
        var events: [ModelEvent] = []
        do {
            for try await event in Self.client(sockets).stream(body: Self.body) { events.append(event) }
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error as? ModelError, .streamEndedEarly) }
        XCTAssertEqual(events, Array(Self.answer.prefix(2)))
    }

    @MainActor
    func testCancellingTheConsumerClosesTheSocket() async throws {
        let sockets = FakeSockets([[[.frame(Self.created), .frame(Self.delta)]], [Self.turn]])
        let client = Self.client(sockets)
        let received = expectation(description: "text arrived")
        let task = Task {
            for try await event in client.stream(body: Self.body) {
                if case .textDelta = event { received.fulfill() }
            }
        }
        await fulfillment(of: [received], timeout: 2)
        task.cancel()
        do { try await task.value; XCTFail("Cancellation returned a normal end of stream") }
        catch { XCTAssertTrue(error is CancellationError) }
        try await Self.until { sockets.opened.first?.closed == true }
        try await Task.sleep(for: .milliseconds(100)) // Let the cancelled request release the socket.
        let next = try await Self.collect(client)
        XCTAssertEqual(next.events, Self.answer)
        XCTAssertEqual(sockets.requests.count, 2)
    }

    func testNewCredentialsReplaceTheSocket() async throws {
        let sockets = FakeSockets([[Self.turn], [Self.turn]])
        let client = Self.client(sockets, tokens: ["first-token", "second-token"])
        _ = try await Self.collect(client)
        let second = try await Self.collect(client)
        XCTAssertEqual(second.events, Self.answer)
        XCTAssertEqual(sockets.requests.map { $0.value(forHTTPHeaderField: "Authorization") },
                       ["Bearer first-token", "Bearer second-token"])
        XCTAssertEqual(sockets.opened.first?.closed, true)
    }

    func testQuietSocketIsPingedThenClosed() async throws {
        let sockets = FakeSockets([[Self.turn]])
        let client = Self.client(sockets, policy: .init(idleTimeout: 0.3, pingInterval: 0.05))
        _ = try await Self.collect(client)
        try await Self.until { sockets.opened.first?.closed == true }
        XCTAssertGreaterThan(sockets.opened.first?.pings ?? 0, 0)
        await client.closeConnection() // Keeps the client, and so the socket's owner, alive until here.
    }

    func testReleasingTheClientClosesItsSocket() async throws {
        let sockets = FakeSockets([[Self.turn]])
        _ = try await Self.collect(Self.client(sockets))
        try await Self.until { sockets.opened.first?.closed == true }
    }

    @MainActor
    func testBusySocketSendsAConcurrentRequestOverHTTP() async throws {
        let sockets = FakeSockets([[[.frame(Self.created), .frame(Self.delta)]]])
        let client = Self.client(sockets, http: [nil, Self.httpAnswer])
        let received = expectation(description: "first request streaming")
        let first = Task {
            for try await event in client.stream(body: Self.body) {
                if case .textDelta = event { received.fulfill() }
            }
        }
        await fulfillment(of: [received], timeout: 2)
        await client.prepareConnection() // A shortcut during streaming must not send a model warm-up.
        let second = try await Self.collect(client)
        XCTAssertEqual(second.events, Self.httpEvents)
        XCTAssertEqual(second.connections, [.init(transport: .http, fallback: .busy)])
        first.cancel()
        _ = try? await first.value
    }

    func testSocketFailuresAreRedacted() async {
        let failure = #"{"type":"response.failed","response":{"error":{"code":"denied","message":"Bearer fixture-secret"}}}"#
        let sockets = FakeSockets([[[.frame(Self.created), .frame(failure)]]])
        do { _ = try await Self.collect(Self.client(sockets)); XCTFail("Expected an error") }
        catch { XCTAssertEqual(error as? ModelError, .failed(code: "denied", message: "[redacted]")) }
    }

    func testSilentSocketTimesOutLikeHTTP() async {
        let sockets = FakeSockets([[[.frame(Self.created)]]])
        do { _ = try await Self.collect(Self.client(sockets, policy: .init(messageTimeout: 0.2))); XCTFail("Expected a timeout") }
        catch { XCTAssertEqual(error as? ModelError, .transport(code: URLError.timedOut.rawValue)) }
    }

    func testSilentSocketBeforeResponseCreatedTimesOutWithoutHTTPFallback() async {
        let httpHit = Mutex(false)
        let httpReply = StubModelProtocol.Reply(body: ModelStreamParserTests.sse(Self.delta, ModelStreamParserTests.completed),
                                                inspect: { _ in httpHit.withLock { $0 = true } })
        let sockets = FakeSockets([[[]]]) // Accepts send, never emits response.created.
        let client = Self.client(sockets, http: [httpReply], policy: .init(messageTimeout: 0.2), retry: .disabled)
        do {
            _ = try await Self.collect(client)
            XCTFail("Expected a watchdog timeout without HTTP fallback")
        } catch {
            XCTAssertEqual(error as? ModelError, .transport(code: URLError.timedOut.rawValue))
        }
        XCTAssertFalse(httpHit.withLock { $0 }, "A socket watchdog timeout must not trigger a second HTTP timeout")
    }

    func testHeaderObserversUseHTTP() async throws {
        let sockets = FakeSockets([])
        let connections = Recorded<ModelConnection>()
        var events: [ModelEvent] = []
        for try await event in Self.client(sockets, http: [Self.httpAnswer])
            .stream(body: Self.body, onHeaders: { _ in }, onConnection: { connections.append($0) }) { events.append(event) }
        XCTAssertEqual(events, Self.httpEvents)
        XCTAssertEqual(connections.all, [.init(transport: .http, fallback: .headersRequested)])
        XCTAssertTrue(sockets.requests.isEmpty)
    }

    func testResponseCreateEventDropsTransportFields() throws {
        let event = try XCTUnwrap(ModelSocket.createEvent(from: Data(#"{"model":"m","input":[],"stream":true,"background":false}"#.utf8)))
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: event),
                       .object(["type": .string("response.create"), "model": .string("m"), "input": .array([])]))
        XCTAssertNil(ModelSocket.createEvent(from: Data("[]".utf8)))
    }

    private static func collect(_ client: ModelClient) async throws -> (events: [ModelEvent], connections: [ModelConnection]) {
        let connections = Recorded<ModelConnection>()
        var events: [ModelEvent] = []
        for try await event in client.stream(body: body, onConnection: { connections.append($0) }) { events.append(event) }
        return (events, connections.all)
    }

    /// `http` lists one endpoint per authorization, in order; nil leaves that endpoint without an HTTP reply.
    private static func client(_ sockets: FakeSockets, http: [StubModelProtocol.Reply?] = [], tokens: [String] = ["fixture-secret"],
                               policy: ModelSocket.Policy = .init(), retry: ModelRetryPolicy = .init()) -> ModelClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubModelProtocol.self]
        configuration.timeoutIntervalForRequest = 5
        return ModelClient(authorizer: Credentials(endpoints: http.map { $0.map(StubModelProtocol.register) }, tokens: tokens),
                           configuration: configuration, socket: ModelSocket(connector: sockets.connector, policy: policy), retry: retry)
    }

    private static func until(_ condition: @Sendable () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition not met in time", file: file, line: line)
    }
}

private actor Credentials: ModelAuthorizing {
    private var endpoints: [URL?]
    private var tokens: [String]
    init(endpoints: [URL?], tokens: [String]) { self.endpoints = endpoints; self.tokens = tokens }

    func authorization() -> ModelAuthorization {
        let endpoint = (endpoints.isEmpty ? nil : endpoints.removeFirst()) ?? URL(string: "https://model.invalid/unregistered")!
        let token = tokens.count > 1 ? tokens.removeFirst() : tokens[0]
        return .init(endpoint: endpoint, headers: ["Authorization": "Bearer " + token])
    }
}

/// Ignores cancellation intentionally, to reproduce a late authorization callback.
private struct HTTPOnlyCredentials: ModelAuthorizing {
    func authorization() async throws -> ModelAuthorization {
        .init(endpoint: URL(string: "https://warm.invalid/v1/messages?beta=true")!,
              headers: ["x-api-key": "fixture-secret"], supportsSocket: false)
    }
}

/// Records each request to `warm.invalid` and answers it with an empty 404.
private final class WarmUpProtocol: URLProtocol, @unchecked Sendable {
    static let requests = Mutex<[URLRequest]>([])
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "warm.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.withLock { $0.append(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: "HTTP/2", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private actor HeldPreparationAuthorization: ModelAuthorizing {
    private var continuation: CheckedContinuation<ModelAuthorization, Never>?
    private(set) var calls = 0
    var waiting: Bool { continuation != nil }
    func authorization() async -> ModelAuthorization {
        calls += 1
        return await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        continuation?.resume(returning: .init(endpoint: URL(string: "https://model.invalid/responses")!, headers: [:]))
        continuation = nil
    }
}

private actor PreparationHandshakeGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    var waiting: Bool { continuation != nil }
    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        released = true; continuation?.resume(); continuation = nil
    }
}

private final class Recorded<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])
    func append(_ value: Value) { values.withLock { $0.append(value) } }
    var all: [Value] { values.withLock { $0 } }
}

/// Hands out in-memory sockets; each socket answers its sent messages with its scripted replies in order.
private final class FakeSockets: Sendable {
    private struct State {
        var scripts: [[[FakeSocket.Step]]]
        var failing: Bool
        var opened: [FakeSocket] = []
        var requests: [URLRequest] = []
    }
    private let state: Mutex<State>

    init(_ scripts: [[[FakeSocket.Step]]], failing: Bool = false) { state = Mutex(State(scripts: scripts, failing: failing)) }

    var opened: [FakeSocket] { state.withLock { $0.opened } }
    var requests: [URLRequest] { state.withLock { $0.requests } }

    var connector: ModelSocketConnector {
        { [self] request in
            try state.withLock { state in
                state.requests.append(request)
                if state.failing { throw URLError(.cannotConnectToHost) }
                let socket = FakeSocket(replies: state.scripts.isEmpty ? [] : state.scripts.removeFirst())
                state.opened.append(socket)
                return socket
            }
        }
    }
}

private final class FakeSocket: ModelSocketConnection {
    enum Step: Sendable { case frame(String), drop }
    private struct State {
        var replies: [[Step]]
        var queue: [Step] = []
        var waiter: CheckedContinuation<Step, Error>?
        var sent: [Data] = []
        var closed = false
        var pings = 0
        var sendsFail = false
        var pingsFail = false
    }
    private let state: Mutex<State>

    init(replies: [[Step]]) { state = Mutex(State(replies: replies)) }

    var sent: [Data] { state.withLock { $0.sent } }
    var closed: Bool { state.withLock { $0.closed } }
    var pings: Int { state.withLock { $0.pings } }

    /// A frame the server sends on its own time, after the request's scripted reply.
    func feed(_ step: Step) {
        let waiter = state.withLock { state -> CheckedContinuation<Step, Error>? in
            guard let waiter = state.waiter else { state.queue.append(step); return nil }
            state.waiter = nil
            return waiter
        }
        waiter?.resume(returning: step)
    }

    /// A half-open socket: receives keep waiting, but sends fail.
    func breakSending() { state.withLock { $0.sendsFail = true } }
    /// A socket that stopped answering pings.
    func breakPings() { state.withLock { $0.pingsFail = true } }

    func send(_ message: Data) async throws {
        try state.withLock { state in
            guard !state.closed, !state.sendsFail else { throw URLError(.networkConnectionLost) }
            state.sent.append(message)
            for step in state.replies.isEmpty ? [] : state.replies.removeFirst() {
                if let waiter = state.waiter { state.waiter = nil; waiter.resume(returning: step) } else { state.queue.append(step) }
            }
        }
    }

    func receive() async throws -> Data {
        let step = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Step, Error>) in
                state.withLock { state in
                    if state.closed { continuation.resume(throwing: URLError(.networkConnectionLost)) }
                    else if !state.queue.isEmpty { continuation.resume(returning: state.queue.removeFirst()) }
                    else { state.waiter = continuation }
                }
            }
        } onCancel: { close() }
        guard case .frame(let text) = step else { close(); throw URLError(.networkConnectionLost) }
        return Data(text.utf8)
    }

    func ping() async throws {
        try state.withLock { state in
            guard !state.closed, !state.pingsFail else { throw URLError(.networkConnectionLost) }
            state.pings += 1
        }
    }

    func close() {
        let waiter = state.withLock { state -> CheckedContinuation<Step, Error>? in
            state.closed = true
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume(throwing: URLError(.cancelled))
    }
}
