import Foundation

@MainActor
protocol AgentRunning: AnyObject {
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
               attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
               onDispatched: @escaping @MainActor () -> Void) async throws
    func prepare(conversation: AgentConversation) async throws -> String?
    func listSkills(workspace: URL) async throws -> [AgentSkill]
    func listModels(refresh: Bool) async throws -> [AgentModel]
    func observeContent(_ handler: @escaping @MainActor (AgentClientEvent) -> Void)
    func readHistory(threadID: String) async throws -> [AgentTimelineItem]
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

extension AgentRunning {
    func listModels(refresh: Bool) async throws -> [AgentModel] { throw AgentError.unexpectedRequest("model/list") }
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
               attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
               onDispatched: @escaping @MainActor () -> Void) async throws {
        throw AgentError.localRequestFailed("This runtime does not support steering.")
    }
    func prepare(conversation: AgentConversation) async throws -> String? { conversation.threadID }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        guard attachments.isEmpty else { throw AgentError.localRequestFailed("This agent does not support attachments.") }
        return try await run(prompt: prompt, threadID: threadID, scene: scene, workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        guard skills.isEmpty else { throw AgentError.localRequestFailed("This agent does not support skills.") }
        return try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: attachments, workspace: workspace,
                             onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        guard additionalScenes.isEmpty else { throw AgentError.localRequestFailed("This agent does not support multiple screenshots.") }
        return try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: attachments, skills: skills, workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func listSkills(workspace: URL) async throws -> [AgentSkill] { throw AgentError.unexpectedRequest("skills/list") }
    func observeContent(_ handler: @escaping @MainActor (AgentClientEvent) -> Void) {}
    func readHistory(threadID: String) async throws -> [AgentTimelineItem] { throw AgentError.unexpectedRequest("thread/read") }
    func forceStop() { stop() }
    func shutdown() async { stop() }
    func retirePermissions() async throws { await shutdown() }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) {}
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void) {}
    func setDiagnosticContext(_ context: DiagnosticContext?) {}
    func setComputerControlPolicy(_ policy: ComputerControlPolicy) {}
    func revokeComputerControl() {}
}

/// Owns the selected conversation, submission lifecycle, steering, timeline, and narration.
@MainActor
final class AgentCoordinator {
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
        let skills: [AgentSkill]
        let workspace: String
        let additionalScenes: [SceneCaptureLease]
        let identity: AgentSubmissionIdentity
        let acceptedAt: TimeInterval
        let controlPolicy: ComputerControlPolicy
    }
    private var worker: (any AgentRunning)?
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
    private var narration = AgentNarrationAccumulator()
    private var dispatchedSteers: Set<UUID> = []
    private var reportedSteers: Set<UUID> = []
    private var turnInputs: [UUID: Submission] = [:]
    private var steeringLeases: [UUID: [UUID: Submission]] = [:]
    var steeringPendingCount: Int { pendingSteers.count + (inFlightSteer.map { confirmedInputs.contains($0.id) ? 0 : 1 } ?? 0) }
    private var preparingScene: SceneCaptureLease?
    private var activeSubmission: Submission?
    private var executionObserver: (@MainActor (AgentExecutionEvent) -> Void)?
    func observeExecution(_ handler: @escaping @MainActor (AgentExecutionEvent) -> Void) { executionObserver = handler }
    private var timelineObserver: (@MainActor (AgentTimelineSnapshot) -> Void)?
    private(set) var timeline = AgentTimelineSnapshot() { didSet { scheduleTimelinePublish() } }
    private var timelineRenderTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var historyToken: UUID?
    private var historyLoaded = false
    private var conversation: AgentConversation
    private var records: [AgentChatRecord] = []
    private var savedTimelines: [UUID: AgentTimelineSnapshot] = [:]
    var conversationID: UUID { conversation.id }
    var workspace: String { conversation.workspace }
    var canNavigate: Bool { display.phase != .stopping && task == nil && queued.isEmpty && pendingSteers.isEmpty && steeringTask == nil }
    static let indexKey = "okoConversations.v2"
    var threadID: String? { conversation.threadID }
    private(set) var display = AgentDisplay() { didSet {
        publish(display)
        let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: display.phase)), queueCount: queued.count)
        diagnostics?.observe("agentState", subsystem: .agent, context: currentDiagnosticContext, details: details)
        if oldValue.phase != display.phase { diagnostics?.emit("agentPhase", subsystem: .agent, context: currentDiagnosticContext, details: details) }
    } }
    private let publish: @MainActor (AgentDisplay) -> Void
    private let onRawDelta: @MainActor (String) -> Void
    private let onCompleted: @MainActor (String) -> Void
    private let onFailed: @MainActor () -> Void
    private let onStarted: @MainActor () -> Void
    private let makeWorker: @MainActor (AgentRuntimeSettings) -> any AgentRunning
    private let harness: OkoAgentRuntime?
    var harnessModel: String? { harness?.model }
    private var historyStore: ConversationStore? { harness?.historyStore }
    private var diagnosticModel: String { harness != nil ? "oko-harness" : settings.diagnosticModel }
    /// Survives worker/conversation replacement so failed retirement stays fenced.
    private let computerUse: ComputerUseBridge?
    private let defaults: UserDefaults
    private let permissionStore: ResourcePermissionStore?
    private var permissionCleanupFailure: String?
    private var settings: AgentRuntimeSettings
    private var dismissTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var recentDelta = ""
    private var currentTrace: InteractionTraceSession?
    private let monotonicNow: @MainActor () -> TimeInterval
    private var dispatchedAt: [UUID: TimeInterval] = [:]
    private var firstTokenGeneration: Int?
    private(set) var currentDiagnosticContext: DiagnosticContext?
    private let diagnostics: DiagnosticStore?
    static let conversationKey = "okoConversation.v1"

    init(defaults: UserDefaults = .standard, settings: AgentRuntimeSettings = .standard,
         harness: OkoAgentRuntime? = nil,
         makeWorker: (@MainActor () -> any AgentRunning)? = nil,
         onRawDelta: @escaping @MainActor (String) -> Void = { _ in },
         onCompleted: @escaping @MainActor (String) -> Void = { _ in },
         onFailed: @escaping @MainActor () -> Void = {}, onStarted: @escaping @MainActor () -> Void = {},
         diagnostics: DiagnosticStore? = nil,
         computerUse: ComputerUseBridge? = nil,
         permissionStore: ResourcePermissionStore? = nil,
         monotonicNow: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         publish: @escaping @MainActor (AgentDisplay) -> Void) {
        self.publish = publish; self.onRawDelta = onRawDelta; self.onCompleted = onCompleted
        self.onFailed = onFailed; self.onStarted = onStarted
        self.settings = settings; self.defaults = defaults
        self.permissionStore = permissionStore
        self.diagnostics = diagnostics; self.monotonicNow = monotonicNow
        let resolvedHarness = harness ?? (makeWorker == nil ? OkoAgentRuntime.makeDefault(settings: settings, permissionStore: permissionStore, diagnostics: diagnostics) : nil)
        self.harness = resolvedHarness
        diagnostics?.emit("harnessRuntimeSelected", subsystem: .agent)
        let bridge = computerUse
        resolvedHarness?.setComputerUseBridge(bridge)
        self.computerUse = bridge
        self.makeWorker = { _ in
            if let resolvedHarness { return resolvedHarness }
            if let makeWorker { return makeWorker() }
            preconditionFailure("AgentCoordinator requires either a harness or a test worker.")
        }
        if resolvedHarness != nil {
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
            records = [.init(conversation: conversation)]
        } else if let data = defaults.data(forKey: Self.indexKey),
           let index = try? JSONDecoder().decode(AgentConversationIndex.self, from: data), index.version == 2,
           let selected = index.chats.first(where: { $0.conversation.id == index.selected && $0.conversation.runtimeHome == settings.home.path }) {
            conversation = selected.conversation
            records = index.chats.filter { $0.conversation.runtimeHome == settings.home.path }
        } else if let data = defaults.data(forKey: Self.conversationKey),
           let stored = try? JSONDecoder().decode(AgentConversation.self, from: data), stored.runtimeHome == settings.home.path {
            conversation = stored
            records = [.init(conversation: stored)]
        } else {
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
            records = [.init(conversation: conversation)]
        }
        if conversation.workspace != settings.scratch.path {
            conversation = records.filter { $0.conversation.workspace == settings.scratch.path }
                .max(by: { $0.updatedAt < $1.updatedAt })?.conversation
                ?? .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
        }
        if bridge != nil, !defaults.bool(forKey: "ComputerUse.nativeTools.v2") {
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
            defaults.set(true, forKey: "ComputerUse.nativeTools.v2")
        }
        refreshMetadata(); persist()
        if historyStore != nil {
            Task { [weak self] in await self?.refreshHistoryIndex() }
        }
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

    private func makeCurrentWorker() -> any AgentRunning {
        makeWorker(settings)
    }

    /// Eager metadata preparation is independent from recordings and turns.
    /// No display phase or transcript row changes until a real submission.
    func prepare() {
        guard task == nil, preparationTask == nil else { return }
        let connection = worker ?? makeCurrentWorker(); worker = connection
        let pending = prepareConnection(connection)
        Task { _ = try? await pending.value }
    }

    private func prepareConnection(_ connection: any AgentRunning) -> Task<Void, Error> {
        if let preparationTask { return preparationTask }
        let token = UUID(), selected = conversation, priorCleanup = retiring
        preparationToken = token
        let pending = Task { [weak self] in
            guard let self else { throw AgentError.interrupted }
            defer { if preparationToken == token { preparationTask = nil } }
            await priorCleanup?.value
            try Task.checkCancellation()
            if let permissionCleanupFailure { throw AgentError.localRequestFailed(permissionCleanupFailure) }
            guard preparationToken == token, conversation.id == selected.id else { throw AgentError.interrupted }
            if selected.workspace != settings.scratch.path { try validateWorkspace(selected.workspace) }
            let thread = try await connection.prepare(conversation: selected)
            try Task.checkCancellation()
            guard preparationToken == token, conversation.id == selected.id else { throw AgentError.interrupted }
            if let thread {
                conversation.threadID = thread; persist(); timeline.threadID = thread
            }
        }
        preparationTask = pending
        return pending
    }

    @discardableResult func submit(_ prompt: String, trace: InteractionTraceSession? = nil, scene: SceneCaptureLease? = nil,
                attachments: [AttachmentLease] = [], preview: SceneEvidence? = nil, skills: [AgentSkill] = [],
                additionalScenes: [SceneCaptureLease] = [], additionalPreviews: [SceneEvidence] = [],
                origin: AgentSubmissionOrigin = .composer, controlPolicy: ComputerControlPolicy = .init()) -> UUID? {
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
            scene: previewID == scene?.id ? preview : nil, additionalScenes: additionalPreviews, origin: origin, workspace: submission.workspace, skills: skills))
        if let index = records.firstIndex(where: { $0.conversation.id == conversation.id }) {
            if records[index].preview.isEmpty { records[index].preview = String((text.isEmpty ? "Attachments" : text).prefix(100)) }
            records[index].updatedAt = Date(); persist()
        }
        if let ctx { diagnostics?.content(text, kind: .prompt, context: ctx) }
        diagnostics?.emit("submissionAccepted", subsystem: .agent, context: ctx,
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
        cancelSteering()
        activeSubmission = submission
        confirmedInputs.removeAll(); appliedSteers.removeAll(); dispatchedSteers.removeAll()
        consumedSteers.removeAll(); reportedSteers.removeAll(); narration = AgentNarrationAccumulator()
        turnInputs = [submission.id: submission]
        diagnostics?.emit("queueWaitEnded", subsystem: .agent, context: submission.context,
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
        submission.trace?.event(.agentSubmitted); submission.trace?.event(.agentConnecting)
        display = AgentDisplay(phase: .connecting, question: submission.text, threadID: threadID,
                               queuedQuestions: queued.map(\.text), submissionIdentity: submission.identity,
                               currentInputID: submission.id)
        let connection = worker ?? makeCurrentWorker(); worker = connection
        connection.setDiagnosticContext(context)
        diagnostics?.emit("runStarted", subsystem: .agent, context: context,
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
                diagnostics?.emit("contextReady", subsystem: .agent, context: context,
                                  details: .init(agent: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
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
                        submission.trace?.event(.agentWorking); display.phase = .working
                    })
                externallyConsumed = true
                guard !Task.isCancelled, generation == current else {
                    diagnostics?.emit("runCallbackDiscarded", subsystem: .agent, context: context,
                                                details: .init(outcome: .discarded)); return
                }
                let wasStopping = display.phase == .stopping
                conversation.threadID = result.threadID; persist(); timeline.threadID = result.threadID
                completeSubmission(submission.id, result: result.text, interrupted: wasStopping)
                if historyStore != nil {
                    Task { [weak self] in await self?.refreshHistoryIndex() }
                }
                flushDeltas(); display.answer = result.text; display.threadID = result.threadID
                if firstTokenGeneration != current, !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    firstTokenGeneration = current
                    submission.trace?.event(.agentFirstToken)
                    diagnostics?.emit("firstCompactAnswerPublished", subsystem: .ui, context: context,
                                      details: .init(agent: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
                }
                display.phase = wasStopping ? .interrupted : .completed; task = nil
                for input in pendingSteers { preserveUnconfirmed(input) }; pendingSteers.removeAll()
                flushTimeline()
                display.activity = nil
                diagnostics?.emit("runCompleted", subsystem: .agent, context: context,
                                  details: .init(outcome: wasStopping ? .cancelled : .completed, queueCount: queued.count))
                if !wasStopping {
                    for message in narration.finish() { executionObserver?(.message(submission.identity, message)) }
                    executionObserver?(.completed(submission.identity,
                        narration.hasFinalMessage || !narration.allowsFinalFallback ? "" : result.text))
                    onCompleted(result.text)
                    submission.trace?.event(.agentCompleted); submission.trace?.event(.interactionCompleted)
                    if !queued.isEmpty { startNext(); return }
                } else { executionObserver?(.failed(submission.identity)) }
                scheduleDismissal(after: 25, generation: current)
            } catch {
                guard !Task.isCancelled, generation == current else {
                    diagnostics?.emit("runFailureDiscarded", subsystem: .agent, context: context,
                                      details: .init(outcome: .discarded)); return
                }
                flushDeltas(); task = nil
                for input in pendingSteers { preserveUnconfirmed(input) }; pendingSteers.removeAll()
                let stopped = display.phase == .stopping || (error as? AgentError) == .interrupted
                updateSubmission(submission.id, status: stopped ? "interrupted" : "failed")
                finishLiveItems(status: stopped ? "interrupted" : "failed", turnID: timeline.items.first { $0.id == submission.id.uuidString }?.turnID)
                var terminal = display
                terminal.phase = stopped ? .interrupted : .failed
                terminal.activity = nil
                let cause = error as? AgentError ?? .localRequestFailed("The request could not be completed. Try again.")
                terminal.error = stopped ? nil : cause.userMessage
                display = terminal
                endTurn(submissionID: submission.id, status: stopped ? "interrupted" : "failed")
                if !stopped {
                    timeline.items.append(.init(id: submission.id.uuidString + ":failure", turnID: timeline.items.first { $0.id == submission.id.uuidString }?.turnID, itemID: "failure", kind: .notice,
                        title: "Request failed", text: display.error ?? "", status: "failed", workspace: submission.workspace))
                }
                flushTimeline()
                diagnostics?.emit("runEnded", subsystem: .agent, context: context,
                                  details: .init(outcome: stopped ? .cancelled : .failed, queueCount: queued.count))
                executionObserver?(.failed(submission.identity))
                onFailed()
                if !stopped { submission.trace?.event(.interactionFailed, failure: cause.traceFailure) }
                scheduleDismissal(after: 20, generation: current)
            }
        }
    }
    func observeTimeline(_ handler: @escaping @MainActor (AgentTimelineSnapshot) -> Void) {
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
                              details: .init(agent: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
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
                let current = timeline.items
                let remoteKeys = Set(current.compactMap { row in row.turnID.map { AgentTimelineProjection.identity($0, row.itemID) } })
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
                          display.phase != .stopping, !Task.isCancelled else { throw AgentError.interrupted }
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
        diagnostics?.emit("turnSteered", subsystem: .agent, context: ctx,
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
    private func setDelivery(_ id: UUID, conversationID: UUID, state: AgentTimelineItem.Delivery?) {
        func update(_ items: inout [AgentTimelineItem]) {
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
    private func receiveContent(_ event: AgentClientEvent, submission: Submission) {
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
            if completed, value["type"].string == "hostTool", let outcome = HostActionOutcome(json: value["outcome"]) {
                executionObserver?(.hostOutcome(submission.identity, outcome))
            }
            if completed, let itemType = value["type"].string, itemType == "webSearch" || itemType == "commandExecution" {
                let text = Self.extractHTTPSURLsText(from: value)
                if !text.isEmpty {
                    executionObserver?(.mediaProvenance(submission.identity, text))
                }
            }
            guard var row = AgentTimelineProjection.item(value, turnID: turn, completed: completed) else { return }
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
                row.additionalScenes = timeline.items[index].additionalScenes; row.origin = input.identity.origin
                row.attachments = input.attachments.map(\.attachment); row.skills = input.skills
                timeline.items.removeAll { $0.id != row.id && $0.turnID == turn && $0.itemID == row.itemID }
                if let boundIndex = timeline.items.firstIndex(where: { $0.id == row.id }) {
                    timeline.items[boundIndex] = row
                }
            } else if let index = timeline.items.firstIndex(where: { $0.turnID == turn && $0.itemID == row.itemID }) {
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
        timeline.items.append(.init(id: AgentTimelineProjection.identity(turn, itemID), turnID: turn, itemID: itemID,
            kind: kind == "agentMessage" ? .assistant : kind == "plan" || kind == "reasoning" ? .commentary : .tool,
            title: kind == "agentMessage" ? AppBrand.displayName : kind, status: "inProgress", workspace: submission.workspace))
        return timeline.items.count - 1
    }

    private func receiveBlock(_ event: OkoBlockEvent, submission: Submission) {
        let turn = timeline.items.first { $0.id == submission.id.uuidString }?.turnID
        let refusal: OkoBlockDiagnostic.Disposition?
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
            details.okoBlock = .init(event.block, position: event.position, disposition: refusal ?? .forwarded)
            diagnostics?.emit("okoBlock", subsystem: .agent, context: currentDiagnosticContext, details: details)
            if let diagnosticContext = currentDiagnosticContext {
                diagnostics?.content(event.block.body, kind: .okoBlock, context: diagnosticContext)
            }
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
    private var persistedSummaries: [UUID: AgentChatSummary] = [:]

    func refreshHistoryIndex() async {
        guard let historyStore else { return }
        let summaries = await historyStore.listSummaries()
        let persistedRecords = await historyStore.listRecords(runtimeHome: settings.home.path)
        persistedSummaries = Dictionary(uniqueKeysWithValues: summaries.map { ($0.id, $0) })
        var merged = persistedRecords
        if !merged.contains(where: { $0.conversation.id == conversation.id }) {
            if let existing = records.first(where: { $0.conversation.id == conversation.id }) {
                merged.append(existing)
            } else {
                merged.append(.init(conversation: conversation))
            }
        }
        records = merged
        refreshMetadata()
        flushTimeline()
    }

    private func refreshMetadata() {
        timeline.conversationID = conversation.id; timeline.workspace = conversation.workspace
        timeline.chats = records.sorted { $0.updatedAt > $1.updatedAt }.map { record in
            if var summary = persistedSummaries[record.conversation.id] {
                if record.updatedAt > summary.updatedAt { summary.updatedAt = record.updatedAt }
                if summary.preview.isEmpty && !record.preview.isEmpty { summary.preview = record.preview }
                return summary
            }
            return record.summary
        }
        timeline.canNavigate = canNavigate
    }
    private func persist() {
        if let index = records.firstIndex(where: { $0.conversation.id == conversation.id }) { records[index].conversation = conversation }
        else { records.append(.init(conversation: conversation)) }
        if let historyStore {
            let selectedID = conversation.id
            Task { await historyStore.setSelectedConversationID(selectedID) }
            return
        }
        guard harness == nil else { return }
        let index = AgentConversationIndex(selected: conversation.id, chats: records)
        if let data = try? JSONEncoder().encode(index) { defaults.set(data, forKey: Self.indexKey) }
        if let data = try? JSONEncoder().encode(conversation) { defaults.set(data, forKey: Self.conversationKey) }
    }
    private func validateWorkspace(_ path: String) throws {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else {
            throw AgentError.localRequestFailed("Workspace is unavailable: " + path)
        }
    }
    @discardableResult func selectChat(_ id: UUID) -> Bool {
        guard canNavigate, id != conversation.id, let record = records.first(where: { $0.conversation.id == id }) else { return false }
        do { if record.conversation.workspace != settings.scratch.path { try validateWorkspace(record.conversation.workspace) } }
        catch { timeline.error = (error as? AgentError)?.userMessage; flushTimeline(); return false }
        let old = conversation
        if old.threadID == nil && timeline.items.isEmpty && historyStore != nil {
            records.removeAll { $0.conversation.id == old.id }
        } else {
            savedTimelines[old.id] = timeline
        }
        resetForIdleConversationSwitch(); conversation = record.conversation
        timeline = savedTimelines[id] ?? .init(); timeline.error = nil; timeline.threadID = conversation.threadID
        display = .init(); display.threadID = conversation.threadID
        historyLoaded = false; persist(); flushTimeline(); loadHistory(); return true
    }
    @discardableResult func deleteChat(_ id: UUID) async -> Bool {
        guard canNavigate else { return false }
        if let historyStore {
            try? await historyStore.delete(conversationID: id)
        }
        persistedSummaries.removeValue(forKey: id)
        savedTimelines.removeValue(forKey: id)
        records.removeAll { $0.conversation.id == id }
        if id == conversation.id {
            resetForIdleConversationSwitch()
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
            display = AgentDisplay(); timeline = AgentTimelineSnapshot(); historyLoaded = false
        }
        persist(); flushTimeline(); return true
    }
    func listSkills() async throws -> [AgentSkill] {
        let selected = conversation.id, current = generation
        await retiring?.value
        guard selected == conversation.id, generation == current else { throw AgentError.interrupted }
        let connection = worker ?? makeCurrentWorker(); worker = connection
        let skills = try await connection.listSkills(workspace: URL(fileURLWithPath: conversation.workspace))
        guard selected == conversation.id, generation == current else { throw AgentError.interrupted }
        return skills
    }
    private func publishQueue() {
        display.queuedQuestions = queued.map(\.text)
        diagnostics?.emit("queueChanged", subsystem: .agent, context: currentDiagnosticContext,
                                    details: .init(queueCount: queued.count))
    }
    private func startNext() {
        guard task == nil, !queued.isEmpty else { return }
        let next = queued.removeFirst()
        diagnostics?.emit("submissionDequeued", subsystem: .agent, context: next.context, details: .init(queueCount: queued.count))
        publishQueue(); start(next)
    }
    func resumeQueue() { startNext() }
    func clearQueue() {
        for item in queued { discard(item); updateSubmission(item.id, status: "cancelled"); diagnostics?.emit("submissionDiscarded", subsystem: .agent, context: item.context, details: .init(outcome: .discarded)) }
        queued.removeAll(); publishQueue(); flushTimeline()
    }
    private func receive(delta: String, generation: Int, context: DiagnosticContext?) {
        guard self.generation == generation, display.phase.isRunning else {
            diagnostics?.emit("deltaDiscarded", subsystem: .agent, context: context, details: .init(outcome: .discarded, generation: generation)); return
        }
        if !narration.hasStructuredMessages, let activeSubmission { executionObserver?(.delta(activeSubmission.identity, delta)) }
        onRawDelta(delta)
        let isFirst = firstTokenGeneration != generation && !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isFirst {
            firstTokenGeneration = generation; currentTrace?.event(.agentFirstToken)
        }
        recentDelta += delta
        if isFirst {
            flushDeltas()
            diagnostics?.emit("firstCompactAnswerPublished", subsystem: .ui, context: context,
                              details: .init(agent: .init(model: diagnosticModel, effort: settings.effort.diagnosticValue)))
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
        cancelSteering()
        worker?.revokeComputerControl()
        guard task != nil else { return }
        currentTrace?.event(.agentInterrupted)
        if preparingScene != nil || activeSubmission.map({ dispatchedAt[$0.id] == nil }) == true {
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
            diagnostics?.emit("forceStopRequested", subsystem: .agent, context: currentDiagnosticContext,
                              details: .init(queueCount: queued.count))
            worker?.forceStop()
        } else {
            diagnostics?.emit("stopRequested", subsystem: .agent, context: currentDiagnosticContext,
                              details: .init(queueCount: queued.count))
            display.phase = .stopping; worker?.stop()
        }
    }
    private func retireWorker(revokingPermissions: Bool = false) {
        harness?.stop(reason: revokingPermissions ? .accessRevoked : .newTurn)
        permissionStore?.interactions.cancelQuestions()
        permissionStore?.cancel()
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
        for item in queued { discard(item); updateSubmission(item.id, status: "cancelled"); diagnostics?.emit("submissionDiscarded", subsystem: .agent, context: item.context, details: .init(outcome: .discarded)) }
        queued.removeAll()
        diagnostics?.emit("runtimeRetired", subsystem: .agent, context: currentDiagnosticContext,
                          details: .init(outcome: .cancelled, queueCount: 0, generation: generation, running: false))
        renderTask?.cancel(); renderTask = nil; dismissTask?.cancel(); recentDelta = ""; currentTrace = nil
    }
    /// Switches conversations while idle without shutting down `OkoAgentRuntime` or closing its warm WebSocket.
    private func resetForIdleConversationSwitch() {
        guard harness != nil else {
            retireWorker()
            return
        }
        permissionStore?.interactions.cancelQuestions()
        permissionStore?.cancel()
        cancelSteering()
        preparingScene?.discard(); preparingScene = nil
        historyToken = nil; historyTask?.cancel(); historyTask = nil; timeline.isLoading = false
        preparationToken = UUID(); preparationTask?.cancel(); preparationTask = nil
        generation += 1
        renderTask?.cancel(); renderTask = nil; dismissTask?.cancel(); recentDelta = ""; currentTrace = nil
    }
    func newConversation() {
        guard canNavigate else { return }
        if historyStore == nil && harness != nil {
            records.removeAll()
        } else if conversation.threadID == nil && timeline.items.isEmpty && historyStore != nil {
            records.removeAll { $0.conversation.id == conversation.id }
        } else {
            savedTimelines[conversation.id] = timeline
        }
        let selectedWorkspace = settings.scratch.path
        resetForIdleConversationSwitch()
        conversation = .init(runtimeHome: settings.home.path, workspace: selectedWorkspace)
        persist(); display = AgentDisplay(); timeline = AgentTimelineSnapshot(); historyLoaded = false; flushTimeline()
    }
    /// Model selection changes the executor for the next turn, not chat identity.
    @discardableResult func selectModel(_ model: String, effort: AgentReasoningEffort) -> Bool {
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

    func listOpenAIModels(refresh: Bool = true) async throws -> [AgentModel] {
        let token = generation
        await retiring?.value
        try Task.checkCancellation()
        guard generation == token else { throw AgentError.interrupted }
        let connection = worker ?? makeCurrentWorker(); worker = connection
        let models = try await connection.listModels(refresh: refresh)
        try Task.checkCancellation()
        guard generation == token else { throw AgentError.interrupted }
        return models
    }
    func resetRuntime() { retireWorker(); display.phase = .interrupted; publishQueue(); flushTimeline() }
    func reconnectComputerUse() async throws -> String {
        guard canNavigate, let computerUse else { throw ComputerUseFailure.unavailable }
        retireWorker(); await retiring?.value
        return try await computerUse.reconnect()
    }
    func disconnectComputerUse() async throws { try await computerUse?.disconnect() }
    /// Retires any active turn and closes open model connections without permanently
    /// closing the shared computer-use bridge before future conversations.
    func resetForAccountChange() async {
        resetRuntime()
        await retiring?.value
        try? await computerUse?.disconnect()
    }
    func shutdown() async { resetRuntime(); await retiring?.value; try? await computerUse?.shutdown() }
    func dismiss() { guard task == nil, queued.isEmpty else { return }; display.phase = .idle }
    private func scheduleDismissal(after seconds: Double, generation: Int) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, self.generation == generation else { return }
            dismiss()
        }
    }

    private static func extractHTTPSURLsText(from value: JSONValue) -> String {
        var chunks: [String] = []
        func walk(_ node: JSONValue) {
            switch node {
            case .string(let s):
                if s.contains("https://") || s.contains("HTTPS://") { chunks.append(s) }
            case .array(let items):
                for item in items { walk(item) }
            case .object(let fields):
                for field in fields.values { walk(field) }
            default:
                break
            }
        }
        walk(value)
        return chunks.joined(separator: "\n")
    }
}
