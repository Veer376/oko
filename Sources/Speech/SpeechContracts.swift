import Foundation

enum SpeechProviderChoice: String, CaseIterable, Identifiable, Sendable {
    case elevenLabs, chatterbox, kokoro, chatterboxNano
    var id: String { rawValue }
    var title: String {
        switch self {
        case .elevenLabs: "ElevenLabs"
        case .chatterbox: "Chatterbox 4-bit · experimental"
        case .kokoro: "Kokoro BF16 · experimental"
        case .chatterboxNano: "Chatterbox Nano CPU · experimental"
        }
    }
}

enum SpeechFailure: Error, Equatable {
    case notConfigured
    case connection
    case invalidAudio
    case playback
    case timedOut
    case backlog
    case localNotConfigured
    case localSynthesis
    case localSentenceTooLong

    var userMessage: String {
        switch self {
        case .notConfigured: "Speech is unavailable: configure ELEVENLABS_API_KEY."
        case .connection: "Speech service is unavailable. The text answer is still available."
        case .invalidAudio: "Speech service returned invalid audio. The text answer is still available."
        case .playback: "Audio output is unavailable. The text answer is still available."
        case .timedOut: "Speech timed out. The text answer is still available."
        case .localNotConfigured: "Local speech is unavailable. Check the selected provider's Python runtime and cached model."
        case .localSynthesis: "Local speech synthesis failed. The text answer is still available."
        case .localSentenceTooLong: "A sentence exceeds the selected speech model's capacity. Speech stopped without splitting it. The full text is available."
        case .backlog: "Speech could not keep up. The text answer is still available."
        }
    }
}

/// Ordered text-to-audio boundary shared by local inference and remote speech.
@MainActor
protocol SpeechTextSession: AnyObject {
    func setDiagnosticContext(_ context: DiagnosticContext?)
    /// Optional model preparation; sends no speech text and opens no audio device.
    func prepare() async throws
    func send(_ phrase: SpeechPhrase, flush: Bool) async throws
    /// Flush buffered text at an assistant-message boundary without ending the turn.
    func flushMessage() async throws
    func finish() async throws
    func cancel()
    /// Natural playback drain; distinct from an explicit interruption.
    func playbackFinished()
}

extension SpeechTextSession {
    func setDiagnosticContext(_ context: DiagnosticContext?) {}
    func send(_ text: String, flush: Bool) async throws {
        try await send(SpeechPhrase(text: text, boundary: .final), flush: flush)
    }
    func prepare() async throws {}
    func flushMessage() async throws {}
    func playbackFinished() { cancel() }
}

@MainActor
protocol SpeechStreamingProvider: AnyObject {
    var segmentationPolicy: SpeechSegmentationPolicy { get }
    var firstAudioTimeout: Double? { get }
    /// Explicit provider capability; ordinary bracketed markup is not a tag.
    var supportedTextTags: Set<String> { get }
    func connect(
        onAudio: @escaping @MainActor (Data) async -> Void,
        onFinished: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (SpeechFailure) -> Void
    ) async throws -> any SpeechTextSession
}

extension SpeechStreamingProvider {
    var segmentationPolicy: SpeechSegmentationPolicy { .adaptive }
    var firstAudioTimeout: Double? { 12 }
    var supportedTextTags: Set<String> { [] }
}

enum SpeechSegmentationPolicy: Equatable, Sendable { case adaptive, boundedClauses, sentences }

struct SpeechPhrase: Equatable, Sendable {
    enum Boundary: String, Sendable { case sentence, clause, forcedContinuation = "continuation", final }
    let text: String
    let boundary: Boundary
    var naturalBoundary: Bool { boundary != .forcedContinuation }
}

@MainActor
protocol SpeechAudioPlaying: AnyObject {
    func appendPCM(_ bytes: Data) async throws
    func finish() throws
    func stop()
    func setDiagnosticContext(_ context: DiagnosticContext?)
}
extension SpeechAudioPlaying { func setDiagnosticContext(_ context: DiagnosticContext?) {} }
