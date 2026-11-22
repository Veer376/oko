import Foundation

/// Routing only; SpeechCoordinator owns provider/player resources. Selection is
/// independent of panel size and follows the immutable accepted submission.
struct ConversationSpeechPolicy {
    enum Target: Equatable {
        case automatic(UUID)
        case manual(String)
    }
    private(set) var latestVoice: UUID?
    private(set) var target: Target?
    private var silencedVoice: UUID?

    mutating func voiceInvoked(_ id: UUID) { latestVoice = id; silencedVoice = nil; target = nil }
    func canStart(_ identity: AgentSubmissionIdentity, microphoneBlocked: Bool) -> Bool {
        guard !microphoneBlocked else { return false }
        switch identity.origin {
        case .voice(let id):
            return id == latestVoice && id != silencedVoice
        case .hostEvent(let event):
            return event.speakResponse && silencedVoice == nil
        case .composer:
            return false
        }
    }
    mutating func start(_ identity: AgentSubmissionIdentity) { target = .automatic(identity.id) }
    mutating func selectManual(_ message: String) { target = .manual(message) }
    func accepts(_ identity: AgentSubmissionIdentity) -> Bool { target == .automatic(identity.id) }
    mutating func end() { target = nil }
    /// Mute delayed start/steer callbacks without invalidating transcript handoff.
    mutating func silence() { silencedVoice = latestVoice; target = nil }
}
