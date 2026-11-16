import Foundation

/// CodexRunning's synchronous observers and Stop live on the main actor. Keep
/// turn ownership there too; image reads, request encoding and networking do not.
@MainActor
final class OkoAgentRuntime: CodexRunning {
    enum State {
        case idle, streaming, finished
        // Reserved for later steps; this runtime never dispatches a tool.
        case runningTool, waitingOnUser
    }
    private(set) var state: State = .idle
    private let client: ModelClient
    private(set) var model: String
    private var effort: String?
    private let configuration: (@Sendable () async throws -> ChatGPTModelSelection)?
    private var conversationID = UUID()
    private var thread: String { "oko-" + conversationID.uuidString.lowercased() }
    private var transcript: [CodexJSON] = []
    private var timeline: [CodexTimelineItem] = []
    private var active: Task<String, Error>?
    private var content: (@MainActor (CodexClientEvent) -> Void)?
    private var observedThread: (@MainActor (String) -> Void)?

    init(client: ModelClient, model: String, effort: String,
         configuration: (@Sendable () async throws -> ChatGPTModelSelection)? = nil) {
        self.client = client; self.model = model; self.effort = effort
        self.configuration = configuration
    }

    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { content = handler }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { observedThread = handler }
    func listSkills(workspace: URL) async throws -> [CodexSkill] { [] }
    func listModels(refresh: Bool) async throws -> [CodexModel] {
        throw CodexAgentError.localRequestFailed("The development harness uses its launch model; model selection is unavailable.")
    }

    func prepare(conversation: CodexConversation) async throws -> String? {
        try Task.checkCancellation()
        if conversation.id != conversationID {
            guard active == nil, conversation.threadID == nil else { throw unavailableHistory }
            conversationID = conversation.id; transcript = []; timeline = []; state = .idle
        }
        guard conversation.threadID == nil || conversation.threadID == thread else { throw unavailableHistory }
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
                      workspace: workspace, instructions: .init(), onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: attachments, skills: [],
                      workspace: workspace, instructions: .init(), onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], skills: [CodexSkill],
             workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, additionalScenes: [], attachments: attachments, skills: skills,
                      workspace: workspace, instructions: .init(), onDelta: onDelta, onWorking: onWorking)
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence],
             attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL, instructions: ResponseStyleContext,
             onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try Task.checkCancellation()
        guard active == nil else { throw CodexAgentError.localRequestFailed("A turn is already active.") }
        guard threadID == nil || threadID == thread else { throw unavailableHistory }
        guard skills.isEmpty else { throw CodexAgentError.localRequestFailed("Remove the skill to send a turn without tools.") }
        let scenes = [scene].compactMap { $0 } + additionalScenes
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !scenes.isEmpty || !attachments.isEmpty else {
            throw CodexAgentError.localRequestFailed("Enter a question or attach an image.")
        }
        let turn = UUID().uuidString, selected = thread
        let work = Task { [content, observedThread] in
            defer { active = nil; state = .finished }
            var started = false
            do {
                if let configuration {
                    let selected = try await configuration()
                    try Task.checkCancellation()
                    model = selected.slug; effort = selected.effort
                }
                let input = try await HarnessTurnInput.prepare(prompt: prompt, scenes: scenes, attachments: attachments,
                    style: instructions, thread: selected, history: transcript, model: model, effort: effort)
                try Task.checkCancellation()
                let stream = client.stream(body: input.body)
                var finished = false
                defer { if !finished { stream.cancel() } }
                content?(.inputSent)
                try Task.checkCancellation()
                content?(.thread(selected)); observedThread?(selected); onWorking()
                try Task.checkCancellation()
                started = true; content?(.turnStarted(turn))
                try Task.checkCancellation()
                let user = CodexJSON.object(["type": .string("userMessage"), "id": .string("user"),
                    "content": .array([.object(["type": .string("text"), "text": .string(prompt)])])])
                content?(.item(turnID: turn, value: user, completed: true))
                var output = HarnessTurnOutput(turnID: turn)
                for try await event in stream {
                    try Task.checkCancellation()
                    if case .finished = event {
                        let answer = try output.finalAnswer()
                        // Commit one complete turn. A late frame, cancellation or broken stream
                        // must not inject partial assistant items into the next model request.
                        transcript.append(input.user); transcript.append(contentsOf: output.raw)
                        if var row = CodexTimelineProjection.item(user, turnID: turn) {
                            row.scene = scene; row.additionalScenes = additionalScenes; row.attachments = attachments
                            timeline.append(row)
                        }
                        timeline.append(contentsOf: output.rows)
                        finished = true
                        content?(.turnEnded(id: turn, status: "completed"))
                        return answer
                    }
                    for update in try output.receive(event) {
                        try Task.checkCancellation()
                        content?(update)
                        if case .text(let delta) = update { try Task.checkCancellation(); onDelta(delta) }
                    }
                }
                throw ModelError.streamEndedEarly
            } catch {
                let stopped = Task.isCancelled || error is CancellationError
                if started { content?(.turnEnded(id: turn, status: stopped ? "interrupted" : "failed")) }
                throw stopped ? CodexAgentError.interrupted : Self.present(error)
            }
        }
        state = .streaming; active = work
        let answer = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        return (answer, selected)
    }

    func stop() { active?.cancel() }
    func shutdown() async { let work = active; work?.cancel(); _ = await work?.result }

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
