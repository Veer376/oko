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
}

enum VoiceProviderChoice: String, CaseIterable, Identifiable {
    case gemini = "gemini"
    case groq = "groq"
    case parakeet = "parakeet"
    case qwen06 = "qwen06"
    case qwen17 = "qwen17"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gemini: "Gemini Live · default"
        case .groq: "Groq Whisper · chunked"
        case .parakeet: "Parakeet Ultra · local, fast"
        case .qwen06: "Qwen3-ASR 0.6B · local"
        case .qwen17: "Qwen3-ASR 1.7B · local"
        }
    }
    var supportsVocabulary: Bool { self == .qwen06 || self == .qwen17 }
    var isLocal: Bool { self == .parakeet || supportsVocabulary }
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
    /// Optional final clip floor, in the recorder's 16 kHz mono PCM frames.
    var minimumFinalAudioFrames: Int? { get }
    func connect(
        sessionID: UUID,
        onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void
    ) async throws -> any LiveTranscriptionChannel
}

struct LiveTranscriptionPresentation: Sendable {
    let name: String
    var local = false
    var streaming = true
    var preparing: String { local ? "Loading \(name)…" : "Connecting to \(name)…" }
    var unexpectedFailure: TranscriptionError { local ? .localInference : .network }
    static let gemini = Self(name: "Gemini Live")
    static let parakeet = Self(name: "Parakeet Ultra", local: true)
    static let qwen = Self(name: "Qwen3-ASR", local: true)
}

extension LiveTranscriptionProvider {
    var presentation: LiveTranscriptionPresentation { .gemini }
    var minimumFinalAudioFrames: Int? { nil }
}
