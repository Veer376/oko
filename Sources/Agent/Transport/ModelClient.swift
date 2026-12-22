import Foundation
import Synchronization

/// AsyncThrowingStream can return nil when its consumer is cancelled. Keep cancellation
/// distinct from a successful end of stream, including between calls to next().
struct ModelStream: AsyncSequence, Sendable {
    struct AsyncIterator: AsyncIteratorProtocol {
        fileprivate var base: AsyncThrowingStream<ModelEvent, Error>.Iterator
        fileprivate let cancel: @Sendable () -> Void

        mutating func next() async throws -> ModelEvent? {
            do {
                try Task.checkCancellation()
                let event = try await base.next()
                try Task.checkCancellation()
                return event
            } catch {
                guard Task.isCancelled else { throw error }
                cancel()
                throw CancellationError()
            }
        }
    }

    fileprivate let stream: AsyncThrowingStream<ModelEvent, Error>
    let cancel: @Sendable () -> Void

    func makeAsyncIterator() -> AsyncIterator { .init(base: stream.makeAsyncIterator(), cancel: cancel) }
}

/// How one model request reached OpenAI. Recorded in diagnostics; carries no content.
struct ModelConnection: Codable, Sendable, Equatable {
    enum Transport: String, Codable, Sendable { case socket, http }
    /// Why a request went over HTTP although a socket was configured.
    enum Fallback: String, Codable, Sendable {
        case busy, coolingDown, openFailed, invalidRequest, rejected, dropped, headersRequested
    }

    var transport: Transport
    /// Socket only: the connection was already open when the request arrived.
    var reused: Bool? = nil
    /// Socket only: how long the request waited for the connection to open.
    var waitMS: Int? = nil
    var fallback: Fallback? = nil
    /// The network error code that ended the socket attempt behind a fallback, when there was one.
    var failureCode: Int? = nil
}

struct ModelClient: Sendable {
    static let streamIdleTimeout: TimeInterval = 60
    /// Bounded wait until HTTP headers and the first response byte arrive; once streaming
    /// starts, HTTP relies on TCP close or cancellation rather than an idle read timeout.
    static let initialResponseTimeout: TimeInterval = 60
    private static let streamReadTimeout: TimeInterval = 7 * 24 * 60 * 60

    struct ResponseHeaders: Sendable {
        let uptime: TimeInterval
        let approachingRateLimit: Bool
    }

    private let authorizer: any ModelAuthorizing
    private let transport: ModelTransport
    private let socket: ModelSocket?
    private let retry: ModelRetryPolicy
    private let sleep: @Sendable (Duration) async throws -> Void

    /// With a socket, requests ride one persistent connection and use HTTP whenever it cannot serve them.
    init(authorizer: any ModelAuthorizing, configuration: URLSessionConfiguration = .ephemeral, socket: ModelSocket? = nil,
         retry: ModelRetryPolicy = .init(), initialTimeout: TimeInterval = ModelClient.initialResponseTimeout,
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.authorizer = authorizer
        self.retry = retry; self.sleep = sleep
        let configuration = configuration.copy() as! URLSessionConfiguration
        configuration.timeoutIntervalForRequest = max(configuration.timeoutIntervalForResource, Self.streamReadTimeout)
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        transport = ModelTransport(configuration: configuration, initialTimeout: initialTimeout)
        self.socket = socket
    }

    /// Opens the connection ahead of a request, so its sign-in check and setup overlap speech
    /// or typing: the persistent socket, or for a provider without one, the HTTP connection its
    /// request will reuse. Does nothing without a socket.
    func prepareConnection() async {
        await socket?.prepare(using: authorizer, httpOnly: { [transport] in transport.warm($0.endpoint) })
    }

    func closeConnection() async { await socket?.close() }

    func stream(_ request: ModelRequest, onHeaders: (@Sendable (ResponseHeaders) -> Void)? = nil,
                record: (@Sendable (JSONValue) -> Void)? = nil) throws -> ModelStream {
        stream(body: try request.encoded(), onHeaders: onHeaders, record: record)
    }

    /// Use the same transport for replay without re-encoding the original request.
    func stream(body: Data, onHeaders: (@Sendable (ResponseHeaders) -> Void)? = nil,
                record: (@Sendable (JSONValue) -> Void)? = nil,
                onConnection: (@Sendable (ModelConnection) -> Void)? = nil,
                onSent: (@Sendable () -> Void)? = nil,
                onSocketTiming: (@Sendable (ModelSocketTiming.Observation) -> Void)? = nil,
                onPlanUsage: (@Sendable (ModelCallDiagnostic.PlanUsage) -> Void)? = nil) -> ModelStream {
        let pair = AsyncThrowingStream<ModelEvent, Error>.makeStream()
        let worker = Task { [socket] in
            let begun = Mutex(false), started = ContinuousClock.now
            var retries = 0
            let onEvent: @Sendable () -> Void = { begun.withLock { $0 = true } }
            do {
                while true {
                    do {
                        try Task.checkCancellation()
                        let authorization = try await authorizer.authorization()
                        try Task.checkCancellation()
                        var connection = ModelConnection(transport: .http)
                        if let socket, authorization.supportsSocket, onHeaders == nil {
                            switch try await run(body, on: socket, authorization: authorization, record: record,
                                                 onConnection: onConnection, onSent: onSent, onTiming: onSocketTiming,
                                                 continuation: pair.continuation, onEvent: onEvent) {
                            case .completed: pair.continuation.finish(); return
                            case .unavailable(let reason, let code): connection.fallback = reason; connection.failureCode = code
                            }
                        } else if socket != nil, authorization.supportsSocket {
                            connection.fallback = .headersRequested // Response headers exist only over HTTP.
                        }
                        onConnection?(connection)
                        try await receive(body, authorization: authorization, onHeaders: onHeaders, record: record,
                                          onSent: onSent, onPlanUsage: onPlanUsage,
                                          continuation: pair.continuation, onEvent: onEvent)
                        pair.continuation.finish()
                        return
                    } catch {
                        try Task.checkCancellation()
                        guard let next = retry.next(error: error, retries: retries, elapsed: started.duration(to: .now),
                                                    responseStarted: begun.withLock({ $0 })) else { throw error }
                        retries = next.attempt
                        if case .terminated = pair.continuation.yield(.retrying(next)) { throw CancellationError() }
                        try await sleep(.milliseconds(next.delayMS))
                    }
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    pair.continuation.finish(throwing: CancellationError())
                } else {
                    // Do not forward arbitrary errors: URLSession errors can carry a request URL.
                    pair.continuation.finish(throwing: (error as? ModelError) ?? .transport(code: (error as NSError).code))
                }
            }
        }
        pair.continuation.onTermination = { if case .cancelled = $0 { worker.cancel() } }
        return .init(stream: pair.stream, cancel: { worker.cancel() })
    }

    private func run(_ body: Data, on socket: ModelSocket, authorization: ModelAuthorization,
                     record: (@Sendable (JSONValue) -> Void)?, onConnection: (@Sendable (ModelConnection) -> Void)?,
                     onSent: (@Sendable () -> Void)?,
                     onTiming: (@Sendable (ModelSocketTiming.Observation) -> Void)?,
                     continuation: AsyncThrowingStream<ModelEvent, Error>.Continuation,
                     onEvent: @Sendable () -> Void) async throws -> ModelSocket.Outcome {
        do {
            return try await socket.run(body, authorization: authorization, record: record,
                                        onConnected: { onConnection?($0) },
                                        onSent: onSent, onTiming: onTiming,
                                        deliver: { event in
                                            onEvent()
                                            if case .terminated = continuation.yield(event) { return false }
                                            return true
                                        })
        } catch let error as ModelError { throw Self.redacted(error, by: authorization) }
    }

    private static func redacted(_ error: ModelError, by authorization: ModelAuthorization) -> ModelError {
        switch error {
        case .failed(let code, let message): .failed(code: authorization.redact(code), message: authorization.redact(message))
        case .incomplete(let reason): .incomplete(reason: authorization.redact(reason))
        default: error
        }
    }

    private func receive(_ body: Data, authorization: ModelAuthorization,
                         onHeaders: (@Sendable (ResponseHeaders) -> Void)?, record: (@Sendable (JSONValue) -> Void)?,
                         onSent: (@Sendable () -> Void)?,
                         onPlanUsage: (@Sendable (ModelCallDiagnostic.PlanUsage) -> Void)?,
                         continuation: AsyncThrowingStream<ModelEvent, Error>.Continuation,
                         onEvent: @Sendable () -> Void) async throws {
        var request = URLRequest(url: authorization.endpoint)
        request.httpMethod = "POST"
        request.httpBody = try authorization.wire.requestBody(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        for (key, value) in authorization.headers { request.setValue(value, forHTTPHeaderField: key) }
        let (chunks, task) = transport.start(request)
        var drained = false
        var sentReported = false
        defer { if !drained { task.cancel() } }
        var http: HTTPURLResponse?, details = Data()
        let errorBodyLimit = 32 * 1024
        var parser = authorization.wire.makeDecoder()
        do {
            for try await chunk in chunks {
                try Task.checkCancellation()
                switch chunk {
                case .sent:
                    if !sentReported { sentReported = true; onSent?() }
                case .headers(let response, let uptime):
                    if !sentReported { sentReported = true; onSent?() }
                    guard http == nil else { throw ModelError.invalidResponse }
                    http = response
                    if let usage = Self.planUsage(response) { onPlanUsage?(usage) }
                    onHeaders?(.init(uptime: uptime, approachingRateLimit: Self.nearLimit(response)))
                    if response.statusCode == 401 { throw authorization.rejection }
                case .body(let data):
                    guard let http else { throw ModelError.invalidResponse }
                    if !(200..<300).contains(http.statusCode) {
                        details.append(contentsOf: data.prefix(errorBodyLimit - details.count))
                        if details.count == errorBodyLimit { throw Self.httpError(http, details: details, authorization: authorization) }
                        continue
                    }
                    guard !parser.finished else { continue }
                    bytes: for byte in data {
                        for event in try parser.decode(byte, record: record) {
                            onEvent()
                            if case .terminated = continuation.yield(event) { throw CancellationError() }
                            if case .finished = event {
                                // Finish promptly, then drain the HTTP body so the connection is reusable.
                                continuation.finish()
                                break bytes
                            }
                        }
                    }
                }
            }
            drained = true
            try Task.checkCancellation()
            guard let http else { throw ModelError.invalidResponse }
            if !(200..<300).contains(http.statusCode) { throw Self.httpError(http, details: details, authorization: authorization) }
            try parser.end()
        } catch let error as ModelError {
            throw Self.redacted(error, by: authorization)
        } catch let error as URLError where error.code == .networkConnectionLost && http.map({ (200..<300).contains($0.statusCode) }) == true {
            throw ModelError.streamEndedEarly
        }
    }

    private static func httpError(_ response: HTTPURLResponse, details: Data, authorization: ModelAuthorization) -> ModelError {
        let body = (try? JSONDecoder().decode(JSONValue.self, from: details)) ?? .null
        let error = body["error"]
        // An API account without credit answers 429 too, and waiting does not help it.
        if response.statusCode == 429, error["code"].string != "insufficient_quota" {
            let now = Date()
            let retry = response.value(forHTTPHeaderField: "Retry-After").flatMap { retryAfter($0, now: now) }
            let reset = ["resets_at", "reset_at"].lazy.compactMap { (error[$0].modelInteger ?? body[$0].modelInteger) }.first
            let delay = ["resets_in_seconds", "retry_after"].lazy.compactMap { error[$0].modelInteger ?? body[$0].modelInteger }.first
            let headerReset = ["requests", "tokens"].compactMap { bucket -> TimeInterval? in
                let remaining = response.value(forHTTPHeaderField: "x-ratelimit-remaining-\(bucket)")
                guard remaining == nil || remaining == "0",
                      let raw = response.value(forHTTPHeaderField: "x-ratelimit-reset-\(bucket)") else { return nil }
                return resetDelay(raw)
            }.max()
            return .rateLimited(retryAt: retry ?? reset.map { Date(timeIntervalSince1970: Double($0)) }
                                ?? (delay.map(Double.init) ?? headerReset).map { now.addingTimeInterval($0) })
        }
        let message = error["message"].string ?? body["message"].string ?? body["detail"].string ?? body.string
        let plainText = response.mimeType == "text/plain" && !details.isEmpty ? String(decoding: details, as: UTF8.self) : nil
        return .http(status: response.statusCode, message: authorization.redact(message ?? plainText))
    }

    private static func retryAfter(_ value: String, now: Date) -> Date? {
        if let delay = Int(value.trimmingCharacters(in: .whitespaces)), delay >= 0 { return now.addingTimeInterval(Double(delay)) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format.date(from: value)
    }

    private static func resetDelay(_ value: String) -> TimeInterval? {
        if let seconds = Double(value), seconds.isFinite, seconds >= 0 { return seconds }
        var remaining = value[...], total = 0.0
        let units: [(String, Double)] = [("ms", 0.001), ("s", 1), ("m", 60), ("h", 3600), ("d", 86400)]
        while !remaining.isEmpty {
            let number = remaining.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
            guard let amount = Double(number), amount.isFinite else { return nil }
            remaining = remaining.dropFirst(number.count)
            guard let (unit, multiplier) = units.first(where: { remaining.hasPrefix($0.0) }) else { return nil }
            remaining = remaining.dropFirst(unit.count)
            total += amount * multiplier
        }
        return !value.isEmpty && total.isFinite ? total : nil
    }

    private static func planUsage(_ response: HTTPURLResponse) -> ModelCallDiagnostic.PlanUsage? {
        func percent(_ window: String) -> Double? {
            guard let raw = response.value(forHTTPHeaderField: "x-codex-\(window)-used-percent"),
                  let value = Double(raw), value.isFinite, value >= 0, value <= 100 else { return nil }
            return value
        }
        let primary = percent("primary"), secondary = percent("secondary")
        guard primary != nil || secondary != nil else { return nil }
        return .init(primaryUsedPercent: primary, secondaryUsedPercent: secondary)
    }

    private static func nearLimit(_ response: HTTPURLResponse) -> Bool {
        for window in ["primary", "secondary"] {
            if let value = response.value(forHTTPHeaderField: "x-codex-\(window)-used-percent"),
               let percent = Double(value), percent >= 90 { return true }
        }
        return false
    }
}

/// Keep the delegate and connection pool alive for every request of one client.
private final class ModelTransport: Sendable {
    enum Chunk: Sendable { case sent, headers(HTTPURLResponse, TimeInterval), body(Data) }
    typealias Chunks = AsyncThrowingStream<Chunk, Error>

    private let delegate = Delegate()
    private let session: URLSession
    private let initialTimeout: TimeInterval

    init(configuration: URLSessionConfiguration, initialTimeout: TimeInterval) {
        self.initialTimeout = initialTimeout
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// Opens a connection to the endpoint's server with a bare HEAD request, without credentials,
    /// so the next request reuses it instead of paying for DNS, TCP and TLS while the person waits.
    /// The answer is ignored.
    func warm(_ endpoint: URL) {
        guard var origin = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return }
        origin.path = "/"; origin.query = nil; origin.fragment = nil
        guard let url = origin.url else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        session.dataTask(with: request) { _, _, _ in }.resume()
    }

    func start(_ request: URLRequest) -> (Chunks, URLSessionDataTask) {
        let pair = Chunks.makeStream()
        let task = session.dataTask(with: request)
        delegate.register(task, continuation: pair.continuation, initialTimeout: initialTimeout)
        pair.continuation.onTermination = { [delegate, task] termination in
            if case .cancelled = termination {
                delegate.cancel(taskIdentifier: task.taskIdentifier)
                task.cancel()
            }
        }
        task.resume()
        return (pair.stream, task)
    }

    // URLSession serializes delegate callbacks; the submitting Swift task and timeout
    // task also access the entry table, so protect ownership separately without holding
    // the lock across task cancellation or continuation completion.
    private final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private struct Entry {
            let continuation: Chunks.Continuation
            let task: URLSessionTask
            var timeout: Task<Void, Never>?
            var awaitingFirstByte = true
        }

        private let lock = NSLock()
        private var pending: [Int: Entry] = [:]

        func register(_ task: URLSessionTask, continuation: Chunks.Continuation, initialTimeout: TimeInterval) {
            let taskID = task.taskIdentifier
            let timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(0, initialTimeout))) } catch { return }
                self?.expireInitialResponse(for: taskID)
            }
            lock.withLock {
                pending[taskID] = Entry(continuation: continuation, task: task, timeout: timeout)
            }
        }

        func cancel(taskIdentifier: Int) {
            let timer = lock.withLock { () -> Task<Void, Never>? in
                guard var entry = pending[taskIdentifier] else { return nil }
                let timer = entry.timeout
                entry.timeout = nil
                pending[taskIdentifier] = entry
                return timer
            }
            timer?.cancel()
        }

        private func expireInitialResponse(for taskID: Int) {
            let entry = lock.withLock { () -> Entry? in
                guard let current = pending[taskID], current.awaitingFirstByte else { return nil }
                return pending.removeValue(forKey: taskID)
            }
            guard let entry else { return }
            entry.timeout?.cancel()
            entry.continuation.finish(throwing: URLError(.timedOut))
            entry.task.cancel()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            if totalBytesExpectedToSend > 0, totalBytesSent >= totalBytesExpectedToSend {
                lock.withLock { pending[task.taskIdentifier]?.continuation }?.yield(.sent)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            guard let http = response as? HTTPURLResponse else {
                let entry = lock.withLock { pending.removeValue(forKey: dataTask.taskIdentifier) }
                entry?.timeout?.cancel()
                entry?.continuation.finish(throwing: ModelError.invalidResponse)
                completionHandler(.cancel)
                return
            }
            lock.withLock { pending[dataTask.taskIdentifier]?.continuation }?.yield(.headers(http, ProcessInfo.processInfo.systemUptime))
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let (continuation, timer) = lock.withLock { () -> (Chunks.Continuation?, Task<Void, Never>?) in
                guard var entry = pending[dataTask.taskIdentifier] else { return (nil, nil) }
                var timer: Task<Void, Never>?
                if entry.awaitingFirstByte, !data.isEmpty {
                    entry.awaitingFirstByte = false
                    timer = entry.timeout
                    entry.timeout = nil
                    pending[dataTask.taskIdentifier] = entry
                }
                return (entry.continuation, timer)
            }
            timer?.cancel()
            continuation?.yield(.body(data))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let entry = lock.withLock { pending.removeValue(forKey: task.taskIdentifier) }
            entry?.timeout?.cancel()
            entry?.continuation.finish(throwing: error)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
