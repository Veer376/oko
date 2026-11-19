import Foundation

/// CodexRunning's synchronous observers and Stop live on the main actor. Keep
/// turn ownership there too; image reads, request encoding and networking do not.
@MainActor
final class OkoAgentRuntime: CodexRunning {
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
    private let skills: SkillCatalog
    private let permissionStore: ResourcePermissionStore?
    private let diagnostics: DiagnosticStore?
    private var diagnosticContext: DiagnosticContext?
    private var callIDs: Set<String> = []
    private var cleanupFailure: String?
    private(set) var model: String
    private var effort: String?
    private let configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)?
    private let modelCatalog: (@Sendable (Bool) async throws -> [CodexModel])?
    private var conversationID = UUID()
    private var thread: String { "oko-" + conversationID.uuidString.lowercased() }
    private var transcript: [JSONValue] = []
    private var timeline: [CodexTimelineItem] = []
    private var active: Task<String, Error>?
    private var content: (@MainActor (CodexClientEvent) -> Void)?
    private var observedThread: (@MainActor (String) -> Void)?
    private var activity: (@MainActor (String) -> Void)?

    init(client: ModelClient, model: String, effort: String, commands: HarnessCommandTool,
         skills: SkillCatalog = .empty, permissionStore: ResourcePermissionStore? = nil, diagnostics: DiagnosticStore? = nil,
         configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)? = nil,
         modelCatalog: (@Sendable (Bool) async throws -> [CodexModel])? = nil) {
        self.client = client; self.model = model; self.effort = effort
        self.commands = commands; self.skills = skills
        self.permissionStore = permissionStore; self.diagnostics = diagnostics
        self.configuration = configuration; self.modelCatalog = modelCatalog
    }

    func setComputerUseBridge(_ bridge: ComputerUseBridge?) {
        precondition(active == nil)
        computerUse = bridge
    }
    func setComputerControlPolicy(_ policy: ComputerControlPolicy) { controlPolicy = policy }
    func revokeComputerControl() { computerUseRun?.revoke() }

    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { content = handler }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { observedThread = handler }
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void) { activity = handler }
    func setDiagnosticContext(_ context: DiagnosticContext?) { diagnosticContext = context }
    func listSkills(workspace: URL) async throws -> [CodexSkill] {
        let selected = thread
        let snapshot = try await skills.snapshot(workspace: workspace)
        try Task.checkCancellation()
        guard selected == thread else { throw CodexAgentError.interrupted }
        return snapshot.skills
    }
    func listModels(refresh: Bool) async throws -> [CodexModel] {
        guard let modelCatalog else { throw CodexAgentError.localRequestFailed("OpenAI model discovery is not configured.") }
        do { return try await modelCatalog(refresh) }
        catch { throw Self.present(error) }
    }
    @discardableResult func selectModel(_ model: String, effort: CodexReasoningEffort) -> Bool {
        guard active == nil else { return false }
        self.model = model; self.effort = effort.rawValue
        return true
    }

    func prepare(conversation: CodexConversation) async throws -> String? {
        try Task.checkCancellation()
        if conversation.id != conversationID {
            guard active == nil, conversation.threadID == nil else { throw unavailableHistory }
            conversationID = conversation.id; transcript = []; timeline = []; callIDs = []; state = .idle
        }
        guard conversation.threadID == nil || conversation.threadID == thread else { throw unavailableHistory }
        // Preparation runs as the talk key goes down or the panel opens; the model connection opens alongside.
        client.prepareConnection()
        return conversation.threadID
    }

    private var unavailableHistory: CodexAgentError { .localRequestFailed("This chat is not in the harness's memory. Start a new chat.") }
    func readHistory(threadID: String) async throws -> [CodexTimelineItem] {
        guard threadID == thread else { throw unavailableHistory }
        return timeline
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: [], skills: [],
                      workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: attachments, skills: [],
                      workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], skills: [CodexSkill],
             workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: attachments, skills: skills,
                      workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
             attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try Task.checkCancellation()
        guard active == nil else { throw CodexAgentError.localRequestFailed("A turn is already active.") }
        if let cleanupFailure { throw CodexAgentError.localRequestFailed(cleanupFailure) }
        guard threadID == nil || threadID == thread else { throw unavailableHistory }
        let scenes = [scene].compactMap { $0 } + additionalScenes
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !scenes.isEmpty || !attachments.isEmpty else {
            throw CodexAgentError.localRequestFailed("Enter a question or attach an image.")
        }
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
        let consent = HarnessCommandConsent(store: permissionStore, context: owner, authority: permissionStore?.executionLease)
        let traceConnection: @Sendable (ModelConnection) -> Void = { [diagnostics, diagnosticContext] connection in
            diagnostics?.observe("harnessModelConnection", subsystem: .codex, context: diagnosticContext,
                              details: .init(modelConnection: connection))
        }
        let work = Task { [content, observedThread, activity, diagnostics, diagnosticContext] in
            let runner = CommandRunner()
            defer { hostRun?.revoke(); computerUseRun = nil; active = nil; state = .finished }
            var started = false
            var meter = HarnessTurnDiagnostics(diagnostics: diagnostics, context: diagnosticContext)
            do {
                if let bridge, let hostRun { try bridge.register(hostRun, policy: policy, conversationID: conversationID) }
                if let configuration {
                    let selected = try await configuration(model, effort)
                    try Task.checkCancellation()
                    model = selected.slug; effort = selected.effort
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
                // What every command can use without a card. A grant made mid-turn appears next turn, keeping one turn's instructions stable.
                let effective = permissionStore.map { commands.policy.applying($0.snapshot(conversationID: owner.conversationID)) } ?? commands.policy
                let instructionText = try AgentPrompts.instructions(workspace: commands.workspace, hostActions: AgentPrompts.hostActions,
                    granted: effective.grants + (effective.networkAllowed ? [.network] : [])) + "\n\n" + catalog.prompt
                var pending = transcript + [input.user]
                var userSaved = false
                var count = 0
                let user = JSONValue.object(["type": .string("userMessage"), "id": .string("user"),
                    "content": .array([.object(["type": .string("text"), "text": .string(prompt)])])])
                @MainActor func saveUser() {
                    guard !userSaved else { return }
                    if var row = CodexTimelineProjection.item(user, turnID: turn) {
                        row.scene = scene; row.additionalScenes = additionalScenes; row.attachments = attachments; row.skills = selectedSkills
                        timeline.append(row)
                    }
                    userSaved = true
                }
                while true {
                    try Task.checkCancellation()
                    guard thread == selected else { throw CodexAgentError.interrupted }
                    state = .streaming
                    meter.evidence.lastStage = .request
                    let body = try await HarnessTurnInput.body(history: pending, instructions: instructionText,
                        thread: selected, model: model, effort: effort, computerUse: bridge != nil && policy.enabled)
                    try Task.checkCancellation()
                    let stamp = meter.begin(history: pending, body: body)
                    meter.evidence.lastStage = .model
                    let stream = client.stream(body: body, onConnection: { stamp.record($0); traceConnection($0) })
                    var complete = false
                    defer { if !complete { stream.cancel() } }
                    if !started {
                        content?(.inputSent)
                        try Task.checkCancellation()
                        content?(.thread(selected)); observedThread?(selected); onWorking()
                        try Task.checkCancellation()
                        started = true; content?(.turnStarted(turn))
                        try Task.checkCancellation()
                        content?(.item(turnID: turn, value: user, completed: true))
                    }
                    var output = HarnessTurnOutput(turnID: turn)
                    for try await event in stream {
                        try Task.checkCancellation()
                        guard thread == selected else { throw CodexAgentError.interrupted }
                        meter.observe(event)
                        if case .finished = event {
                            try output.validateCompletion(previousCalls: callIDs)
                            complete = true
                            break
                        }
                        for update in try output.receive(event) {
                            try Task.checkCancellation()
                            content?(update)
                            if case .activity(let name) = update { activity?(name == "webSearch" ? "Searching the web" : name) }
                            if case .text(let delta) = update { try Task.checkCancellation(); meter.answered(); onDelta(delta) }
                        }
                    }
                    guard complete else { throw ModelError.streamEndedEarly }
                    meter.endCall(.completed)
                    if output.calls.isEmpty {
                        meter.evidence.lastStage = .answer
                        let answer = try output.finalAnswer()
                        await runner.shutdown()
                        if let bridge, let hostRun { try await bridge.end(hostRun) }
                        try Task.checkCancellation()
                        pending.append(contentsOf: output.raw)
                        transcript = pending; saveUser(); timeline.append(contentsOf: output.rows)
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
                    pending.append(contentsOf: output.raw)
                    callIDs.formUnion(output.calls.map(\.id))
                    saveUser(); timeline.append(contentsOf: output.rows)
                    var limitReached = false, replan = false
                    for call in output.calls {
                        if ComputerUseTools.names.contains(call.name) {
                            let refusal: String?
                            if consent.authority?.isValid == false { active?.cancel(); refusal = "Access changed" }
                            else if Task.isCancelled { refusal = "Interrupted by user" }
                            else if cleanupFailure != nil { refusal = "Previous cleanup could not be confirmed" }
                            else if replan { refusal = "Skipped after the access decision" }
                            else if count >= HarnessCommandTool.maximumCalls { limitReached = true; refusal = "Turn tool limit reached" }
                            else { count += 1; refusal = nil }
                            let result = await HarnessComputerUse.execute(call, bridge: bridge, context: owner,
                                diagnostic: diagnosticContext, refusal: refusal) { item in
                                    state = .runningTool
                                    content?(.item(turnID: turn, value: item, completed: false))
                                    content?(.activity("cua_repl_js"))
                                    activity?(ComputerUseTools.title(item["arguments"], reset: call.name.hasSuffix("reset")))
                                }
                            pending.append(result.response)
                            if let row = CodexTimelineProjection.item(result.item, turnID: turn) { timeline.append(row) }
                            content?(.item(turnID: turn, value: result.item, completed: true))
                            if !result.cleanupConfirmed { cleanupFailure = "Computer-use cleanup could not be confirmed. Restart Oko before running another request." }
                            continue
                        }
                        var prepared = try? commands.prepare(call)
                        let trace = HarnessCommandTrace(diagnostics, diagnosticContext)
                        let outcome: HarnessCommandOutput
                        if consent.authority?.isValid == false {
                            active?.cancel()
                            outcome = .notExecuted("access changed before execution", interrupted: true)
                        } else if Task.isCancelled {
                            outcome = .notExecuted("interrupted by user", interrupted: true)
                        } else if cleanupFailure != nil {
                            outcome = .notExecuted("previous command cleanup could not be confirmed")
                        } else if replan {
                            outcome = .notExecuted("skipped so you can replan after the access decision")
                        } else if count >= HarnessCommandTool.maximumCalls {
                            limitReached = true
                            outcome = .notExecuted("the 32-call limit for this turn was reached")
                        } else {
                            count += 1
                            do {
                                let command = try commands.prepare(call)
                                prepared = command
                                let request = try await consent.admit(command, trace: trace) { state = .waitingOnUser }
                                try Task.checkCancellation()
                                state = .runningTool
                                content?(.item(turnID: turn, value: commands.item(call: call, prepared: command, outcome: nil), completed: false))
                                content?(.activity("commandExecution")); activity?("Running a command")
                                // The runner observes cancellation again before spawning.
                                let result = await runner.run(request, onSpawn: trace.spawned)
                                outcome = .init(result: result, tokens: command.outputTokens,
                                    timeoutMS: command.timeoutMS, networkAllowed: request.policy.networkAllowed)
                                if result.processID != nil { trace.ended(result, durationMS: outcome.durationMS) }
                            } catch let error as HarnessCommandConsent.Failure {
                                replan = error.cause == .userDeclined
                                outcome = .notExecuted(error.message)
                            } catch is CancellationError {
                                active?.cancel()
                                outcome = .notExecuted(consent.authority?.isValid == false ? "access changed" : "request interrupted", interrupted: true)
                            } catch let error as HarnessCommandTool.Invalid {
                                outcome = .notExecuted(error.message)
                            } catch { outcome = .notExecuted("invalid command arguments") }
                        }
                        if !outcome.cleanupConfirmed {
                            cleanupFailure = "Previous command cleanup could not be confirmed. Restart Oko before running another request."
                        }
                        if outcome.processID == nil {
                            trace.emit("harnessCommandNotStarted", .init(outcome: outcome.status == "interrupted" ? .cancelled : .rejected, running: false))
                        }
                        pending.append(call.response(outcome.text))
                        let item = commands.item(call: call, prepared: prepared, outcome: outcome)
                        if let row = CodexTimelineProjection.item(item, turnID: turn) { timeline.append(row) }
                        content?(.item(turnID: turn, value: item, completed: true))
                    }
                    // Side effects survive a failed model continuation or Stop. Never replay commands.
                    transcript = pending
                    if consent.authority?.isValid == false { active?.cancel() }
                    if let cleanupFailure { throw CodexAgentError.localRequestFailed(cleanupFailure) }
                    try Task.checkCancellation()
                    if limitReached { throw CodexAgentError.localRequestFailed("The command limit for this turn was reached. Send another request to continue.") }
                }
            } catch {
                hostRun?.revoke()
                await runner.shutdown()
                if let bridge, let hostRun {
                    do { try await bridge.end(hostRun, reason: "stop") }
                    catch { cleanupFailure = "Computer-use cleanup could not be confirmed. Restart Oko before running another request." }
                }
                let stopped = cleanupFailure == nil && (Task.isCancelled || error is CancellationError)
                meter.summarize(stopped ? .cancelled : .failed, error: error)
                if started { content?(.turnEnded(id: turn, status: stopped ? "interrupted" : "failed")) }
                throw stopped ? CodexAgentError.interrupted : cleanupFailure.map(CodexAgentError.localRequestFailed) ?? Self.present(error)
            }
        }
        state = .streaming; active = work
        let answer = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        return (answer, selected)
    }

    func stop() { revokeComputerControl(); active?.cancel() }
    func shutdown() async {
        let work = active; revokeComputerControl(); work?.cancel(); _ = await work?.result
        await client.closeConnection()
    }
    func retirePermissions() async throws {
        await shutdown()
        if let cleanupFailure { throw CodexAgentError.localRequestFailed(cleanupFailure) }
    }

    private static func present(_ error: Error) -> CodexAgentError {
        if let error = error as? CodexAgentError { return error }
        if let error = error as? ChatGPTAuthError { return .localRequestFailed(error.localizedDescription) }
        let message: String
        switch error as? ModelError {
        case .authorizationNotConfigured: message = "OpenAI authorization for the harness is not configured."
        case .signInExpired: message = "ChatGPT authorization was rejected. Check Account settings."
        case .rateLimited(let retry): message = retry.map { "The model is rate limited. Retry after " + $0.formatted() + "." } ?? "The model is rate limited. Try again later."
        case .http(let status, _): message = "The model endpoint returned HTTP \(status)."
        case .failed(let code, _) where code == "subscription_sharing_usage_limit_exceeded":
            message = "ChatGPT plan usage reached a limit. Open Account settings to manage usage."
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
