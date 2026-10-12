import Foundation

/// The floating card shows exactly one current payload. New voice requests
/// supersede stale Codex answers; errors replace the previous content.
enum CompanionContentSelector {
    static func select(
        voice: VoiceDisplay,
        agent: CodexAgentDisplay
    ) -> CompanionContentSnapshot? {
        if voice.phase == .failed {
            return .init(
                kind: .error,
                text: voice.warning ?? "Microphone access is unavailable.",
                subtitle: voice.failureCategory?.guidance ?? "Please try again")
        }
        switch voice.phase {
        case .preparing, .listening, .finalizing:
            return .init(
                kind: .transcription,
                text: voice.transcript.isEmpty ? "Your speech will appear here…" : voice.transcript,
                subtitle: voice.warning ?? (voice.provisional ? "Live · may change" :
                    (voice.phase == .finalizing ? "Finishing transcription…" : voice.subtitle)))
        case .ready, .idle, .demo, .failed:
            break
        }
        if agent.phase == .failed {
            return .init(
                kind: .error,
                text: agent.error ?? "The agent could not complete your request.",
                subtitle: "Try again or check the Companion menu")
        }
        if agent.isVisible {
            return .init(
                kind: .response,
                text: agent.answer.isEmpty ? "Waiting for the agent…" : agent.answer,
                subtitle: agent.phase == .stopping ? "Stopping…" : agent.phase == .connecting || agent.phase == .working
                    ? "Generating…" : agent.phase == .interrupted ? "Interrupted" : "Ready")
        }
        if voice.phase == .ready {
            return .init(
                kind: .transcription,
                text: voice.transcript.isEmpty ? "No transcript was returned." : voice.transcript,
                subtitle: "Final transcription")
        }
        return nil
    }
}
