import Foundation

/// MCP/session owner for the bundled direct driver. Only Oko's operation
/// layer can call it; each request requires its original process token.
actor NativeDriverClient {
    private struct Connection: Sendable {
        let process: ComputerUseProcess
        let session: NativeDriverSession
    }
    private struct Pending {
        let continuation: CheckedContinuation<NativeDriverValue, Error>
        let deadline: Task<Void, Never>
        let admission: NativeDriverAdmission?
    }
    private let configuration: NativeDriverConfiguration
    private var connection: Connection?
    private var startup: (id: UUID, task: Task<NativeDriverSession, Error>)?
    private var retirement: (id: UUID, task: Task<Bool, Error>)?
    private var shutdownTask: Task<Void, Error>?
    private var reader: Task<Void, Never>?
    private var pending: [Int: Pending] = [:]
    private var sequence = 0
    private var ready = false
    private var closing = false

    init(configuration: NativeDriverConfiguration) { self.configuration = configuration }

    /// Coalesces startup. Reconnection happens only after the old child has been
    /// reaped, and returns a new token; it never resubmits a failed tool call.
    func session() async throws -> NativeDriverSession {
        try Task.checkCancellation()
        guard !closing else { throw failure(.sessionEnded, .notDispatched) }
        while let retirement {
            _ = try await retirement.task.value
            try Task.checkCancellation()
            guard !closing else { throw failure(.sessionEnded, .notDispatched) }
            if self.retirement?.id == retirement.id { self.retirement = nil }
        }
        if let connection, ready { return connection.session }
        let operation: (id: UUID, task: Task<NativeDriverSession, Error>)
        if let startup { operation = startup }
        else {
            let id = UUID()
            operation = (id, Task { try await self.start(id) })
            startup = operation
        }
        defer { if startup?.id == operation.id { startup = nil } }
        return try await withTaskCancellationHandler {
            let token = try await operation.task.value
            try Task.checkCancellation()
            guard connection?.session == token, ready, !closing else { throw failure(.sessionEnded, .notDispatched) }
            return token
        } onCancel: {
            operation.task.cancel()
            Task { await self.cancel(operation.id) }
        }
    }

    func call(_ tool: String, arguments: [String: NativeDriverValue] = [:], session: NativeDriverSession,
              admission: NativeDriverAdmission? = nil) async throws -> NativeDriverValue {
        try Task.checkCancellation()
        guard ready, !closing, let connection, connection.session == session, connection.process.acceptsInput else {
            throw failure(.sessionEnded, .notDispatched)
        }
        guard !["start_session", "end_session"].contains(tool),
              !arguments.keys.contains(where: { $0 == "session" || $0.hasPrefix("_") }) else {
            throw failure(.invalidRequest, .notDispatched)
        }
        return try await withTaskCancellationHandler {
            let result = try await request("tools/call", params: .object(["name": .string(tool), "arguments": .object(arguments)]), session: session, admission: admission)
            guard self.connection?.session == session, !closing, !Task.isCancelled else {
                throw failure(.sessionEnded, .unknown)
            }
            return result
        } onCancel: {
            connection.process.fence()
            Task { await self.cancel(session.id) }
        }
    }

    /// Idempotent and terminal for this client. Fence new calls before awaiting
    /// end_session; always close/reap the child, even if its receipt is lost.
    func shutdown() async throws {
        if let shutdownTask { return try await shutdownTask.value }
        closing = true
        let task = Task { try await self.closeConnection() }
        shutdownTask = task
        try await task.value
    }

    private func closeConnection() async throws {
        var confirmed = connection == nil
        if let connection, ready, pending.isEmpty {
            do {
                let result = try await request("tools/call", params: .object([
                    "name": .string("end_session"), "arguments": .object([:])
                ]), session: connection.session, timeout: .seconds(2))
                confirmed = result["isError"] != .bool(true) && result.toolData["active"] == .bool(false)
            } catch { confirmed = false }
        }
        retire(.cancelled)
        if let retirement {
            let clean = try await retirement.task.value
            guard clean, confirmed else { throw failure(.cleanupUnconfirmed, .unknown) }
        }
    }

    private func start(_ id: UUID) async throws -> NativeDriverSession {
        guard !closing, !Task.isCancelled else { throw failure(.cancelled, .notDispatched) }
        let session = NativeDriverSession(id: id)
        do {
            guard configuration.requestTimeout > .zero else { throw failure(.invalidRequest, .notDispatched) }
            let process = try ComputerUseProcess(executable: configuration.executable, arguments: configuration.arguments,
                                                environment: configuration.environment, exitTimeout: configuration.exitTimeout)
            connection = .init(process: process, session: session)
            reader = Task { [weak self, frames = process.frames] in
                do { for try await frame in frames { await self?.receive(frame, session: session) } }
                catch { await self?.lost(session, reason: .unavailable) }
            }
            let result = try await request("initialize", params: .object([
                "protocolVersion": .string("2025-06-18"), "capabilities": .object([:]),
                "clientInfo": .object(["name": .string("oko"), "version": .string("0.3.0")])
            ]), session: session)
            guard result["protocolVersion"] == .string("2025-06-18"),
                  result["serverInfo"]["name"] == .string("cua-driver"),
                  result["serverInfo"]["version"] == .string("0.38.0") else { throw failure(.invalidResponse, .notDispatched) }
            try await notifyInitialized(session)
            let catalog = try await request("tools/list", params: .object([:]), session: session)
            let names = Set(catalog["tools"].array.compactMap { $0["name"].string })
            guard ["start_session", "end_session", "list_apps", "get_window_state", "click", "type_text", "select_text"].allSatisfy(names.contains),
                  catalog["nextCursor"] == .null else { throw failure(.invalidResponse, .notDispatched) }
            guard !closing else { throw failure(.sessionEnded, .notDispatched) }
            // Direct stdio supplies the same implicit session to each call.
            // A public session argument would be invalid on tools like list_apps.
            let started = try await request("tools/call", params: .object([
                "name": .string("start_session"), "arguments": .object(["capture_scope": .string("window")])
            ]), session: session)
            guard started["isError"] != .bool(true), started.toolData["active"] == .bool(true),
                  connection?.session == session, !closing, !Task.isCancelled else { throw failure(.invalidResponse, .notDispatched) }
            ready = true
            return session
        } catch {
            if connection?.session == session { retire(.unavailable) }
            throw error
        }
    }

    private func notifyInitialized(_ session: NativeDriverSession) async throws {
        try Task.checkCancellation()
        guard let connection, connection.session == session, !closing else { throw failure(.sessionEnded, .notDispatched) }
        let data = try frame(.object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")]))
        try await connection.process.send(data)
        guard self.connection?.session == session, !closing, !Task.isCancelled else { throw failure(.sessionEnded, .notDispatched) }
    }

    private func request(_ method: String, params: NativeDriverValue, session: NativeDriverSession,
                         timeout: Duration? = nil, admission: NativeDriverAdmission? = nil) async throws -> NativeDriverValue {
        try Task.checkCancellation()
        guard let connection, connection.session == session else { throw failure(.sessionEnded, .notDispatched) }
        sequence += 1; let id = sequence
        let data = try frame(.object(["jsonrpc": .string("2.0"), "id": .integer(id), "method": .string(method), "params": params]))
        let budget = timeout ?? configuration.requestTimeout
        return try await withCheckedThrowingContinuation { continuation in
            let deadline = Task { [weak self] in
                do { try await Task.sleep(for: budget) } catch { return }
                await self?.expire(id, session: session)
            }
            pending[id] = .init(continuation: continuation, deadline: deadline, admission: admission)
            Task { [weak self] in
                do { try await connection.process.send(data, admission: admission) }
                catch { await self?.lost(session, reason: (error as? NativeDriverFailure)?.reason ?? .unavailable) }
            }
        }
    }

    private func frame(_ value: NativeDriverValue) throws -> Data {
        guard var data = try? JSONEncoder().encode(value) else { throw failure(.invalidRequest, .notDispatched) }
        data.append(10)
        guard data.count <= 2 * 1024 * 1024 else { throw failure(.invalidResponse, .notDispatched) }
        return data
    }

    private func receive(_ data: Data, session: NativeDriverSession) {
        guard connection?.session == session else { return }
        guard let message = try? JSONDecoder().decode(NativeDriverValue.self, from: data), message["jsonrpc"] == .string("2.0") else {
            retire(.invalidResponse); return
        }
        if message["id"] == .null, message["method"].string?.hasPrefix("notifications/") == true { return }
        guard case .integer(let id) = message["id"], let waiter = pending.removeValue(forKey: id) else {
            retire(.invalidResponse); return
        }
        waiter.deadline.cancel()
        if message["error"] != .null { waiter.continuation.resume(throwing: failure(.remoteError, .unknown)) }
        else if case .object = message["result"] { waiter.continuation.resume(returning: message["result"]) }
        else {
            waiter.continuation.resume(throwing: failure(.invalidResponse, .unknown))
            retire(.invalidResponse)
        }
    }

    private func cancel(_ id: UUID) {
        if startup?.id == id { startup?.task.cancel() }
        if connection?.session.id == id { retire(.cancelled) }
    }
    private func lost(_ session: NativeDriverSession, reason: NativeDriverFailure.Reason) {
        if connection?.session == session { retire(reason) }
    }
    private func expire(_ id: Int, session: NativeDriverSession) {
        if pending[id] != nil { lost(session, reason: .timedOut) }
    }
    private func retire(_ reason: NativeDriverFailure.Reason) {
        ready = false
        connection?.process.fence()
        for waiter in pending.values {
            waiter.deadline.cancel()
            waiter.continuation.resume(throwing: failure(reason, waiter.admission?.wasSent == false ? .notDispatched : .unknown))
        }
        pending.removeAll()
        guard let connection else { return }
        self.connection = nil
        reader?.cancel(); reader = nil
        retirement = (connection.session.id, Task { try await connection.process.finish() })
    }
    private func failure(_ reason: NativeDriverFailure.Reason, _ delivery: NativeDriverFailure.Delivery) -> NativeDriverFailure {
        .init(reason: reason, delivery: delivery)
    }
}
