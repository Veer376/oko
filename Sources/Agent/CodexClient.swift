import Foundation

struct CodexDynamicTool: Sendable {
    let name: String
    let description: String
    let inputSchema: CodexJSON
    let run: @Sendable (CodexJSON) async throws -> CodexJSON
    var definition: CodexJSON {
        .object(["type": .string("function"), "name": .string(name),
                 "description": .string(description), "inputSchema": inputSchema])
    }
}

enum CodexClientEvent: Sendable {
    case thread(String), text(String), activity(String)
    case item(turnID: String, value: CodexJSON, completed: Bool)
    case itemDelta(turnID: String, itemID: String, kind: String, delta: String)
    case turnStarted(String), turnEnded(id: String, status: String)
    case turnInfo(CodexTurnInfo)
    /// Inputs may now be consumed remotely, even if the acknowledgement is lost.
    case inputSent
}

private struct CodexMessageAccumulator {
    var text = ""
    var phase: String?
}

private struct CodexTurnAccumulator {
    var messages: [String: CodexMessageAccumulator] = [:]
    var order: [String] = []
    var terminal: CodexJSON?
    mutating func update(_ id: String, text: String, phase: String?, append: Bool) {
        if messages[id] == nil { order.append(id) }
        var message = messages[id] ?? .init()
        if append { message.text += text } else { message.text = text }
        if let phase { message.phase = phase }
        messages[id] = message
    }
    var finalText: String {
        order.compactMap { messages[$0] }.filter { $0.phase != "commentary" }
            .map(\.text).joined(separator: "\n\n")
    }
}

/// RPC ownership is independent from application selection and native panels.
actor CodexClient {
    private struct Pending {
        let waiter: CheckedContinuation<CodexJSON, Error>
        let deadline: Task<Void, Never>
        let method: DiagnosticMethod
        let context: DiagnosticContext?
        let started: Double
    }
    private struct Active {
        let id: UUID
        var thread: String?
        var turn: String?
        var buckets: [String: CodexTurnAccumulator] = [:]
        var bufferedEvents: [String: [CodexClientEvent]] = [:]
        var drainingEvents = false
        var waiter: CheckedContinuation<String, Error>?
        let event: @Sendable (CodexClientEvent) async -> Void
        var context: DiagnosticContext?
    }
    private let settings: CodexRuntimeSettings
    private let transport: CodexTransport
    private let tools: [CodexDynamicTool]
    private let diagnostics: DiagnosticStore?
    private var aliases: [String: UUID] = [:]
    private let requestDeadline: Double
    private var epoch: UUID?
    private var initialized = false
    private var opening: Task<Void, Error>?
    private var closing: (id: UUID, task: Task<Void, Never>)?
    private var reader: Task<Void, Never>?
    private var pending: [CodexRequestID: Pending] = [:]
    private var requestNumber = 0
    private var active: Active?
    private var stoppedBeforeStart: UUID?
    private var serverTasks: [CodexRequestID: Task<Void, Never>] = [:]

    init(settings: CodexRuntimeSettings, transport: CodexTransport? = nil, tools: [CodexDynamicTool] = [], diagnostics: DiagnosticStore? = nil,
         requestDeadline: Double = 25) {
        self.settings = settings; self.transport = transport ?? CodexTransport(diagnostics: diagnostics)
        self.tools = tools; self.diagnostics = diagnostics
        self.requestDeadline = requestDeadline
    }

    private func connect() async throws {
        await closing?.task.value
        try Task.checkCancellation()
        if initialized { return }
        if let opening { return try await opening.value }
        let token = UUID()
        epoch = token
        active?.context?.connectionID = token
        let task = Task { try await self.open(token) }
        opening = task
        do {
            try await task.value
            guard epoch == token else { throw CodexAgentError.interrupted }
            opening = nil
        } catch {
            if epoch == token { await close(error: error as? CodexAgentError ?? .launchFailed) }
            throw error
        }
    }

    private func open(_ token: UUID) async throws {
        let stream = try await transport.open(settings, generation: token, context: active?.context)
        guard epoch == token, !Task.isCancelled else {
            await transport.close(generation: token)
            throw CodexAgentError.interrupted
        }
        reader = Task { [weak self] in
            do {
                for try await data in stream {
                    guard !Task.isCancelled else { return }
                    let packet = try JSONDecoder().decode(CodexPacket.self, from: data)
                    await self?.receive(packet, epoch: token)
                }
                await self?.disconnected(token, error: .serverClosed)
            } catch { await self?.disconnected(token, error: .invalidResponse) }
        }
        let result = try await rpc("initialize", .object([
            "clientInfo": .object(["name": .string("mac_voice_companion"), "title": .string("Companion"), "version": .string("0.3.0")]),
            "capabilities": .object(["experimentalApi": .bool(!tools.isEmpty)])
        ]))
        guard epoch == token, !Task.isCancelled else { throw CodexAgentError.interrupted }
        let versionPattern = "/" + NSRegularExpression.escapedPattern(for: settings.expectedVersion) + "(?:\\s|$)"
        guard result["userAgent"].string?.range(of: versionPattern, options: .regularExpression) != nil,
              result["codexHome"].string.map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath() }) == settings.home.resolvingSymlinksInPath() else {
            throw CodexAgentError.turnFailed("Codex runtime version or home differs from Companion's tested configuration.")
        }
        try await transport.send(.init(method: "initialized"), generation: token)
        guard epoch == token else { throw CodexAgentError.interrupted }
        initialized = true
        diagnostics?.emit("connectionInitialized", subsystem: .codex, context: active?.context,
                          details: .init(running: true))
    }

    private func rpc(_ method: String, _ params: CodexJSON, seconds: Double? = nil) async throws -> CodexJSON {
        try Task.checkCancellation()
        guard let token = epoch else { throw CodexAgentError.serverClosed }
        requestNumber += 1
        let id = CodexRequestID.integer(requestNumber)
        var context = active?.context ?? diagnostics?.context()
        context?.connectionID = token; context?.rpcID = UUID()
        let methodTag = DiagnosticMethod(rawValue: method) ?? .unknown
        let deadlineSeconds = seconds ?? requestDeadline
        let rpcContext = context
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                let timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(deadlineSeconds)) } catch { return }
                    await self?.resolve(id, error: .timedOut)
                }
                pending[id] = Pending(waiter: waiter, deadline: timer, method: methodTag,
                                      context: rpcContext, started: ProcessInfo.processInfo.systemUptime)
                if [.initialize, .accountRead, .login, .config].contains(methodTag) { diagnostics?.sensitiveRequest(token, begin: true) }
                diagnostics?.emit("rpcStarted", subsystem: .rpc, context: rpcContext,
                                  details: .init(method: methodTag, outcome: .started, pendingCount: pending.count))
                if let rpcContext { diagnostics?.span("RPC", context: rpcContext, begin: true) }
                Task { [weak self, transport] in
                    do { try await transport.send(.init(id: id, method: method, params: params), generation: token) }
                    catch { await self?.disconnected(token, error: .serverClosed) }
                }
            }
        } onCancel: { Task { await self.resolve(id, error: .interrupted) } }
    }

    private func resolve(_ id: CodexRequestID, error: CodexAgentError) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.deadline.cancel(); request.waiter.resume(throwing: error)
        report(request, outcome: error == .timedOut ? .timedOut : .cancelled)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence? = nil, additionalScenes: [SceneEvidence] = [], attachments: [CodexAttachment] = [], skills: [CodexSkill] = [], workspace: URL? = nil, runID: UUID = UUID(), diagnosticContext: DiagnosticContext? = nil,
             event: @escaping @Sendable (CodexClientEvent) async -> Void) async throws -> (String, String) {
        try Task.checkCancellation()
        if stoppedBeforeStart == runID {
            stoppedBeforeStart = nil
            throw CodexAgentError.interrupted
        }
        guard active == nil else { throw CodexAgentError.turnFailed("A Codex turn is already active.") }
        var runEpoch: UUID?
        var context = diagnosticContext ?? diagnostics?.context()
        context?.runID = runID; context?.connectionID = epoch
        active = Active(id: runID, event: event, context: context)
        if let context { diagnostics?.span("AgentFirstOutput", context: context, begin: true) }
        defer { if let context { diagnostics?.span("AgentFirstOutput", context: context, begin: false) } }
        do {
            try await connect()
            runEpoch = epoch
            try check(runID)
            if !skills.isEmpty {
                let available = try await listSkills(workspace: workspace ?? settings.scratch)
                try check(runID)
                for skill in skills {
                    guard skill.enabled, FileManager.default.isReadableFile(atPath: skill.path),
                          available.contains(where: { $0.path == skill.path && $0.name == skill.name && $0.enabled }) else {
                        throw CodexAgentError.turnFailed("Selected skill is unavailable or disabled: \(skill.name). Remove it or select it again.")
                    }
                }
            }
            let account = try await rpc("account/read", .object(["refreshToken": .bool(false)]))
            try check(runID)
            guard account["account"] != .null else {
                throw CodexAgentError.turnFailed("Sign in to Companion's Codex account from the menu, then submit again.")
            }
            if let epoch { diagnostics?.allowProcessContent(epoch, true) }
            defer { if let runEpoch { diagnostics?.allowProcessContent(runEpoch, false) } }
            var params: [String: CodexJSON] = [
                "cwd": .string((workspace ?? settings.scratch).path), "approvalPolicy": .string("never"),
                "sandbox": .string("danger-full-access")
            ]
            let method: String
            if let threadID {
                method = "thread/resume"; params["threadId"] = .string(threadID)
            } else {
                method = "thread/start"; params["ephemeral"] = .bool(false)
                if !tools.isEmpty { params["dynamicTools"] = .array(tools.map(\.definition)) }
            }
            let thread = try await rpc(method, .object(params))
            try check(runID)
            guard let selected = thread["thread"]["id"].string, threadID == nil || threadID == selected else {
                throw CodexAgentError.invalidResponse
            }
            active?.thread = selected
            active?.context?.threadAlias = alias("thread:" + selected)
            await event(.thread(selected))
            try check(runID)
            await event(.inputSent)
            try check(runID)
            let textInput: [CodexJSON] = prompt.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(prompt)])]
            let sceneInputs = ([scene].compactMap { $0 } + additionalScenes).flatMap(\.inputItems)
            let started = try await rpc("turn/start", .object([
                "threadId": .string(selected), "input": .array(textInput + skills.map(\.input) + CodexAttachment.inputItems(attachments) + sceneInputs),
                "approvalPolicy": .string("never"), "sandboxPolicy": .object(["type": .string("dangerFullAccess")])
            ]))
            try check(runID)
            guard let turn = started["turn"]["id"].string else { throw CodexAgentError.invalidResponse }
            active?.turn = turn
            active?.drainingEvents = true
            await event(.turnStarted(turn))
            try check(runID)
            await event(.turnInfo(CodexTimelineProjection.turnInfo(started["turn"])))
            try check(runID)
            while let buffered = active?.bufferedEvents.removeValue(forKey: turn), !buffered.isEmpty {
                for value in buffered { await event(value); try check(runID) }
            }
            active?.drainingEvents = false
            active?.bufferedEvents.removeAll()
            try check(runID)
            active?.context?.turnAlias = alias("turn:" + turn)
            diagnostics?.emit("turnAcknowledged", subsystem: .codex, context: active?.context,
                              details: .init(outcome: .started))
            if let bucket = active?.buckets[turn] {
                if !bucket.finalText.isEmpty { await event(.text(bucket.finalText)) }
            }
            let answer = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { waiter in
                    active?.waiter = waiter
                    completeIfTerminal()
                }
            } onCancel: { Task { await self.close(error: .interrupted) } }
            if active?.id == runID { active = nil }
            return (answer, selected)
        } catch {
            let terminalConfirmed = active?.id == runID && active?.turn.flatMap { active?.buckets[$0]?.terminal } != nil
            if active?.id == runID { active = nil }
            // Failed start acknowledgement or cancellation may leave a remote
            // turn executing. Close the owned process; never blindly replay it.
            if !terminalConfirmed, epoch == runEpoch { await close(error: error as? CodexAgentError ?? .interrupted) }
            throw error
        }
    }

    /// Reads stored history without resuming, subscribing, or starting a model turn.
    func readHistory(threadID: String) async throws -> [CodexTimelineItem] {
        try await connect()
        let token = epoch
        let result = try await rpc("thread/read", .object(["threadId": .string(threadID), "includeTurns": .bool(true)]))
        try Task.checkCancellation()
        guard epoch == token, result["thread"]["id"].string == threadID,
              case .array = result["thread"]["turns"] else { throw CodexAgentError.invalidResponse }
        return CodexTimelineProjection.history(result["thread"])
    }

    /// Native discovery includes user skills and workspace-scoped skills.
    func listSkills(workspace: URL) async throws -> [CodexSkill] {
        try await connect()
        let token = epoch
        let response = try await rpc("skills/list", .object([
            "cwds": .array([.string(workspace.path)]), "forceReload": .bool(true)
        ]))
        try Task.checkCancellation()
        guard epoch == token, case .array = response["data"] else { throw CodexAgentError.invalidResponse }
        var result: [CodexSkill] = []
        for entry in response["data"].array {
            guard case .array = entry["skills"] else { throw CodexAgentError.invalidResponse }
            if !entry["errors"].array.isEmpty {
                throw CodexAgentError.turnFailed("Some skills could not be read. Check their SKILL.md files and refresh skills.")
            }
            for value in entry["skills"].array {
                guard let name = value["name"].string, let path = value["path"].string,
                      path.hasPrefix("/"), case .bool(let enabled) = value["enabled"] else {
                    throw CodexAgentError.invalidResponse
                }
                if result.contains(where: { $0.path == path }) { continue }
                result.append(.init(name: name, path: path, description: value["description"].string ?? "",
                                    scope: value["scope"].string ?? "user", enabled: enabled))
            }
        }
        return result
    }

    private func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard active?.id == id else { throw CodexAgentError.interrupted }
    }

    private func publish(_ event: CodexClientEvent, turnID: String) async {
        guard let selected = active?.turn else {
            active?.bufferedEvents[turnID, default: []].append(event); return
        }
        guard selected == turnID else { return }
        if active?.drainingEvents == true { active?.bufferedEvents[turnID, default: []].append(event) }
        else { await active?.event(event) }
    }

    private func receive(_ packet: CodexPacket, epoch token: UUID) async {
        guard epoch == token else {
            var ctx = diagnostics?.context(); ctx?.connectionID = token
            diagnostics?.emit("packetDiscarded", subsystem: .rpc, context: ctx, details: .init(outcome: .discarded)); return
        }
        if let id = packet.id, packet.method == nil {
            guard let request = pending.removeValue(forKey: id) else { return }
            request.deadline.cancel()
            let code: Int? = { if case .integer(let value) = packet.error?["code"] { return Int(exactly: value) }; return nil }()
            report(request, outcome: packet.error == nil ? .completed : .rejected, code: code)
            if packet.error != nil, ![.login, .accountRead, .config, .initialize, .unknown].contains(request.method),
               let context = request.context, let text = packet.error?["message"].string {
                diagnostics?.content(text, kind: .rpcError, context: context)
            }
            if packet.error != nil { request.waiter.resume(throwing: CodexAgentError.turnFailed(packet.error?["message"].string ?? "Codex rejected a request. Check configuration, account access and conversation history.")) }
            else if let result = packet.result { request.waiter.resume(returning: result) }
            else { request.waiter.resume(throwing: CodexAgentError.invalidResponse) }
            return
        }
        guard let method = packet.method else { await close(error: .invalidResponse); return }
        let params = packet.params ?? .null
        if let id = packet.id { handleServerRequest(id, method: method, params: params, epoch: token); return }
        if method == "serverRequest/resolved" {
            if let value = params["requestId"].string { serverTasks.removeValue(forKey: .string(value))?.cancel() }
            if case .integer(let value) = params["requestId"] { serverTasks.removeValue(forKey: .integer(value))?.cancel() }
            return
        }
        guard params["threadId"].string == active?.thread,
              let turn = params["turnId"].string ?? params["turn"]["id"].string else { return }
        guard active?.turn == nil || active?.turn == turn, let packetRun = active?.id else { return }
        var bucket = active?.buckets[turn] ?? CodexTurnAccumulator()
        guard bucket.terminal == nil else { return }
        var packetContext = active?.context
        packetContext?.turnAlias = alias("turn:" + turn)
        let item = params["item"], itemID = params["itemId"].string ?? item["id"].string ?? "message"
        switch method {
        case "turn/started":
            await publish(.turnStarted(turn), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            await publish(.turnInfo(CodexTimelineProjection.turnInfo(params["turn"])), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
        case "item/agentMessage/delta":
            await publish(.itemDelta(turnID: turn, itemID: itemID, kind: "agentMessage", delta: params["delta"].string ?? ""), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            let delta = params["delta"].string ?? ""
            if let context = packetContext {
                diagnostics?.content(delta, kind: .agentDelta, context: context)
                diagnostics?.span("AgentFirstOutput", context: context, begin: false)
            }
            bucket.update(itemID, text: delta, phase: nil, append: true)
            active?.buckets[turn] = bucket
            if active?.turn == turn, active?.drainingEvents == false, bucket.messages[itemID]?.phase != "commentary" { await active?.event(.text(delta)) }
        case "item/commandExecution/outputDelta", "item/fileChange/outputDelta", "item/plan/delta", "item/mcpToolCall/progress", "item/reasoning/summaryTextDelta":
            let kind: String
            switch method {
            case "item/commandExecution/outputDelta": kind = "commandExecution"
            case "item/fileChange/outputDelta": kind = "fileChange"
            case "item/plan/delta": kind = "plan"
            case "item/mcpToolCall/progress": kind = "mcpToolCall"
            default: kind = "reasoning"
            }
            await publish(.itemDelta(turnID: turn, itemID: itemID, kind: kind,
                delta: params["delta"].string ?? params["message"].string ?? ""), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
        case "item/fileChange/patchUpdated":
            await publish(.item(turnID: turn, value: .object(["id": .string(itemID), "type": .string("fileChange"),
                "changes": params["changes"], "status": .string("inProgress")]), completed: false), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
        case "item/started", "item/completed":
            await publish(.item(turnID: turn, value: item, completed: method == "item/completed"), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            if item["type"].string == "agentMessage" {
                if let context = packetContext, method == "item/completed" {
                    diagnostics?.content(item["text"].string ?? "", kind: .agentFinal, context: context)
                }
                bucket.update(itemID, text: item["text"].string ?? "", phase: item["phase"].string, append: false)
                active?.buckets[turn] = bucket
            } else if method == "item/started", let type = item["type"].string, type != "userMessage" {
                active?.buckets[turn] = bucket
                await publish(.activity(type), turnID: turn)
                guard active?.id == packetRun, epoch == token else { return }
            }
        case "turn/completed":
            await publish(.turnInfo(CodexTimelineProjection.turnInfo(params["turn"])), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            await publish(.turnEnded(id: turn, status: params["turn"]["status"].string ?? "failed"), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            diagnostics?.emit("turnTerminal", subsystem: .codex, context: packetContext,
                details: .init(outcome: params["turn"]["status"].string == "completed" ? .completed :
                    params["turn"]["status"].string == "interrupted" ? .cancelled : .failed))
            bucket.terminal = params["turn"]
            active?.buckets[turn] = bucket
            completeIfTerminal()
        default: break
        }
    }

    private func completeIfTerminal() {
        guard let turn = active?.turn, let bucket = active?.buckets[turn],
              let terminal = bucket.terminal, let waiter = active?.waiter else { return }
        active?.waiter = nil
        serverTasks.values.forEach { $0.cancel() }; serverTasks.removeAll()
        switch terminal["status"].string {
        case "completed": waiter.resume(returning: bucket.finalText)
        case "interrupted": waiter.resume(throwing: CodexAgentError.interrupted)
        default: waiter.resume(throwing: CodexAgentError.turnFailed(terminal["error"]["message"].string ?? "The Codex turn failed. Review its history before retrying actions."))
        }
    }

    private func handleServerRequest(_ id: CodexRequestID, method: String, params: CodexJSON, epoch token: UUID) {
        guard serverTasks[id] == nil else { return }
        let thread = active?.thread, turn = params["turnId"].string, runID = active?.id
        serverTasks[id] = Task { [weak self, tools] in
            let response: CodexPacket
            if method == "item/tool/call", params["threadId"].string == thread,
               let tool = tools.first(where: { $0.name == params["tool"].string }) {
                do {
                    let content = try await tool.run(params["arguments"])
                    try Task.checkCancellation()
                    response = .init(id: id, result: .object(["success": .bool(true), "contentItems": content]))
                } catch {
                    response = .init(id: id, result: .object(["success": .bool(false), "contentItems": .array([])]))
                }
            } else {
                // Full access suppresses ordinary built-in approvals. An unknown
                // request or user-question still needs a real handler, not auto-accept.
                response = .init(id: id, error: .object(["code": .integer(-32601), "message": .string("This client does not implement this request.")]))
            }
            await self?.finishServerRequest(response, epoch: token, turn: turn, runID: runID)
        }
    }

    private func finishServerRequest(_ packet: CodexPacket, epoch token: UUID, turn: String?, runID: UUID?) async {
        guard epoch == token, let id = packet.id, serverTasks.removeValue(forKey: id) != nil,
              !Task.isCancelled, active?.id == runID,
              turn == nil || active?.turn == nil || active?.turn == turn else { return }
        do { try await transport.send(packet, generation: token) }
        catch { await disconnected(token, error: .serverClosed) }
    }

    func interrupt(runID: UUID? = nil) async {
        guard runID == nil || active?.id == runID else {
            if active == nil { stoppedBeforeStart = runID }
            return
        }
        let stoppingID = active?.id
        diagnostics?.emit("stopRequested", subsystem: .codex, context: active?.context,
                          details: .init(outcome: .cancelled))
        guard let thread = active?.thread, let turn = active?.turn else {
            if active != nil { await close(error: .interrupted) }
            return
        }
        do { _ = try await rpc("turn/interrupt", .object(["threadId": .string(thread), "turnId": .string(turn)])) }
        catch {
            if active?.id == stoppingID, stoppingID != nil { await close(error: .interrupted) }
        }
    }

    func forceInterrupt(runID: UUID) async {
        guard active?.id == runID else {
            if active == nil { stoppedBeforeStart = runID }
            return
        }
        await close(error: .interrupted)
    }

    func login() async throws -> URL {
        guard active == nil else { throw CodexAgentError.turnFailed("Stop the current turn before signing in.") }
        try await connect()
        let response = try await rpc("account/login/start", .object(["type": .string("chatgpt")]))
        guard let text = response["authUrl"].string, let url = URL(string: text), url.scheme == "https" else {
            throw CodexAgentError.turnFailed("Codex could not open a supported sign-in URL.")
        }
        return url
    }

    func configuration() async throws -> CodexJSON {
        try await connect()
        return try await rpc("config/read", .object(["includeLayers": .bool(false)]))
    }

    private func disconnected(_ token: UUID, error: CodexAgentError) async {
        guard epoch == token else { return }
        await close(error: error)
    }

    func close(error: CodexAgentError = .interrupted) async {
        guard let token = epoch else { await closing?.task.value; return }
        epoch = nil; initialized = false
        opening?.cancel(); opening = nil; reader?.cancel(); reader = nil
        for request in pending.values { request.deadline.cancel(); report(request, outcome: .cancelled); request.waiter.resume(throwing: error) }
        diagnostics?.emit("connectionClosing", subsystem: .codex, context: active?.context,
                          details: .init(outcome: .cancelled, pendingCount: 0, running: false))
        if let context = active?.context { diagnostics?.span("AgentFirstOutput", context: context, begin: false) }
        pending.removeAll()
        diagnostics?.emit("rpcPendingCleared", subsystem: .rpc, context: active?.context,
                          details: .init(outcome: .cancelled, pendingCount: 0))
        active?.waiter?.resume(throwing: error); active = nil
        serverTasks.values.forEach { $0.cancel() }; serverTasks.removeAll()
        let cleanup = Task { await transport.close(generation: token) }
        closing = (token, cleanup)
        await cleanup.value
        if closing?.id == token { closing = nil }
    }

    private func alias(_ value: String) -> UUID {
        if let existing = aliases[value] { return existing }
        if aliases.count >= 128 { aliases.removeAll() }
        let id = UUID(); aliases[value] = id; return id
    }
    private func report(_ request: Pending, outcome: DiagnosticOutcome, code: Int? = nil) {
        if [.initialize, .accountRead, .login, .config].contains(request.method), let connection = request.context?.connectionID {
            diagnostics?.sensitiveRequest(connection, begin: false)
        }
        diagnostics?.emit("rpcResolved", subsystem: .rpc, context: request.context,
            details: .init(method: request.method, outcome: outcome, code: code,
                durationMS: Int((ProcessInfo.processInfo.systemUptime - request.started) * 1_000), pendingCount: pending.count))
        if let context = request.context { diagnostics?.span("RPC", context: context, begin: false) }
    }
}
