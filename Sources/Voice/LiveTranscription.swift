import Foundation

/// The app-level voice interaction contract does not expose the transport
/// (Groq multipart or Gemini WebSocket) to AppKit, shortcuts, or SwiftUI.
@MainActor
protocol VoiceInteractionHandling: AnyObject {
    var recordingID: UUID? { get }
    func setTrace(_ trace: InteractionTraceSession?)
    func press()
    func release()
    func cancel()
    func interruptForLimit()
}

enum VoiceProviderChoice: String, CaseIterable, Identifiable {
    case gemini = "gemini"
    case groq = "groq"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gemini: "Gemini Live · default"
        case .groq: "Groq Whisper · chunked"
        }
    }
}

enum LiveTranscriptEvent: Sendable, Equatable {
    case interim(String)
    case final(String)
    case failure(TranscriptionError)
}

/// Session-specific and strictly ordered. The provider owns transport.
protocol LiveTranscriptionChannel: Sendable {
    func sendPCM(_ bytes: Data) async throws
    func finish() async throws -> String
    func cancel() async
}

protocol LiveTranscriptionProvider: Sendable {
    var configurationIssue: TranscriptionError? { get }
    func connect(
        sessionID: UUID,
        onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void
    ) async throws -> any LiveTranscriptionChannel
}

/// Provider-specific response semantics are normalized here.
/// Interim hypotheses REPLACE one another; final utterance segments APPEND.
struct LiveTranscriptAccumulator {
    private(set) var committed = ""
    private(set) var interim = ""
    private(set) var finalRevision = 0

    var displayText: String {
        [committed, interim].filter { !$0.isEmpty }.joined(separator: " ")
    }

    mutating func apply(_ event: LiveTranscriptEvent) {
        switch event {
        case .interim(let text):
            interim = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .final(let text):
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            // A duplicate final packet is not a second utterance.
            if !committed.isEmpty, committed == value || committed.hasSuffix(" " + value) {
                interim = ""
                return
            }
            committed = [committed, value].filter { !$0.isEmpty }.joined(separator: " ")
            interim = ""
            finalRevision += 1
        case .failure:
            break
        }
    }
}
