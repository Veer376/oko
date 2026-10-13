import Foundation

@MainActor
protocol CodexRunning: AnyObject {
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String)
    func stop()
    func forceStop()
    func shutdown() async
    func observeThread(_ handler: @escaping @MainActor (String) -> Void)
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void)
    func setDiagnosticContext(_ context: DiagnosticContext?)
}

extension CodexRunning {
    func forceStop() { stop() }
    func shutdown() async { stop() }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) {}
    func observeActivity(_ handler: @escaping @MainActor (String) -> Void) {}
    func setDiagnosticContext(_ context: DiagnosticContext?) {}
}

/// Native adapter; its actor client/transport live across ordinary turns.
@MainActor
final class CodexAppServer: CodexRunning {
    private let client: CodexClient
    private var threadObserver: (@MainActor (String) -> Void)?
    private var activityObserver: (@MainActor (String) -> Void)?
    private var activeRun: UUID?
    private var diagnosticContext: DiagnosticContext?
    init(settings: CodexRuntimeSettings = .standard, tools: [CodexDynamicTool] = [], diagnostics: DiagnosticStore? = .shared) {
        client = CodexClient(settings: settings, tools: tools, diagnostics: diagnostics)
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
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void = {}) async throws -> (text: String, threadID: String) {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CodexAgentError.invalidResponse }
        let runID = diagnosticContext?.runID ?? UUID()
        activeRun = runID
        defer { if activeRun == runID { activeRun = nil } }
        let thread = threadObserver, activity = activityObserver
        let result = try await client.run(prompt: prompt, threadID: threadID, scene: scene, workspace: workspace, runID: runID,
                                         diagnosticContext: diagnosticContext) { event in
            await MainActor.run {
                switch event {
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
                }
            }
        }
        return (result.0, result.1)
    }
    func stop() {
        guard let runID = activeRun else { return }
        Task { await client.interrupt(runID: runID) }
    }
    func forceStop() {
        guard let runID = activeRun else { return }
        Task { await client.forceInterrupt(runID: runID) }
    }
    func shutdown() async { await client.close() }
    func signIn() async throws -> URL { try await client.login() }
}

/// One selected conversation; a project picker can later select another record.
@MainActor
final class CodexAgentCoordinator {
    private struct Submission {
        let id: UUID
        let text: String
        let conversation: UUID
        let trace: InteractionTraceSession?
        let context: DiagnosticContext?
        let scene: SceneCaptureLease?
    }
    private var worker: (any CodexRunning)?
    private var task: Task<Void, Never>?
    private var retiring: Task<Void, Never>?
    private var generation = 0
    private var queued: [Submission] = []
    private var preparingScene: SceneCaptureLease?
    private var conversation: CodexConversation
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
    private let makeWorker: @MainActor () -> any CodexRunning
    private let defaults: UserDefaults
    private let settings: CodexRuntimeSettings
    private var dismissTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var recentDelta = ""
    private var currentTrace: InteractionTraceSession?
    private var firstTokenGeneration: Int?
    private(set) var currentDiagnosticContext: DiagnosticContext?
    private let diagnostics: DiagnosticStore?
    static let conversationKey = "companionCodexConversation.v1"

    init(defaults: UserDefaults = .standard, settings: CodexRuntimeSettings = .standard,
         makeWorker: (@MainActor () -> any CodexRunning)? = nil,
         onRawDelta: @escaping @MainActor (String) -> Void = { _ in },
         onCompleted: @escaping @MainActor (String) -> Void = { _ in },
         onFailed: @escaping @MainActor () -> Void = {}, onStarted: @escaping @MainActor () -> Void = {},
         diagnostics: DiagnosticStore? = nil, publish: @escaping @MainActor (CodexAgentDisplay) -> Void) {
        self.publish = publish; self.onRawDelta = onRawDelta; self.onCompleted = onCompleted
        self.onFailed = onFailed; self.onStarted = onStarted
        self.settings = settings; self.defaults = defaults
        self.diagnostics = diagnostics
        self.makeWorker = makeWorker ?? { CodexAppServer(settings: settings, diagnostics: diagnostics) }
        if let data = defaults.data(forKey: Self.conversationKey),
           let stored = try? JSONDecoder().decode(CodexConversation.self, from: data),
           stored.runtimeHome == settings.home.path, stored.workspace == settings.scratch.path {
            conversation = stored
        } else {
            conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
        }
    }

    func submit(_ prompt: String, trace: InteractionTraceSession? = nil, scene: SceneCaptureLease? = nil) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { scene?.discard(); return }
        let submissionID = UUID()
        var ctx = trace?.diagnosticContext ?? diagnostics?.context(conversation: conversation.id)
        ctx?.submissionID = submissionID
        ctx?.sceneID = scene?.id
        let submission = Submission(id: submissionID, text: text, conversation: conversation.id, trace: trace, context: ctx, scene: scene)
        if let ctx { diagnostics?.content(text, kind: .prompt, context: ctx) }
        diagnostics?.emit("submissionAccepted", subsystem: .codex, context: ctx,
                                    details: .init(outcome: .started, queueCount: queued.count))
        if task != nil || display.phase == .stopping || !queued.isEmpty {
            queued.append(submission)
            diagnostics?.emit("submissionQueued", subsystem: .codex, context: ctx, details: .init(queueCount: queued.count))
            publishQueue(); return
        }
        start(submission)
    }
    private func start(_ submission: Submission) {
        guard submission.conversation == conversation.id else { submission.scene?.discard(); return }
        preparingScene = submission.scene
        generation += 1
        let current = generation
        dismissTask?.cancel(); renderTask?.cancel(); renderTask = nil; recentDelta = ""; firstTokenGeneration = nil
        currentTrace = submission.trace
        var context = submission.context
        context?.submissionID = submission.id; context?.runID = UUID()
        currentDiagnosticContext = context
        submission.trace?.event(.codexSubmitted); submission.trace?.event(.codexConnecting)
        display = CodexAgentDisplay(phase: .connecting, question: submission.text, threadID: threadID,
                                   queuedQuestions: queued.map(\.text))
        let connection = worker ?? makeWorker(); worker = connection
        connection.setDiagnosticContext(context)
        diagnostics?.emit("runStarted", subsystem: .codex, context: context,
                                    details: .init(outcome: .started, queueCount: queued.count))
        connection.observeThread { [weak self] id in
            guard let self, generation == current else { return }
            conversation.threadID = id; persist(); display.threadID = id
        }
        connection.observeActivity { [weak self] name in
            guard let self, generation == current, display.phase == .working else { return }
            display.activity = name
        }
        onStarted()
        let priorCleanup = retiring
        task = Task { [weak self] in
            guard let self else { return }
            defer { submission.scene?.retainForHistory() }
            await priorCleanup?.value
            guard !Task.isCancelled, generation == current else { return }
            guard display.phase != .stopping else {
                task = nil; display.phase = .interrupted; return
            }
            retiring = nil
            do {
                let evidence = await submission.scene?.resolve()
                guard !Task.isCancelled, generation == current, display.phase != .stopping else { return }
                preparingScene = nil
                display.sceneSummary = evidence?.summary
                let result = try await connection.run(prompt: submission.text, threadID: threadID,
                    scene: evidence,
                    workspace: URL(fileURLWithPath: conversation.workspace),
                    onDelta: { [weak self] in self?.receive(delta: $0, generation: current, context: context) },
                    onWorking: { [weak self] in
                        guard let self, generation == current, display.phase == .connecting else { return }
                        submission.trace?.event(.codexWorking); display.phase = .working
                    })
                guard !Task.isCancelled, generation == current else {
                    diagnostics?.emit("runCallbackDiscarded", subsystem: .codex, context: context,
                                                details: .init(outcome: .discarded)); return
                }
                let wasStopping = display.phase == .stopping
                conversation.threadID = result.threadID; persist()
                flushDeltas(); display.answer = result.text; display.threadID = result.threadID
                display.phase = wasStopping ? .interrupted : .completed; task = nil
                display.activity = nil
                diagnostics?.emit("runCompleted", subsystem: .codex, context: context,
                                  details: .init(outcome: wasStopping ? .cancelled : .completed, queueCount: queued.count))
                if !wasStopping {
                    onCompleted(result.text)
                    submission.trace?.event(.codexCompleted); submission.trace?.event(.interactionCompleted)
                    if !queued.isEmpty { startNext(); return }
                }
                scheduleDismissal(after: 25, generation: current)
            } catch {
                guard !Task.isCancelled, generation == current else {
                    diagnostics?.emit("runFailureDiscarded", subsystem: .codex, context: context,
                                      details: .init(outcome: .discarded)); return
                }
                flushDeltas(); task = nil
                let stopped = display.phase == .stopping || (error as? CodexAgentError) == .interrupted
                display.phase = stopped ? .interrupted : .failed
                display.activity = nil
                display.error = stopped ? nil : ((error as? CodexAgentError)?.userMessage ?? CodexAgentError.launchFailed.userMessage)
                diagnostics?.emit("runEnded", subsystem: .codex, context: context,
                                  details: .init(outcome: stopped ? .cancelled : .failed, queueCount: queued.count))
                onFailed()
                if !stopped { submission.trace?.event(.interactionFailed, failure: (error as? CodexAgentError ?? .launchFailed).traceFailure) }
                scheduleDismissal(after: 20, generation: current)
            }
        }
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(conversation) { defaults.set(data, forKey: Self.conversationKey) }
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
        for item in queued { item.scene?.discard(); diagnostics?.emit("submissionDiscarded", subsystem: .codex, context: item.context, details: .init(outcome: .discarded)) }
        queued.removeAll(); publishQueue()
    }
    private func receive(delta: String, generation: Int, context: DiagnosticContext?) {
        guard self.generation == generation, display.phase == .working || display.phase == .connecting else {
            diagnostics?.emit("deltaDiscarded", subsystem: .codex, context: context, details: .init(outcome: .discarded, generation: generation)); return
        }
        onRawDelta(delta)
        if firstTokenGeneration != generation, !delta.isEmpty {
            firstTokenGeneration = generation; currentTrace?.event(.codexFirstToken)
        }
        recentDelta += delta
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
        guard task != nil else { return }
        currentTrace?.event(.codexInterrupted)
        if let scene = preparingScene {
            preparingScene = nil; scene.discard(); task?.cancel(); task = nil
            display.phase = .interrupted; onFailed()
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
    private func retireWorker() {
        preparingScene?.discard(); preparingScene = nil
        generation += 1; task?.cancel(); task = nil
        let old = worker, prior = retiring
        retiring = Task { await prior?.value; await old?.shutdown() }
        worker = nil
        for item in queued { item.scene?.discard(); diagnostics?.emit("submissionDiscarded", subsystem: .codex, context: item.context, details: .init(outcome: .discarded)) }
        queued.removeAll()
        diagnostics?.emit("runtimeRetired", subsystem: .codex, context: currentDiagnosticContext,
                          details: .init(outcome: .cancelled, queueCount: 0, generation: generation, running: false))
        renderTask?.cancel(); renderTask = nil; dismissTask?.cancel(); recentDelta = ""; currentTrace = nil
    }
    func newConversation() {
        retireWorker()
        conversation = .init(runtimeHome: settings.home.path, workspace: settings.scratch.path)
        persist(); display = CodexAgentDisplay()
    }
    func resetRuntime() { retireWorker(); display.phase = .interrupted; publishQueue() }
    func shutdown() async { resetRuntime(); await retiring?.value }
    func signIn() async throws -> URL {
        guard task == nil else { throw CodexAgentError.turnFailed("Stop Codex before signing in.") }
        let current = generation
        await retiring?.value
        guard generation == current else { throw CodexAgentError.interrupted }
        let connection = worker ?? makeWorker(); worker = connection
        guard let native = connection as? CodexAppServer else { throw CodexAgentError.launchFailed }
        let url = try await native.signIn()
        guard generation == current else { throw CodexAgentError.interrupted }
        return url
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
