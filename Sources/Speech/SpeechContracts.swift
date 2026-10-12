import Foundation

enum SpeechFailure: Error, Equatable {
    case notConfigured
    case connection
    case invalidAudio
    case playback
    case timedOut
    case backlog

    var userMessage: String {
        switch self {
        case .notConfigured: "Speech is unavailable: configure ELEVENLABS_API_KEY."
        case .connection: "Speech service is unavailable. The text answer is still available."
        case .invalidAudio: "Speech service returned invalid audio. The text answer is still available."
        case .playback: "Audio output is unavailable. The text answer is still available."
        case .timedOut: "Speech timed out. The text answer is still available."
        case .backlog: "Speech could not keep up. The text answer is still available."
        }
    }
}

/// Provider-neutral: a Gemini implementation can synthesize each submitted
/// phrase independently, while ElevenLabs keeps one input-streaming socket.
@MainActor
protocol SpeechTextSession: AnyObject {
    func send(_ text: String, flush: Bool) async throws
    func finish() async throws
    func cancel()
}

@MainActor
protocol SpeechStreamingProvider: AnyObject {
    func connect(
        onAudio: @escaping @MainActor (Data) async -> Void,
        onFinished: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (SpeechFailure) -> Void
    ) async throws -> any SpeechTextSession
}

@MainActor
protocol SpeechAudioPlaying: AnyObject {
    func appendPCM(_ bytes: Data) async throws
    func finish() throws
    func stop()
    func setDiagnosticContext(_ context: DiagnosticContext?)
}
extension SpeechAudioPlaying { func setDiagnosticContext(_ context: DiagnosticContext?) {} }
