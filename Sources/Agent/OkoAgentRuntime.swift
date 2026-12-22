import Foundation

/// AgentRunning's synchronous observers and Stop live on the main actor. Keep
/// turn ownership there too; image reads, request encoding and networking do not.
@MainActor
final class OkoAgentRuntime: AgentRunning {
    enum State: Equatable {
        case idle, streaming, finished
        case runningTool, waitingOnUser
    }
    private(set) var state: State = .idle
    private let client: ModelClient
    private var computerUse: ComputerUseBridge?
    private var computerUseRun: ComputerUseRun?
    private var controlPolicy = ComputerControlPolicy()
    private let commands: HarnessCommandTool
    let backgroundCommands: BackgroundCommands?
    private let hostTools: HarnessHostTools
    private let skills: SkillCatalog
    private let memory: MemoryStore?
    /// The memory list sent in this chat, read once when the chat starts or is reopened.
    private var memoryList: (conversation: UUID, prompt: String)?
    private let permissionStore: ResourcePermissionStore?
    private let reviewer: (any CommandReviewing)?
    private let diagnostics: DiagnosticStore?
    let historyStore: ConversationStore?
    private var diagnosticContext: DiagnosticContext?
    private var callIDs: Set<String> = []
    private var cleanupFailure: String?
    private(set) var model: String
    private var effort: String?
    private let configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)?
    private let modelCatalog: (@Sendable (Bool) async throws -> [AgentModel])?
    private let openCanvases: (@MainActor () -> [OpenCanvasSummary])?
    private var conversationID = UUID()
    private var thread: String { "oko-" + conversationID.uuidString.lowercased() }
    private var transcript = HarnessHistory()
    private var timeline: [AgentTimelineItem] = []
    private var active: Task<String, Error>?
    private var activeTurn: ActiveTurn?
    private var pendingCancelReason: AgentTurnDiagnostic.CancelReason?
    private var content: (@MainActor (AgentClientEvent) -> Void)?
    private var observedThread: (@MainActor (String) -> Void)?
    private var activity: (@MainActor (String) -> Void)?

    init(client: ModelClient, model: String, effort: String, commands: HarnessCommandTool,
         skills: SkillCatalog = .empty, permissionStore: ResourcePermissionStore? = nil, diagnostics: DiagnosticStore? = nil,
         reviewer: (any CommandReviewing)? = nil,
         historyStore: ConversationStore? = nil,
         configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)? = nil,
         modelCatalog: (@Sendable (Bool) async throws -> [AgentModel])? = nil,
         openCanvases: (@MainActor () -> [OpenCanvasSummary])? = nil,
         hostTools: HarnessHostTools = .init(),
         memory: MemoryStore? = nil, backgroundCommands: BackgroundCommands? = nil) {
        self.client = client; self.model = model; self.effort = effort
        self.commands = commands; self.hostTools = hostTools; self.skills = skills; self.memory = memory
        self.backgroundCommands = backgroundCommands
        self.permissionStore = permissionStore; self.diagnostics = diagnostics; self.reviewer = reviewer
        self.historyStore = historyStore
        self.configuration = configuration; self.modelCatalog = modelCatalog
        self.openCanvases = openCanvases
    }

    static func makeDefault(settings: AgentRuntimeSettings,
                            authorizer: (any ModelAuthorizing)? = nil,
                            permissionStore: ResourcePermissionStore? = nil, diagnostics: DiagnosticStore? = nil,
                            historyStore: ConversationStore? = .standard,
                            configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)? = nil,
                            modelCatalog: (@Sendable (Bool) async throws -> [AgentModel])? = nil,
                            openCanvases: (@MainActor () -> [OpenCanvasSummary])? = nil,
                            memory: MemoryStore? = .standard) -> OkoAgentRuntime {
        let authorizer = authorizer ?? UnconfiguredModelAuthorization()
        // The review is a request of its own over plain HTTP, so it never shares the conversation's socket.
        return .init(client: ModelClient(authorizer: authorizer,
                                  socket: ModelSocket(connector: URLSessionModelSocket.connector())),
              model: settings.openAIModel, effort: settings.effort.rawValue,
              commands: .init(settings: settings), skills: .standard, permissionStore: permissionStore,
              diagnostics: diagnostics, historyStore: historyStore, configuration: configuration, modelCatalog: modelCatalog,
              openCanvases: openCanvases, memory: memory, backgroundCommands: .init(home: settings.home))
    }

    /// The memory list for this chat. It is read when the chat starts or is reopened and then kept as is,
    /// so a save during the chat never changes the cached developer message; the save itself is in the chat.
    private func memoryPrompt(for conversation: UUID) async -> String {
        guard let memory else { return "" }
        if let kept = memoryList, kept.conversation == conversation { return kept.prompt }
        let prompt = await memory.snapshot().prompt
        if conversationID == conversation { memoryList = (conversation, prompt) }
        return prompt
    }

    func setComputerUseBridge(_ bridge: ComputerUseBridge?) {
        precondition(active == nil)
        computerUse = bridge
    }
    func setComputerControlPolicy(_ policy: ComputerControlPolicy) { controlPolicy = policy }
    func revokeComputerControl() { computerUseRun?.revoke() }

    func observeContent(_ handler: @escaping @MainActor (AgentClientEvent) -> Void) { content = handler }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { observedThread = handler }
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void) { activity = handler }
    func setDiagnosticContext(_ context: DiagnosticContext?) { diagnosticContext = context }
    func listSkills(workspace: URL) async throws -> [AgentSkill] {
        let selected = thread
        let snapshot = try await skills.snapshot(workspace: workspace)
        try Task.checkCancellation()
        guard selected == thread else { throw AgentError.interrupted }
        return snapshot.skills
    }
    func listModels(refresh: Bool) async throws -> [AgentModel] {
        guard let modelCatalog else { throw AgentError.localRequestFailed("OpenAI model discovery is not configured.") }
        do { return try await modelCatalog(refresh) }
        catch { throw Self.present(error) }
    }
    @discardableResult func selectModel(_ model: String, effort: AgentReasoningEffort) -> Bool {
        guard active == nil else { return false }
        self.model = model; self.effort = effort.rawValue
        if let historyStore, !transcript.stored.isEmpty {
            let id = conversationID
            let payload = ThreadSettingsPayload(model: model, effort: effort.rawValue, title: nil)
            Task { try? await historyStore.appendThreadSettings(payload, conversationID: id) }
        }
        return true
    }

    func prepare(conversation: AgentConversation) async throws -> String? {
        try Task.checkCancellation()
        if conversation.id != conversationID {
            guard active == nil else { throw unavailableHistory }
            if let existingThread = conversation.threadID {
                guard let historyStore else { throw unavailableHistory }
                let loaded = try await historyStore.load(conversationID: conversation.id)
                try Task.checkCancellation()
                guard active == nil else { throw unavailableHistory }
                guard loaded.meta.threadID == existingThread || existingThread == "oko-" + conversation.id.uuidString.lowercased() else {
                    throw unavailableHistory
                }
                conversationID = conversation.id
                transcript = loaded.history
                timeline = loaded.timeline
                callIDs = loaded.callIDs
                state = .idle
            } else {
                conversationID = conversation.id; transcript = .init(); timeline = []; callIDs = []; state = .idle
            }
        } else if conversation.threadID != nil, transcript.stored.isEmpty, let historyStore {
            if let loaded = try? await historyStore.load(conversationID: conversation.id) {
                try Task.checkCancellation()
                if active == nil && conversationID == conversation.id && transcript.stored.isEmpty {
                    transcript = loaded.history
                    timeline = loaded.timeline
                    callIDs = loaded.callIDs
                }
            }
        }
        guard conversation.threadID == nil || conversation.threadID == thread else { throw unavailableHistory }
        // Preparation runs as the talk key goes down or the panel opens; the model connection opens alongside.
        await client.prepareConnection()
        try Task.checkCancellation()
        return conversation.threadID
    }

    private var unavailableHistory: AgentError { .localRequestFailed("This chat is not in the harness's memory. Start a new chat.") }
    func readHistory(threadID: String) async throws -> [AgentTimelineItem] {
        if threadID == thread {
            if !timeline.isEmpty { return timeline }
            if let historyStore {
                let loaded = try await historyStore.load(conversationID: conversationID)
                try Task.checkCancellation()
                if thread == threadID && transcript.stored.isEmpty {
                    transcript = loaded.history
                    timeline = loaded.timeline
                    callIDs = loaded.callIDs
                }
                return loaded.timeline
            }
            return timeline
        }
        if let historyStore, threadID.hasPrefix("oko-"),
           let id = UUID(uuidString: String(threadID.dropFirst(4))) {
            let loaded = try await historyStore.load(conversationID: id)
            try Task.checkCancellation()
            if active == nil {
                conversationID = id
                transcript = loaded.history
                timeline = loaded.timeline
                callIDs = loaded.callIDs
                state = .idle
            }
            return loaded.timeline
        }
        throw unavailableHistory
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: [], skills: [],
                      workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: attachments, skills: [],
                      workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], skills: [AgentSkill],
             workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: attachments, skills: skills,
                      workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
             attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try Task.checkCancellation()
        guard active == nil else { throw AgentError.localRequestFailed("A turn is already active.") }
        if let cleanupFailure { throw AgentError.localRequestFailed(cleanupFailure) }
        guard threadID == nil || threadID == thread else { throw unavailableHistory }
        let scenes = [scene].compactMap { $0 } + additionalScenes
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !scenes.isEmpty || !attachments.isEmpty else {
            throw AgentError.localRequestFailed("Enter a question or attach an image.")
        }
        pendingCancelReason = nil
        let turn = UUID().uuidString, selected = thread
        var context = self.diagnosticContext ?? diagnostics?.context(conversation: conversationID)
        let runID = context?.runID ?? UUID()
        context?.runID = runID
        let diagnosticContext = context
        let owner = ResourcePermissionContext(conversationID: conversationID, runID: runID,
            threadID: selected, turnID: turn, connectionID: UUID())
        let bridge = computerUse, policy = controlPolicy
        let hostRun = bridge.map { _ in ComputerUseRun(id: owner.runID) }
        computerUseRun = hostRun
        let words = HostEventEnvelope.isRenderedMessage(prompt) ? "" : prompt
        let consent = HarnessCommandConsent(store: permissionStore, context: owner, authority: permissionStore?.executionLease,
                                            reviewer: reviewer, words: words, workspace: commands.workspace.path)
        let traceConnection: @Sendable (ModelConnection) -> Void = { [diagnostics, diagnosticContext] connection in
            diagnostics?.observe("harnessModelConnection", subsystem: .agent, context: diagnosticContext,
                              details: .init(modelConnection: connection))
        }
        let currentTurn = ActiveTurn(id: turn, threadID: selected)
        activeTurn = currentTurn
        let work = Task { [content, observedThread, activity, diagnostics, diagnosticContext] in
            let runner = CommandRunner()
            defer {
                currentTurn.failUndelivered(AgentError.interrupted)
                if activeTurn === currentTurn { activeTurn = nil }
                hostRun?.revoke(); computerUseRun = nil; active = nil; state = .finished
            }
            var started = false
            let activeConversationID = conversationID
            let historyStore = self.historyStore
            var meter = HarnessTurnDiagnostics(diagnostics: diagnostics, context: diagnosticContext)
            do {
                if let bridge, let hostRun { try bridge.register(hostRun, policy: policy, conversationID: conversationID) }
                var providerID: String?
                if let configuration {
                    let selected = try await configuration(model, effort)
                    try Task.checkCancellation()
                    model = selected.slug; effort = selected.effort; providerID = selected.providerID
                }
                meter.configured(model: model, effort: effort)
                meter.evidence.lastStage = .input
                let catalog = try await self.skills.snapshot(workspace: workspace)
                let selectedSkills = try catalog.selected(in: prompt, attached: skills)
                let input = try await HarnessTurnInput.prepare(prompt: prompt, scenes: scenes, attachments: attachments,
                    skillInstructions: catalog.instructions(for: selectedSkills))
                meter.prepared(input, skills: selectedSkills.count)
                meter.evidence.lastStage = .workspace
                try await commands.prepareWorkspace()
                try Task.checkCancellation()
                let hostActions = AgentPrompts.hostActions.filter { $0 != "insert_here" || input.hasFocusedField }
                // One turn -> one instruction snapshot, reused through its tool loop:
                //   developer = shared behavior + skill catalog + memory list (kept for the whole chat, last,
                //               so the part before it stays the same across chats)
                //   instructions = workspace + available host actions + local date and time
                // Selected skill bodies belong to input.user, not the reusable developer prefix.
                let instructionText = try AgentPrompts.runtimeContext(workspace: commands.workspace, hostActions: hostActions,
                    openCanvases: openCanvases?() ?? [], now: Date())
                let memoryText = await self.memoryPrompt(for: activeConversationID)
                let developer = JSONValue.object(["type": .string("message"), "role": .string("developer"),
                    "content": .array([.object(["type": .string("input_text"),
                                               "text": .string(try AgentPrompts.shared + "\n\n" + catalog.prompt
                                                   + (memoryText.isEmpty ? "" : "\n\n" + memoryText))])])])
                let turnStartedAt = Date()
                var pending = transcript
                pending.append(input)
                var userSaved = false
                var persistedUser = false
                var count = 0
                // The person's own words name what `open` may open without a card; steered words add to them.
                var hostTurn = HarnessHostTools.Turn(words: words,
                    consent: HarnessHostConsent(store: permissionStore, context: owner), diagnosticContext: diagnosticContext)
                let user = JSONValue.object(["type": .string("userMessage"), "id": .string("user"),
                    "content": .array([.object(["type": .string("text"), "text": .string(prompt)])])])
                var userTimelineRow = AgentTimelineProjection.item(user, turnID: turn)
                userTimelineRow?.scene = scene
                userTimelineRow?.additionalScenes = additionalScenes
                userTimelineRow?.attachments = attachments
                userTimelineRow?.skills = selectedSkills
                userTimelineRow?.workspace = workspace.path
                @MainActor func saveUser() {
                    guard !userSaved else { return }
                    if let row = userTimelineRow { timeline.append(row) }
                    userSaved = true
                }
                let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
                while true {
                    try Task.checkCancellation()
                    guard thread == selected else { throw AgentError.interrupted }
                    // Drain any steered messages into turn history in arrival order before building the request.
                    let drained = currentTurn.drainInbox()
                    if !drained.isEmpty { saveUser() }
                    for entry in drained {
                        pending.append(entry.input)
                        meter.prepared(entry.input, skills: entry.skills.count)
                        entry.markDispatched()
                        if !HostEventEnvelope.isRenderedMessage(entry.prompt) {
                            hostTurn.words += "\n" + entry.prompt; hostTurn.opens = 0
                        }
                    }
                    state = .streaming
                    meter.evidence.lastStage = .request
                    // Request input, in order:
                    //   [developer] + [earlier user/model/tool items] + [this turn's user message]
                    // Tool follow-up: append raw model items (including function_call), execute
                    // accepted calls, then append function_call_output (and any steered messages) before the next request:
                    //   [..., user, function_call, function_call_output, steer...] -> model -> answer or more calls
                    // Only pending is saved. The developer message is prepended anew, never accumulated.
                    let history = [developer] + pending.requestItems(forProvider: providerID)
                    let buildStart = ContinuousClock.now
                    let body = try await HarnessTurnInput.body(history: history, instructions: instructionText,
                        thread: selected, model: model, effort: effort, computerUse: bridge != nil && policy.enabled)
                    let buildParts = buildStart.duration(to: .now).components
                    meter.requestBuilt(durationMS: max(0, Int(buildParts.seconds) * 1_000 + Int(buildParts.attoseconds / 1_000_000_000_000_000)))
                    try Task.checkCancellation()
                    // If a steer arrived while encoding the request body, fold it in before sending.
                    if !currentTurn.inbox.isEmpty { continue }
                    let stamp = meter.begin(history: history, instructions: instructionText, body: body)
                    meter.evidence.lastStage = .model
                    let stream = client.stream(body: body,
                                               onConnection: { stamp.record($0); traceConnection($0) },
                                               onSent: {
                                                   stamp.recordSent()
                                                   Task { @MainActor [weak self] in
                                                       self?.confirmInFlightSteers(in: currentTurn, turnID: turn)
                                                   }
                                               },
                                               onSocketTiming: { stamp.recordSocketTiming($0) },
                                               onPlanUsage: { stamp.recordPlanUsage($0) })
                    var complete = false
                    currentTurn.steeredCancel = false
                    currentTurn.streamCancel = { stream.cancel() }
                    defer {
                        currentTurn.streamCancel = nil
                        if !complete { stream.cancel() }
                    }
                    if !started {
                        content?(.inputSent)
                        try Task.checkCancellation()
                        content?(.thread(selected)); observedThread?(selected); onWorking()
                        try Task.checkCancellation()
                        started = true; content?(.turnStarted(turn))
                        try Task.checkCancellation()
                        content?(.item(turnID: turn, value: user, completed: true))
                        if let historyStore, !persistedUser {
                            persistedUser = true
                            let meta = ThreadMetaPayload(id: activeConversationID, threadID: selected,
                                createdAt: turnStartedAt, workspace: workspace.path, model: model,
                                effort: effort, accountID: nil, appVersion: appVersion)
                            let turnStart = TurnStartedPayload(turnID: turn, model: model, effort: effort,
                                workspace: workspace.path, startedAt: turnStartedAt)
                            _ = try? await historyStore.ensureThread(meta: meta)
                            try? await historyStore.appendTurnStarted(turnStart, conversationID: activeConversationID)
                            if let row = userTimelineRow {
                                try? await historyStore.appendUserMessage(turnID: turn, itemID: "user",
                                    text: prompt, steered: false, skills: selectedSkills,
                                    attachments: attachments, modelInput: input.user,
                                    capturedPartIndices: Set(input.capturedImages.keys),
                                    timelineItem: row, conversationID: activeConversationID)
                            }
                        }
                    }
                    var output = AgentTurnOutput(turnID: turn)
                    var steeredStream = false
                    do {
                        for try await event in stream {
                            try Task.checkCancellation()
                            guard thread == selected else { throw AgentError.interrupted }
                            if currentTurn.steeredCancel {
                                steeredStream = true
                                break
                            }
                            confirmInFlightSteers(in: currentTurn, turnID: turn)
                            meter.observe(event)
                            if let diagnosticContext, case .item(.webSearch(let search, _)) = event {
                                Self.captureWebSearch(search, diagnostics: diagnostics, context: diagnosticContext)
                            }
                            if case .finished = event {
                                try output.validateCompletion(previousCalls: callIDs)
                                complete = true
                                break
                            }
                            for update in try output.receive(event) {
                                try Task.checkCancellation()
                                if currentTurn.steeredCancel {
                                    steeredStream = true
                                    break
                                }
                                content?(update)
                                if case .activity(let name) = update { activity?(name == "webSearch" ? "Searching the web" : name) }
                                if case .text(let delta) = update { try Task.checkCancellation(); meter.answered(); onDelta(delta) }
                            }
                            if steeredStream { break }
                        }
                    } catch {
                        if currentTurn.steeredCancel && !Task.isCancelled {
                            steeredStream = true
                        } else {
                            throw error
                        }
                    }
                    if !complete && currentTurn.steeredCancel && !Task.isCancelled {
                        steeredStream = true
                    }
                    if steeredStream {
                        currentTurn.streamCancel = nil
                        currentTurn.steeredCancel = false
                        stream.cancel()
                        meter.endCall(.discarded)
                        for abandoned in output.abandonEvents() { content?(abandoned) }
                        continue
                    }
                    guard complete else { throw ModelError.streamEndedEarly }
                    confirmInFlightSteers(in: currentTurn, turnID: turn)
                    meter.endCall(.completed)
                    if let diagnosticContext {
                        for row in output.rows where row.kind == .commentary || (row.kind == .assistant && !output.calls.isEmpty) {
                            let stepText = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !stepText.isEmpty {
                                diagnostics?.content(stepText, kind: .agentStep, context: diagnosticContext)
                            }
                        }
                    }
                    if output.calls.isEmpty {
                        meter.evidence.lastStage = .answer
                        let answer = try output.finalAnswer()
                        pending.append(contentsOf: output.raw, provider: providerID)
                        transcript = pending; saveUser(); timeline.append(contentsOf: output.rows)
                        // Never end a turn with a steered message waiting in the inbox.
                        if !currentTurn.inbox.isEmpty { continue }
                        await runner.shutdown()
                        try Task.checkCancellation()
                        if !currentTurn.inbox.isEmpty { continue }
                        currentTurn.acceptingSteers = false
                        if let bridge, let hostRun { try await bridge.end(hostRun) }
                        try Task.checkCancellation()
                        if let historyStore {
                            try? await historyStore.appendModelItems(turnID: turn, rawItems: output.raw,
                                timelineItems: output.rows, conversationID: activeConversationID)
                            let completedAt = Date()
                            let ended = TurnEndedPayload(turnID: turn, status: "completed",
                                finalText: answer, error: nil, completedAt: completedAt,
                                durationMS: max(0, Int(completedAt.timeIntervalSince(turnStartedAt) * 1000)))
                            try? await historyStore.appendTurnEnded(ended, conversationID: activeConversationID)
                        }
                        meter.evidence.answer = .text
                        if output.hasAnswerBlock {
                            meter.evidence.answer = answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .blocks : .textAndBlocks
                        }
                        if let diagnosticContext {
                            diagnostics?.content(answer, kind: .agentFinal, context: diagnosticContext)
                        }
                        content?(.turnEnded(id: turn, status: "completed"))
                        meter.summarize(.completed)
                        return answer
                    }
                    // Accept the complete batch before execution. Every accepted call is closed,
                    // even if cancellation arrives during a command or a synchronous observer.
                    meter.evidence.lastStage = .tools
                    pending.append(contentsOf: output.raw, provider: providerID)
                    callIDs.formUnion(output.calls.map(\.id))
                    saveUser(); timeline.append(contentsOf: output.rows)
                    if let historyStore {
                        try? await historyStore.appendModelItems(turnID: turn, rawItems: output.raw,
                            timelineItems: output.rows, conversationID: activeConversationID)
                    }
                    var limitReached = false, replan = false
                    for call in output.calls {
                        if ComputerUseTools.names.contains(call.name) {
                            let refusal: String?
                            if consent.authority?.isValid == false { active?.cancel(); refusal = "Access changed" }
                            else if Task.isCancelled { refusal = "Interrupted by user" }
                            else if cleanupFailure != nil { refusal = "Previous cleanup could not be confirmed" }
                            else if replan { refusal = "Skipped after the user said no" }
                            else if count >= HarnessCommandTool.maximumCalls { limitReached = true; refusal = "Turn tool limit reached" }
                            else { count += 1; refusal = nil }
                            let result = await HarnessComputerUse.execute(call, bridge: bridge, context: owner,
                                diagnostic: diagnosticContext, refusal: refusal) { item in
                                    state = .runningTool
                                    content?(.item(turnID: turn, value: item, completed: false))
                                    content?(.activity("cua_repl_js"))
                                    activity?(ComputerUseTools.title(item["arguments"], reset: call.name.hasSuffix("reset")))
                                }
                            pending.append(computerUse: result.response, hasImages: result.hasImages)
                            let cuaRow = AgentTimelineProjection.item(result.item, turnID: turn)
                            if let cuaRow { timeline.append(cuaRow) }
                            if let historyStore {
                                try? await historyStore.appendToolOutput(turnID: turn, callID: call.id,
                                    toolName: call.name, rawOutput: result.response,
                                    timelineItem: cuaRow, conversationID: activeConversationID)
                            }
                            content?(.item(turnID: turn, value: result.item, completed: true))
                            if !result.cleanupConfirmed { cleanupFailure = "Computer-use cleanup could not be confirmed. Restart Oko before running another request." }
                            continue
                        }
                        if call.name == HarnessImageTool.name {
                            let refusal: String?
                            if Task.isCancelled { refusal = "interrupted by user" }
                            else if cleanupFailure != nil { refusal = "previous cleanup could not be confirmed" }
                            else if replan { refusal = "skipped after the user said no" }
                            else if count >= HarnessCommandTool.maximumCalls { limitReached = true; refusal = "turn tool limit reached" }
                            else { count += 1; refusal = nil }
                            if refusal == nil { state = .runningTool; content?(.activity("imageView")); activity?("Looking at an image") }
                            let shown = await HarnessImageTool.run(call, workspace: commands.workspace, refusal: refusal)
                            pending.append(viewedImage: shown.response, path: shown.path)
                            if let item = shown.item {
                                if let row = AgentTimelineProjection.item(item, turnID: turn) { timeline.append(row) }
                                content?(.item(turnID: turn, value: item, completed: true))
                            }
                            continue
                        }
                        if HarnessTools.hostToolNames.contains(call.name) {
                            let refusal: String?
                            if Task.isCancelled { refusal = "Interrupted by user." }
                            else if cleanupFailure != nil { refusal = "Skipped: an earlier step could not be cleaned up." }
                            else if replan { refusal = "Skipped so you can replan after the user said no." }
                            else if count >= HarnessCommandTool.maximumCalls { limitReached = true; refusal = "Skipped: this turn's tool limit was reached." }
                            else { count += 1; refusal = nil }
                            let done = await hostTools.run(call, turn: &hostTurn, refusal: refusal,
                                onWait: { state = .waitingOnUser }) { item in
                                    state = .runningTool
                                    content?(.item(turnID: turn, value: item, completed: false))
                                    content?(.activity("hostTool")); activity?(item["title"].string ?? "Working")
                                }
                            if done.declined { replan = true }
                            pending.append(done.response)
                            let hostRow = AgentTimelineProjection.item(done.item, turnID: turn)
                            if let hostRow { timeline.append(hostRow) }
                            if let historyStore {
                                try? await historyStore.appendToolOutput(turnID: turn, callID: call.id,
                                    toolName: call.name, rawOutput: done.response,
                                    timelineItem: hostRow, conversationID: activeConversationID)
                            }
                            content?(.item(turnID: turn, value: done.item, completed: true))
                            continue
                        }
                        let isJob = call.name == HarnessCommandJobTool.name
                        let action = Result { try commands.action(call) }
                        let prepared: HarnessCommandTool.Prepared?
                        let jobTitle: String?
                        switch try? action.get() {
                        case .execute(let command): prepared = command; jobTitle = nil
                        case .job(let job): prepared = nil; jobTitle = backgroundCommands?.job(job.id, in: activeConversationID)?.description ?? "Background job"
                        case nil: prepared = nil; jobTitle = isJob ? "Background job" : nil
                        }
                        @MainActor func announceCommand() {
                            state = .runningTool
                            let item = commands.item(call: call, prepared: prepared, jobTitle: jobTitle, outcome: nil)
                            content?(.item(turnID: turn, value: item, completed: false))
                            content?(.activity("commandExecution")); activity?(jobTitle ?? "Running a command")
                        }
                        let trace = HarnessCommandTrace(diagnostics, diagnosticContext, modelCallIndex: meter.currentCallIndex)
                        let outcome: HarnessCommandOutput
                        if consent.authority?.isValid == false {
                            pendingCancelReason = .accessRevoked
                            active?.cancel()
                            outcome = .notExecuted("access changed before execution", interrupted: true)
                        } else if Task.isCancelled {
                            outcome = .notExecuted("interrupted by user", interrupted: true)
                        } else if cleanupFailure != nil {
                            outcome = .notExecuted("previous command cleanup could not be confirmed")
                        } else if replan {
                            outcome = .notExecuted("skipped so you can replan after the user said no")
                        } else if count >= HarnessCommandTool.maximumCalls {
                            limitReached = true
                            outcome = .notExecuted("the 32-call limit for this turn was reached")
                        } else {
                            count += 1
                            do {
                                switch try action.get() {
                                case .job(let job):
                                    announceCommand()
                                    try Task.checkCancellation()
                                    outcome = await backgroundCommands?.read(job.id, in: activeConversationID, stop: job.stop,
                                        outputTokens: job.outputTokens) ?? .notExecuted("Background commands are unavailable.")
                                case .execute(let command):
                                    if let traceContext = trace.context {
                                        Self.captureToolCall(command, diagnostics: diagnostics, context: traceContext)
                                    }
                                    let request = try await consent.admit(command, model: model, trace: trace) { state = .waitingOnUser }
                                    try Task.checkCancellation()
                                    announceCommand()
                                    outcome = await execute(command, admitted: request, runner: runner, trace: trace, conversation: activeConversationID)
                                }
                            } catch let error as HarnessCommandConsent.Failure {
                                replan = error.cause == .declined
                                outcome = .notExecuted(error.message)
                            } catch is CancellationError {
                                if consent.authority?.isValid == false { pendingCancelReason = .accessRevoked }
                                active?.cancel()
                                outcome = .notExecuted(consent.authority?.isValid == false ? "access changed" : "request interrupted", interrupted: true)
                            } catch let error as HarnessCommandTool.Invalid {
                                outcome = .notExecuted(error.message)
                            } catch { outcome = .notExecuted("invalid command arguments") }
                        }
                        if let traceContext = trace.context {
                            Self.captureToolResult(outcome, diagnostics: diagnostics, context: traceContext)
                        }
                        if !outcome.cleanupConfirmed {
                            cleanupFailure = "Previous command cleanup could not be confirmed. Restart Oko before running another request."
                        }
                        if !isJob && outcome.processID == nil {
                            trace.emit("harnessCommandNotStarted", .init(outcome: outcome.status == "interrupted" ? .cancelled : .rejected, running: false))
                        }
                        let toolResponse = call.response(outcome.text)
                        pending.append(toolResponse)
                        let item = commands.item(call: call, prepared: prepared, jobTitle: jobTitle, outcome: outcome)
                        let commandRow = AgentTimelineProjection.item(item, turnID: turn)
                        if let commandRow { timeline.append(commandRow) }
                        if let historyStore {
                            try? await historyStore.appendToolOutput(turnID: turn, callID: call.id,
                                toolName: call.name, rawOutput: toolResponse,
                                timelineItem: commandRow, conversationID: activeConversationID)
                        }
                        content?(.item(turnID: turn, value: item, completed: true))
                    }
                    // Side effects survive a failed model continuation or Stop. Never replay commands.
                    transcript = pending
                    if consent.authority?.isValid == false { pendingCancelReason = .accessRevoked; active?.cancel() }
                    if let cleanupFailure { throw AgentError.localRequestFailed(cleanupFailure) }
                    try Task.checkCancellation()
                    if limitReached { throw AgentError.localRequestFailed("The command limit for this turn was reached. Send another request to continue.") }
                }
            } catch {
                hostRun?.revoke()
                await runner.shutdown()
                if let bridge, let hostRun {
                    do { try await bridge.end(hostRun, reason: "stop") }
                    catch { cleanupFailure = "Computer-use cleanup could not be confirmed. Restart Oko before running another request." }
                }
                let stopped = cleanupFailure == nil && (Task.isCancelled || error is CancellationError)
                let cancelReason: AgentTurnDiagnostic.CancelReason? = stopped ? (pendingCancelReason ?? (thread != selected ? .newTurn : .userStop)) : nil
                meter.summarize(stopped ? .cancelled : .failed, error: error, cancelReason: cancelReason)
                let finalError = stopped ? nil : (cleanupFailure ?? Self.present(error).userMessage)
                if started {
                    if let historyStore {
                        let completedAt = Date()
                        let ended = TurnEndedPayload(turnID: turn,
                            status: stopped ? "interrupted" : "failed",
                            finalText: nil, error: finalError, completedAt: completedAt,
                            durationMS: nil)
                        try? await historyStore.appendTurnEnded(ended, conversationID: activeConversationID)
                    }
                    content?(.turnEnded(id: turn, status: stopped ? "interrupted" : "failed"))
                }
                throw stopped ? AgentError.interrupted : cleanupFailure.map(AgentError.localRequestFailed) ?? Self.present(error)
            }
        }
        state = .streaming; active = work
        let answer = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        return (answer, selected)
    }

    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?,
               additionalScenes: [SceneEvidence], attachments: [AgentAttachment], skills: [AgentSkill],
               workspace: URL, onDispatched: @escaping @MainActor () -> Void) async throws {
        try Task.checkCancellation()
        guard let current = activeTurn, current.acceptingSteers, current.id == expectedTurnID else {
            throw AgentError.localRequestFailed("No matching active turn to steer.")
        }
        let scenes = [scene].compactMap { $0 } + additionalScenes
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !scenes.isEmpty || !attachments.isEmpty else {
            throw AgentError.localRequestFailed("Enter a question or attach an image.")
        }
        let catalog = try await self.skills.snapshot(workspace: workspace)
        let selectedSkills = try catalog.selected(in: prompt, attached: skills)
        let input = try await HarnessTurnInput.prepare(prompt: prompt, scenes: scenes, attachments: attachments,
            skillInstructions: catalog.instructions(for: selectedSkills))
        try Task.checkCancellation()
        guard activeTurn === current, current.acceptingSteers, current.id == expectedTurnID else {
            throw AgentError.interrupted
        }
        let entry = ActiveTurn.QueuedSteer(
            inputID: inputID,
            prompt: prompt,
            scene: scene,
            additionalScenes: additionalScenes,
            attachments: attachments,
            skills: selectedSkills,
            input: input,
            onDispatched: onDispatched
        )
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                entry.attach(continuation)
                current.enqueue(entry)
            }
        } onCancel: {
            Task { @MainActor in
                current.cancelQueued(entry)
            }
        }
    }

    func stop() { stop(reason: .userStop) }

    private func confirmInFlightSteers(in currentTurn: ActiveTurn, turnID: String) {
        let delivered = currentTurn.takeInFlight()
        guard !delivered.isEmpty else { return }
        for entry in delivered {
            let steeredUser = JSONValue.object([
                "type": .string("userMessage"),
                "id": .string("steer-" + entry.inputID.uuidString),
                "clientId": .string(entry.inputID.uuidString),
                "content": .array([.object(["type": .string("text"), "text": .string(entry.prompt)])])
            ])
            if var row = AgentTimelineProjection.item(steeredUser, turnID: turnID) {
                row.scene = entry.scene
                row.additionalScenes = entry.additionalScenes
                row.attachments = entry.attachments
                row.skills = entry.skills
                timeline.append(row)
            }
            content?(.item(turnID: turnID, value: steeredUser, completed: true))
            entry.resolve(.success(()))
        }
    }

    func stop(reason: AgentTurnDiagnostic.CancelReason) {
        pendingCancelReason = reason
        activeTurn?.acceptingSteers = false
        revokeComputerControl()
        active?.cancel()
    }
    func shutdown() async {
        let work = active; revokeComputerControl(); work?.cancel(); _ = await work?.result
        await client.closeConnection()
    }
    func retirePermissions() async throws {
        await shutdown()
        if let cleanupFailure { throw AgentError.localRequestFailed(cleanupFailure) }
    }

    private func execute(_ command: HarnessCommandTool.Prepared, admitted request: CommandRequest, runner: CommandRunner,
                         trace: HarnessCommandTrace, conversation: UUID) async -> HarnessCommandOutput {
        if command.background, let description = command.description {
            return await backgroundCommands?.start(request, command: command.command, description: description,
                conversation: conversation, trace: trace) ?? .notExecuted("Background commands are unavailable.")
        }
        let result = await runner.run(request, onSpawn: trace.spawned)
        let outcome = HarnessCommandOutput(result: result, tokens: command.outputTokens, timeoutMS: command.timeoutMS)
        if result.processID != nil {
            trace.ended(result, durationMS: outcome.durationMS, outputBytes: outcome.text.utf8.count, truncated: outcome.truncated)
        }
        return outcome
    }

    private static func captureWebSearch(_ search: ModelWebSearch, diagnostics: DiagnosticStore?, context: DiagnosticContext) {
        guard let diagnostics else { return }
        var queries: [String] = []
        if let query = search.action["query"].string, !query.isEmpty { queries.append(query) }
        for entry in search.action["queries"].array {
            if let q = entry.string, !q.isEmpty, !queries.contains(q) { queries.append(q) }
        }
        if queries.isEmpty, let url = search.action["url"].string, !url.isEmpty { queries.append(url) }
        guard !queries.isEmpty else { return }
        diagnostics.content(queries.joined(separator: "\n"), kind: .webSearchQuery, context: context)
    }

    private static func captureToolCall(_ command: HarnessCommandTool.Prepared, diagnostics: DiagnosticStore?, context: DiagnosticContext) {
        guard let diagnostics else { return }
        var payload: [String: Any] = ["command": String(command.command.prefix(4_096))]
        if let description = command.description, !description.isEmpty { payload["description"] = description }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        diagnostics.content(text, kind: .toolCall, context: context)
    }

    private static func captureToolResult(_ outcome: HarnessCommandOutput, diagnostics: DiagnosticStore?, context: DiagnosticContext) {
        guard let diagnostics else { return }
        var payload: [String: Any] = [
            "status": outcome.status,
            "truncated": outcome.truncated,
            "output": String(outcome.text.prefix(16_384))
        ]
        if let code = outcome.exitCode { payload["exitCode"] = code }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        diagnostics.content(text, kind: .toolResult, context: context)
    }

    private static func present(_ error: Error) -> AgentError {
        if let error = error as? AgentError { return error }
        if let error = error as? ChatGPTAuthError { return .localRequestFailed(error.localizedDescription) }
        let message: String
        switch error as? ModelError {
        case .authorizationNotConfigured: message = "The selected model's account is not set up. Check Account settings."
        case .signInExpired: message = "ChatGPT authorization was rejected. Check Account settings."
        case .rateLimited(let retry): message = retry.map { "The model is rate limited. Retry after " + $0.formatted() + "." } ?? "The model is rate limited. Try again later."
        case .http(401, let reason): message = (reason ?? "The model provider did not accept its credentials.") + " Check Account settings."
        case .http(let status, let reason?): message = "The model endpoint returned HTTP \(status): \(reason.prefix(200))"
        case .http(let status, nil): message = "The model endpoint returned HTTP \(status)."
        case .failed(let code, _) where code == "subscription_sharing_usage_limit_exceeded":
            message = "ChatGPT plan usage reached a limit. Open Account settings to manage usage."
        case .failed(let code, _) where code == "refusal": message = "The model declined this request."
        case .failed: message = "The model reported a failed response."
        case .incomplete: message = "The model returned an incomplete answer."
        case .streamEndedEarly: message = "The model stream ended before the answer was complete."
        case .transport(let code): message = "Could not reach the model endpoint (network error \(code))."
        case .invalidResponse, .malformedEvent: message = "The model endpoint returned an invalid response."
        case nil: message = "The harness could not prepare the request."
        }
        return .localRequestFailed(message)
    }
}

/// Owns the per-turn steering inbox and active stream cancellation hook on the main actor.
/// Steered messages sit in `inbox` until the loop drains them into `inFlight` before building
/// the next request, and resolve once that request is sent (or fail on Stop/error).
@MainActor
private final class ActiveTurn {
    @MainActor
    final class QueuedSteer {
        let inputID: UUID
        let prompt: String
        let scene: SceneEvidence?
        let additionalScenes: [SceneEvidence]
        let attachments: [AgentAttachment]
        let skills: [AgentSkill]
        let input: HarnessTurnInput
        private let onDispatched: @MainActor () -> Void
        private var continuation: CheckedContinuation<Void, Error>?
        private var dispatched = false

        init(inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
             attachments: [AgentAttachment], skills: [AgentSkill], input: HarnessTurnInput,
             onDispatched: @escaping @MainActor () -> Void) {
            self.inputID = inputID
            self.prompt = prompt
            self.scene = scene
            self.additionalScenes = additionalScenes
            self.attachments = attachments
            self.skills = skills
            self.input = input
            self.onDispatched = onDispatched
        }

        func attach(_ continuation: CheckedContinuation<Void, Error>) {
            self.continuation = continuation
        }

        func markDispatched() {
            guard !dispatched else { return }
            dispatched = true
            onDispatched()
        }

        func resolve(_ result: Result<Void, Error>) {
            guard let continuation else { return }
            self.continuation = nil
            continuation.resume(with: result)
        }
    }

    let id: String
    let threadID: String
    private(set) var inbox: [QueuedSteer] = []
    private var inFlight: [QueuedSteer] = []
    var streamCancel: (() -> Void)?
    var steeredCancel = false
    var acceptingSteers = true

    init(id: String, threadID: String) {
        self.id = id
        self.threadID = threadID
    }

    func enqueue(_ entry: QueuedSteer) {
        guard acceptingSteers else {
            entry.resolve(.failure(AgentError.interrupted))
            return
        }
        inbox.append(entry)
        if let cancel = streamCancel {
            steeredCancel = true
            cancel()
        }
    }

    func drainInbox() -> [QueuedSteer] {
        guard !inbox.isEmpty else { return [] }
        let drained = inbox
        inbox.removeAll()
        inFlight.append(contentsOf: drained)
        return drained
    }

    func takeInFlight() -> [QueuedSteer] {
        guard !inFlight.isEmpty else { return [] }
        let delivered = inFlight
        inFlight.removeAll()
        return delivered
    }

    func cancelQueued(_ entry: QueuedSteer) {
        if let index = inbox.firstIndex(where: { $0 === entry }) {
            inbox.remove(at: index)
            entry.resolve(.failure(CancellationError()))
        } else if let index = inFlight.firstIndex(where: { $0 === entry }) {
            // Leave already-appended history intact, but fail the caller's await on cancellation.
            inFlight.remove(at: index)
            entry.resolve(.failure(CancellationError()))
        }
    }

    func failUndelivered(_ error: Error) {
        acceptingSteers = false
        streamCancel = nil
        let remaining = inbox + inFlight
        inbox.removeAll()
        inFlight.removeAll()
        for entry in remaining {
            entry.resolve(.failure(error))
        }
    }
}

private struct UnconfiguredModelAuthorization: ModelAuthorizing {
    func authorization() async throws -> ModelAuthorization {
        throw ModelError.authorizationNotConfigured
    }
}
