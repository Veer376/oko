import Foundation

/// Oko's persistent Responses connection. Over HTTP, OpenAI checks the Oko sign-in on
/// every request (about 1.5 s, measured 2026-11-18); a socket pays that once when it opens.
/// One request runs at a time. Whenever the socket cannot serve a request before anything
/// was delivered, the caller sends that request over HTTP instead.
///
/// Each socket has one reader that always keeps a receive pending: URLSession processes
/// nothing that arrives, pongs included, unless a receive is waiting. Without it pings go
/// unanswered and the server drops the socket after about two minutes.
actor ModelSocket {
    struct Policy: Sendable {
        /// DNS, a slow IPv6 fallback and the sign-in check all happen while opening.
        var openTimeout: TimeInterval = 8
        /// Kept while someone is talking to Oko; closed after this much quiet.
        var idleTimeout: TimeInterval = 10 * 60
        /// OpenAI ends sockets at 60 minutes; replace ours well before.
        var maximumAge: TimeInterval = 50 * 60
        /// Proxies drop silent sockets after about 100 seconds.
        var pingInterval: TimeInterval = 25
        /// A pong slower than this means the socket is dead.
        var pingTimeout: TimeInterval = 5
        /// Without a sign of life this recent, a request pings the socket before using it.
        var freshness: TimeInterval = 30
        /// After a failure, use HTTP for a while rather than pay for another failed attempt.
        var retryAfterFailure: TimeInterval = 2 * 60
        /// The same bound HTTP applies between stream events.
        var messageTimeout: TimeInterval = ModelClient.streamIdleTimeout
    }

    enum Outcome: Sendable, Equatable {
        case completed
        /// Nothing was delivered; send the request over HTTP. `code` is the network error, if any.
        case unavailable(ModelConnection.Fallback, code: Int? = nil)
    }

    /// What the reader and the watchdog hand to the request in flight.
    private enum Incoming: Sendable {
        case message(Data, receivedAt: ContinuousClock.Instant)
        case failed(any Error)
    }

    private struct Open {
        let connection: any ModelSocketConnection
        let authorization: ModelAuthorization
        let openedAt: ContinuousClock.Instant
        var lastUsed: ContinuousClock.Instant
        /// The last message, pong or completed response.
        var lastAlive: ContinuousClock.Instant
        /// A ping in flight; it returns nil when the socket answered, otherwise the error code.
        var check: Task<Int?, Never>?
        let reader: Task<Void, Never>
        let keepAlive: Task<Void, Never>
    }

    private struct Opening {
        let id: UUID
        let key: [String: String]
        let task: Task<(any ModelSocketConnection)?, Never>
    }

    private let connector: ModelSocketConnector
    private let policy: Policy
    private let clock = ContinuousClock()
    private var open: Open?
    private var opening: Opening?
    /// The socket owns authorization work too, so close() fences late completions.
    private var preparation: (id: UUID, task: Task<Void, Never>)?
    private var busy = false
    private var retryAt: ContinuousClock.Instant?
    /// Set only while a request is in flight; messages between requests are discarded.
    private var inbox: AsyncStream<Incoming>.Continuation?
    private var lastMessage: ContinuousClock.Instant?

    init(connector: @escaping ModelSocketConnector, policy: Policy = .init()) {
        self.connector = connector
        self.policy = policy
    }

    deinit {
        preparation?.task.cancel()
        opening?.task.cancel()
        open?.check?.cancel()
        open?.reader.cancel()
        open?.keepAlive.cancel()
        open?.connection.close()
    }

    /// Opens the socket ahead of a request. An open socket is kept for another idle period
    /// and checked, because sockets can die quietly; a dead one is reopened while the person speaks.
    /// A provider that takes no socket is handed to `httpOnly`, which can open its HTTP connection instead.
    func prepare(using authorizer: any ModelAuthorizing,
                 httpOnly: @escaping @Sendable (ModelAuthorization) -> Void = { _ in }) {
        guard !busy, !coolingDown, preparation == nil else { return }
        let id = UUID()
        let task = Task { [weak self] in
            let authorization = try? await authorizer.authorization()
            guard !Task.isCancelled else { return }
            await self?.finishPreparation(id, authorization: authorization, httpOnly: httpOnly)
        }
        preparation = (id, task)
    }

    private func finishPreparation(_ id: UUID, authorization: ModelAuthorization?,
                                   httpOnly: @Sendable (ModelAuthorization) -> Void) {
        guard preparation?.id == id else { return }
        preparation = nil
        guard !busy else { return }
        // Signed out or unavailable: release a socket opened with prior credentials.
        guard let authorization else { close(); return }
        // HTTP-only: the same release, then the request's own connection opens early.
        guard authorization.supportsSocket else { close(); httpOnly(authorization); return }
        prepare(authorization)
    }

    private func cancelPreparation() {
        preparation?.task.cancel()
        preparation = nil
    }

    private func prepare(_ authorization: ModelAuthorization) {
        guard !busy, !coolingDown else { return }
        if let current = open, usable(current, for: authorization) {
            open?.lastUsed = clock.now
            if current.check == nil { open?.check = startCheck(current.connection) }
        } else if opening?.key != authorization.headers {
            startOpening(authorization)
        }
    }

    func close() {
        cancelPreparation()
        opening?.task.cancel()
        opening = nil
        drop()
    }

    /// Streams one request. Events go to `deliver`, which returns false once the consumer
    /// is gone. `.unavailable` means nothing was delivered and the caller should use HTTP.
    func run(_ body: Data, authorization: ModelAuthorization, record: (@Sendable (JSONValue) -> Void)?,
             onConnected: @Sendable (ModelConnection) -> Void,
             onSent: (@Sendable () -> Void)? = nil,
             onTiming: (@Sendable (ModelSocketTiming.Observation) -> Void)? = nil,
             deliver: @Sendable (ModelEvent) -> Bool) async throws -> Outcome {
        guard !busy else { return .unavailable(.busy) }
        guard !coolingDown else { return .unavailable(.coolingDown) }
        guard let message = Self.createEvent(from: body) else { return .unavailable(.invalidRequest) }
        // The real request has its own authorization. A late speculative result cannot affect it.
        cancelPreparation()
        busy = true
        defer { busy = false }
        let waitStarted = clock.now
        let connection: any ModelSocketConnection
        var report = ModelConnection(transport: .socket, reused: true)
        if let current = open, usable(current, for: authorization) {
            connection = current.connection
            let stale = current.lastAlive.duration(to: clock.now) > .seconds(policy.freshness)
            if let check = current.check ?? (stale ? startCheck(connection) : nil) {
                open?.check = check
                if let failure = await check.value {
                    return try failed(ModelError.transport(code: failure), started: false, reused: true)
                }
            }
        } else {
            drop()
            if opening?.key != authorization.headers { startOpening(authorization) }
            guard let task = opening?.task, let opened = await task.value else { return .unavailable(.openFailed) }
            connection = opened
            report.reused = false
            report.waitMS = Self.milliseconds(waitStarted.duration(to: clock.now))
        }
        try Task.checkCancellation()
        // close() may have run while this request waited.
        guard open?.connection === connection else { return .unavailable(.dropped) }
        onConnected(report)

        let (messages, inbox) = AsyncStream<Incoming>.makeStream()
        self.inbox = inbox
        lastMessage = clock.now
        let watchdog = startWatchdog(inbox)
        defer { watchdog.cancel(); self.inbox = nil; inbox.finish() }
        let reused = report.reused == true
        do {
            try await connection.send(message)
            onTiming?(.sent(clock.now))
            onSent?()
        } catch { return try failed(error, started: false, reused: reused) }
        var parser = ModelStreamParser()
        var started = false
        var iterator = messages.makeAsyncIterator()
        while true {
            // AsyncStream ends its iteration when the consumer's task is cancelled.
            guard let incoming = await iterator.next() else { return try failed(CancellationError(), started: started, reused: reused) }
            let data: Data, receivedAt: ContinuousClock.Instant
            switch incoming {
            case .failed(let error):
                // A watchdog timeout after sending already spent the full messageTimeout; fail directly
                // instead of falling back to HTTP for a second full timeout window.
                let allowFallback = Self.code(of: error) != URLError.timedOut.rawValue
                return try failed(error, started: started, reused: reused, allowFallback: allowFallback)
            case .message(let value, let at): (data, receivedAt) = (value, at)
            }
            guard let frame = try? JSONDecoder().decode(JSONValue.self, from: data) else {
                if !started { onTiming?(.received(receivedAt, .other)) }
                return try failed(ModelError.malformedEvent, started: started, reused: reused)
            }
            let kind = frame["type"].string
            if !started {
                switch kind {
                // Refused before the response began, for example at the 60-minute limit.
                case "error":
                    onTiming?(.received(receivedAt, .other))
                    return try failed(ModelError.invalidResponse, started: false, reused: reused, reason: .rejected)
                case "response.created":
                    onTiming?(.received(receivedAt, .created))
                    started = true
                case "codex.response.metadata": onTiming?(.received(receivedAt, .metadata))
                default: onTiming?(.received(receivedAt, .other))
                }
            } else if let onTiming, kind == "responsesapi.websocket_timing",
                      let timing = ModelSocketTiming.Provider(frame["timing_metrics"]) {
                // The frame has no response ID. Only use it between creation and the terminal frame.
                onTiming(.provider(timing))
            }
            if let onTiming {
                if kind == "response.output_text.delta" { onTiming(.text(receivedAt)) }
                if let hold = ModelSocketTiming.Hold(frame["safety_buffering"]) { onTiming(.held(hold)) }
            }
            let event: ModelEvent?
            do { event = try parser.event(frame, record: record) } catch { return try failed(error, started: started, reused: reused) }
            guard let event else { continue }
            guard deliver(event) else { drop(); throw CancellationError() }
            if case .finished = event {
                if open?.connection === connection { open?.lastUsed = clock.now }
                return .completed
            }
        }
    }

    /// A socket turn is the HTTP request body as a `response.create` event, without transport-only fields.
    static func createEvent(from body: Data) -> Data? {
        guard case .object(var fields)? = try? JSONDecoder().decode(JSONValue.self, from: body) else { return nil }
        fields["stream"] = nil
        fields["background"] = nil
        fields["type"] = .string("response.create")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(JSONValue.object(fields))
    }

    /// The socket shares the HTTP endpoint and headers; only the scheme changes.
    static func upgradeRequest(for authorization: ModelAuthorization) -> URLRequest? {
        guard var components = URLComponents(url: authorization.endpoint, resolvingAgainstBaseURL: false) else { return nil }
        switch components.scheme {
        case "https": components.scheme = "wss"
        case "http": components.scheme = "ws"
        default: return nil
        }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        for (field, value) in authorization.headers { request.setValue(value, forHTTPHeaderField: field) }
        return request
    }

    /// Before the response starts nothing was delivered, so HTTP can retry the request.
    /// A reused socket that turns out dead says nothing about new ones, so only failures
    /// on a fresh socket, or refusals, rest the socket path. After the response starts,
    /// a broken connection means the stream ended early.
    private func failed(_ error: Error, started: Bool, reused: Bool,
                        reason: ModelConnection.Fallback = .dropped, allowFallback: Bool = true) throws -> Outcome {
        drop()
        if Task.isCancelled || error is CancellationError { throw CancellationError() }
        guard started || !allowFallback else {
            if !reused || reason == .rejected { holdOff() }
            return .unavailable(reason, code: reason == .rejected ? nil : Self.code(of: error))
        }
        if let error = error as? ModelError { throw error }
        throw ModelError.streamEndedEarly
    }

    private func startOpening(_ authorization: ModelAuthorization) {
        opening?.task.cancel()
        opening = nil
        guard let request = Self.upgradeRequest(for: authorization) else { return }
        let id = UUID(), connector = connector, timeout = policy.openTimeout
        let task = Task { [weak self] () -> (any ModelSocketConnection)? in
            let connection = try? await Self.within(timeout) { try await connector(request) }
            guard let self else { connection?.close(); return nil }
            return await self.finishOpening(id, authorization: authorization, connection)
        }
        opening = .init(id: id, key: authorization.headers, task: task)
    }

    private func finishOpening(_ id: UUID, authorization: ModelAuthorization,
                               _ connection: (any ModelSocketConnection)?) -> (any ModelSocketConnection)? {
        // Superseded or closed while opening.
        guard opening?.id == id else { connection?.close(); return nil }
        opening = nil
        guard let connection else { holdOff(); return nil }
        drop()
        retryAt = nil
        let now = clock.now
        open = .init(connection: connection, authorization: authorization, openedAt: now, lastUsed: now, lastAlive: now,
                     check: nil, reader: startReader(connection), keepAlive: startKeepAlive(connection))
        return connection
    }

    private func startReader(_ connection: any ModelSocketConnection) -> Task<Void, Never> {
        Task { [weak self] in
            while true {
                let incoming: Incoming
                do { incoming = .message(try await connection.receive(), receivedAt: .now) } catch { incoming = .failed(error) }
                guard let self, await self.route(incoming, from: connection) else { return }
            }
        }
    }

    /// Hands a message to the request in flight. A failed receive means the socket is gone,
    /// so it is dropped at once and the next prepare opens a fresh one. False once it is gone.
    private func route(_ incoming: Incoming, from connection: any ModelSocketConnection) -> Bool {
        guard let current = open, current.connection === connection else { return false }
        inbox?.yield(incoming)
        if case .failed = incoming {
            drop()
            return false
        }
        lastMessage = clock.now
        open?.lastAlive = clock.now
        return true
    }

    /// Ends a request whose socket has been silent for the message timeout.
    private func startWatchdog(_ inbox: AsyncStream<Incoming>.Continuation) -> Task<Void, Never> {
        let timeout = policy.messageTimeout, step = min(1, timeout / 4)
        return Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(step)) } catch { return }
                guard let self else { return }
                guard await self.silent(longerThan: timeout) else { continue }
                inbox.yield(.failed(ModelError.transport(code: URLError.timedOut.rawValue)))
                return
            }
        }
    }

    private func silent(longerThan timeout: TimeInterval) -> Bool {
        lastMessage.map { $0.duration(to: clock.now) >= .seconds(timeout) } ?? false
    }

    /// Pings the socket once; a dead one is closed and, unless a request is using it, reopened.
    private func startCheck(_ connection: any ModelSocketConnection) -> Task<Int?, Never> {
        let timeout = policy.pingTimeout
        return Task { [weak self] in
            var failure: Int?
            do { try await Self.within(timeout) { try await connection.ping() } } catch { failure = Self.code(of: error) ?? 0 }
            await self?.checked(connection, alive: failure == nil)
            return failure
        }
    }

    private func checked(_ connection: any ModelSocketConnection, alive: Bool) {
        guard let current = open, current.connection === connection else { return }
        open?.check = nil
        if alive {
            open?.lastAlive = clock.now
        } else if !busy {
            drop()
            if opening == nil { startOpening(current.authorization) }
        }
    }

    private func startKeepAlive(_ connection: any ModelSocketConnection) -> Task<Void, Never> {
        let interval = policy.pingInterval
        return Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                guard let self, await self.keepAlive(connection) else { return }
            }
        }
    }

    /// One keep-alive step; false once this connection is closed or no longer worth keeping.
    private func keepAlive(_ connection: any ModelSocketConnection) async -> Bool {
        guard let current = open, current.connection === connection else { return false }
        guard !busy else { return true }
        let now = clock.now
        if current.lastUsed.duration(to: now) >= .seconds(policy.idleTimeout)
            || current.openedAt.duration(to: now) >= .seconds(policy.maximumAge) {
            drop()
            return false
        }
        do { try await Self.within(policy.pingTimeout) { try await connection.ping() } } catch {
            if open?.connection === connection { drop() }
            return false
        }
        if open?.connection === connection { open?.lastAlive = clock.now }
        return true
    }

    /// Runs `work`, or throws a timeout once `seconds` pass. Cancelling a socket call closes the socket.
    private static func within<T: Sendable>(_ seconds: TimeInterval,
                                            _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await work() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); return nil }
            let first: T?
            do { first = try await group.next() ?? nil } catch { group.cancelAll(); throw error }
            group.cancelAll()
            // A connection that opened just after the deadline must not stay open.
            while let late = try? await group.next() { (late as? any ModelSocketConnection)?.close() }
            guard let first else { throw ModelError.transport(code: URLError.timedOut.rawValue) }
            return first
        }
    }

    private var coolingDown: Bool { retryAt.map { clock.now < $0 } ?? false }

    private func holdOff() { retryAt = clock.now.advanced(by: .seconds(policy.retryAfterFailure)) }

    private func usable(_ current: Open, for authorization: ModelAuthorization) -> Bool {
        current.authorization.headers == authorization.headers
            && current.openedAt.duration(to: clock.now) < .seconds(policy.maximumAge)
    }

    /// Closes the socket. A request in flight learns at once rather than waiting for its timeout.
    private func drop() {
        guard let current = open else { return }
        open = nil
        inbox?.yield(.failed(URLError(.networkConnectionLost)))
        current.check?.cancel()
        current.reader.cancel()
        current.keepAlive.cancel()
        current.connection.close()
    }

    /// The network error that ended a socket attempt, for diagnostics. Model errors carry no code.
    private static func code(of error: Error) -> Int? {
        if case ModelError.transport(let code) = error { return code }
        return error is ModelError ? nil : (error as NSError).code
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}
