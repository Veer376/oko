import Foundation

@MainActor
protocol CodexRunning: AnyObject {
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
               attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
               onDispatched: @escaping @MainActor () -> Void) async throws
    func prepare(conversation: CodexConversation) async throws -> String?
    func listSkills(workspace: URL) async throws -> [CodexSkill]
    func listModels(refresh: Bool) async throws -> [CodexModel]
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void)
    func readHistory(threadID: String) async throws -> [CodexTimelineItem]
    func stop()
    func forceStop()
    func retirePermissions() async throws
    func shutdown() async
    func observeThread(_ handler: @escaping @MainActor (String) -> Void)
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void)
    func setDiagnosticContext(_ context: DiagnosticContext?)
    func setComputerControlPolicy(_ policy: ComputerControlPolicy)
    func revokeComputerControl()
}

extension CodexRunning {
    func listModels(refresh: Bool) async throws -> [CodexModel] { throw CodexAgentError.unexpectedRequest("model/list") }
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
               attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
               onDispatched: @escaping @MainActor () -> Void) async throws {
        throw CodexAgentError.localRequestFailed("This runtime does not support steering.")
    }
    // Legacy test workers may leave eager preparation to run(). Native always
    // returns a thread ID and shares preparation with its actual run path.
    func prepare(conversation: CodexConversation) async throws -> String? { conversation.threadID }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        guard attachments.isEmpty else { throw CodexAgentError.localRequestFailed("This agent does not support attachments.") }
        return try await run(prompt: prompt, threadID: threadID, scene: scene, workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        guard skills.isEmpty else { throw CodexAgentError.localRequestFailed("This agent does not support skills.") }
        return try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: attachments, workspace: workspace,
                             onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        guard additionalScenes.isEmpty else { throw CodexAgentError.localRequestFailed("This agent does not support multiple screenshots.") }
        return try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: attachments, skills: skills, workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func listSkills(workspace: URL) async throws -> [CodexSkill] { throw CodexAgentError.unexpectedRequest("skills/list") }
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) {}
    func readHistory(threadID: String) async throws -> [CodexTimelineItem] { throw CodexAgentError.unexpectedRequest("thread/read") }
    func forceStop() { stop() }
    func shutdown() async { stop() }
    func retirePermissions() async throws { await shutdown() }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) {}
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void) {}
    func setDiagnosticContext(_ context: DiagnosticContext?) {}
    func setComputerControlPolicy(_ policy: ComputerControlPolicy) {}
    func revokeComputerControl() {}
}

/// Native adapter; its actor client/transport live across ordinary turns.
@MainActor
final class CodexAppServer: CodexRunning {
    private let client: CodexClient
    private let computerUse: ComputerUseBridge?
    private var computerUseRun: ComputerUseRun?
    private var controlPolicy = ComputerControlPolicy()
    private var threadObserver: (@MainActor (String) -> Void)?
    private var activityObserver: (@MainActor (String) -> Void)?
    private var contentObserver: (@MainActor (CodexClientEvent) -> Void)?
    private var activeRun: UUID?
    private var preparedConversation: CodexConversation?
    private var diagnosticContext: DiagnosticContext?
    init(settings: CodexRuntimeSettings = .standard, tools: [CodexDynamicTool] = [], diagnostics: DiagnosticStore? = .shared,
         computerUse: ComputerUseBridge? = nil,
         questionRequest: @escaping @Sendable (JSONValue, ResourcePermissionContext) async -> JSONValue = { _, _ in .object(["answers": .object([:])]) },
         permissionRequest: @escaping @Sendable (ResourcePermissionRequest) async -> ResourcePermissionResult = { _ in .denied(.restrictedResource) }) {
        self.computerUse = computerUse
        client = CodexClient(settings: settings, tools: tools + (computerUse?.tools ?? []), diagnostics: diagnostics,
                             permissionRequest: permissionRequest, questionRequest: questionRequest)
    }
    func setComputerControlPolicy(_ policy: ComputerControlPolicy) { controlPolicy = policy }
    func revokeComputerControl() {
        if let run = computerUseRun {
            run.revoke()
            Task { try? await computerUse?.end(run, reason: "stop") }
        }
    }
    func prepare(conversation: CodexConversation) async throws -> String? {
        let thread = try await client.prepare(conversation: conversation)
        try Task.checkCancellation()
        var prepared = conversation; prepared.threadID = thread
        preparedConversation = prepared
        // Codex does not persist an empty thread until its first turn.
        // Keep the warmed thread in the client; publish only durable turn identity.
        return conversation.threadID
    }
    nonisolated static func executable() -> URL? {
        let manager = FileManager.default, home = manager.homeDirectoryForCurrentUser.path
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let candidates = [home + "/.npm-global/bin/codex", home + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
            + path.split(separator: ":").map { String($0) + "/codex" }
        return candidates.first(where: manager.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { threadObserver = handler }
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void) { activityObserver = handler }
    func setDiagnosticContext(_ context: DiagnosticContext?) { diagnosticContext = context }
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { contentObserver = handler }
    func readHistory(threadID: String) async throws -> [CodexTimelineItem] { try await client.readHistory(threadID: threadID) }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void = {}) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: [], workspace: workspace,
                      onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void = {}) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: attachments, skills: [], workspace: workspace,
                      onDelta: onDelta, onWorking: onWorking)
    }
    func listSkills(workspace: URL) async throws -> [CodexSkill] { try await client.listSkills(workspace: workspace) }
    func listModels(refresh: Bool) async throws -> [CodexModel] { try await client.listModels(refresh: refresh) }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: attachments, skills: skills, workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || scene != nil || !additionalScenes.isEmpty else {
            throw CodexAgentError.invalidResponse
        }
        let runID = diagnosticContext?.runID ?? UUID()
        guard activeRun == nil else { throw CodexAgentError.localRequestFailed("A turn is already active in \(AppBrand.displayName).") }
        activeRun = runID
        let hostRun = computerUse.map { _ in ComputerUseRun(id: runID) }
        computerUseRun = hostRun
        defer {
            hostRun?.revoke()
            if activeRun == runID { activeRun = nil; computerUseRun = nil }
        }
        let thread = threadObserver, activity = activityObserver, content = contentObserver, bridge = computerUse
        do {
            if let bridge, let hostRun { try await bridge.register(hostRun, policy: controlPolicy) }
            let result = try await client.run(prompt: prompt, threadID: threadID, conversationID: preparedConversation?.id, scene: scene, additionalScenes: additionalScenes, attachments: attachments, skills: skills, workspace: workspace, runID: runID,
                                             diagnosticContext: diagnosticContext) { event in
                await MainActor.run {
                    content?(event)
                    switch event {
                    case .turnEnded: hostRun?.revoke()
                    case .thread(let id): thread?(id); onWorking()
                    case .text(let text): onDelta(text)
                    case .activity(let name):
                        let label: String
                        switch name {
                        case "commandExecution": label = "Running a command"
                        case "fileChange": label = "Editing files"
                        case "webSearch": label = "Searching the web"
                        case "mcpToolCall", "dynamicToolCall": label = "Using a tool"
                        default: label = "Working"
                        }
                        activity?(label)
                    default: break
                    }
                }
                if case .turnEnded = event, let bridge, let hostRun { try? await bridge.end(hostRun) }
            }
            if let bridge, let hostRun { try await bridge.end(hostRun) }
            return (result.0, result.1)
        } catch {
            if let bridge, let hostRun {
                hostRun.revoke()
                do { try await bridge.end(hostRun, reason: "stop") }
                catch { throw CodexAgentError.localRequestFailed(error.localizedDescription) }
            }
            if error is ComputerUseFailure || error is ComputerUseIssue { throw CodexAgentError.localRequestFailed(error.localizedDescription) }
            throw error
        }
    }
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
               attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
               onDispatched: @escaping @MainActor () -> Void) async throws {
        guard let runID = activeRun else { throw CodexAgentError.interrupted }
        try await client.steer(runID: runID, expectedTurnID: expectedTurnID, inputID: inputID, prompt: prompt,
                               scene: scene, additionalScenes: additionalScenes, attachments: attachments,
                               skills: skills, workspace: workspace) { await onDispatched() }
    }
    func stop() {
        revokeComputerControl()
        guard let runID = activeRun else { return }
        Task { await client.interrupt(runID: runID) }
    }
    func forceStop() {
        revokeComputerControl()
        guard let runID = activeRun else { return }
        Task { await client.forceInterrupt(runID: runID) }
    }
    func shutdown() async {
        let run = computerUseRun
        revokeComputerControl(); await client.close()
        if let run { try? await computerUse?.end(run, reason: "stop") }
    }
    func retirePermissions() async throws {
        let run = computerUseRun
        revokeComputerControl()
        try await client.retirePermissions()
        if let run { try await computerUse?.end(run, reason: "stop") }
    }
    func signIn() async throws -> URL { try await client.login() }
    func signOut() async throws { try await client.logout() }
}

/// One selected conversation; a project picker can later select another record.
@MainActor
final class CodexAgentCoordinator {
    private struct Submission {
        // Accepted input is immutable. Preparation/capture may settle later, but
        // a panel/model switch must never retarget its workspace, assets or style.
        let id: UUID
        let text: String
        let conversation: UUID
        let trace: InteractionTraceSession?
        let context: DiagnosticContext?
        let scene: SceneCaptureLease?
        let attachments: [AttachmentLease]
        let skills: [CodexSkill]
        let workspace: String
        let additionalScenes: [SceneCaptureLease]
        let identity: CodexSubmissionIdentity
        let acceptedAt: TimeInterval
        let controlPolicy: ComputerControlPolicy
    }
    private var worker: (any CodexRunning)?
    private var task: Task<Void, Never>?
    private var retiring: Task<Void, Never>?
    private var preparationTask: Task<Void, Error>?
    private var preparationToken = UUID()
    private var firstTimelineAnswerSubmission: UUID?

    private var generation = 0
    private var queued: [Submission] = [] // Historical recovery API; new inputs never enter this queue.
    private var pendingSteers: [Submission] = []
    private var steeringTask: Task<Void, Never>?
    private var steeringToken: UUID?
    private var inFlightSteer: Submission?
    private var confirmedInputs: Set<UUID> = []
    private var appliedSteers: Set<UUID> = []
    private var consumedSteers: Set<UUID> = []
    private var narration = CodexNarrationAccumulator()
    private var dispatchedSteers: Set<UUID> = []
    private var reportedSteers: Set<UUID> = []
    private var turnInputs: [UUID: Submission] = [:]
    private var steeringLeases: [UUID: [UUID: Submission]] = [:]
    var steeringPendingCount: Int { pendingSteers.count + (inFlightSteer.map { confirmedInputs.contains($0.id) ? 0 : 1 } ?? 0) }
    private var preparingScene: SceneCaptureLease?
    private var activeSubmission: Submission?
    private var executionObserver: (@MainActor (CodexExecutionEvent) -> Void)?
    func observeExecution(_ handler: @escaping @MainActor (CodexExecutionEvent) -> Void) { executionObserver = handler }
    private var timelineObserver: (@MainActor (CodexTimelineSnapshot) -> Void)?
    private(set) var timeline = CodexTimelineSnapshot() { didSet { scheduleTimelinePublish() } }
    private var timelineRenderTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var historyToken: UUID?
    private var historyLoaded = false
    private var conversation: CodexConversation
    private var records: [CodexChatRecord] = []
    private var savedTimelines: [UUID: CodexTimelineSnapshot] = [:]
    var conversationID: UUID { conversation.id }
    var workspace: String { conversation.workspace }
    var canNavigate: Bool { display.phase != .stopping && task == nil && queued.isEmpty && pendingSteers.isEmpty && steeringTask == nil }
    static let indexKey = "companionCodexConversations.v2"
    var threadID: String? { conversation.threadID }
    private(set) var display = CodexAgentDisplay() { didSet {
        publish(display)
        let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: display.phase)), queueCount: queued.count)
        diagnostics?.observe("agentState", subsystem: .codex, context: currentDiagnosticContext, details: details)
        if oldValue.phase != display.phase { diagnostics?.emit("agentPhase", subsystem: .codex, context: currentDiagnosticContext, details: details) }
    } }
    private let publish: @MainActor (CodexAgentDisplay) -> Void
    private let onRawDelta: @MainActor (String) -> Void
    private let onCompleted: @MainActor (String) -> Void
    private let onFailed: @MainActor () -> Void
    private let onStarted: @MainActor () -> Void
    private let makeWorker: @MainActor (CodexRuntimeSettings) -> any CodexRunning
    private let harness: OkoAgentRuntime?
    var harnessModel: String? { harness?.model }
    private var memoryOnlyChat: Bool { harnessModel != nil }
    private var diagnosticModel: String { memoryOnlyChat ? "oko-harness" : settings.diagnosticModel }
    /// Survives worker/conversation replacement so failed retirement stays fenced.
    private let computerUse: ComputerUseBridge?
    private let defaults: UserDefaults
    private let permissionStore: ResourcePermissionStore?
    private var workerPermissionRevision: UInt64?
    private var permissionCleanupFailure: String?
    private var settings: CodexRuntimeSettings
    private var dismissTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var recentDelta = ""
    private var currentTrace: InteractionTraceSession?
    private let monotonicNow: @MainActor () -> TimeInterval
    // Retain dispatch identity until run settlement: a terminal notification
    // can arrive before run() returns, and Stop must still treat inputs as consumed.
    private var dispatchedAt: [UUID: TimeInterval] = [:]
    private var firstTokenGeneration: Int?
    private(set) var currentDiagnosticContext: DiagnosticContext?
    private let diagnostics: DiagnosticStore?
    static let conversationKey = "companionCodexConversation.v1"

    init(defaults: UserDefaults = .standard, settings: CodexRuntimeSettings = .standard,
         harness: OkoAgentRuntime? = nil,
         makeWorker: (@MainActor () -> any CodexRunning)? = nil,
         onRawDelta: @escaping @MainActor (String) -> Void = { _ in },
         onCompleted: @escaping @MainActor (String) -> Void = { _ in },
         onFailed: @escaping @MainActor () -> Void = {}, onStarted: @escaping @MainActor () -> Void = {},
         diagnostics: DiagnosticStore? = nil,
         computerUseConfiguration: ComputerUseConfiguration? = nil,
         permissionStore: ResourcePermissionStore? = nil,
         monotonicNow: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         publish: @escaping @MainActor (CodexAgentDisplay) -> Void) {
        self.publish = publish; self.onRawDelta = onRawDelta; self.onCompleted = onCompleted
        self.onFailed = onFailed; self.onStarted = onStarted
        self.settings = settings; self.defaults = defaults
        self.permissionStore = permissionStore
        self.diagnostics = diagnostics; self.monotonicNow = monotonicNow
        self.harness = harness
        diagnostics?.emit(harness == nil ? "codexRuntimeSelected" : "harnessRuntimeSelected", subsystem: .codex)
        let bridge = harness == nil ? computerUseConfiguration.map { ComputerUseBridge(configuration: $0) } : nil
        self.computerUse = bridge
        self.makeWorker = { [weak permissionStore] next in
            if let harness { return harness } // Retiring the connection does not discard this chat.
            if let makeWorker { return makeWorker() }
            return CodexAppServer(settings: next, diagnostics: diagnostics,
            computerUse: bridge, questionRequest: { [weak permissionStore] params, context in
                guard let store = permissionStore?.interactions else { return .object(["answers": .object([:])]) }
                return await store.request(params, context: context)
            }, permissionRequest: { [weak permissionStore] request in
                guard let permissionStore else { return .denied(.cancelled) }
                return await permissionStore.request(request)
            }) }
        if harness != nil {
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
            records = [.init(conversation: conversation)]
        } else if let data = defaults.data(forKey: Self.indexKey),
           let index = try? JSONDecoder().decode(CodexConversationIndex.self, from: data), index.version == 2,
           let selected = index.chats.first(where: { $0.conversation.id == index.selected && $0.conversation.runtimeHome == settings.home.path }) {
            conversation = selected.conversation
            records = index.chats.filter { $0.conversation.runtimeHome == settings.home.path }
        } else if let data = defaults.data(forKey: Self.conversationKey),
           let stored = try? JSONDecoder().decode(CodexConversation.self, from: data), stored.runtimeHome == settings.home.path {
            conversation = stored
            records = [.init(conversation: stored)]
        } else {
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
            records = [.init(conversation: conversation)]
        }
        // Workspace selection is not exposed yet. Do not restore a legacy
        // project as the active workspace, or relabel its existing thread.
        if conversation.workspace != settings.scratch.path {
            conversation = records.filter { $0.conversation.workspace == settings.scratch.path }
                .max(by: { $0.updatedAt < $1.updatedAt })?.conversation
                ?? .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
        }
        if bridge != nil, !defaults.bool(forKey: "ComputerUse.dynamicTools.v1") {
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
            defaults.set(true, forKey: "ComputerUse.dynamicTools.v1")
        }
        refreshMetadata(); persist()
    }

    func isCurrentPermissionContext(_ context: ResourcePermissionContext) -> Bool {
        conversation.id == context.conversationID && activeSubmission != nil && display.phase.isRunning &&
        (currentDiagnosticContext?.runID == nil || currentDiagnosticContext?.runID == context.runID)
    }

    func permissionStateDidChange() {
        guard let permissionStore else { return }
        if display.phase.isRunning {
            let waiting = permissionStore.interactions.pending.contains { $0.conversationID == conversation.id && $0.blocking }
            if waiting { display.phase = .awaitingInput }
            else if display.phase == .awaitingInput { display.phase = .working }
        }
    }

    func revokeExecutionAccess() {
        permissionStore?.interactions.cancelQuestions()
        permissionStore?.cancel()
        retireWorker(revokingPermissions: true)
        display.phase = .stopping
        display.activity = "Access changed. Stopping the previous execution session."
        flushTimeline()
    }

    private func refreshPermissionWorker() {
        // Codex caches native session grants; the harness snapshots the store at every command.
        guard harness == nil, let permissionStore else { return }
        if worker != nil, workerPermissionRevision != permissionStore.revision { retireWorker() }
    }

    private func makeCurrentWorker() -> any CodexRunning {
        var next = settings
        if let permissionStore {
            next.permissionSnapshot = permissionStore.snapshot(conversationID: conversation.id)
            workerPermissionRevision = permissionStore.revision
        }
        return makeWorker(next)
    }

    /// Eager metadata preparation is independent from recordings and turns.
    /// No display phase or transcript row changes until a real submission.
    func prepare() {
        guard task == nil, preparationTask == nil else { return }
        refreshPermissionWorker()
        let connection = worker ?? makeCurrentWorker(); worker = connection
        let pending = prepareConnection(connection)
        Task { _ = try? await pending.value }
    }

    private func prepareConnection(_ connection: any CodexRunning) -> Task<Void, Error> {
        if let preparationTask { return preparationTask }
        let token = UUID(), selected = conversation, priorCleanup = retiring
        preparationToken = token
        let pending = Task { [weak self] in
            guard let self else { throw CodexAgentError.interrupted }
            defer { if preparationToken == token { preparationTask = nil } }
            await priorCleanup?.value
            try Task.checkCancellation()
            if let permissionCleanupFailure { throw CodexAgentError.localRequestFailed(permissionCleanupFailure) }
            guard preparationToken == token, conversation.id == selected.id else { throw CodexAgentError.interrupted }
            if selected.workspace != settings.scratch.path { try validateWorkspace(selected.workspace) }
            let thread = try await connection.prepare(conversation: selected)
            try Task.checkCancellation()
            guard preparationToken == token, conversation.id == selected.id else { throw CodexAgentError.interrupted }
            if let thread {
                conversation.threadID = thread; persist(); timeline.threadID = thread
            }
        }
        preparationTask = pending
        return pending
    }

    @discardableResult func submit(_ prompt: String, trace: InteractionTraceSession? = nil, scene: SceneCaptureLease? = nil,
                attachments: [AttachmentLease] = [], preview: SceneEvidence? = nil, skills: [CodexSkill] = [],
                additionalScenes: [SceneCaptureLease] = [], additionalPreviews: [SceneEvidence] = [],
                origin: CodexSubmissionOrigin = .composer, controlPolicy: ComputerControlPolicy = .init()) -> UUID? {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty || scene != nil || !additionalScenes.isEmpty else {
            scene?.discard(); additionalScenes.forEach { $0.discard() }; attachments.forEach { $0.discard() }; return nil
        }
        let submissionID = UUID()
        var ctx = trace?.diagnosticContext ?? diagnostics?.context(conversation: conversation.id)
        ctx?.submissionID = submissionID
        ctx?.sceneID = scene?.id
        let submission = Submission(id: submissionID, text: text, conversation: conversation.id, trace: trace, context: ctx, scene: scene, attachments: attachments, skills: skills, workspace: conversation.workspace, additionalScenes: additionalScenes, identity: .init(id: submissionID, origin: origin), acceptedAt: monotonicNow(), controlPolicy: controlPolicy)
        let previewID: UUID?
        switch preview {
        case .captured(let snapshot): previewID = snapshot.id
        case .unavailable(let id, _, _, _): previewID = id
        case nil: previewID = nil
        }
        timeline.items.append(.init(id: submissionID.uuidString, itemID: submissionID.uuidString, kind: .user,
            title: "You", text: text, status: "queued", attachments: attachments.map(\.attachment),
            scene: previewID == scene?.id ? preview : nil, additionalScenes: additionalPreviews, origin: origin, workspace: submission.workspace, skills: skills,
            controlForegroundAllowed: (activeSubmission?.controlPolicy ?? controlPolicy).foregroundAllowed))
        if let index = records.firstIndex(where: { $0.conversation.id == conversation.id }) {
            if records[index].preview.isEmpty { records[index].preview = String((text.isEmpty ? "Attachments" : text).prefix(100)) }
            records[index].updatedAt = Date(); persist()
        }
        if let ctx { diagnostics?.content(text, kind: .prompt, context: ctx) }
        diagnostics?.emit("submissionAccepted", subsystem: .codex, context: ctx,
                                    details: .init(outcome: .started, queueCount: queued.count))
        if task != nil || display.phase == .stopping || !queued.isEmpty {
            if task != nil, display.phase != .stopping, activeSubmission != nil {
                pendingSteers.append(submission); turnInputs[submissionID] = submission
                if let initial = activeSubmission { steeringLeases[initial.id, default: [:]][submissionID] = submission }
                updateSubmission(submissionID, status: "steeringPending")
                setDelivery(submissionID, conversationID: conversation.id, state: .sending)
                drainSteering()
            } else { preserveUnconfirmed(submission) }
            flushTimeline(); return submissionID
        }
        start(submission)
        return submissionID
    }
    private func start(_ submission: Submission) {
        guard submission.conversation == conversation.id else { discard(submission); return }
        refreshPermissionWorker()
        cancelSteering()
        activeSubmission = submission
        confirmedInputs.removeAll(); appliedSteers.removeAll(); dispatchedSteers.removeAll()
        consumedSteers.removeAll(); reportedSteers.removeAll(); narration = CodexNarrationAccumulator()
        turnInputs = [submission.id: submission]
        diagnostics?.emit("queueWaitEnded", subsystem: .codex, context: submission.context,
                          details: .init(durationMS: max(0, Int((monotonicNow() - submission.acceptedAt) * 1000))))
        updateSubmission(submission.id, status: "connecting")
        if let index = timeline.items.firstIndex(where: { $0.id == submission.id.uuidString }) {
            timeline.items[index].turnID = submission.id.uuidString
        }
        preparingScene = submission.scene ?? submission.additionalScenes.first
        timeline.turns.append(.init(id: submission.id.uuidString))
        generation += 1
        let current = generation
        dismissTask?.cancel(); renderTask?.cancel(); renderTask = nil; recentDelta = ""; firstTokenGeneration = nil
        currentTrace = submission.trace
        var context = submission.context
        context?.submissionID = submission.id; context?.runID = UUID()
        currentDiagnosticContext = context
        submission.trace?.event(.codexSubmitted); submission.trace?.event(.codexConnecting)
        display = CodexAgentDisplay(phase: .connecting, question: submission.text, threadID: threadID,
                                   queuedQuestions: queued.map(\.text), submissionIdentity: submission.identity,
                                   currentInputID: submission.id)
        let connection = worker ?? makeCurrentWorker(); worker = connection
        connection.setDiagnosticContext(context)
        diagnostics?.emit("runStarted", subsystem: .codex, context: context,
                                    details: .init(outcome: .started, queueCount: queued.count))
        var externallyConsumed = false
        connection.observeContent { [weak self] event in
            guard let self, generation == current else { return }
            if case .inputSent = event { externallyConsumed = true }
            receiveContent(event, submission: submission)
        }
        connection.observeThread { [weak self] id in
            guard let self, generation == current else { return }
            conversation.threadID = id; persist(); display.threadID = id; timeline.threadID = id
        }
        connection.observeActivity { [weak self] name in
            guard let self, generation == current, display.phase == .working else { return }
            display.activity = name
        }
        executionObserver?(.started(submission.identity, context))
        onStarted()
        let preparation = prepareConnection(connection)
        let priorCleanup = retiring
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                let steering = steeringLeases.removeValue(forKey: submission.id) ?? [:]
                for input in steering.values { retainInput(input, forceRelease: true) }
                dispatchedAt.removeValue(forKey: submission.id)
                if externallyConsumed {
                    submission.scene?.retainForHistory(); submission.additionalScenes.forEach { $0.retainForHistory() }; submission.attachments.forEach { $0.retainForHistory() }
                } else { discard(submission) }
                if activeSubmission?.id == submission.id { activeSubmission = nil }
            }
            await priorCleanup?.value
            guard !Task.isCancelled, generation == current else { return }
            guard display.phase != .stopping else {
                task = nil; updateSubmission(submission.id, status: "interrupted"); endTurn(submissionID: submission.id, status: "interrupted"); display.phase = .interrupted; flushTimeline()
                executionObserver?(.failed(submission.identity)); return
            }
            retiring = nil
            do {
                try await preparation.value
                guard !Task.isCancelled, generation == current else { return }
                if display.phase == .stopping {
                    task = nil; display.phase = .interrupted; onFailed(); return
                }
                if submission.workspace != settings.scratch.path { try validateWorkspace(submission.workspace) }
                let evidence = await submission.scene?.resolve()
                var extraEvidence: [SceneEvidence] = []
                for capture in submission.additionalScenes {
                    extraEvidence.append(await capture.resolve())
                    guard !Task.isCancelled, generation == current, display.phase != .stopping else { return }
                }
                guard !Task.isCancelled, generation == current, display.phase != .stopping else { return }
                preparingScene = nil
                diagnostics?.emit("contextReady", subsystem: .codex, context: context,
                                  details: .init(codex: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
                display.sceneSummary = evidence?.summary
                if let index = timeline.items.firstIndex(where: { $0.id == submission.id.uuidString }) {
                    timeline.items[index].scene = evidence; timeline.items[index].additionalScenes = extraEvidence
                }
                connection.setComputerControlPolicy(submission.controlPolicy)
                let result = try await connection.run(prompt: submission.text, threadID: threadID,
                    scene: evidence, additionalScenes: extraEvidence, attachments: submission.attachments.map(\.attachment), skills: submission.skills,
                    workspace: URL(fileURLWithPath: submission.workspace),
                    onDelta: { [weak self] in self?.receive(delta: $0, generation: current, context: context) },
                    onWorking: { [weak self] in
                        guard let self, generation == current, display.phase == .connecting else { return }
                        submission.trace?.event(.codexWorking); display.phase = .working
                    })
                externallyConsumed = true
                guard !Task.isCancelled, generation == current else {
                    diagnostics?.emit("runCallbackDiscarded", subsystem: .codex, context: context,
                                                details: .init(outcome: .discarded)); return
                }
                let wasStopping = display.phase == .stopping
                conversation.threadID = result.threadID; persist(); timeline.threadID = result.threadID
                completeSubmission(submission.id, result: result.text, interrupted: wasStopping)
                flushDeltas(); display.answer = result.text; display.threadID = result.threadID
                if firstTokenGeneration != current, !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    firstTokenGeneration = current
                    submission.trace?.event(.codexFirstToken)
                    diagnostics?.emit("firstCompactAnswerPublished", subsystem: .ui, context: context,
                                      details: .init(codex: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
                }
                display.phase = wasStopping ? .interrupted : .completed; task = nil
                for input in pendingSteers { preserveUnconfirmed(input) }; pendingSteers.removeAll()
                flushTimeline()
                display.activity = nil
                diagnostics?.emit("runCompleted", subsystem: .codex, context: context,
                                  details: .init(outcome: wasStopping ? .cancelled : .completed, queueCount: queued.count))
                if !wasStopping {
                    for message in narration.finish() { executionObserver?(.message(submission.identity, message)) }
                    executionObserver?(.completed(submission.identity,
                        narration.hasFinalMessage || !narration.allowsFinalFallback ? "" : result.text))
                    onCompleted(result.text)
                    submission.trace?.event(.codexCompleted); submission.trace?.event(.interactionCompleted)
                    if !queued.isEmpty { startNext(); return }
                } else { executionObserver?(.failed(submission.identity)) }
                scheduleDismissal(after: 25, generation: current)
            } catch {
                guard !Task.isCancelled, generation == current else {
                    diagnostics?.emit("runFailureDiscarded", subsystem: .codex, context: context,
                                      details: .init(outcome: .discarded)); return
                }
                flushDeltas(); task = nil
                for input in pendingSteers { preserveUnconfirmed(input) }; pendingSteers.removeAll()
                let stopped = display.phase == .stopping || (error as? CodexAgentError) == .interrupted
                updateSubmission(submission.id, status: stopped ? "interrupted" : "failed")
                finishLiveItems(status: stopped ? "interrupted" : "failed", turnID: timeline.items.first { $0.id == submission.id.uuidString }?.turnID)
                var terminal = display
                terminal.phase = stopped ? .interrupted : .failed
                terminal.activity = nil
                let cause = error as? CodexAgentError ?? .localRequestFailed("The request could not be completed. Try again.")
                terminal.error = stopped ? nil : cause.userMessage
                display = terminal
                endTurn(submissionID: submission.id, status: stopped ? "interrupted" : "failed")
                if !stopped {
                    timeline.items.append(.init(id: submission.id.uuidString + ":failure", turnID: timeline.items.first { $0.id == submission.id.uuidString }?.turnID, itemID: "failure", kind: .notice,
                        title: "Request failed", text: display.error ?? "", status: "failed", workspace: submission.workspace))
                }
                flushTimeline()
                diagnostics?.emit("runEnded", subsystem: .codex, context: context,
                                  details: .init(outcome: stopped ? .cancelled : .failed, queueCount: queued.count))
                executionObserver?(.failed(submission.identity))
                onFailed()
                if !stopped { submission.trace?.event(.interactionFailed, failure: cause.traceFailure) }
                scheduleDismissal(after: 20, generation: current)
            }
        }
    }
    func observeTimeline(_ handler: @escaping @MainActor (CodexTimelineSnapshot) -> Void) {
        timelineObserver = handler; flushTimeline()
    }

    private func scheduleTimelinePublish() {
        guard timelineObserver != nil, timelineRenderTask == nil else { return }
        timelineRenderTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            self?.flushTimeline()
        }
    }
    private func flushTimeline() {
        let first = activeSubmission.flatMap { submission -> UUID? in
            guard timelineObserver != nil, firstTimelineAnswerSubmission != submission.id,
                  let turn = timeline.items.first(where: { $0.id == submission.id.uuidString })?.turnID,
                  timeline.items.contains(where: { $0.kind == .assistant && $0.turnID == turn &&
                      !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
            return submission.id
        }
        let context = currentDiagnosticContext
        refreshMetadata()
        timelineRenderTask?.cancel(); timelineRenderTask = nil
        timelineObserver?(timeline)
        if let first {
            firstTimelineAnswerSubmission = first
            diagnostics?.emit("firstTimelineAnswerPublished", subsystem: .ui, context: context,
                              details: .init(codex: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
        }
    }

    /// History belongs to the worker. This hydrates presentation; it never replays input.
    func loadHistory() {
        guard !historyLoaded, historyTask == nil, let thread = threadID else { return }
        let token = UUID(), selectedConversation = conversation.id
        historyToken = token; timeline.isLoading = true; timeline.error = nil
        let connection = worker ?? makeCurrentWorker(); worker = connection
        historyTask = Task { [weak self] in
            guard let self else { return }
            await retiring?.value
            guard !Task.isCancelled, historyToken == token, conversation.id == selectedConversation else { return }
            do {
                let rows = try await connection.readHistory(threadID: thread)
                guard !Task.isCancelled, historyToken == token, conversation.id == selectedConversation else { return }
                // A live stream can advance while history is read. Existing current values win by identity.
                let current = timeline.items
                let remoteKeys = Set(current.compactMap { row in row.turnID.map { CodexTimelineProjection.identity($0, row.itemID) } })
                // Until the live user item binds, its optimistic row already owns the exact
                // submitted inputs. A known server turn lets us defer that turn's user echo.
                let unboundTurns = Set(current.filter { $0.kind == .user && $0.id == $0.itemID && $0.turnID != $0.id }.compactMap(\.turnID))
                timeline.items = rows.filter { row in
                    !remoteKeys.contains(row.id) && !(row.kind == .user && row.turnID.map(unboundTurns.contains) == true)
                } + current
                for index in timeline.items.indices { if timeline.items[index].workspace == nil { timeline.items[index].workspace = conversation.workspace } }
                for info in rows.compactMap(\.turn) where !timeline.turns.contains(where: { $0.id == info.id }) { timeline.turns.append(info) }
                timeline.threadID = thread; timeline.isLoading = false; timeline.error = nil
                historyLoaded = true; historyTask = nil; flushTimeline()
            } catch {
                guard !Task.isCancelled, historyToken == token, conversation.id == selectedConversation else { return }
                timeline.isLoading = false
                timeline.error = "Conversation history could not be loaded. Your current messages are preserved."
                historyTask = nil; flushTimeline()
            }
        }
    }

    /// Pending directions have no independent execution lifecycle. They drain
    /// in acceptance order into the original acknowledged turn only.
    private func drainSteering() {
        guard steeringTask == nil, !pendingSteers.isEmpty, let initial = activeSubmission,
              let turn = timeline.items.first(where: { $0.id == initial.id.uuidString })?.turnID,
              turn != initial.id.uuidString, let connection = worker, task != nil, display.phase != .stopping else { return }
        let current = generation, token = UUID()
        steeringToken = token
        steeringTask = Task { [weak self] in
            guard let self else { return }
            defer { if steeringToken == token { steeringTask = nil; steeringToken = nil; inFlightSteer = nil; flushTimeline() } }
            while steeringToken == token, generation == current, !Task.isCancelled, !pendingSteers.isEmpty {
                let input = pendingSteers.removeFirst()
                inFlightSteer = input
                // Retain even rejected/uncertain inputs for recovery in history.
                defer {
                    retainInput(input, cancelPendingCapture: !dispatchedSteers.contains(input.id))
                    if steeringToken == token { inFlightSteer = nil }
                }
                guard generation == current, activeSubmission?.id == initial.id, task != nil,
                      display.phase != .stopping, !Task.isCancelled else { preserveUnconfirmed(input); continue }
                do {
                    let scene = await input.scene?.resolve()
                    var scenes: [SceneEvidence] = []
                    for lease in input.additionalScenes { scenes.append(await lease.resolve()) }
                    guard generation == current, activeSubmission?.id == initial.id, task != nil,
                          display.phase != .stopping, !Task.isCancelled else { throw CodexAgentError.interrupted }
                    if let index = timeline.items.firstIndex(where: { $0.id == input.id.uuidString }) {
                        timeline.items[index].scene = scene; timeline.items[index].additionalScenes = scenes
                        timeline.items[index].turnID = turn
                    }
                    try await connection.steer(expectedTurnID: turn, inputID: input.id, prompt: input.text,
                        scene: scene, additionalScenes: scenes, attachments: input.attachments.map(\.attachment), skills: input.skills,
                        workspace: URL(fileURLWithPath: input.workspace)) { [weak self] in
                            guard let self, generation == current, steeringToken == token else { return }
                            dispatchedSteers.insert(input.id)
                            updateSubmission(input.id, status: "steering")
                        }
                    confirmInput(input)
                    guard generation == current, steeringToken == token, input.conversation == conversation.id else { continue }
                    applySteering(input, initial: initial)
                } catch {
                    if steeringToken == token, input.conversation == conversation.id { preserveUnconfirmed(input) }
                }
                flushTimeline()
            }
        }
    }
    private func emitSteerOutcome(_ input: Submission, outcome: SteerOutcome) {
        guard reportedSteers.insert(input.id).inserted else { return }
        var ctx = currentDiagnosticContext ?? input.context
        ctx?.submissionID = input.id
        let diagOutcome: DiagnosticOutcome = switch outcome {
        case .sent: .completed
        case .queued: .started
        case .dropped: .dropped
        }
        diagnostics?.emit("turnSteered", subsystem: .codex, context: ctx,
                          details: .init(outcome: diagOutcome, steerOutcome: outcome))
    }
    private func applySteering(_ input: Submission, initial: Submission) {
        guard input.id != initial.id, activeSubmission?.id == initial.id, task != nil,
              display.phase != .stopping, appliedSteers.insert(input.id).inserted else { return }
        emitSteerOutcome(input, outcome: .sent)
        flushDeltas()
        var next = display; next.question = input.text; next.currentInputID = input.id
        display = next
        executionObserver?(.steeringAccepted(input.identity))
    }
    private func consumeSteering(_ input: Submission, initial: Submission, turnID: String) {
        guard input.id != initial.id, activeSubmission?.id == initial.id, task != nil,
              display.phase != .stopping, consumedSteers.insert(input.id).inserted else { return }
        narration.excludeExisting()
        executionObserver?(.steered(input: input.identity, turn: initial.identity, context: input.context))
    }
    /// Delivery is independent of execution status. An early exact echo wins
    /// over a later RPC acknowledgement; saved chats use the same transition.
    private func setDelivery(_ id: UUID, conversationID: UUID, state: CodexTimelineItem.Delivery?) {
        func update(_ items: inout [CodexTimelineItem]) {
            guard let index = items.firstIndex(where: { $0.id == id.uuidString }),
                  items[index].delivery != .ingested else { return }
            items[index].delivery = state
        }
        if conversationID == conversation.id { update(&timeline.items) }
        else if var saved = savedTimelines[conversationID] {
            update(&saved.items); savedTimelines[conversationID] = saved
        }
    }
    private func confirmInput(_ input: Submission) {
        setDelivery(input.id, conversationID: input.conversation, state: .delivered)
        confirmedInputs.insert(input.id)
        let rowID = input.id.uuidString, noticeID = rowID + ":steering-status"
        if input.conversation == conversation.id {
            updateSubmission(input.id, status: "completed")
            timeline.items.removeAll { $0.id == noticeID }
        } else if var saved = savedTimelines[input.conversation] {
            if let index = saved.items.firstIndex(where: { $0.id == rowID }) { saved.items[index].status = "completed" }
            saved.items.removeAll { $0.id == noticeID }; savedTimelines[input.conversation] = saved
        }
        retainInput(input)
    }
    private func retainInput(_ input: Submission, cancelPendingCapture: Bool = false, forceRelease: Bool = false) {
        if !forceRelease, dispatchedSteers.contains(input.id), let initial = activeSubmission,
           task != nil, steeringLeases[initial.id]?[input.id] != nil { return }
        input.scene?.retainForHistory(cancelPendingCapture: cancelPendingCapture)
        input.additionalScenes.forEach { $0.retainForHistory(cancelPendingCapture: cancelPendingCapture) }
        input.attachments.forEach { $0.retainForHistory() }
    }
    private func preserveUnconfirmed(_ input: Submission) {
        retainInput(input, cancelPendingCapture: !dispatchedSteers.contains(input.id))
        guard !confirmedInputs.contains(input.id) else { return }
        emitSteerOutcome(input, outcome: .dropped)
        setDelivery(input.id, conversationID: input.conversation, state: nil)
        updateSubmission(input.id, status: "notConfirmed")
        let id = input.id.uuidString + ":steering-status"
        if !timeline.items.contains(where: { $0.id == id }) {
            timeline.items.append(.init(id: id, itemID: id, kind: .notice,
                text: "Direction not confirmed. Your input is preserved and was not retried.", status: "failed"))
        }
    }
    private func cancelSteering() {
        steeringToken = nil; steeringTask?.cancel(); steeringTask = nil
        if let input = inFlightSteer { preserveUnconfirmed(input) }; inFlightSteer = nil
        for input in pendingSteers { preserveUnconfirmed(input) }
        pendingSteers.removeAll()
    }

    private func discard(_ submission: Submission) {
        submission.scene?.discard(); submission.additionalScenes.forEach { $0.discard() }; submission.attachments.forEach { $0.discard() }
    }
    private func updateSubmission(_ id: UUID, status: String) {
        // The server user item keeps the original local id to prevent replacement flicker.
        if let index = timeline.items.firstIndex(where: { $0.id == id.uuidString }) { timeline.items[index].status = status }
    }
    private func completeSubmission(_ id: UUID, result: String, interrupted: Bool) {
        updateSubmission(id, status: "completed")
        let turn = timeline.items.first { $0.id == id.uuidString }?.turnID
        if !result.isEmpty, !timeline.items.contains(where: { $0.kind == .assistant && $0.turnID == turn && $0.status != "queued" }) {
            timeline.items.append(.init(id: id.uuidString + ":answer", turnID: turn, itemID: "answer", kind: .assistant,
                title: AppBrand.displayName, text: result, status: interrupted ? "interrupted" : "completed", workspace: conversation.workspace))
        }
        endTurn(submissionID: id, status: interrupted ? "interrupted" : "completed")
        finishLiveItems(status: interrupted ? "interrupted" : "completed", turnID: turn)
        flushTimeline()
    }
    private func finishLiveItems(status: String, turnID: String?) {
        for index in timeline.items.indices where timeline.items[index].turnID == turnID && ["connecting", "inProgress"].contains(timeline.items[index].status) {
            timeline.items[index].status = status
        }
    }
    private func receiveContent(_ event: CodexClientEvent, submission: Submission) {
        defer { publishFirstTimelineAnswer(submission) }
        if display.phase.isRunning {
            for message in narration.receive(event) { executionObserver?(.message(submission.identity, message)) }
        }
        switch event {
        case .inputSent:
            if dispatchedAt[submission.id] == nil {
                dispatchedAt[submission.id] = monotonicNow()
                let turn = timeline.items.first { $0.id == submission.id.uuidString }?.turnID ?? submission.id.uuidString
                if let index = timeline.turns.firstIndex(where: { $0.id == turn }), timeline.turns[index].startedAt == nil {
                    timeline.turns[index].startedAt = Date()
                }
            }
            updateSubmission(submission.id, status: "inProgress")
        case .turnStarted(let turn):
            if let index = timeline.turns.firstIndex(where: { $0.id == submission.id.uuidString }) { timeline.turns[index].id = turn }
            if let index = timeline.items.firstIndex(where: { $0.id == submission.id.uuidString }) {
                timeline.items[index].turnID = turn; timeline.items[index].status = "completed"
            }
            drainSteering()
        case .item(let turn, let value, let completed):
            guard var row = CodexTimelineProjection.item(value, turnID: turn, completed: completed) else { return }
            row.workspace = submission.workspace
            let echoedID = value["clientId"].string.flatMap(UUID.init(uuidString:))
            let boundID = timeline.items.first { $0.kind == .user && $0.turnID == turn && $0.itemID == row.itemID }.flatMap { UUID(uuidString: $0.id) }
            let input = (echoedID ?? boundID).flatMap { turnInputs[$0] } ?? (echoedID == nil && timeline.items.contains(where: { $0.id == submission.id.uuidString && $0.itemID == submission.id.uuidString }) ? submission : nil)
            if row.kind == .user, let input, let index = timeline.items.firstIndex(where: { $0.id == input.id.uuidString }) {
                confirmedInputs.insert(input.id)
                applySteering(input, initial: submission)
                consumeSteering(input, initial: submission, turnID: turn)
                timeline.items.removeAll { $0.id == input.id.uuidString + ":steering-status" }
                row.id = input.id.uuidString
                row.delivery = input.id == submission.id ? nil : .ingested
                row.scene = timeline.items[index].scene ?? row.scene
                row.controlForegroundAllowed = timeline.items[index].controlForegroundAllowed
                row.additionalScenes = timeline.items[index].additionalScenes; row.origin = input.identity.origin
                row.attachments = input.attachments.map(\.attachment); row.skills = input.skills
                // History may have arrived before the acknowledgement established this identity.
                // Reconcile the exact server turn/item, never message text or timestamps.
                timeline.items.removeAll { $0.id != row.id && $0.turnID == turn && $0.itemID == row.itemID }
                if let boundIndex = timeline.items.firstIndex(where: { $0.id == row.id }) {
                    timeline.items[boundIndex] = row
                }
            } else if let index = timeline.items.firstIndex(where: { $0.turnID == turn && $0.itemID == row.itemID }) {
                // Preserve staged input identity and image identity across partial/completed payloads.
                row.id = timeline.items[index].id
                if !completed, row.text.isEmpty { row.text = timeline.items[index].text }
                if !completed, row.blocks.isEmpty { row.blocks = timeline.items[index].blocks }
                timeline.items[index] = row
            } else { timeline.items.append(row) }
        case .itemDelta(let turn, let itemID, let kind, let delta):
            let index = liveRow(turn: turn, itemID: itemID, kind: kind, submission: submission)
            timeline.items[index].text += delta
        case .block(let event): receiveBlock(event, submission: submission)
        case .turnInfo(let info):
            if let index = timeline.turns.firstIndex(where: { $0.id == info.id }) {
                var merged = info
                merged.startedAt = info.startedAt ?? timeline.turns[index].startedAt
                merged.completedAt = info.completedAt ?? timeline.turns[index].completedAt
                merged.durationMS = info.durationMS ?? timeline.turns[index].durationMS
                timeline.turns[index] = merged
            } else { timeline.turns.append(info) }
        case .turnEnded(let turn, let status):
            endTurn(submissionID: submission.id, status: status)
            finishLiveItems(status: status, turnID: turn); flushTimeline()
        default: break
        }
    }

    private func liveRow(turn: String, itemID: String, kind: String, submission: Submission) -> Int {
        if let found = timeline.items.firstIndex(where: { $0.turnID == turn && $0.itemID == itemID }) { return found }
        timeline.items.append(.init(id: CodexTimelineProjection.identity(turn, itemID), turnID: turn, itemID: itemID,
            kind: kind == "agentMessage" ? .assistant : kind == "plan" || kind == "reasoning" ? .commentary : .tool,
            title: kind == "agentMessage" ? AppBrand.displayName : kind, status: "inProgress", workspace: submission.workspace))
        return timeline.items.count - 1
    }

    /// The gate for blocks. A finished block of this submission's turn is recorded on its row
    /// whatever happens next. It is forwarded for action only from a live answer while the turn
    /// is still running. Replayed history builds rows without events, so it never gets here.
    private func receiveBlock(_ event: AgentBlockEvent, submission: Submission) {
        let turn = timeline.items.first { $0.id == submission.id.uuidString }?.turnID
        let refusal: AgentBlockDiagnostic.Disposition?
        if event.turnID != turn { refusal = .otherTurn }
        else if !display.phase.isRunning { refusal = .stopped }
        else if event.source == .commentary { refusal = .commentary }
        else if event.source == .asynchronous { refusal = .asynchronous }
        else if event.source == .unclassified { refusal = .unclassified }
        else if event.stage == .finished, !event.block.closed { refusal = .unterminated }
        else { refusal = nil }
        if event.stage == .finished {
            if event.turnID == turn {
                let index = liveRow(turn: event.turnID, itemID: event.itemID, kind: "agentMessage", submission: submission)
                if event.position < timeline.items[index].blocks.count { timeline.items[index].blocks[event.position] = event.block }
                else { timeline.items[index].blocks.append(event.block) }
            }
            var details = DiagnosticDetails()
            details.agentBlock = .init(event.block, position: event.position, disposition: refusal ?? .forwarded)
            diagnostics?.emit("agentBlock", subsystem: .codex, context: currentDiagnosticContext, details: details)
        }
        if refusal == nil { executionObserver?(.block(submission.identity, event)) }
    }

    private func publishFirstTimelineAnswer(_ submission: Submission) {
        guard firstTimelineAnswerSubmission != submission.id,
              let turn = timeline.items.first(where: { $0.id == submission.id.uuidString })?.turnID,
              timeline.items.contains(where: { $0.turnID == turn && $0.kind == .assistant &&
                  !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return }
        flushTimeline()
    }

    private func endTurn(submissionID: UUID, status: String) {
        let turn = timeline.items.first { $0.id == submissionID.uuidString }?.turnID ?? submissionID.uuidString
        guard let index = timeline.turns.firstIndex(where: { $0.id == turn }) else { return }
        timeline.turns[index].status = status
        let now = Date()
        if timeline.turns[index].completedAt == nil { timeline.turns[index].completedAt = now }
        if let started = dispatchedAt[submissionID], timeline.turns[index].durationMS == nil {
            timeline.turns[index].durationMS = max(0, Int((monotonicNow() - started) * 1000))
        }
    }
    private func refreshMetadata() {
        timeline.conversationID = conversation.id; timeline.workspace = conversation.workspace
        timeline.chats = records.sorted { $0.updatedAt > $1.updatedAt }.map(\.summary)
        timeline.canNavigate = canNavigate
    }
    private func persist() {
        if let index = records.firstIndex(where: { $0.conversation.id == conversation.id }) { records[index].conversation = conversation }
        else { records.append(.init(conversation: conversation)) }
        guard !memoryOnlyChat else { return }
        let index = CodexConversationIndex(selected: conversation.id, chats: records)
        if let data = try? JSONEncoder().encode(index) { defaults.set(data, forKey: Self.indexKey) }
        if let data = try? JSONEncoder().encode(conversation) { defaults.set(data, forKey: Self.conversationKey) }
    }
    private func validateWorkspace(_ path: String) throws {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else {
            throw CodexAgentError.localRequestFailed("Workspace is unavailable: " + path)
        }
    }
    @discardableResult func selectChat(_ id: UUID) -> Bool {
        guard canNavigate, id != conversation.id, let record = records.first(where: { $0.conversation.id == id }) else { return false }
        do { if record.conversation.workspace != settings.scratch.path { try validateWorkspace(record.conversation.workspace) } }
        catch { timeline.error = (error as? CodexAgentError)?.userMessage; flushTimeline(); return false }
        savedTimelines[conversation.id] = timeline
        retireWorker(); conversation = record.conversation
        timeline = savedTimelines[id] ?? .init(); timeline.error = nil; timeline.threadID = conversation.threadID
        display = .init(); display.threadID = conversation.threadID
        historyLoaded = false; persist(); flushTimeline(); loadHistory(); return true
    }
    func listSkills() async throws -> [CodexSkill] {
        let selected = conversation.id, current = generation
        await retiring?.value
        guard selected == conversation.id, generation == current else { throw CodexAgentError.interrupted }
        let connection = worker ?? makeCurrentWorker(); worker = connection
        let skills = try await connection.listSkills(workspace: URL(fileURLWithPath: conversation.workspace))
        guard selected == conversation.id, generation == current else { throw CodexAgentError.interrupted }
        return skills
    }
    private func publishQueue() {
        display.queuedQuestions = queued.map(\.text)
        diagnostics?.emit("queueChanged", subsystem: .codex, context: currentDiagnosticContext,
                                    details: .init(queueCount: queued.count))
    }
    private func startNext() {
        guard task == nil, !queued.isEmpty else { return }
        let next = queued.removeFirst()
        diagnostics?.emit("submissionDequeued", subsystem: .codex, context: next.context, details: .init(queueCount: queued.count))
        publishQueue(); start(next)
    }
    func resumeQueue() { startNext() }
    func clearQueue() {
        for item in queued { discard(item); updateSubmission(item.id, status: "cancelled"); diagnostics?.emit("submissionDiscarded", subsystem: .codex, context: item.context, details: .init(outcome: .discarded)) }
        queued.removeAll(); publishQueue(); flushTimeline()
    }
    private func receive(delta: String, generation: Int, context: DiagnosticContext?) {
        // First answer text publishes immediately; later deltas share a 75 ms
        // UI batch. Published state is a latency milestone, not proof of drawing.
        guard self.generation == generation, display.phase.isRunning else {
            diagnostics?.emit("deltaDiscarded", subsystem: .codex, context: context, details: .init(outcome: .discarded, generation: generation)); return
        }
        if !narration.hasStructuredMessages, let activeSubmission { executionObserver?(.delta(activeSubmission.identity, delta)) }
        onRawDelta(delta)
        let isFirst = firstTokenGeneration != generation && !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isFirst {
            firstTokenGeneration = generation; currentTrace?.event(.codexFirstToken)
        }
        recentDelta += delta
        if isFirst {
            flushDeltas()
            diagnostics?.emit("firstCompactAnswerPublished", subsystem: .ui, context: context,
                              details: .init(codex: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
            return
        }
        guard renderTask == nil else { return }
        renderTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            guard let self, self.generation == generation else { return }
            flushDeltas()
        }
    }
    private func flushDeltas() {
        renderTask?.cancel(); renderTask = nil
        if !recentDelta.isEmpty { display.answer += recentDelta }
        recentDelta = ""
    }
    func interrupt() {
        permissionStore?.interactions.cancelQuestions()
        permissionStore?.cancel()
        // Stop requests cancellation, not a resumable pause or rollback of tools.
        // Before dispatch we can retire locally; afterward the worker interrupts
        // the acknowledged remote turn. A second Stop escalates to force-stop.
        cancelSteering()
        worker?.revokeComputerControl()
        guard task != nil else { return }
        currentTrace?.event(.codexInterrupted)
        if preparingScene != nil || activeSubmission.map({ dispatchedAt[$0.id] == nil }) == true {
            // Stop before input dispatch retires metadata work too. The queue
            // remains paused, and late preparation cannot bind a thread.
            preparingScene?.discard(); preparingScene = nil
            preparationToken = UUID(); preparationTask?.cancel(); preparationTask = nil
            generation += 1; task?.cancel(); task = nil
            let old = worker, prior = retiring
            worker = nil; retiring = Task { await prior?.value; await old?.shutdown() }
            if let activeSubmission {
                discard(activeSubmission); updateSubmission(activeSubmission.id, status: "interrupted")
                endTurn(submissionID: activeSubmission.id, status: "interrupted")
                executionObserver?(.failed(activeSubmission.identity))
            }
            display.phase = .interrupted; flushTimeline(); onFailed()
            return
        }
        if display.phase == .stopping {
            diagnostics?.emit("forceStopRequested", subsystem: .codex, context: currentDiagnosticContext,
                              details: .init(queueCount: queued.count))
            worker?.forceStop()
        } else {
            diagnostics?.emit("stopRequested", subsystem: .codex, context: currentDiagnosticContext,
                              details: .init(queueCount: queued.count))
            display.phase = .stopping; worker?.stop()
        }
    }
    private func retireWorker(revokingPermissions: Bool = false) {
        // Fence harness admission synchronously; asynchronous retirement then waits for child cleanup.
        harness?.stop(reason: revokingPermissions ? .accessRevoked : .newTurn)
        permissionStore?.interactions.cancelQuestions()
        permissionStore?.cancel()
        workerPermissionRevision = nil
        cancelSteering()
        worker?.revokeComputerControl()
        preparingScene?.discard(); preparingScene = nil
        historyToken = nil; historyTask?.cancel(); historyTask = nil; timeline.isLoading = false
        if let activeSubmission {
            executionObserver?(.failed(activeSubmission.identity))
            endTurn(submissionID: activeSubmission.id, status: "interrupted")
            updateSubmission(activeSubmission.id, status: "interrupted")
            finishLiveItems(status: "interrupted", turnID: timeline.items.first { $0.id == activeSubmission.id.uuidString }?.turnID)
        }
        preparationToken = UUID(); preparationTask?.cancel(); preparationTask = nil
        let oldTask = task
        let cleansPermissions = permissionStore != nil || revokingPermissions
        generation += 1; task = nil
        // Cancelling run() closes the native transport. Keep it alive until
        // retirement has interrupted the turn and checked its tracked terminals.
        if !cleansPermissions { oldTask?.cancel() }
        let retirementGeneration = generation
        let old = worker, prior = retiring
        retiring = Task { [weak self] in
            await prior?.value
            if cleansPermissions {
                do {
                    try await old?.retirePermissions()
                    if revokingPermissions, self?.generation == retirementGeneration, self?.display.phase == .stopping {
                        self?.display.phase = .interrupted
                        self?.display.activity = "Access changed. Send a new request to continue."
                    }
                } catch {
                    self?.permissionCleanupFailure = "Previous command cleanup could not be confirmed. Restart \(AppBrand.displayName) before running another request."
                    if self?.generation == retirementGeneration {
                        self?.display.phase = .failed
                        self?.display.error = self?.permissionCleanupFailure
                    }
                }
            } else { await old?.shutdown() }
            oldTask?.cancel()
        }
        worker = nil
        for item in queued { discard(item); updateSubmission(item.id, status: "cancelled"); diagnostics?.emit("submissionDiscarded", subsystem: .codex, context: item.context, details: .init(outcome: .discarded)) }
        queued.removeAll()
        diagnostics?.emit("runtimeRetired", subsystem: .codex, context: currentDiagnosticContext,
                          details: .init(outcome: .cancelled, queueCount: 0, generation: generation, running: false))
        renderTask?.cancel(); renderTask = nil; dismissTask?.cancel(); recentDelta = ""; currentTrace = nil
    }
    func newConversation() {
        guard canNavigate else { return }
        if memoryOnlyChat { records.removeAll() }
        else { savedTimelines[conversation.id] = timeline }
        let selectedWorkspace = settings.scratch.path
        retireWorker()
        conversation = .init(runtimeHome: settings.home.path, workspace: selectedWorkspace)
        persist(); display = CodexAgentDisplay(); timeline = CodexTimelineSnapshot(); historyLoaded = false; flushTimeline()
    }
    /// Model selection changes the executor for the next turn, not chat identity.
    @discardableResult func selectModel(_ model: String, effort: CodexReasoningEffort) -> Bool {
        guard canNavigate else { return false }
        if let harness {
            guard harness.selectModel(model, effort: effort) else { return false }
            settings.openAIModel = model; settings.effort = effort
            return true
        }
        guard settings.openAIModel != model || settings.effort != effort else { return true }
        retireWorker()
        settings.openAIModel = model; settings.effort = effort
        display = .init(); display.threadID = conversation.threadID
        persist(); flushTimeline()
        return true
    }

    func listOpenAIModels(refresh: Bool = true) async throws -> [CodexModel] {
        let token = generation
        await retiring?.value
        try Task.checkCancellation()
        guard generation == token else { throw CodexAgentError.interrupted }
        let connection = worker ?? makeCurrentWorker(); worker = connection
        let models = try await connection.listModels(refresh: refresh)
        try Task.checkCancellation()
        guard generation == token else { throw CodexAgentError.interrupted }
        // Catalog policy is captured at worker startup. Keep accepted turns
        // immutable; an idle refresh retires through the existing cleanup owner.
        if refresh, task == nil, !memoryOnlyChat { retireWorker() }
        return models
    }
    func resetRuntime() { retireWorker(); display.phase = .interrupted; publishQueue(); flushTimeline() }
    func reconnectComputerUse() async throws -> String {
        guard canNavigate, let computerUse else { throw ComputerUseFailure.unavailable }
        retireWorker(); await retiring?.value
        return try await computerUse.reconnect()
    }
    func disconnectComputerUse() async throws { try await computerUse?.disconnect() }
    func shutdown() async { resetRuntime(); await retiring?.value; try? await computerUse?.shutdown() }
    func signIn() async throws -> URL {
        guard task == nil && queued.isEmpty else { throw CodexAgentError.localRequestFailed("Finish queued Codex work before signing in.") }
        let current = generation
        await retiring?.value
        guard generation == current else { throw CodexAgentError.interrupted }
        let connection = worker ?? makeCurrentWorker(); worker = connection
        guard let native = connection as? CodexAppServer else { throw CodexAgentError.launchFailed }
        let url = try await native.signIn()
        guard generation == current else { throw CodexAgentError.interrupted }
        return url
    }
    func signOut() async throws {
        guard task == nil && queued.isEmpty else { throw CodexAgentError.localRequestFailed("Finish queued Codex work before signing out.") }
        let current = generation
        await retiring?.value
        guard generation == current else { throw CodexAgentError.interrupted }
        let connection = worker ?? makeCurrentWorker(); worker = connection
        guard let native = connection as? CodexAppServer else { throw CodexAgentError.launchFailed }
        try await native.signOut()
        guard generation == current else { throw CodexAgentError.interrupted }
    }
    func dismiss() { guard task == nil, queued.isEmpty else { return }; display.phase = .idle }
    private func scheduleDismissal(after seconds: Double, generation: Int) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, self.generation == generation else { return }
            dismiss()
        }
    }
}
