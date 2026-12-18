import Foundation
import IslandCore

/// Pure projection of existing service state. Neither this value nor the
/// island can start speech, execute a turn or transfer a composer lease.
enum IslandActivityProjection {
    static func activityID(for identity: AgentSubmissionIdentity) -> String {
        switch identity.origin {
        case .composer: identity.id.uuidString
        case .voice(let invocation): invocation.uuidString
        case .hostEvent(let event): event.id.uuidString
        }
    }

    static func snapshot(id: String, revision: UInt64, voice: VoiceDisplay, voiceRelevant: Bool,
                         agent: AgentDisplay, speechPlaying: Bool, speechBusy: Bool,
                         preparingSubmission: Bool, preview: String, captureActive: Bool = false,
                         request: String = "", work: [IslandWorkActivity] = [], worked: String? = nil,
                         canNavigate: Bool = true, greeting: String = "Hi, how can I help you?",
                         speechFailure: String? = nil, speechNote: String? = nil, inputStatus: String? = nil,
                         requestPrompt: IslandInteractionRequest? = nil, requestID: String? = nil,
                         response: IslandResponse? = nil, conversationID: String? = nil,
                         messages: [IslandMessage] = [], requestReceipt: IslandMessage? = nil,
                         answerLine: String = "", stageActivity: IslandWorkActivity? = nil) -> IslandActivitySnapshot {
        let phase: AgentActivityPhase
        let title: String
        let detail: String
        var usesInvocationIdentity = false
        if [.preparing, .listening, .finalizing].contains(voice.phase) {
            phase = voice.phase == .finalizing ? .transcribing : voice.microphoneActive ? .listening : .preparingMicrophone
            usesInvocationIdentity = true
            title = voice.phase == .finalizing ? "" : voice.title
            detail = ""
        } else if preparingSubmission {
            usesInvocationIdentity = true
            phase = .preparing; title = ""; detail = ""
        } else if agent.phase == .stopping {
            phase = .stopping; title = "Stopping"; detail = ""
        } else if voiceRelevant && voice.phase == .failed {
            usesInvocationIdentity = true
            phase = .failed; title = "Voice unavailable"
            let parts = [voice.warning, voice.failureCategory?.guidance]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            detail = parts.enumerated().map { index, part in
                guard index < parts.count - 1 else { return part }
                return part.last.map { ".!?…".contains($0) } == true ? part : part + "."
            }.joined(separator: " ")
        } else if let requestPrompt, requestPrompt.blocking {
            phase = .awaitingInput; title = requestPrompt.title; detail = requestPrompt.detail
        } else if agent.phase == .awaitingInput {
            phase = .awaitingInput; title = "Input needed"; detail = ""
        } else if speechPlaying {
            phase = .speaking; title = "Speaking"; detail = ""
        } else if agent.phase == .connecting || agent.phase == .working {
            phase = agent.phase == .connecting ? .connecting : .working
            title = agent.phase == .connecting ? "Connecting" : "Working"
            detail = ""
        } else if speechBusy {
            phase = .preparingSpeech; title = ""; detail = ""
        } else if agent.phase == .failed {
            phase = .failed; title = "Request failed"; detail = agent.error ?? "Open the conversation for details"
        } else if !agent.queuedQuestions.isEmpty {
            phase = .waiting; title = "Queue paused"; detail = "Resume or clear queued requests in the conversation"
        } else if agent.phase == .interrupted {
            phase = .interrupted; title = "Interrupted"; detail = ""
        } else if agent.phase == .completed {
            phase = .completed; title = "Conversation"; detail = ""
        } else { phase = .idle; title = "Ready"; detail = "" }
        let activityID = usesInvocationIdentity ? id : agent.submissionIdentity.map(Self.activityID) ?? id
        let voiceDraft = [.preparing, .preparingMicrophone, .listening, .transcribing].contains(phase)
        return .init(id: activityID, revision: revision, phase: phase, title: title, detail: detail,
                     responsePreview: [.preparing, .preparingMicrophone, .listening, .transcribing].contains(phase) ? "" : preview,
                     inputLevel: voice.signalLevel, microphoneActive: voice.microphoneActive,
                     canStop: (phase.isActive && phase != .waiting) || agent.phase.isRunning || agent.phase == .stopping || speechBusy,
                     queuedCount: agent.queuedQuestions.count,
                     diagnosticCaptureActive: captureActive, responseText: [.preparing, .preparingMicrophone, .listening, .transcribing].contains(phase) ? "" : preview,
                     request: usesInvocationIdentity ? "" : request, work: usesInvocationIdentity ? [] : work, worked: usesInvocationIdentity ? nil : worked, canNavigate: canNavigate, greeting: greeting,
                     speechFailure: usesInvocationIdentity ? nil : speechFailure, speechNote: usesInvocationIdentity ? nil : speechNote, inputStatus: inputStatus,
                     requestPrompt: usesInvocationIdentity ? nil : requestPrompt,
                     requestID: usesInvocationIdentity ? activityID : requestID,
                     response: voiceDraft ? nil : response,
                     playbackActive: speechPlaying && !voiceDraft, elapsed: voice.elapsed,
                     conversationID: conversationID, messages: messages, requestReceipt: voiceDraft ? nil : requestReceipt,
                     answerLine: voiceDraft ? "" : answerLine,
                     stageActivity: voiceDraft ? nil : stageActivity)
    }
}

@MainActor
final class IslandActivitySource: IslandAgentEventSource {
    private var continuation: AsyncStream<IslandAgentEvent>.Continuation?
    private var revision: UInt64 = 0
    private var last: IslandActivitySnapshot?
    private var lastWarning: String?
    private var pendingLaunchGreeting: IslandNotification?
    func makeEvents() -> AsyncStream<IslandAgentEvent> {
        continuation?.finish()
        let (stream, next) = AsyncStream<IslandAgentEvent>.makeStream(bufferingPolicy: .bufferingNewest(32))
        continuation = next
        if let last {
            next.yield(.snapshotChanged(last))
            if let greeting = pendingLaunchGreeting, greeting.interactionID == last.id {
                pendingLaunchGreeting = nil
                next.yield(.notificationReceived(greeting))
            }
        }
        return stream
    }
    @discardableResult
    func publish(id: String, voice: VoiceDisplay, voiceRelevant: Bool, agent: AgentDisplay,
                 speechPlaying: Bool, speechBusy: Bool, preparingSubmission: Bool, preview: String,
                 captureActive: Bool, speechWarning: String?, speechFailure: String? = nil,
                 panelVisible: Bool = false, request: String = "", work: [IslandWorkActivity] = [], worked: String? = nil,
                 canNavigate: Bool = true, greeting: String = "Hi, how can I help you?", inputStatus: String? = nil, automaticSpeech: Bool = false,
                 requestPrompt: IslandInteractionRequest? = nil, requestID: String? = nil,
                 response: IslandResponse? = nil, conversationID: String? = nil,
                 messages: [IslandMessage] = [], requestReceipt: IslandMessage? = nil,
                 stageActivity: IslandWorkActivity? = nil) -> IslandActivitySnapshot {
        revision &+= 1
        let next = IslandActivityProjection.snapshot(id: id, revision: revision, voice: voice, voiceRelevant: voiceRelevant,
            agent: agent, speechPlaying: speechPlaying, speechBusy: speechBusy, preparingSubmission: preparingSubmission,
            preview: preview, captureActive: captureActive, request: request, work: work, worked: worked,
            canNavigate: canNavigate, greeting: greeting, speechFailure: speechFailure, speechNote: speechFailure == nil ? speechWarning : nil, inputStatus: inputStatus,
            requestPrompt: requestPrompt, requestID: requestID, response: response,
            conversationID: conversationID, messages: messages, requestReceipt: requestReceipt,
            // The open panel already shows the answer. A first line that can still grow is not shown.
            answerLine: panelVisible ? "" : IslandAnswerLine.lead(from: preview, complete: !agent.phase.isRunning),
            stageActivity: stageActivity)
        let activityID = next.id
        if last?.id != activityID { lastWarning = nil }
        continuation?.yield(.snapshotChanged(next))
        if let request = next.requestPrompt, last?.requestPrompt?.id != request.id {
            continuation?.yield(.notificationReceived(.init(id: "\(activityID):request:\(request.id)", interactionID: activityID,
                title: request.title, detail: request.detail, severity: .progress,
                indicator: .symbol(request.kind.symbol), requiresAttention: true, requestID: request.id)))
        } else if next.phase == .failed, last?.phase != .failed || last?.id != activityID {
            let symbol = voiceRelevant && voice.phase == .failed ? "mic.slash" : "exclamationmark.circle"
            continuation?.yield(.notificationReceived(.init(id: "\(activityID):failed", interactionID: activityID,
                title: next.title, detail: DiagnosticRedactor().redact(next.detail), severity: .failure, indicator: .symbol(symbol))))
        } else if next.phase == .interrupted, last?.phase != .interrupted, last?.id == activityID {
            continuation?.yield(.notificationReceived(.init(id: "\(activityID):interrupted", interactionID: activityID,
                title: "Interrupted", detail: "", severity: .progress, indicator: .symbol("stop.fill"))))
        }
        if let speechFailure, speechFailure != lastWarning {
            continuation?.yield(.notificationReceived(.init(id: "\(activityID):speech-warning", interactionID: activityID,
                title: "Couldn’t speak", detail: DiagnosticRedactor().redact(speechFailure), severity: .failure,
                indicator: .symbol("speaker.slash"))))
        }
        lastWarning = speechFailure; last = next
        return next
    }
    /// The outcome of a host action, said by the host and not by the agent. It is shown only
    /// while the notch still shows the interaction that asked for it.
    func announce(_ outcome: HostActionOutcome, for submission: AgentSubmissionIdentity) {
        let id = IslandActivityProjection.activityID(for: submission)
        guard let last, last.id == id, !last.isVoiceDraft, last.phase != .interrupted, last.phase != .stopping else { return }
        let words = outcome.kind.cue
        let title: String
        let indicator: IslandCueIndicator
        switch outcome.state {
        case .done:
            title = words.done
            if let app = outcome.application, !app.bundleID.isEmpty {
                indicator = .application(bundleID: app.bundleID, processID: app.processID, launchedAt: app.launchedAt)
            } else { indicator = .symbol(words.symbol) }
        case .unconfirmed:
            title = words.unconfirmed; indicator = .symbol("exclamationmark.triangle")
        case .failed:
            title = words.failed; indicator = .symbol("exclamationmark.circle")
        }
        let detail = outcome.state == .failed && !words.explainsFailure ? "" : outcome.message
        continuation?.yield(.notificationReceived(.init(id: "\(id):\(outcome.kind.rawValue):\(UUID().uuidString)", interactionID: id,
            title: title, detail: detail, severity: outcome.state == .failed ? .failure : .completion,
            indicator: indicator, warns: outcome.state == .unconfirmed)))
    }

    /// Acknowledges a satisfied `wait_for(...)` step immediately on the right wing with the
    /// solid cursor click detent + ripple before the next turn begins.
    func announceWaitMatched(_ spec: StageWaitSpec) {
        guard let last, !last.isVoiceDraft, last.phase != .interrupted, last.phase != .stopping else { return }
        let title: String = switch spec.event {
        case .click: "Clicked"
        case .key: "Pressed"
        case .appSwitch: "Switched"
        case .submit: "Submitted"
        }
        continuation?.yield(.notificationReceived(.init(
            id: "\(last.id):wait-matched:\(spec.id):\(UUID().uuidString)",
            interactionID: last.id,
            title: title,
            detail: spec.label ?? "",
            severity: .completion,
            indicator: .symbol("wait.matched")
        )))
    }

    /// An explicit Stop before agent submission has no terminal agent phase.
    /// Announce the real cancelled invocation without inventing a display state.
    func announceVoiceCancellation(_ invocationID: String) {
        guard let last, !last.microphoneActive, !last.isVoiceDraft else { return }
        continuation?.yield(.notificationReceived(.init(id: "\(invocationID):voice-cancelled", interactionID: last.id,
            title: "Interrupted", detail: "", severity: .progress, indicator: .symbol("stop.fill"))))
    }

    /// Emits a single quiet launch greeting while the eyes run their `wake` act.
    func announceLaunchGreeting() {
        guard let last, last.phase == .idle, !last.microphoneActive, !last.isVoiceDraft else { return }
        let notification = IslandNotification(
            id: "\(last.id):launch-greeting",
            interactionID: last.id,
            title: "Hi! 👋",
            detail: "",
            severity: .progress,
            indicator: .wake,
            duration: .milliseconds(2800)
        )
        if let continuation {
            continuation.yield(.notificationReceived(notification))
        } else {
            pendingLaunchGreeting = notification
        }
    }
}

private extension HostActionKind {
    /// The notch's words for this kind's outcomes. A failure's reason is shown only where it
    /// helps: a failed insert keeps its draft in the chat with Copy instead. `symbol` stands in
    /// for a success that reached no app.
    var cue: (done: String, unconfirmed: String, failed: String, explainsFailure: Bool, symbol: String) {
        switch self {
        case .insertHere: ("Inserted", "Check insertion", "Couldn’t insert", false, "arrow.down.to.line")
        case .open: ("Opened", "Check what opened", "Couldn’t open", true, "arrow.down.to.line")
        case .copy: ("Copied", "Check the clipboard", "Couldn’t copy", true, "doc.on.clipboard")
        case .pointCursor: ("Pointed", "Check pointer", "Couldn’t point", true, "cursorarrow")
        case .click: ("Clicked", "Check click", "Couldn’t click", true, "cursorarrow.click")
        case .typeText: ("Typed", "Check text", "Couldn’t type", true, "keyboard")
        case .pressKey: ("Pressed key", "Check shortcut", "Couldn’t press key", true, "command")
        case .remember: ("Remembered", "Check memory", "Couldn’t remember", true, "bookmark")
        case .forget: ("Forgot", "Check memory", "Couldn’t forget", true, "bookmark.slash")
        }
    }
}
