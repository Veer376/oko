import Foundation

/// Bounded, explicitly captured tool payloads. These are never included in
/// routine metadata journals. DiagnosticStore owns opt-in, redaction, and TTL.
enum CodexToolDiagnosticPayload {
    static func accepts(_ params: JSONValue) -> Bool {
        let name = params["tool"].string ?? "", namespace = params["namespace"].string ?? ""
        return ["cua_repl_js", "cua_repl_js_reset", "companion_js", "companion_js_reset"].contains(name) ||
            (["js", "js_reset"].contains(name) && ["cua_repl", "companion_cua"].contains(namespace))
    }
    static func request(_ params: JSONValue) -> String? {
        guard accepts(params) else { return nil }
        let values = params["arguments"]
        // Only the two known Computer Use tool parameters are admitted. Never
        // capture an arbitrary provider argument envelope or binary attachment.
        var input: [String: JSONValue] = [:]
        if let code = values["code"].string { input["code"] = .string(code) }
        if case .integer(let timeout) = values["timeout_ms"] { input["timeout_ms"] = .integer(timeout) }
        let fields: [String: JSONValue] = [
            "name": params["tool"], "namespace": params["namespace"],
            "arguments": .object(input)
        ]
        return encode(.object(fields), fallback: "Tool arguments exceeded the diagnostic byte limit")
    }
    static func result(_ packet: CodexPacket) -> String {
        let success = packet.result?["success"] ?? .null
        let items = packet.result?["contentItems"].array ?? []
        var preview: [JSONValue] = []
        var remaining = 36_000
        for item in items.prefix(48) {
            guard remaining > 0 else { break }
            // Codex dynamic-tool content uses inputText while ordinary MCP
            // content uses text. Both go through the opt-in DiagnosticStore's
            // bounded redaction; image blocks remain excluded.
            let kind = item["type"].string
            if (kind == "text" || kind == "inputText"), let text = item["text"].string {
                let safe = String(text.prefix(remaining))
                remaining -= safe.count
                preview.append(.object(["type": .string("text"), "text": .string(safe),
                                        "truncated": .bool(safe.count < text.count)]))
            } else {
                // Do not persist screenshot pixels, base64 data, or file bytes.
                preview.append(.object(["type": .string("nontext_omitted")]))
            }
        }
        let fields: [String: JSONValue] = [
            "success": success,
            "contentItems": .array(preview),
            "itemsOmitted": .bool(items.count > preview.count),
            "error": packet.error.map { .string($0["message"].string ?? "tool_error") } ?? .null
        ]
        return encode(.object(fields), fallback: "Tool output exceeded the diagnostic byte limit")
    }
    private static func encode(_ value: JSONValue, fallback: String) -> String {
        guard let bytes = try? JSONEncoder().encode(value), bytes.count <= 48_000,
              let text = String(data: bytes, encoding: .utf8) else {
            return "{\"omitted\":true,\"reason\":\"\(fallback)\"}"
        }
        return text
    }
}

struct CodexToolContext: Sendable {
    let runID: UUID
    let threadID: String
    let turnID: String
    let toolCallID: UUID
    let diagnosticContext: DiagnosticContext?
    let diagnostics: DiagnosticStore?
    let permissionContext: ResourcePermissionContext?

    init(runID: UUID, threadID: String, turnID: String, toolCallID: UUID = UUID(),
         diagnosticContext: DiagnosticContext? = nil, diagnostics: DiagnosticStore? = nil,
         permissionContext: ResourcePermissionContext? = nil) {
        self.runID = runID; self.threadID = threadID; self.turnID = turnID
        self.toolCallID = toolCallID; self.diagnosticContext = diagnosticContext; self.diagnostics = diagnostics
        self.permissionContext = permissionContext
    }

    /// Trusted local correlation, separate from model arguments and host authority.
    var diagnosticEnvelope: JSONValue {
        var fields: [String: JSONValue] = ["v": .integer(1), "runID": .string(runID.uuidString),
            "toolCallID": .string(toolCallID.uuidString)]
        if let id = diagnosticContext?.interactionID { fields["interactionID"] = .string(id.uuidString) }
        if let id = diagnosticContext?.submissionID { fields["submissionID"] = .string(id.uuidString) }
        return .object(fields)
    }
}

struct CodexDynamicTool: Sendable {
    struct DirectAlias: Hashable, Sendable {
        let namespace: String
        let name: String
    }
    let directAlias: DirectAlias?
    let legacyDirectAliases: [DirectAlias]
    let name: String
    /// Dispatch-only compatibility for schemas already stored on older threads.
    let legacyNames: [String]
    let description: String
    let inputSchema: JSONValue
    let invoke: @Sendable (JSONValue, CodexToolContext) async throws -> JSONValue
    init(name: String, legacyNames: [String] = [], directAlias: DirectAlias? = nil, legacyDirectAliases: [DirectAlias] = [], description: String, inputSchema: JSONValue,
         run: @escaping @Sendable (JSONValue) async throws -> JSONValue) {
        self.name = name; self.directAlias = directAlias; self.legacyDirectAliases = legacyDirectAliases; self.legacyNames = legacyNames; self.description = description; self.inputSchema = inputSchema
        invoke = { arguments, _ in try await run(arguments) }
    }
    init(name: String, legacyNames: [String] = [], directAlias: DirectAlias? = nil, legacyDirectAliases: [DirectAlias] = [], description: String, inputSchema: JSONValue,
         runWithContext: @escaping @Sendable (JSONValue, CodexToolContext) async throws -> JSONValue) {
        self.name = name; self.directAlias = directAlias; self.legacyDirectAliases = legacyDirectAliases; self.legacyNames = legacyNames; self.description = description; self.inputSchema = inputSchema; invoke = runWithContext
    }
    var definition: JSONValue {
        .object(["type": .string("function"), "name": .string(name),
                 "description": .string(description), "inputSchema": inputSchema])
    }
    /// The alias is a second exposure of this handler, not another tool owner.
    func matches(namespace: String?, name: String?) -> Bool {
        guard let name else { return false }
        if let namespace {
            return (directAlias?.namespace == namespace && directAlias?.name == name)
                || legacyDirectAliases.contains { $0.namespace == namespace && $0.name == name }
        }
        return self.name == name || legacyNames.contains(name)
    }
    static func definitions(_ tools: [Self]) -> [JSONValue] {
        // Legacy aliases remain dispatch-only for schemas persisted on existing chats.
        tools.map(\.definition)
    }

}

enum CodexClientEvent: Sendable {
    /// `text` and `itemDelta` for an assistant message carry visible text only: blocks
    /// addressed to the host are removed here and announced as `block`.
    case thread(String), text(String), activity(String)
    /// The item as the server sent it. Its readers remove blocks with `AgentBlockScanner.scan`.
    case item(turnID: String, value: JSONValue, completed: Bool)
    case itemDelta(turnID: String, itemID: String, kind: String, delta: String)
    case block(AgentBlockEvent)
    case turnStarted(String), turnEnded(id: String, status: String)
    case turnInfo(CodexTurnInfo)
    /// Inputs may now be consumed remotely, even if the acknowledgement is lost.
    case inputSent
}

/// One assistant message of a live turn. It owns the message's scanner, so text leaves the
/// client already separated from the blocks addressed to the host.
private struct CodexMessageAccumulator {
    struct Announcement {
        var stage: AgentBlockEvent.Stage
        var position: Int
        var source: AgentBlockSource
        var block: AgentBlock
    }
    struct Step {
        /// Text that may now be shown and spoken.
        var visible = ""
        var blocks: [Announcement] = []
        /// The completed message disagrees with a block the stream already announced.
        var mismatched = false
    }
    /// Visible text only.
    private(set) var text = ""
    private(set) var phase: String?
    private(set) var asynchronous = false
    /// Item metadata has arrived, so the message is known to be an answer or not.
    private var classified = false
    private var scanner = AgentBlockScanner()
    private var openedInStream = 0
    private var finishedInStream: [AgentBlock] = []
    // These two only grow, so no stage of a block is announced twice.
    private var openedAnnounced = 0
    private var announced: [AgentBlock] = []

    var isAnswer: Bool { phase != "commentary" && !asynchronous }
    private var source: AgentBlockSource {
        !classified ? .unclassified : asynchronous ? .asynchronous : phase == "commentary" ? .commentary : .answer
    }

    mutating func stream(_ delta: String) -> Step { absorb(scanner.feed(delta)) }

    /// Text the scanner still held when the message completed, such as a last line with no line break.
    mutating func flush() -> String {
        let tail = scanner.finish().reduce(into: "") { if case .text(let text) = $1 { $0 += text } }
        text += tail
        return tail
    }

    /// The server stated the message whole. At completion its text is authoritative: blocks the
    /// stream did not produce are announced now, and one it already announced stands as streamed.
    mutating func restate(_ whole: String, phase: String?, asynchronous: Bool, completed: Bool) -> Step {
        if let phase { self.phase = phase }
        self.asynchronous = asynchronous; classified = true
        guard completed else {
            scanner = .init(); text = ""; openedInStream = 0; finishedInStream = []
            var step = absorb(scanner.feed(whole))
            step.visible = ""
            return step
        }
        let final = AgentBlockScanner.scan(whole)
        text = final.visible
        var step = Step()
        step.mismatched = openedAnnounced > final.blocks.count
        for (position, block) in final.blocks.enumerated() {
            if position < announced.count { step.mismatched = step.mismatched || announced[position] != block; continue }
            step.blocks.append(.init(stage: .finished, position: position, source: source, block: block))
            announced.append(block)
        }
        openedAnnounced = max(openedAnnounced, announced.count)
        return step
    }

    private mutating func absorb(_ outputs: [AgentBlockScanner.Output]) -> Step {
        var step = Step()
        for output in outputs {
            switch output {
            case .text(let value): step.visible += value
            case .opened(let kind, let options):
                if openedInStream >= openedAnnounced {
                    step.blocks.append(.init(stage: .opened, position: openedInStream, source: source,
                                             block: .init(kind: kind, options: options, closed: false)))
                    openedAnnounced = openedInStream + 1
                }
                openedInStream += 1
            case .block(let block):
                finishedInStream.append(block)
                // A finished block waits until the message is known to be an answer or not.
                // If that is still unknown, the completed message announces it.
                while classified, announced.count < finishedInStream.count {
                    let next = finishedInStream[announced.count]
                    step.blocks.append(.init(stage: .finished, position: announced.count, source: source, block: next))
                    announced.append(next)
                }
            }
        }
        text += step.visible
        return step
    }
}

private struct CodexTurnAccumulator {
    var messages: [String: CodexMessageAccumulator] = [:]
    var order: [String] = []
    var terminal: JSONValue?
    var observations: [String: Int] = [:]
    var usage = CodexTurnUsage()
    mutating func update<Result>(_ id: String, _ change: (inout CodexMessageAccumulator) -> Result) -> Result {
        if messages[id] == nil { order.append(id) }
        var message = messages[id] ?? .init()
        defer { messages[id] = message }
        return change(&message)
    }
    var finalText: String {
        order.compactMap { messages[$0] }.filter(\.isAnswer).map(\.text).joined(separator: "\n\n")
    }
}

/// RPC ownership is independent from application selection and native panels.
actor CodexClient {
    // `epoch` identifies the subprocess connection, `Active.id` the local run,
    // and `Active.turn` the server turn. Actor isolation serializes mutations,
    // but awaits re-enter the actor, so callbacks must still check these IDs.
    private struct Pending {
        let waiter: CheckedContinuation<JSONValue, Error>
        let deadline: Task<Void, Never>
        let method: DiagnosticMethod
        let context: DiagnosticContext?
        let started: Double
    }
    private struct Active {
        let id: UUID
        let conversationID: UUID?
        let effort: CodexReasoningEffort
        var acceptsImages = false
        var thread: String?
        var turn: String?
        var buckets: [String: CodexTurnAccumulator] = [:]
        var bufferedEvents: [String: [CodexClientEvent]] = [:]
        var drainingEvents = false
        var waiter: CheckedContinuation<String, Error>?
        let event: @Sendable (CodexClientEvent) async -> Void
        var context: DiagnosticContext?
        var milestones: Set<String> = []
        /// For the turn summary. Times are the diagnostic store's elapsed milliseconds.
        var startedMS = 0
        var dispatchedMS: Int?
        var input = CodexTurnDiagnostic.Input()
        var warnings = 0
        var summarized = false
    }
    private var settings: CodexRuntimeSettings
    private let transport: CodexTransport
    private let tools: [CodexDynamicTool]
    private let extraSkillRoots: [URL]
    private let diagnostics: DiagnosticStore?
    private let emitsAccountChangeNotifications: Bool
    private var aliases: [String: UUID] = [:]
    private let requestDeadline: Double
    private let questionRequest: @Sendable (JSONValue, ResourcePermissionContext) async -> JSONValue
    private let permissionRequest: @Sendable (ResourcePermissionRequest) async -> ResourcePermissionResult
    private var resourceConfigurationReady = false
    private var epoch: UUID?
    private var initialized = false
    private struct PreparationKey: Equatable, Sendable {
        let conversation: UUID?
        let workspace: String
        let thread: String?
        let permissions: String
    }
    private struct Prepared {
        let key: PreparationKey
        let thread: String
    }
    private var unavailableThreads: Set<String> = []
    private var modelCatalog: [CodexModel]?
    private var modelCatalogTask: (id: UUID, task: Task<[CodexModel], Error>)?
    private var readyConnection: UUID?
    private var prepared: Prepared?
    private var preparationRevision = UUID()
    /// Incremented only for explicit account-change notifications. A newly
    /// launched app-server can emit one while account/read is still pending.
    private var accountNotificationRevision: UInt64 = 0
    private var preparation: (id: UUID, key: PreparationKey, task: Task<String, Error>)?

    private var opening: Task<Void, Error>?
    private var closing: (id: UUID, task: Task<Void, Never>)?
    private var reader: Task<Void, Never>?
    private var pending: [CodexRequestID: Pending] = [:]
    private var requestNumber = 0
    private var active: Active?
    private var stoppedBeforeStart: UUID?
    private var serverTasks: [CodexRequestID: Task<Void, Never>] = [:]
    private var stoppedToolRun: UUID?
    // A disconnected process cannot prove that its separately tracked command
    // terminals were cleaned. Keep that uncertainty across reconnects.
    private var resourceAuthorityEpoch: UUID?
    private var resourceAuthorityThreads: Set<String> = []
    private var retiringResourcePermissions = false
    private static let permissionCleanupMessage = "Previous command cleanup could not be confirmed. Restart \(AppBrand.displayName) before running another task."

    init(settings: CodexRuntimeSettings, transport: CodexTransport? = nil, tools: [CodexDynamicTool] = [], diagnostics: DiagnosticStore? = nil,
         emitsAccountChangeNotifications: Bool = true,
         requestDeadline: Double = 25, extraSkillRoots: [URL] = [],
         permissionRequest: @escaping @Sendable (ResourcePermissionRequest) async -> ResourcePermissionResult = { _ in .denied(.restrictedResource) },
         questionRequest: @escaping @Sendable (JSONValue, ResourcePermissionContext) async -> JSONValue = { _, _ in .object(["answers": .object([:])]) }) {
        self.settings = settings
        self.transport = transport ?? CodexTransport(diagnostics: diagnostics)
        self.tools = tools; self.diagnostics = diagnostics
        self.emitsAccountChangeNotifications = emitsAccountChangeNotifications
        self.requestDeadline = requestDeadline
        self.extraSkillRoots = extraSkillRoots
        self.permissionRequest = permissionRequest
        self.questionRequest = questionRequest
    }

    /// Metadata only: no account gate, thread creation, prompt or tools. Shared
    /// with preparation and discarded at the connection/authentication boundary.
    func listModels(refresh: Bool = false) async throws -> [CodexModel] {
        if refresh, settings.needsNativeToolCatalog {
            // Discovery must use Codex's native catalog source, not our execution snapshot.
            var discovery = settings; discovery.enforceNativeToolPolicy = false; discovery.nativeToolCatalog = nil
            let reader = CodexClient(settings: discovery)
            do {
                let models = try await reader.listModels()
                await reader.close()
                try Task.checkCancellation()
                return models
            } catch { await reader.close(); throw error }
        }
        try await connect()
        try Task.checkCancellation()
        guard let token = epoch else { throw CodexAgentError.interrupted }
        if refresh { modelCatalog = nil }
        if let modelCatalog { return modelCatalog }
        let loading: (id: UUID, task: Task<[CodexModel], Error>)
        if let current = modelCatalogTask { loading = current }
        else {
            loading = (UUID(), Task {
                var models: [CodexModel] = [], cursor: String?
                var cursors = Set<String>(), ids = Set<String>()
                repeat {
                    var params: [String: JSONValue] = ["includeHidden": .bool(true), "limit": .integer(100)]
                    if let cursor { params["cursor"] = .string(cursor) }
                    let page = try await self.rpc("model/list", .object(params))
                    try Task.checkCancellation()
                    guard self.epoch == token, case .array = page["data"] else { throw CodexAgentError.invalidResponse }
                    for value in page["data"].array {
                        let model = try CodexModel(value)
                        guard ids.insert(model.id).inserted, models.count < 5_000 else { throw CodexAgentError.invalidResponse }
                        models.append(model)
                    }
                    cursor = page["nextCursor"].string
                    if let cursor, !cursors.insert(cursor).inserted || cursors.count > 64 { throw CodexAgentError.invalidResponse }
                } while cursor != nil
                return models
            })
            modelCatalogTask = loading
        }
        do {
            let models = try await loading.task.value
            try Task.checkCancellation()
            guard epoch == token else { throw CodexAgentError.interrupted }
            if modelCatalogTask?.id == loading.id { modelCatalog = models; modelCatalogTask = nil }
            return models
        } catch {
            if modelCatalogTask?.id == loading.id { modelCatalogTask = nil }
            throw error
        }
    }

    private func connect() async throws {
        // Preparation, history and submission may race here. Join one opening
        // task; never launch a second child just because another caller awaits it.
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
        try settings.captureNativeToolCatalog()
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
            } catch { await self?.disconnected(token, error: (error as? CodexAgentError) ?? .invalidResponse) }
        }
        let result = try await rpc("initialize", .object([
            "clientInfo": .object(["name": .string("oko"), "title": .string(AppBrand.displayName), "version": .string("0.3.0")]),
            "capabilities": .object(["experimentalApi": .bool(true)])
        ]))
        guard epoch == token, !Task.isCancelled else { throw CodexAgentError.interrupted }
        let versionPattern = "/" + NSRegularExpression.escapedPattern(for: settings.expectedVersion) + "(?:\\s|$)"
        guard result["userAgent"].string?.range(of: versionPattern, options: .regularExpression) != nil,
              result["codexHome"].string.map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }) == settings.home.resolvingSymlinksInPath().path else {
            throw CodexAgentError.localRequestFailed("Codex runtime version or home differs from \(AppBrand.displayName)'s tested configuration.")
        }
        try await transport.send(.init(method: "initialized"), generation: token)
        guard epoch == token else { throw CodexAgentError.interrupted }
        if settings.executionSandbox == .resources {
            try await configureResourcePermissions(token: token)
        }
        if !extraSkillRoots.isEmpty {
            _ = try await rpc("skills/extraRoots/set", .object(["extraRoots": .array(extraSkillRoots.map { .string($0.path) })]))
            guard epoch == token, !Task.isCancelled else { throw CodexAgentError.interrupted }
        }
        initialized = true
        diagnostics?.emit("connectionInitialized", subsystem: .codex, context: active?.context,
                          details: .init(running: true))
    }

    private func configureResourcePermissions(token: UUID) async throws {
        let before = try await rpc("config/read", .object(["includeLayers": .bool(true)]))
        guard epoch == token else { throw CodexAgentError.interrupted }
        let configURL = settings.home.appendingPathComponent("config.toml")
        if before["config"]["sandbox_mode"] != .null || before["config"]["sandbox_workspace_write"] != .null {
            let backup = settings.home.appendingPathComponent("config.before-resource-permissions.toml")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try Data(contentsOf: configURL).write(to: backup, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            }
        }
        let values: [(String, JSONValue)] = [
            ("sandbox_mode", .null), ("sandbox_workspace_write", .null),
            ("approval_policy", CodexRuntimeSettings.resourceApprovalPolicy),
            ("approvals_reviewer", .string("user")),
            ("allow_login_shell", .bool(false)),
            ("shell_environment_policy", CodexRuntimeSettings.commandEnvironmentPolicy),
            ("features.request_permissions_tool", .bool(true)),
            ("features.exec_permission_approvals", .bool(false)),
            ("default_permissions", .string(CodexRuntimeSettings.resourceProfileName)),
            ("permissions." + CodexRuntimeSettings.resourceProfileName, settings.resourceProfile(extraReadRoots: extraSkillRoots, includeSnapshot: false))]
        var params: [String: JSONValue] = ["edits": .array(values.map { key, value in
            .object(["keyPath": .string(key), "value": value, "mergeStrategy": .string("replace")])
        }), "reloadUserConfig": .bool(true)]
        if let layer = before["layers"].array.first(where: { $0["name"]["type"].string == "user" && $0["name"]["file"].string == configURL.path }),
           let version = layer["version"].string { params["expectedVersion"] = .string(version) }
        _ = try await rpc("config/batchWrite", .object(params))
        guard epoch == token else { throw CodexAgentError.interrupted }
        let after = try await rpc("config/read", .object(["includeLayers": .bool(false)]))
        guard epoch == token, after["config"]["sandbox_mode"] == .null,
              after["config"]["sandbox_workspace_write"] == .null,
              after["config"]["approval_policy"] == CodexRuntimeSettings.resourceApprovalPolicy,
              after["config"]["approvals_reviewer"] == .string("user"),
              after["config"]["allow_login_shell"] == .bool(false),
              Self.withoutNullFields(after["config"]["shell_environment_policy"]) == CodexRuntimeSettings.commandEnvironmentPolicy,
              after["config"]["features"]["request_permissions_tool"] == .bool(true),
              after["config"]["features"]["exec_permission_approvals"] == .bool(false),
              after["config"]["default_permissions"].string == CodexRuntimeSettings.resourceProfileName,
              Self.withoutNullFields(after["config"]["permissions"][CodexRuntimeSettings.resourceProfileName]) == settings.resourceProfile(extraReadRoots: extraSkillRoots, includeSnapshot: false) else {
            throw CodexAgentError.localRequestFailed("Command resource permissions could not be established.")
        }
        resourceConfigurationReady = true
    }

    private static func withoutNullFields(_ value: JSONValue) -> JSONValue {
        switch value {
        case .object(let fields): .object(fields.filter { $0.value != .null }.mapValues(withoutNullFields))
        case .array(let values): .array(values.map(withoutNullFields))
        default: value
        }
    }

    private func rpc(_ method: String, _ params: JSONValue, seconds: Double? = nil) async throws -> JSONValue {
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
                if method == "turn/start" { milestone("inputDispatched") }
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

    func run(prompt: String, threadID: String?, conversationID: UUID? = nil, effort: CodexReasoningEffort? = nil, scene: SceneEvidence? = nil, additionalScenes: [SceneEvidence] = [], attachments: [CodexAttachment] = [], skills: [CodexSkill] = [], workspace: URL? = nil, runID: UUID = UUID(), diagnosticContext: DiagnosticContext? = nil,
             event: @escaping @Sendable (CodexClientEvent) async -> Void) async throws -> (String, String) {
        try Task.checkCancellation()
        guard !retiringResourcePermissions else { throw CodexAgentError.interrupted }
        try checkResourceAuthority()
        if stoppedBeforeStart == runID {
            stoppedBeforeStart = nil
            throw CodexAgentError.interrupted
        }
        guard active == nil else { throw CodexAgentError.localRequestFailed("A Codex turn is already active.") }
        var runEpoch: UUID?
        var context = diagnosticContext ?? diagnostics?.context()
        context?.runID = runID; context?.connectionID = epoch
        active = Active(id: runID, conversationID: conversationID, effort: effort ?? settings.effort, event: event, context: context,
                        startedMS: diagnostics?.elapsedMilliseconds ?? 0)
        milestone("clientRunStarted")
        if let context { diagnostics?.span("AgentFirstOutput", context: context, begin: true) }
        defer { if let context { diagnostics?.span("AgentFirstOutput", context: context, begin: false) } }
        do {
            try await connect()
            runEpoch = epoch
            try check(runID)
            try checkResourceAuthority()
            if !skills.isEmpty {
                let available = try await listSkills(workspace: workspace ?? settings.scratch)
                try check(runID)
                for skill in skills {
                    guard skill.enabled, FileManager.default.isReadableFile(atPath: skill.path),
                          available.contains(where: { $0.path == skill.path && $0.name == skill.name && $0.enabled }) else {
                        throw CodexAgentError.localRequestFailed("Selected skill is unavailable or disabled: \(skill.name). Remove it or select it again.")
                    }
                }
            }
            let selected = try await prepare(conversationID: conversationID, threadID: threadID,
                                             workspace: workspace ?? settings.scratch)
            try check(runID)
            // Refresh can change capabilities without changing authenticated
            // readiness. Use the catalog as their sole source of truth.
            let catalog = try await listModels()
            try check(runID)
            guard let model = catalog.first(where: { $0.id == settings.openAIModel }) else {
                throw CodexAgentError.localRequestFailed("The selected model is unavailable in Codex's model catalog.")
            }
            guard let selectedEffort = active?.effort, model.efforts.contains(selectedEffort) else {
                throw CodexAgentError.localRequestFailed("The selected model does not support that reasoning level.")
            }
            let media = CodexAttachment.inputItems(attachments) + ([scene].compactMap { $0 } + additionalScenes).flatMap(\.inputItems)
            let acceptsImages = model.inputModalities.contains("image")
            try Self.validateImageInputs(media, acceptsImages: acceptsImages)
            active?.acceptsImages = acceptsImages
            if let epoch { diagnostics?.allowProcessContent(epoch, true) }
            defer { if let runEpoch { diagnostics?.allowProcessContent(runEpoch, false) } }
            active?.thread = selected
            active?.context?.threadAlias = alias("thread:" + selected)
            await event(.inputSent)
            // Conservative point of no automatic replay: dispatch may succeed
            // even if the pipe/reply later fails. The UI must retain uncertainty.
            try check(runID)
            let textInput: [JSONValue] = (prompt.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(prompt)])])
            var turnParams: [String: JSONValue] = [
                "model": .string(settings.openAIModel), "effort": .string(selectedEffort.rawValue),
                "serviceTierForTurn": .string("default"),
                "clientUserMessageId": diagnosticContext?.submissionID.map { .string($0.uuidString) } ?? .null,
                "threadId": .string(selected), "input": .array(textInput + skills.map(\.input) + media),
                "approvalPolicy": settings.executionSandbox == .resources ? CodexRuntimeSettings.resourceApprovalPolicy : .string("never")
            ]
            if settings.executionSandbox == .resources {
                guard resourceConfigurationReady else { throw CodexAgentError.localRequestFailed("Command permissions are unavailable.") }
                turnParams["permissions"] = .string(CodexRuntimeSettings.resourceProfileName)
                turnParams["approvalsReviewer"] = .string("user")
            } else { turnParams["sandboxPolicy"] = settings.executionSandbox.turnPolicy }
            if settings.executionSandbox == .resources {
                try checkResourceAuthority()
                // The send may succeed even if its acknowledgement is lost.
                resourceAuthorityEpoch = epoch
                resourceAuthorityThreads.insert(selected)
            }
            active?.input.add(textInput + skills.map(\.input) + media)
            active?.dispatchedMS = diagnostics?.elapsedMilliseconds
            let started = try await rpc("turn/start", .object(turnParams))
            try check(runID)
            guard let turn = started["turn"]["id"].string else { throw CodexAgentError.invalidResponse }
            active?.context?.turnAlias = alias("turn:" + turn)
            diagnostics?.emit("turnAcknowledged", subsystem: .codex, context: active?.context,
                              details: .init(outcome: .started))
            active?.turn = turn
            await event(.thread(selected))
            try check(runID)
            emitObservedMilestones(turn: turn)
            active?.drainingEvents = true
            // Notifications may precede the turn/start response. Replay only the
            // acknowledged turn's buffer, preserving order across callback awaits.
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
            if let bucket = active?.buckets[turn] {
                if !bucket.finalText.isEmpty { await event(.text(bucket.finalText)) }
            }
            let answer = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { waiter in
                    active?.waiter = waiter
                    completeIfTerminal()
                }
            } onCancel: { Task { await self.close(error: .interrupted) } }
            if active?.id == runID { summarize(); active = nil }
            return (answer, selected)
        } catch {
            let terminalConfirmed = active?.id == runID && active?.turn.flatMap { active?.buckets[$0]?.terminal } != nil
            if active?.id == runID { summarize(error: error); active = nil }
            // Failed start acknowledgement or cancellation may leave a remote
            // turn executing. Close the owned process; never blindly replay it.
            if !terminalConfirmed, epoch == runEpoch { await close(error: error as? CodexAgentError ?? .interrupted) }
            else if !terminalConfirmed { await closing?.task.value }
            throw error
        }
    }

    /// Preparation is metadata-only. Its shared task belongs to this actor, not
    /// to an individual waiter. Retirement/close cancels it; a cancelled waiter
    /// cannot poison a simultaneous submission's preparation.
    func prepare(conversation: CodexConversation) async throws -> String {
        guard conversation.runtimeHome == settings.home.path else { throw CodexAgentError.invalidResponse }
        let revision = accountNotificationRevision
        let workspace = URL(fileURLWithPath: conversation.workspace)
        do {
            return try await prepare(conversationID: conversation.id, threadID: conversation.threadID,
                                     workspace: workspace)
        } catch {
            // Only metadata was being prepared; no model turn or native action
            // has been dispatched. An account-change notification invalidates
            // the old preparation, so re-read current account state exactly
            // once. Explicit Stop/close and unrelated failures never retry.
            guard !Task.isCancelled, epoch != nil,
                  accountNotificationRevision != revision else { throw error }
            diagnostics?.emit("preparationRetryAfterAccountNotification", subsystem: .codex,
                              details: .init(outcome: .started))
            return try await prepare(conversationID: conversation.id, threadID: conversation.threadID,
                                     workspace: workspace)
        }
    }

    private func prepare(conversationID: UUID?, threadID: String?, workspace: URL) async throws -> String {
        try Task.checkCancellation()
        try await connect()
        try Task.checkCancellation()
        guard let token = epoch else { throw CodexAgentError.serverClosed }
        let key = PreparationKey(conversation: conversationID, workspace: workspace.path, thread: threadID,
                                 permissions: settings.permissionSnapshot?.fingerprint ?? "baseline")
        if readyConnection == token, let prepared, prepared.key.conversation == key.conversation,
           prepared.key.workspace == key.workspace, prepared.key.permissions == key.permissions,
           key.thread == prepared.thread || key.thread == prepared.key.thread {
            milestone("preparationReady", warm: true)
            return prepared.thread
        }
        if let preparation {
            guard preparation.key == key else { throw CodexAgentError.localRequestFailed("Another conversation is being prepared.") }
            let revision = preparationRevision
            let result = try await preparation.task.value
            try Task.checkCancellation()
            guard epoch == token, preparationRevision == revision else { throw CodexAgentError.interrupted }
            milestone("preparationReady", warm: false)
            return result
        }
        let id = UUID(), revision = preparationRevision
        let task = Task { try await self.performPreparation(key, token: token, revision: revision) }
        preparation = (id, key, task)
        do {
            let result = try await task.value
            if preparation?.id == id { preparation = nil }
            try Task.checkCancellation()
            guard epoch == token, preparationRevision == revision else { throw CodexAgentError.interrupted }
            milestone("preparationReady", warm: false)
            return result
        } catch {
            if preparation?.id == id { preparation = nil }
            throw error
        }
    }

    private func performPreparation(_ key: PreparationKey, token: UUID, revision: UUID) async throws -> String {
        func checkPreparation() throws {
            try Task.checkCancellation()
            guard epoch == token, preparationRevision == revision else { throw CodexAgentError.interrupted }
        }
        try checkPreparation()
        guard !settings.needsNativeToolCatalog || settings.nativeToolCatalog != nil else {
            throw CodexAgentError.localRequestFailed("Sign in and refresh native models before submitting. \(AppBrand.displayName) needs native model metadata to apply its direct-tool policy.")
        }
        let warm = readyConnection == token
        var completed = false
        var context = active?.context ?? diagnostics?.context(conversation: key.conversation)
        context?.connectionID = token
        defer {
            if !completed {
                diagnostics?.emit("preparationFailed", subsystem: .codex, context: context,
                                  details: .init(outcome: Task.isCancelled ? .cancelled : .failed))
            }
        }
        diagnostics?.emit("preparationStarted", subsystem: .codex, context: context,
                          details: .init(codex: .init(model: settings.diagnosticModel, effort: settings.effort.diagnosticValue, warm: warm)))
        if !warm {
            let account = try await rpc("account/read", .object(["refreshToken": .bool(false)]))
            try checkPreparation()
            guard account["account"] != .null || account["requiresOpenaiAuth"] == .bool(false) else {
                throw CodexAgentError.localRequestFailed("Sign in to \(AppBrand.displayName)'s Codex account from the menu, then submit again.")
            }
            let catalog = try await listModels()
            try checkPreparation()
            guard let model = catalog.first(where: { $0.id == settings.openAIModel }) else {
                throw CodexAgentError.localRequestFailed("The selected model is unavailable in Codex's model catalog.")
            }
            guard model.efforts.contains(settings.effort) else {
                throw CodexAgentError.localRequestFailed("The selected model or reasoning setting is unavailable in Codex's model catalog.")
            }
            readyConnection = token
        }
        // Thread configuration is separate from user input. Shared app rules use
        // the real developer-instruction field on both creation and resumption;
        // a prepared/resumed thread is not itself a running model turn.
        var params: [String: JSONValue] = ["cwd": .string(key.workspace),
            "approvalPolicy": settings.executionSandbox == .resources ? CodexRuntimeSettings.resourceApprovalPolicy : .string("never"),
            "model": .string(settings.openAIModel),
            "developerInstructions": .string(try AgentPrompts.instructions(workspace: URL(fileURLWithPath: key.workspace), hostActions: AgentPrompts.hostActions) + (key.thread != nil && tools.contains { ComputerUseTools.names.contains($0.name) } ? "\n\n" + ComputerUseTools.reference.get() : "")),
            "modelProvider": .string("openai")]
        if settings.executionSandbox == .resources {
            guard resourceConfigurationReady else { throw CodexAgentError.localRequestFailed("Command permissions are unavailable.") }
            params["permissions"] = .string(CodexRuntimeSettings.resourceProfileName)
            params["approvalsReviewer"] = .string("user")
            params["config"] = .object(["permissions." + CodexRuntimeSettings.resourceProfileName:
                settings.resourceProfile(extraReadRoots: extraSkillRoots),
                "shell_environment_policy": CodexRuntimeSettings.commandEnvironmentPolicy,
                "allow_login_shell": .bool(false), "features.request_permissions_tool": .bool(true)])
        } else { params["sandbox"] = .string(settings.executionSandbox.threadValue) }
        let method: String
        if let thread = key.thread {
            method = "thread/resume"; params["threadId"] = .string(thread)
            params["excludeTurns"] = .bool(true) // History is hydrated through the paged read path.
        }
        else {
            method = "thread/start"; params["ephemeral"] = .bool(false)
            if !tools.isEmpty { params["dynamicTools"] = .array(CodexDynamicTool.definitions(tools)) }
        }
        if let thread = key.thread { unavailableThreads.remove(thread) }
        let response = try await rpc(method, .object(params))
        try checkPreparation()
        if settings.executionSandbox == .resources,
           response["activePermissionProfile"]["id"].string != CodexRuntimeSettings.resourceProfileName {
            throw CodexAgentError.localRequestFailed("Codex did not apply \(AppBrand.displayName)'s resource permissions.")
        }
        guard let thread = response["thread"]["id"].string, key.thread == nil || key.thread == thread else { throw CodexAgentError.invalidResponse }
        guard !unavailableThreads.contains(thread) else { throw CodexAgentError.localRequestFailed("The prepared Codex thread became unavailable.") }
        prepared = Prepared(key: key, thread: thread)
        completed = true
        diagnostics?.emit("preparationCompleted", subsystem: .codex, context: context,
                          details: .init(codex: .init(model: settings.diagnosticModel, effort: settings.effort.diagnosticValue, warm: warm)))
        return thread
    }

    private func invalidatePreparation(authentication: Bool = true) {
        preparationRevision = UUID()
        preparation?.task.cancel(); preparation = nil
        prepared = nil
        if authentication {
            readyConnection = nil
            modelCatalogTask?.task.cancel(); modelCatalogTask = nil; modelCatalog = nil
        }
    }

    private static func isAuthenticationFailure(_ error: JSONValue) -> Bool {
        let info = error["codexErrorInfo"]
        if info.string == "unauthorized" { return true }
        return [error["httpStatusCode"], info["httpStatusCode"], info["httpConnectionFailed"]["httpStatusCode"],
                info["responseStreamConnectionFailed"]["httpStatusCode"], info["responseStreamDisconnected"]["httpStatusCode"],
                info["responseTooManyFailedAttempts"]["httpStatusCode"]].contains { $0 == .integer(401) || $0 == .integer(403) }
    }

    /// Keep pre-ack observations with their turn. Only the acknowledged turn
    /// may publish a first-output milestone; preserve its original receive time.
    private func observe(_ event: String, turn: String, bucket: inout CodexTurnAccumulator) {
        guard let diagnostics else { return }
        if bucket.observations[event] == nil { bucket.observations[event] = diagnostics.elapsedMilliseconds }
        active?.buckets[turn] = bucket
        if active?.turn == turn { emitObservedMilestones(turn: turn) }
    }

    private func emitObservedMilestones(turn: String) {
        guard let bucket = active?.buckets[turn] else { return }
        for event in ["firstReasoningEvent", "firstToolActivity", "firstAnswerReceived"] {
            guard let time = bucket.observations[event], active?.milestones.insert(event).inserted == true else { continue }
            var context = active?.context; context?.turnAlias = alias("turn:" + turn)
            diagnostics?.emit(event, subsystem: .codex, context: context,
                              details: .init(observedElapsedMS: time, codex: .init(model: settings.diagnosticModel, effort: (active?.effort ?? settings.effort).diagnosticValue)))
        }
    }

    private func milestone(_ event: String, warm: Bool? = nil) {
        guard active != nil, active?.milestones.insert(event).inserted == true else { return }
        diagnostics?.emit(event, subsystem: .codex, context: active?.context,
                          details: .init(codex: .init(model: settings.diagnosticModel, effort: (active?.effort ?? settings.effort).diagnosticValue, warm: warm)))
    }

    /// Reads stored history without resuming, subscribing, or starting a model turn.
    func readHistory(threadID: String) async throws -> [CodexTimelineItem] {
        try await connect()
        let token = epoch
        // Full-history hydration can exceed the bounded JSON line transport.
        // Installed 0.157.0 supports metadata + paged turn/item reads. Keep
        // page ownership across every await; never replay a historical input.
        let result = try await rpc("thread/read", .object(["threadId": .string(threadID), "includeTurns": .bool(false)]))
        try Task.checkCancellation()
        guard epoch == token, result["thread"]["id"].string == threadID,
              case .object(var thread) = result["thread"] else { throw CodexAgentError.invalidResponse }
        func pages(_ method: String, _ base: [String: JSONValue]) async throws -> [JSONValue] {
            var rows: [JSONValue] = [], cursor: String?, seen: Set<String> = []
            repeat {
                var params = base
                if let cursor { params["cursor"] = .string(cursor) }
                let response = try await rpc(method, .object(params))
                try Task.checkCancellation()
                guard epoch == token, case .array(let data) = response["data"] else { throw CodexAgentError.invalidResponse }
                rows.append(contentsOf: data)
                if response["nextCursor"] == .null { cursor = nil }
                else {
                    guard let next = response["nextCursor"].string, seen.insert(next).inserted else { throw CodexAgentError.invalidResponse }
                    cursor = next
                }
            } while cursor != nil
            return rows
        }
        let metadata = try await pages("thread/turns/list", ["threadId": .string(threadID), "itemsView": .string("notLoaded"),
            "sortDirection": .string("asc"), "limit": .integer(20)])
        var turns: [JSONValue] = [], turnIDs: Set<String> = []
        for value in metadata {
            guard case .object(var turn) = value, let id = value["id"].string, turnIDs.insert(id).inserted else { throw CodexAgentError.invalidResponse }
            let entries = try await pages("thread/items/list", ["threadId": .string(threadID), "turnId": .string(id),
                "sortDirection": .string("asc"), "limit": .integer(4)])
            var items: [JSONValue] = [], itemIDs: Set<String> = []
            for entry in entries {
                guard entry["turnId"].string == id, case .object = entry["item"],
                      let itemID = entry["item"]["id"].string, itemIDs.insert(itemID).inserted else { throw CodexAgentError.invalidResponse }
                items.append(entry["item"])
            }
            turn["items"] = .array(items); turn["itemsView"] = .string("full"); turns.append(.object(turn))
        }
        try Task.checkCancellation()
        guard epoch == token else { throw CodexAgentError.interrupted }
        thread["turns"] = .array(turns)
        return CodexTimelineProjection.history(.object(thread))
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
                throw CodexAgentError.localRequestFailed("Some skills could not be read. Check their SKILL.md files and refresh skills.")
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

    /// Additional input belongs to one acknowledged turn. Rejection must not
    /// close that turn or silently replay the input as a future turn/start.
    func steer(runID: UUID, expectedTurnID: String, inputID: UUID, prompt: String,
               scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment],
               skills: [CodexSkill], workspace: URL, onDispatched: @Sendable () async -> Void) async throws {
        let connection = epoch
        func checkTarget() throws {
            try check(runID)
            guard epoch == connection, stoppedToolRun != runID, active?.turn == expectedTurnID,
                  active?.buckets[expectedTurnID]?.terminal == nil else { throw CodexAgentError.interrupted }
        }
        try checkTarget()
        guard let thread = active?.thread else { throw CodexAgentError.interrupted }
        if !skills.isEmpty {
            let available = try await listSkills(workspace: workspace)
            try checkTarget()
            for skill in skills {
                guard skill.enabled, FileManager.default.isReadableFile(atPath: skill.path),
                      available.contains(where: { $0.path == skill.path && $0.name == skill.name && $0.enabled }) else {
                    throw CodexAgentError.localRequestFailed("Selected skill is unavailable. Remove it or select it again.")
                }
            }
        }
        let media = CodexAttachment.inputItems(attachments) + ([scene].compactMap { $0 } + additionalScenes).flatMap(\.inputItems)
        try Self.validateImageInputs(media, acceptsImages: active?.acceptsImages == true)
        let text: [JSONValue] = (prompt.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(prompt)])])
        await onDispatched()
        try checkTarget()
        let response = try await rpc("turn/steer", .object([
            "threadId": .string(thread), "expectedTurnId": .string(expectedTurnID),
            "clientUserMessageId": .string(inputID.uuidString),
            "input": .array(text + skills.map(\.input) + media)
        ]))
        // A correlated successful acknowledgement remains valid even if this
        // turn completed while the reply was in flight. Never retarget it.
        guard response["turnId"].string == expectedTurnID else { throw CodexAgentError.invalidResponse }
        if active?.id == runID { active?.input.add(text + skills.map(\.input) + media) }
    }

    private static func validateImageInputs(_ media: [JSONValue], acceptsImages: Bool) throws {
        if !acceptsImages, media.contains(where: { $0["type"].string == "localImage" }) {
            throw CodexAgentError.localRequestFailed("This Codex model does not support images. Remove image context or choose a vision model.")
        }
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

    /// A rejected request asks the existing account owner to revalidate; it
    /// does not guess that a quota/network rejection means the user signed out.
    private func notifyAccountRecheck() {
        guard emitsAccountChangeNotifications else { return }
        Task { @MainActor in NotificationCenter.default.post(name: .codexAccountChanged, object: nil) }
    }

    private func receive(_ packet: CodexPacket, epoch token: UUID) async {
        // This is bidirectional RPC: id + no method is a reply to our request;
        // id + method is a server request (for example a dynamic tool call);
        // method without id is a notification. Tools cannot await turn completion.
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
            if code == 401 || code == 403 || Self.isAuthenticationFailure(packet.error ?? .null) {
                invalidatePreparation(); notifyAccountRecheck()
            }
            if let error = packet.error {
                let message = error["message"].string ?? "Codex rejected a request. Check configuration, account access and conversation history."
                // Codex wraps a rejected refresh in a generic RPC error. Match its
                // explicit sign-in guidance rather than treating every RPC failure as auth loss.
                let detail = message.lowercased()
                if request.method == .accountRead &&
                    (detail.contains("refresh_token_invalidated") ||
                     (detail.contains("access token could not be refreshed") && detail.contains("sign in again"))) {
                    notifyAccountRecheck()
                    request.waiter.resume(throwing: CodexAgentError.signInRequired)
                } else {
                    request.waiter.resume(throwing: CodexAgentError.turnFailed(message))
                }
            }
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
        if Self.isAuthenticationFailure(params["error"]) || Self.isAuthenticationFailure(params["turn"]["error"]) {
            invalidatePreparation(); notifyAccountRecheck()
        }
        if method == "account/updated" || method == "account/login/completed" {
            accountNotificationRevision &+= 1
            if preparation != nil {
                // Fixed metadata only. A startup account notification can
                // invalidate an in-flight account/read without native input;
                // distinguish that from the user pressing Stop in P3 traces.
                diagnostics?.emit("preparationInvalidatedByAccountNotification", subsystem: .codex,
                    details: .init(outcome: .cancelled))
            }
            invalidatePreparation()
            if emitsAccountChangeNotifications {
                await MainActor.run {
                    NotificationCenter.default.post(name: .codexAccountChanged, object: nil)
                }
            }
            return
        }
        // A quota read can itself provoke a rate-limit update notification.
        // Do not refetch here: doing so creates a feedback loop that keeps the
        // Account UI perpetually refreshing. Manual/app activation reads remain.
        if method == "account/rateLimits/updated" { return }
        if let kind = Self.noticeKinds[method] {
            // Not tied to a turn. Only a warning's text is kept: it is written for the user,
            // while a configuration warning can quote a file.
            if active != nil { active?.warnings += 1 }
            var context = active?.context ?? diagnostics?.context(); context?.connectionID = token
            diagnostics?.emit("codexSignal", subsystem: .codex, context: context, details: .init(signal: .init(kind: kind)))
            if kind == .warning, let context, let text = params["message"].string {
                diagnostics?.content(text, kind: .codexNotice, context: context)
            }
            return
        }
        if method == "thread/closed" || method == "thread/archived" ||
           (method == "thread/status/changed" && ["notLoaded", "systemError"].contains(params["status"]["type"].string ?? "")) {
            if let thread = params["threadId"].string {
                if unavailableThreads.count >= 128 { unavailableThreads.removeAll() }
                unavailableThreads.insert(thread)
                if thread == prepared?.thread || thread == preparation?.key.thread { invalidatePreparation(authentication: false) }
            }
        }
        guard params["threadId"].string == active?.thread,
              let turn = params["turnId"].string ?? params["turn"]["id"].string else { return }
        guard active?.turn == nil || active?.turn == turn, let packetRun = active?.id else { return }
        var bucket = active?.buckets[turn] ?? CodexTurnAccumulator()
        if method == "thread/tokenUsage/updated" {
            // Counted even after the turn's terminal event, while its run is still open.
            bucket.usage.record(usage: params["tokenUsage"]); active?.buckets[turn] = bucket; return
        }
        guard bucket.terminal == nil else { return }
        var packetContext = active?.context
        packetContext?.turnAlias = alias("turn:" + turn)
        let item = params["item"], itemID = params["itemId"].string ?? item["id"].string ?? "message"
        if item["type"].string == "reasoning" || method.hasPrefix("item/reasoning/") { observe("firstReasoningEvent", turn: turn, bucket: &bucket) }
        let toolTypes = ["commandExecution", "fileChange", "webSearch", "mcpToolCall", "dynamicToolCall"]
        if toolTypes.contains(item["type"].string ?? "") || method == "item/mcpToolCall/progress" { observe("firstToolActivity", turn: turn, bucket: &bucket) }
        let phase = item["phase"].string ?? bucket.messages[itemID]?.phase
        let text = method == "item/agentMessage/delta" ? params["delta"].string : item["text"].string
        if (method == "item/agentMessage/delta" || item["type"].string == "agentMessage"),
           phase != "commentary", let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            observe("firstAnswerReceived", turn: turn, bucket: &bucket)
        }
        switch method {
        case "turn/started":
            await publish(.turnStarted(turn), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            await publish(.turnInfo(CodexTimelineProjection.turnInfo(params["turn"])), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
        case "item/agentMessage/delta":
            let delta = params["delta"].string ?? ""
            // One event per server delta, carrying the part of it that may be shown.
            let step = bucket.update(itemID) { $0.stream(delta) }
            await publish(.itemDelta(turnID: turn, itemID: itemID, kind: "agentMessage", delta: step.visible), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            if let context = packetContext {
                diagnostics?.content(delta, kind: .agentDelta, context: context)
                diagnostics?.span("AgentFirstOutput", context: context, begin: false)
            }
            active?.buckets[turn] = bucket
            if !step.visible.isEmpty, active?.turn == turn, active?.drainingEvents == false, bucket.messages[itemID]?.isAnswer == true {
                await active?.event(.text(step.visible))
                guard active?.id == packetRun, epoch == token else { return }
            }
            guard await announce(step.blocks, turn: turn, item: itemID, run: packetRun, epoch: token) else { return }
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
            let completed = method == "item/completed", isMessage = item["type"].string == "agentMessage"
            if isMessage, completed {
                // Text the scanner still held, such as a last line with no line break.
                let tail = bucket.update(itemID) { $0.flush() }
                if !tail.isEmpty {
                    await publish(.itemDelta(turnID: turn, itemID: itemID, kind: "agentMessage", delta: tail), turnID: turn)
                    guard active?.id == packetRun, epoch == token else { return }
                    active?.buckets[turn] = bucket
                    if active?.turn == turn, active?.drainingEvents == false, phase != "commentary", item["delivery"] != .string("async") {
                        await active?.event(.text(tail))
                        guard active?.id == packetRun, epoch == token else { return }
                    }
                }
            }
            await publish(.item(turnID: turn, value: item, completed: completed), turnID: turn)
            guard active?.id == packetRun, epoch == token else { return }
            if isMessage {
                if let context = packetContext, completed {
                    diagnostics?.content(item["text"].string ?? "", kind: .agentFinal, context: context)
                }
                let step = bucket.update(itemID) {
                    $0.restate(item["text"].string ?? "", phase: item["phase"].string,
                               asynchronous: item["delivery"] == .string("async"), completed: completed)
                }
                active?.buckets[turn] = bucket
                if step.mismatched {
                    // Fixed metadata only. The streamed block stands; nothing is announced twice.
                    diagnostics?.emit("agentBlockMismatch", subsystem: .codex, context: packetContext,
                                      details: .init(outcome: .discarded))
                }
                guard await announce(step.blocks, turn: turn, item: itemID, run: packetRun, epoch: token) else { return }
            } else if method == "item/started", let type = item["type"].string, type != "userMessage" {
                if bucket.usage.record(itemStarted: type) { signal(.init(kind: .contextCompacted), context: packetContext) }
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
        case "error":
            let value = bucket.usage.record(error: params["error"], willRetry: params["willRetry"] == .bool(true))
            active?.buckets[turn] = bucket
            signal(value, context: packetContext)
            if let context = packetContext, let text = params["error"]["message"].string {
                diagnostics?.content(text, kind: .rpcError, context: context)
            }
        case "model/rerouted":
            bucket.usage.recordReroute(); active?.buckets[turn] = bucket
            signal(.init(kind: .modelRerouted), context: packetContext)
        case "thread/compacted":
            let unreported = bucket.usage.recordCompactionNotice()
            active?.buckets[turn] = bucket
            if unreported { signal(.init(kind: .contextCompacted), context: packetContext) }
        default: break
        }
    }

    private static let noticeKinds: [String: CodexSignalDiagnostic.Kind] = [
        "warning": .warning, "configWarning": .configWarning, "deprecationNotice": .deprecationNotice
    ]

    private func signal(_ value: CodexSignalDiagnostic, context: DiagnosticContext?) {
        // Only an error Codex will not retry is a failure. The rest are observations.
        diagnostics?.emit("codexSignal", subsystem: .codex, context: context,
                          details: .init(outcome: value.kind == .error && value.willRetry != true ? .failed : nil, signal: value))
    }

    /// One record for the run, on whichever path ends it: completion, failure, Stop or a
    /// closed connection. Call it while the run is still `active`.
    private func summarize(error: Error? = nil) {
        guard let run = active, !run.summarized, let diagnostics else { return }
        active?.summarized = true
        let bucket = run.turn.flatMap { run.buckets[$0] }
        var turn = CodexTurnDiagnostic(input: run.input)
        bucket?.usage.fill(&turn)
        turn.warnings = run.warnings
        turn.preparationMS = run.dispatchedMS.map { max(0, $0 - run.startedMS) }
        turn.firstAnswerMS = bucket?.observations["firstAnswerReceived"].map { max(0, $0 - run.startedMS) }
        let terminal = bucket?.terminal
        let outcome: DiagnosticOutcome
        switch terminal?["status"].string {
        case "completed": outcome = .completed
        case "interrupted": outcome = .cancelled
        case .some: outcome = .failed
        case nil:
            let stopped = error is CancellationError || error as? CodexAgentError == .interrupted
            outcome = error == nil ? .completed : stopped ? .cancelled : .failed
        }
        if outcome != .failed {
            turn.failure = nil; turn.httpStatus = nil
        } else if let failure = terminal.flatMap({ CodexFailureCategory.classify($0["error"]) }) {
            turn.failure = failure.category; turn.httpStatus = failure.httpStatus
        } else if turn.failure == nil {
            turn.failure = error.flatMap(CodexFailureCategory.client)
        }
        diagnostics.emit("turnSummary", subsystem: .codex, context: run.context,
                         details: .init(outcome: outcome, durationMS: max(0, diagnostics.elapsedMilliseconds - run.startedMS),
                                        codex: .init(model: settings.diagnosticModel, effort: run.effort.diagnosticValue),
                                        turn: turn))
    }

    /// Returns false when the run changed while an observer was awaited.
    private func announce(_ blocks: [CodexMessageAccumulator.Announcement], turn: String, item: String,
                          run: UUID, epoch token: UUID) async -> Bool {
        for block in blocks {
            await publish(.block(.init(turnID: turn, itemID: item, position: block.position, stage: block.stage,
                                       source: block.source, block: block.block)), turnID: turn)
            guard active?.id == run, epoch == token else { return false }
        }
        return true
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

    private func handleServerRequest(_ id: CodexRequestID, method: String, params: JSONValue, epoch token: UUID) {
        guard serverTasks[id] == nil else { return }
        if method == "item/tool/call", params["threadId"].string == active?.thread,
           let turn = params["turnId"].string, active?.turn == nil || active?.turn == turn {
            var bucket = active?.buckets[turn] ?? .init()
            observe("firstToolActivity", turn: turn, bucket: &bucket)
        }
        let thread = active?.thread, turn = params["turnId"].string, runID = active?.id
        let resourceMode = settings.executionSandbox == .resources, conversationID = active?.conversationID
        // SDK request IDs may be non-UUID strings. Allocate a distinct local ID
        // before suspension and keep the original owning context through late work.
        let toolCallID = UUID()
        var diagnosticContext = active?.context ?? diagnostics?.context()
        diagnosticContext?.toolCallID = toolCallID
        diagnosticContext?.spanID = UUID(); diagnosticContext?.parentSpanID = nil
        let capturedDiagnosticContext = diagnosticContext
        let toolTrace = diagnostics.flatMap { store in diagnosticContext.map { ComputerUseTrace(store: store, context: $0) } }
        if method == "item/tool/call" { toolTrace?.emit("toolReceived", operation: .tool, outcome: .started) }
        serverTasks[id] = Task { [weak self, tools, diagnostics] in
            if method == "item/tool/call", let context = capturedDiagnosticContext,
               let payload = CodexToolDiagnosticPayload.request(params) {
                diagnostics?.content(payload, kind: .toolCall, context: context)
            }
            let response: CodexPacket
            if method == "item/tool/requestUserInput" {
                do {
                    guard let self, let thread, params["threadId"].string == thread, let turn, let runID, let conversationID else { throw CodexAgentError.interrupted }
                    try await self.authorizeTool(epoch: token, runID: runID, thread: thread, turn: turn)
                    let result = await self.questionRequest(params, .init(conversationID: conversationID, runID: runID, threadID: thread, turnID: turn, connectionID: token))
                    try await self.authorizeTool(epoch: token, runID: runID, thread: thread, turn: turn)
                    response = .init(id: id, result: result)
                } catch { response = .init(id: id, result: .object(["answers": .object([:])])) }
            } else if method == "item/permissions/requestApproval" {
                do {
                    guard let self, resourceMode,
                          let thread, params["threadId"].string == thread, let turn, let runID,
                          let conversationID else { throw CodexAgentError.interrupted }
                    try await self.authorizeTool(epoch: token, runID: runID, thread: thread, turn: turn)
                    let context = ResourcePermissionContext(conversationID: conversationID, runID: runID,
                        threadID: thread, turnID: turn, connectionID: token)
                    let outcome: ResourcePermissionResult
                    let resources: [ResourcePermissionResource]
                    if let request = try? ResourcePermissionRequest(params: params, context: context) {
                        resources = request.resources
                        outcome = await withTaskCancellationHandler {
                            await self.permissionRequest(request)
                        } onCancel: { request.lease.invalidate() }
                    } else {
                        resources = []; outcome = .denied(.invalidRequest)
                    }
                    try Task.checkCancellation()
                    try await self.deliverPermissionFeedback(outcome, context: context, resources: resources)
                    try Task.checkCancellation()
                    response = .init(id: id, result: outcome.nativeResponse)
                } catch {
                    response = .init(id: id, result: ResourcePermissionRequest.deniedResponse)
                }
            } else if method == "item/commandExecution/requestApproval" || method == "item/fileChange/requestApproval" {
                response = .init(id: id, result: .object(["decision": .string("decline")]))
            } else if method == "item/tool/call", let thread, params["threadId"].string == thread, let turn, let runID,
               let tool = tools.first(where: { $0.matches(namespace: params["namespace"].string, name: params["tool"].string) }) {
                let started = ContinuousClock.now
                do {
                    guard let self else { throw CodexAgentError.interrupted }
                    try await self.authorizeTool(epoch: token, runID: runID, thread: thread, turn: turn)
                    try Task.checkCancellation()
                    toolTrace?.emit("toolAdmitted", operation: .tool, outcome: .started)
                    let content = try await tool.invoke(params["arguments"], .init(runID: runID, threadID: thread, turnID: turn,
                        toolCallID: toolCallID, diagnosticContext: capturedDiagnosticContext, diagnostics: diagnostics,
                        permissionContext: conversationID.map { .init(conversationID: $0, runID: runID,
                            threadID: thread, turnID: turn, connectionID: token) }))
                    try Task.checkCancellation()
                    toolTrace?.emit("toolCompleted", operation: .tool, outcome: .completed, since: started)
                    response = .init(id: id, result: .object(["success": .bool(true), "contentItems": content]))
                } catch let error as CodexToolOutputFailure {
                    toolTrace?.emit("toolFailed", operation: .tool, outcome: .failed, since: started)
                    response = .init(id: id, result: .object(["success": .bool(false), "contentItems": error.content]))
                } catch {
                    toolTrace?.emit("toolFailed", operation: .tool, outcome: Task.isCancelled ? .cancelled : .rejected, since: started, error: error)
                    response = .init(id: id, result: .object(["success": .bool(false), "contentItems": .array([])]))
                }
            } else {
                if method == "item/tool/call" { toolTrace?.emit("toolRejected", operation: .tool, outcome: .rejected) }
                // Unsupported requests never imply permission.
                response = .init(id: id, error: .object(["code": .integer(-32601), "message": .string("This client does not implement this request.")]))
            }
            if method == "item/tool/call", CodexToolDiagnosticPayload.accepts(params),
               let context = capturedDiagnosticContext {
                diagnostics?.content(CodexToolDiagnosticPayload.result(response), kind: .toolResult, context: context)
            }
            await self?.finishServerRequest(response, epoch: token, turn: turn, runID: runID, trace: toolTrace)
        }
    }

    private func deliverPermissionFeedback(_ outcome: ResourcePermissionResult, context: ResourcePermissionContext,
                                           resources: [ResourcePermissionResource]) async throws {
        guard let item = try outcome.feedbackItem(context: context, resources: resources) else { return }
        try await authorizeTool(epoch: context.connectionID, runID: context.runID, thread: context.threadID, turn: context.turnID)
        do {
            // The native tool remains pending until this acknowledgement. Its
            // continuation then sees both host feedback and the empty grant.
            _ = try await rpc("thread/inject_items", .object([
                "threadId": .string(context.threadID), "items": .array([item])
            ]))
        } catch {
            // Feedback delivery cannot turn a denial into a grant or leave the
            // native request waiting indefinitely. Retain the native denial.
            diagnostics?.emit("permissionFeedbackFailed", subsystem: .codex, context: active?.context,
                              details: .init(outcome: .failed))
        }
        try await authorizeTool(epoch: context.connectionID, runID: context.runID, thread: context.threadID, turn: context.turnID)
    }

    private func authorizeTool(epoch token: UUID, runID: UUID, thread: String, turn: String) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(requestDeadline))
        while true {
            try Task.checkCancellation()
            guard epoch == token, active?.id == runID, active?.thread == thread, stoppedToolRun != runID else { throw CodexAgentError.interrupted }
            if let accepted = active?.turn {
                guard accepted == turn, active?.buckets[turn]?.terminal == nil else { throw CodexAgentError.interrupted }
                return
            }
            guard ContinuousClock.now < deadline else { throw CodexAgentError.timedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func finishServerRequest(_ packet: CodexPacket, epoch token: UUID, turn: String?, runID: UUID?, trace: ComputerUseTrace?) async {
        guard epoch == token, let id = packet.id, serverTasks.removeValue(forKey: id) != nil,
              !Task.isCancelled, active?.id == runID,
              turn == nil || active?.turn == nil || active?.turn == turn else {
            trace?.emit("toolResponseDiscarded", operation: .tool, outcome: .discarded); return
        }
        do {
            try await transport.send(packet, generation: token)
            trace?.emit("toolResponseSent", operation: .tool, outcome: .completed)
        } catch {
            trace?.emit("toolResponseFailed", operation: .tool, outcome: .failed)
            await disconnected(token, error: .serverClosed)
        }
    }

    func interrupt(runID: UUID? = nil) async {
        guard runID == nil || active?.id == runID else {
            if active == nil { stoppedBeforeStart = runID }
            return
        }
        let stoppingID = active?.id
        stoppedToolRun = stoppingID
        serverTasks.values.forEach { $0.cancel() }; serverTasks.removeAll()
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
        stoppedToolRun = runID
        await close(error: .interrupted)
    }

    /// Native grants are additive. Retirement removes the owning session and
    /// its tracked terminals before a less-privileged session may replace it.
    func retirePermissions() async throws {
        guard !retiringResourcePermissions else { throw CodexAgentError.interrupted }
        retiringResourcePermissions = true
        defer { retiringResourcePermissions = false }
        guard let token = epoch else {
            await closing?.task.value
            guard resourceAuthorityEpoch == nil else { throw CodexAgentError.localRequestFailed(Self.permissionCleanupMessage) }
            return
        }
        do {
            try checkResourceAuthority()
            guard resourceAuthorityEpoch == nil || !resourceAuthorityThreads.isEmpty else { throw CodexAgentError.invalidResponse }
            if let run = active?.id {
                await interrupt(runID: run)
                let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                while epoch == token, let owner = active, let turn = owner.turn,
                      owner.buckets[turn]?.terminal == nil {
                    guard ContinuousClock.now < deadline else { throw CodexAgentError.timedOut }
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
            guard epoch == token else { throw CodexAgentError.serverClosed }
            for thread in resourceAuthorityThreads.sorted() {
                _ = try await rpc("thread/backgroundTerminals/clean", .object(["threadId": .string(thread)]), seconds: 5)
                let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                while true {
                    let remaining = try await rpc("thread/backgroundTerminals/list", .object(["threadId": .string(thread), "limit": .integer(100)]), seconds: 5)
                    guard epoch == token, case .array = remaining["data"] else { throw CodexAgentError.invalidResponse }
                    if remaining["data"].array.isEmpty, remaining["nextCursor"] == .null { break }
                    guard ContinuousClock.now < deadline else { throw CodexAgentError.localRequestFailed("Command cleanup is unconfirmed.") }
                    try await Task.sleep(for: .milliseconds(25))
                }
            }
            await close()
            resourceAuthorityEpoch = nil
            resourceAuthorityThreads.removeAll()
        } catch {
            await close()
            throw CodexAgentError.localRequestFailed(Self.permissionCleanupMessage)
        }
    }

    private func checkResourceAuthority() throws {
        if let resourceAuthorityEpoch, resourceAuthorityEpoch != epoch {
            throw CodexAgentError.localRequestFailed(Self.permissionCleanupMessage)
        }
    }

    func accountIdentity() async throws -> CodexAccountSnapshot {
        try await connect()
        let account = try await rpc("account/read", .object(["refreshToken": .bool(false)]))
        return CodexAccountSnapshot(account: account, limits: nil, usage: nil)
    }

    func accountSnapshot() async throws -> CodexAccountSnapshot {
        try await connect()
        let account = try await rpc("account/read", .object(["refreshToken": .bool(false)]))
        guard account["account"] != .null else {
            return CodexAccountSnapshot(account: account, limits: nil, usage: nil)
        }
        var limits: JSONValue?
        var usage: JSONValue?
        var errors: [String] = []
        do { limits = try await rpc("account/rateLimits/read", .object([:])) }
        catch { errors.append("Rate limits are temporarily unavailable.") }
        do { usage = try await rpc("account/usage/read", .object([:])) }
        catch { errors.append("Token usage is temporarily unavailable.") }
        return CodexAccountSnapshot(account: account, limits: limits, usage: usage,
                                    usageWarning: errors.isEmpty ? nil : errors.joined(separator: " "))
    }

    func logout() async throws {
        guard active == nil else { throw CodexAgentError.localRequestFailed("Stop the current turn before signing out.") }
        try await connect()
        _ = try await rpc("account/logout", .null)
        invalidatePreparation()
    }

    func login() async throws -> URL {
        guard active == nil else { throw CodexAgentError.localRequestFailed("Stop the current turn before signing in.") }
        try await connect()
        let response = try await rpc("account/login/start", .object(["type": .string("chatgpt")]))
        guard let text = response["authUrl"].string, let url = URL(string: text), url.scheme == "https" else {
            throw CodexAgentError.localRequestFailed("Codex could not open a supported sign-in URL.")
        }
        return url
    }

    func configuration() async throws -> JSONValue {
        try await connect()
        return try await rpc("config/read", .object(["includeLayers": .bool(false)]))
    }

    private func disconnected(_ token: UUID, error: CodexAgentError) async {
        guard epoch == token else { return }
        await close(error: error)
    }

    func close(error: CodexAgentError = .interrupted) async {
        guard let token = epoch else { await closing?.task.value; return }
        invalidatePreparation()
        unavailableThreads.removeAll()
        epoch = nil; initialized = false; resourceConfigurationReady = false
        opening?.cancel(); opening = nil; reader?.cancel(); reader = nil
        for request in pending.values { request.deadline.cancel(); report(request, outcome: .cancelled); request.waiter.resume(throwing: error) }
        diagnostics?.emit("connectionClosing", subsystem: .codex, context: active?.context,
                          details: .init(outcome: .cancelled, pendingCount: 0, running: false))
        if let context = active?.context { diagnostics?.span("AgentFirstOutput", context: context, begin: false) }
        pending.removeAll()
        diagnostics?.emit("rpcPendingCleared", subsystem: .rpc, context: active?.context,
                          details: .init(outcome: .cancelled, pendingCount: 0))
        summarize(error: error)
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
