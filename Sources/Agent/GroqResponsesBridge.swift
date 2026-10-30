import Foundation
@preconcurrency import Network

/// One worker owns one loopback endpoint. Upstream credentials never enter Codex's environment.
actor GroqResponsesBridge {
    private let snapshot: APIConnectionSnapshot
    private let toolAliases: [CodexDynamicTool.DirectAlias: String]
    private let diagnostics: DiagnosticStore?
    private let diagnosticContext: DiagnosticContext?
    private let session: URLSession
    private let queue = DispatchQueue(label: "companion.groq.responses")
    private var listener: NWListener?
    private var starting: CheckedContinuation<URL, Error>?
    private var stopped = false
    private var connections: [UUID: NWConnection] = [:]
    private var requests: [UUID: Task<Void, Never>] = [:]
    private var headerDeadlines: [UUID: Task<Void, Never>] = [:]
    nonisolated let token = UUID().uuidString + UUID().uuidString
    private static let maximumBody = 64 * 1024 * 1024
    // Groq Responses request contract: https://console.groq.com/docs/api-reference#responses
    // Unknown controls must fail locally, rather than silently changing inference semantics.
    private static let requestFields: Set<String> = ["input", "model", "instructions", "max_output_tokens", "metadata",
        "parallel_tool_calls", "reasoning", "service_tier", "store", "stream", "temperature", "text",
        "tool_choice", "tools", "top_p", "truncation", "user"]

    init(snapshot: APIConnectionSnapshot, toolAliases: [CodexDynamicTool.DirectAlias: String] = [:],
         diagnostics: DiagnosticStore? = nil, diagnosticContext: DiagnosticContext? = nil) throws {
        try snapshot.validate()
        self.snapshot = snapshot; self.toolAliases = toolAliases
        self.diagnostics = diagnostics; self.diagnosticContext = diagnosticContext
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil; configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 120; configuration.timeoutIntervalForResource = 3600
        session = URLSession(configuration: configuration)
    }

    func start() async throws -> URL {
        guard listener == nil, !stopped else { throw CodexAgentError.interrupted }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        return try await withCheckedThrowingContinuation { waiter in
            starting = waiter
            listener.stateUpdateHandler = { [weak self] state in Task { await self?.listenerChanged(state) } }
            listener.newConnectionHandler = { [weak self] connection in Task { await self?.accept(connection) } }
            listener.start(queue: queue)
        }
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard !stopped, let port = listener?.port, let waiter = starting else { return }
            starting = nil; waiter.resume(returning: URL(string: "http://127.0.0.1:\(port.rawValue)/v1")!)
        case .failed, .cancelled:
            let waiter = starting; starting = nil
            waiter?.resume(throwing: CodexAgentError.turnFailed("Groq request transport could not start."))
        default: break
        }
    }

    private func accept(_ connection: NWConnection) {
        guard !stopped, connections.count < 8 else { connection.cancel(); return }
        let id = UUID(); connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state { case .failed, .cancelled: Task { await self?.finish(id) }; default: break }
        }
        connection.start(queue: queue)
        requests[id] = Task { [weak self] in await self?.serve(id, connection: connection) }
        headerDeadlines[id] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            await self?.finish(id)
        }
    }

    func stop() {
        guard !stopped else { return }; stopped = true
        let waiter = starting; starting = nil; waiter?.resume(throwing: CodexAgentError.interrupted)
        listener?.cancel(); listener = nil
        for deadline in headerDeadlines.values { deadline.cancel() }; headerDeadlines.removeAll()
        for request in requests.values { request.cancel() }; requests.removeAll()
        for connection in connections.values { connection.cancel() }; connections.removeAll()
        session.invalidateAndCancel()
    }
    private func finish(_ id: UUID) {
        headerDeadlines.removeValue(forKey: id)?.cancel()
        requests.removeValue(forKey: id)?.cancel()
        connections.removeValue(forKey: id)?.cancel()
    }
    private func receive(_ connection: NWConnection) async throws -> (Data, Bool) {
        try await withCheckedThrowingContinuation { waiter in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
                if error != nil { waiter.resume(throwing: CancellationError()) }
                else { waiter.resume(returning: (data ?? Data(), complete)) }
            }
        }
    }
    private func send(_ data: Data, to connection: NWConnection) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if error != nil { waiter.resume(throwing: CancellationError()) } else { waiter.resume() }
            })
        }
    }
    private func fail(_ status: Int, _ message: String, connection: NWConnection) async {
        let body = (try? JSONEncoder().encode(CodexJSON.object(["error": .object(["message": .string(message)])]))) ?? Data()
        let header = "HTTP/1.1 \(status) Error\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        try? await send(Data(header.utf8) + body, to: connection)
    }

    /// Remove optional wire features absent from Groq; never remove conversation inputs or tools.
    static func requestBody(_ bytes: Data, models: Set<String>, toolAliases: [CodexDynamicTool.DirectAlias: String] = [:]) throws -> Data {
        guard case .object(var fields) = try JSONDecoder().decode(CodexJSON.self, from: bytes),
              let model = fields["model"]?.string, models.contains(model), fields["stream"] == .bool(true) else {
            throw CodexAgentError.turnFailed("Groq requires an enabled model and streaming Responses request.")
        }
        guard fields["previous_response_id"] == nil || fields["previous_response_id"] == .null,
              fields["prompt"] == nil || fields["prompt"] == .null,
              fields["truncation"] == nil || fields["truncation"] == .null || fields["truncation"] == .string("disabled") else {
            throw CodexAgentError.turnFailed("This Groq request requires unsupported server-side context. No input was sent.")
        }
        // client_metadata is Codex routing/telemetry, not model input or provider metadata.
        for key in ["previous_response_id", "store", "truncation", "include", "safety_identifier", "prompt_cache_key", "prompt", "client_metadata"] { fields[key] = nil }
        guard Set(fields.keys).isSubset(of: requestFields) else {
            throw CodexAgentError.turnFailed("Groq request includes unsupported inference fields. No input was sent.")
        }
        if let value = fields["tools"], value != .null {
            guard case .array(let tools) = value else { throw CodexAgentError.turnFailed("Invalid Groq tool definitions.") }
            var functions = tools.filter { $0["type"].string == "function" }
            var names = Set(functions.compactMap { $0["name"].string })
            for tool in tools where tool["type"].string != "function" {
                guard tool["type"].string == "namespace", let namespace = tool["name"].string,
                      case .array(let children) = tool["tools"] else {
                    throw CodexAgentError.turnFailed("Groq cannot represent this tool type. No input was sent.")
                }
                for child in children {
                    guard child["type"].string == "function", let name = child["name"].string,
                          let canonical = toolAliases[.init(namespace: namespace, name: name)],
                          case .object(var definition) = child else {
                        throw CodexAgentError.turnFailed("Groq cannot resolve this tool namespace to a registered handler. No input was sent.")
                    }
                    // Aliases share an existing canonical handler. Expose that function once.
                    if names.insert(canonical).inserted {
                        definition["name"] = .string(canonical); functions.append(.object(definition))
                    }
                }
            }
            guard functions.count <= 128 else { throw CodexAgentError.turnFailed("Groq accepts at most 128 function tools. No input was sent.") }
            fields["tools"] = .array(functions)
        }
        if case .array(let input) = fields["input"] {
            fields["input"] = .array(try input.map { item in
                var item = item
                // Some Groq model templates accept system/user/assistant, but reject developer.
                // Preserve trusted instructions in place; never promote ordinary user content.
                if item["role"].string == "developer", item["type"] == .null || item["type"].string == "message",
                   case .object(var message) = item {
                    message["role"] = .string("system"); item = .object(message)
                }
                guard item["type"].string == "function_call", let namespace = item["namespace"].string else { return item }
                guard let name = item["name"].string, let canonical = toolAliases[.init(namespace: namespace, name: name)],
                      case .object(var call) = item else {
                    throw CodexAgentError.turnFailed("Groq cannot represent a historical tool namespace. No input was sent.")
                }
                call["name"] = .string(canonical); call["namespace"] = nil
                return .object(call)
            })
        }
        return try JSONEncoder().encode(CodexJSON.object(fields))
    }

    private func serve(_ id: UUID, connection: NWConnection) async {
        defer { finish(id) }
        var responseStarted = false
        do {
            var buffer = Data(), bodyStart: Int?, length = 0
            while bodyStart == nil || buffer.count < bodyStart! + length {
                let (chunk, complete) = try await receive(connection)
                try Task.checkCancellation()
                buffer.append(chunk)
                guard buffer.count <= Self.maximumBody + 65_536 else { await fail(413, "Groq request exceeds the local transport limit.", connection: connection); return }
                if bodyStart == nil {
                    if let boundary = buffer.range(of: Data("\r\n\r\n".utf8)) {
                        guard boundary.lowerBound <= 65_536, let header = String(data: buffer[..<boundary.lowerBound], encoding: .utf8) else { await fail(400, "Invalid request headers.", connection: connection); return }
                        let lines = header.components(separatedBy: "\r\n")
                        guard lines.first == "POST /v1/responses HTTP/1.1" else { await fail(404, "Unknown request route.", connection: connection); return }
                        var headers: [String: String] = [:]
                        for line in lines.dropFirst() {
                            let pair = line.split(separator: ":", maxSplits: 1)
                            guard pair.count == 2, headers[String(pair[0]).lowercased()] == nil else { await fail(400, "Invalid request headers.", connection: connection); return }
                            headers[String(pair[0]).lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
                        }
                        guard headers["authorization"] == "Bearer " + token else { await fail(401, "Invalid transport authentication.", connection: connection); return }
                        guard headers["transfer-encoding"] == nil, headers["content-encoding"] == nil,
                              let count = headers["content-length"].flatMap(Int.init), (1...Self.maximumBody).contains(count) else { await fail(400, "Invalid request body length or encoding.", connection: connection); return }
                        length = count; bodyStart = boundary.upperBound
                    } else if buffer.count > 65_536 { await fail(431, "Request headers exceed the local transport limit.", connection: connection); return }
                }
                if complete && (bodyStart == nil || buffer.count < bodyStart! + length) { return }
            }
            guard !stopped, let start = bodyStart, buffer.count == start + length else { return }
            headerDeadlines.removeValue(forKey: id)?.cancel()
            let models = Set(snapshot.connection.models.filter(\.enabled).map(\.id))
            let body: Data
            do { body = try Self.requestBody(Data(buffer[start...]), models: models, toolAliases: toolAliases) }
            catch {
                diagnostics?.emit("groqRequestRejected", subsystem: .rpc, context: diagnosticContext,
                    details: .init(outcome: .rejected, code: 422, byteCount: length))
                await fail(422, (error as? CodexAgentError)?.userMessage ?? "Invalid Groq request body.", connection: connection); return
            }
            diagnostics?.emit("groqRequestPrepared", subsystem: .rpc, context: diagnosticContext,
                details: .init(outcome: .started, byteCount: body.count))
            // A downstream disconnect cancels URLSession even if the upstream has not emitted another byte.
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in Task { await self?.finish(id) } }
            var request = URLRequest(url: URL(string: snapshot.connection.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/responses")!)
            request.httpMethod = "POST"; request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            if snapshot.connection.authentication == .bearer { request.setValue("Bearer " + snapshot.secrets.apiKey, forHTTPHeaderField: "Authorization") }
            for (name, value) in snapshot.secrets.headers { request.setValue(value, forHTTPHeaderField: name) }
            let (bytes, response) = try await session.bytes(for: request, delegate: APIHTTPRedirectPolicy())
            try Task.checkCancellation()
            guard !stopped, let http = response as? HTTPURLResponse else { throw APIConnectionError.invalidResponse }
            diagnostics?.emit("groqResponseReceived", subsystem: .rpc, context: diagnosticContext,
                details: .init(outcome: (200...299).contains(http.statusCode) ? .completed : .rejected, code: http.statusCode))
            guard !(300...399).contains(http.statusCode) else { await fail(502, "Groq endpoint redirected; no credentials were forwarded.", connection: connection); return }
            let type = http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/event-stream") == true ? "text/event-stream" : "application/json"
            var header = "HTTP/1.1 \(http.statusCode) Response\r\nContent-Type: \(type)\r\nTransfer-Encoding: chunked\r\nConnection: close\r\nCache-Control: no-store\r\n"
            if let retry = http.value(forHTTPHeaderField: "Retry-After"), !retry.contains(where: { $0.isNewline }) { header += "Retry-After: \(retry)\r\n" }
            try await send(Data((header + "\r\n").utf8), to: connection); responseStarted = true
            var chunk = Data()
            for try await byte in bytes {
                try Task.checkCancellation(); chunk.append(byte)
                // Flush SSE events immediately, with a bounded maximum write size.
                if chunk.count >= 16_384 || chunk.suffix(2) == Data("\n\n".utf8) {
                    try await sendChunk(chunk, connection); chunk.removeAll(keepingCapacity: true)
                }
            }
            if !chunk.isEmpty { try await sendChunk(chunk, connection) }
            try await send(Data("0\r\n\r\n".utf8), to: connection)
        } catch {
            diagnostics?.emit("groqRequestEnded", subsystem: .rpc, context: diagnosticContext,
                details: .init(outcome: Task.isCancelled ? .cancelled : .failed))
            if !Task.isCancelled, !responseStarted { await fail(502, "Groq request transport failed.", connection: connection) }
        }
    }
    private func sendChunk(_ bytes: Data, _ connection: NWConnection) async throws {
        try await send(Data((String(bytes.count, radix: 16) + "\r\n").utf8) + bytes + Data("\r\n".utf8), to: connection)
    }
}
