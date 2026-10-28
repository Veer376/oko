import Foundation
import MVCIslandCore

/// Pure projection of existing service state. Neither this value nor the
/// island can start speech, execute a turn or transfer a composer lease.
enum CompanionActivityProjection {
    static func snapshot(id: String, revision: UInt64, voice: VoiceDisplay, voiceRelevant: Bool,
                         agent: CodexAgentDisplay, speechPlaying: Bool, speechBusy: Bool,
                         preparingSubmission: Bool, preview: String, captureActive: Bool = false,
                         request: String = "", work: [IslandWorkActivity] = [], worked: String? = nil,
                         canNavigate: Bool = true, greeting: String = "Hi, how can I help you?",
                         speechFailure: String? = nil, speechNote: String? = nil, inputStatus: String? = nil,
                         permissionRequest: IslandPermissionRequest? = nil) -> IslandActivitySnapshot {
        let phase: AgentActivityPhase
        let title: String
        let detail: String
        var usesInvocationIdentity = false
        if [.preparing, .listening, .finalizing].contains(voice.phase) {
            phase = voice.phase == .preparing ? .preparing : voice.phase == .listening ? .listening : .transcribing
            usesInvocationIdentity = true
            title = voice.title; detail = voice.subtitle
        } else if preparingSubmission {
            usesInvocationIdentity = true
            phase = .preparing; title = "Preparing context"; detail = "Keeping this request bound to its original window"
        } else if agent.phase == .stopping {
            phase = .stopping; title = "Stopping"; detail = "Waiting for the current work to stop"
        } else if let permissionRequest {
            phase = .awaitingApproval; title = "Access needed"; detail = permissionRequest.title
        } else if agent.phase == .awaitingApproval {
            phase = .awaitingApproval; title = "Access needed"; detail = "Waiting for a resource permission decision"
        } else if speechPlaying {
            phase = .speaking; title = "Speaking"; detail = "The text response stays available in the conversation"
        } else if agent.phase == .connecting || agent.phase == .working {
            phase = agent.phase == .connecting ? .connecting : .working
            title = agent.phase == .connecting ? "Connecting" : "Working"
            detail = agent.activity ?? agent.sceneSummary ?? "Open the conversation to see progress"
        } else if speechBusy {
            phase = .preparingSpeech; title = "Preparing speech"; detail = "Audio has not started playing"
        } else if voiceRelevant && voice.phase == .failed {
            usesInvocationIdentity = true
            phase = .failed; title = "Voice unavailable"
            detail = [voice.warning, voice.failureCategory?.guidance].compactMap { $0 }.joined(separator: ". ")
        } else if agent.phase == .failed {
            phase = .failed; title = "Request failed"; detail = agent.error ?? "Open the conversation for details"
        } else if !agent.queuedQuestions.isEmpty {
            phase = .waiting; title = "Queue paused"; detail = "Resume or clear queued requests in the conversation"
        } else if agent.phase == .interrupted {
            phase = .interrupted; title = "Interrupted"; detail = "You can continue with a new request"
        } else if agent.phase == .completed {
            phase = .completed; title = "Conversation"; detail = ""
        } else { phase = .idle; title = "Ready"; detail = "" }
        let activityID: String
        if !usesInvocationIdentity, let identity = agent.submissionIdentity {
            switch identity.origin {
            case .composer: activityID = identity.id.uuidString
            case .voice(let invocation): activityID = invocation.uuidString
            }
        } else { activityID = id }
        return .init(id: activityID, revision: revision, phase: phase, title: title, detail: detail,
                     responsePreview: [.preparing, .listening, .transcribing].contains(phase) ? "" : preview,
                     inputLevel: voice.signalLevel, microphoneActive: voice.microphoneActive,
                     canStop: phase.isActive && phase != .waiting, queuedCount: agent.queuedQuestions.count,
                     diagnosticCaptureActive: captureActive, responseText: [.preparing, .listening, .transcribing].contains(phase) ? "" : preview,
                     request: usesInvocationIdentity ? voice.transcript : request, work: usesInvocationIdentity ? [] : work, worked: usesInvocationIdentity ? nil : worked, canNavigate: canNavigate, greeting: greeting,
                     speechFailure: usesInvocationIdentity ? nil : speechFailure, speechNote: usesInvocationIdentity ? nil : speechNote, inputStatus: inputStatus,
                     permissionRequest: usesInvocationIdentity ? nil : permissionRequest)
    }
}

@MainActor
final class CompanionIslandModel: IslandAgentEventSource {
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
                 permissionRequest: IslandPermissionRequest? = nil) -> IslandActivitySnapshot {
        revision &+= 1
        let next = CompanionActivityProjection.snapshot(id: id, revision: revision, voice: voice, voiceRelevant: voiceRelevant,
            agent: agent, speechPlaying: speechPlaying, speechBusy: speechBusy, preparingSubmission: preparingSubmission,
            preview: preview, captureActive: captureActive, request: request, work: work, worked: worked,
            canNavigate: canNavigate, greeting: greeting, speechFailure: speechFailure, speechNote: speechFailure == nil ? speechWarning : nil, inputStatus: inputStatus,
            permissionRequest: permissionRequest)
        let activityID = next.id
        if last?.id != activityID { sawWork = false; lastWarning = nil }
        if next.phase == .working || next.phase == .connecting { sawWork = true }
        continuation?.yield(.snapshotChanged(next))
        if let permission = next.permissionRequest, last?.permissionRequest?.id != permission.id {
            continuation?.yield(.notificationReceived(.init(id: "\(activityID):permission:\(permission.id)", interactionID: activityID,
                title: "Access needed", detail: permission.title, severity: .progress)))
        } else if next.phase == .failed, last?.phase != .failed || last?.id != activityID {
            post(next, suffix: "failed", severity: .failure)
        } else if next.phase == .completed, last?.phase != .completed, last?.id == activityID {
            if sawWork, !panelVisible, !automaticSpeech, agent.submissionIdentity?.origin == .composer {
                let title = preview.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: CharacterSet(charactersIn: "#* ")) ?? "Conversation"
                continuation?.yield(.notificationReceived(.init(id: "\(activityID):completed", interactionID: activityID,
                    title: title.isEmpty ? "Conversation" : title, detail: "Text answer", severity: .completion)))
            }
            sawWork = false
        }
        if let speechFailure, speechFailure != lastWarning {
            continuation?.yield(.notificationReceived(.init(id: "\(activityID):speech-warning", interactionID: activityID,
                title: "Couldn’t speak", detail: preview.isEmpty ? "Open conversation" : "Read answer", severity: .failure)))
        }
        lastWarning = speechFailure; last = next
        return next
    }
    private func post(_ snapshot: IslandActivitySnapshot, suffix: String, title: String? = nil, severity: IslandNotificationSeverity) {
        continuation?.yield(.notificationReceived(.init(id: "\(snapshot.id):\(suffix)", interactionID: snapshot.id,
            title: title ?? snapshot.title, detail: snapshot.detail, severity: severity)))
    }
}
