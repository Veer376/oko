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

    mutating func voiceInvoked(_ id: UUID) { latestVoice = id; target = nil }
    func canStart(_ identity: CodexSubmissionIdentity, microphoneBlocked: Bool) -> Bool {
        guard !microphoneBlocked, case .voice(let id) = identity.origin else { return false }
        return id == latestVoice
    }
    mutating func start(_ identity: CodexSubmissionIdentity) { target = .automatic(identity.id) }
    mutating func selectManual(_ message: String) { target = .manual(message) }
    func accepts(_ identity: CodexSubmissionIdentity) -> Bool { target == .automatic(identity.id) }
    mutating func end() { target = nil }
}
