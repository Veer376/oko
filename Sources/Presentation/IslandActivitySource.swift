import Foundation
import IslandCore

/// Pure projection of existing service state. Neither this value nor the
/// island can start speech, execute a turn or transfer a composer lease.
enum IslandActivityProjection {
    static func activityID(for identity: CodexSubmissionIdentity) -> String {
        switch identity.origin {
        case .composer: identity.id.uuidString
        case .voice(let invocation): invocation.uuidString
        }
    }

    static func snapshot(id: String, revision: UInt64, voice: VoiceDisplay, voiceRelevant: Bool,
                         agent: CodexAgentDisplay, speechPlaying: Bool, speechBusy: Bool,
                         preparingSubmission: Bool, preview: String, captureActive: Bool = false,
                         request: String = "", work: [IslandWorkActivity] = [], worked: String? = nil,
                         canNavigate: Bool = true, greeting: String = "Hi, how can I help you?",
                         speechFailure: String? = nil, speechNote: String? = nil, inputStatus: String? = nil,
                         requestPrompt: IslandInteractionRequest? = nil, requestID: String? = nil,
                         response: IslandResponse? = nil, conversationID: String? = nil,
                         messages: [IslandMessage] = [], requestReceipt: IslandMessage? = nil) -> IslandActivitySnapshot {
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
            detail = [voice.warning, voice.failureCategory?.guidance].compactMap { $0 }.joined(separator: ". ")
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
                     conversationID: conversationID, messages: messages, requestReceipt: voiceDraft ? nil : requestReceipt)
    }
}

@MainActor
final class IslandActivitySource: IslandAgentEventSource {
    private var continuation: AsyncStream<IslandAgentEvent>.Continuation?
    private var revision: UInt64 = 0
    private var last: IslandActivitySnapshot?
    private var sawWork = false
    private var lastWarning: String?
    func makeEvents() -> AsyncStream<IslandAgentEvent> {
        continuation?.finish()
        let (stream, next) = AsyncStream<IslandAgentEvent>.makeStream(bufferingPolicy: .bufferingNewest(32))
        continuation = next
        if let last { next.yield(.snapshotChanged(last)) }
        return stream
    }
    @discardableResult
    func publish(id: String, voice: VoiceDisplay, voiceRelevant: Bool, agent: CodexAgentDisplay,
                 speechPlaying: Bool, speechBusy: Bool, preparingSubmission: Bool, preview: String,
                 captureActive: Bool, speechWarning: String?, speechFailure: String? = nil,
                 panelVisible: Bool = false, request: String = "", work: [IslandWorkActivity] = [], worked: String? = nil,
                 canNavigate: Bool = true, greeting: String = "Hi, how can I help you?", inputStatus: String? = nil, automaticSpeech: Bool = false,
                 requestPrompt: IslandInteractionRequest? = nil, requestID: String? = nil,
                 response: IslandResponse? = nil, conversationID: String? = nil,
                 messages: [IslandMessage] = [], requestReceipt: IslandMessage? = nil) -> IslandActivitySnapshot {
        revision &+= 1
        let next = IslandActivityProjection.snapshot(id: id, revision: revision, voice: voice, voiceRelevant: voiceRelevant,
            agent: agent, speechPlaying: speechPlaying, speechBusy: speechBusy, preparingSubmission: preparingSubmission,
            preview: preview, captureActive: captureActive, request: request, work: work, worked: worked,
            canNavigate: canNavigate, greeting: greeting, speechFailure: speechFailure, speechNote: speechFailure == nil ? speechWarning : nil, inputStatus: inputStatus,
            requestPrompt: requestPrompt, requestID: requestID, response: response,
            conversationID: conversationID, messages: messages, requestReceipt: requestReceipt)
        let activityID = next.id
        if last?.id != activityID { sawWork = false; lastWarning = nil }
        if next.phase == .working || next.phase == .connecting { sawWork = true }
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
        } else if next.phase == .completed, last?.phase != .completed, last?.id == activityID {
            if sawWork, !panelVisible, !automaticSpeech, agent.submissionIdentity?.origin == .composer,
               !preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let excerpt = preview.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: CharacterSet(charactersIn: "#* ")) ?? ""
                continuation?.yield(.notificationReceived(.init(id: "\(activityID):completed", interactionID: activityID,
                    title: "Answer ready", detail: excerpt, severity: .completion)))
            }
            sawWork = false
        }
        if let speechFailure, speechFailure != lastWarning {
            continuation?.yield(.notificationReceived(.init(id: "\(activityID):speech-warning", interactionID: activityID,
                title: "Couldn’t speak", detail: DiagnosticRedactor().redact(speechFailure), severity: .failure,
                indicator: .symbol("speaker.slash"))))
        }
        lastWarning = speechFailure; last = next
        return next
    }
    /// The outcome of an `insert_here` draft, said by the host and not by the agent.
    func announceInsert(_ status: InsertHereStatus, from notice: InsertHereHandler.Notice) {
        let id = IslandActivityProjection.activityID(for: notice.submission)
        guard let last, last.id == id, !last.isVoiceDraft, last.phase != .interrupted, last.phase != .stopping else { return }
        let title: String
        let indicator: IslandCueIndicator
        switch status.state {
        case .inserted:
            title = "Inserted"
            if let target = notice.target, !target.bundleID.isEmpty {
                indicator = .application(bundleID: target.bundleID, processID: target.processID, launchedAt: target.processLaunchedAt)
            } else { indicator = .symbol("arrow.down") }
        case .unconfirmed:
            title = "Check insertion"; indicator = .symbol("exclamationmark.triangle")
        case .failed:
            title = "Couldn’t insert"; indicator = .symbol("exclamationmark.circle")
        }
        continuation?.yield(.notificationReceived(.init(id: "\(id):insert:\(UUID().uuidString)", interactionID: id,
            title: title, detail: status.state == .failed ? "" : status.message, severity: status.state == .failed ? .failure : .completion,
            indicator: indicator, warns: status.state == .unconfirmed)))
    }

    /// An explicit Stop before agent submission has no terminal agent phase.
    /// Announce the real cancelled invocation without inventing a display state.
    func announceVoiceCancellation(_ invocationID: String) {
        guard let last, !last.microphoneActive, !last.isVoiceDraft else { return }
        continuation?.yield(.notificationReceived(.init(id: "\(invocationID):voice-cancelled", interactionID: last.id,
            title: "Interrupted", detail: "", severity: .progress, indicator: .symbol("stop.fill"))))
    }
}
