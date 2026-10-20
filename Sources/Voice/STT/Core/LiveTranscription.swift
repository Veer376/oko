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
    case moonshine = "moonshine"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gemini: "Gemini Live · default"
        case .groq: "Groq Whisper · chunked"
        case .moonshine: "Moonshine Medium · local English"
        }
    }
}

enum LiveTranscriptEvent: Sendable, Equatable {
    case snapshot(LiveTranscriptSnapshot)
    case failure(TranscriptionError)
}

struct LiveTranscriptSnapshot: Sendable, Equatable {
    let text: String
    let provisional: Bool
    let revision: UInt64
}

enum LiveTranscriptionResult: Sendable, Equatable {
    case transcript(String)
    case noSpeech
}

/// Session-specific and strictly ordered. The provider owns transport.
protocol LiveTranscriptionChannel: Sendable {
    func sendPCM(_ bytes: Data) async throws
    func finish() async throws -> LiveTranscriptionResult
    func cancel() async
}

protocol LiveTranscriptionProvider: Sendable {
    var configurationIssue: TranscriptionError? { get }
    var presentation: LiveTranscriptionPresentation { get }
    func connect(
        sessionID: UUID,
        onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void
    ) async throws -> any LiveTranscriptionChannel
}

struct LiveTranscriptionPresentation: Sendable {
    let name: String
    var local = false
    var preparing: String { local ? "Loading \(name)…" : "Connecting to \(name)…" }
    var unexpectedFailure: TranscriptionError { local ? .localInference : .network }
    static let gemini = Self(name: "Gemini Live")
    static let moonshine = Self(name: "Moonshine", local: true)
}

extension LiveTranscriptionProvider {
    var presentation: LiveTranscriptionPresentation { .gemini }
}
