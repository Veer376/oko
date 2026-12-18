import Foundation

/// The capture lifecycle exposed to shortcuts and presentation.
@MainActor
protocol VoiceInteractionHandling: AnyObject {
    var recordingID: UUID? { get }
    func setTrace(_ trace: InteractionTraceSession?)
    func press()
    func release()
    func cancel()
    /// Keeps the current recording going without the keys and ends it at the turn's end.
    /// Returns false when there is no recording to continue.
    func listenHandsFree(onTurnEnd: @escaping @MainActor (LiveTurnEnd) -> Void) -> Bool
    /// Keeps the microphone open while Oko answers and reports talking over the answer once its
    /// words show whose voice it is; `saying` is what Oko is saying. The next recording
    /// continues from that microphone, first words included.
    func standBy(saying: @escaping @MainActor () -> String, onHeard: @escaping @MainActor (TalkOver) -> Void)
    func standDown()
}

/// Talking heard over Oko's answer, judged by its words.
enum TalkOver: Equatable, Sendable {
    /// Someone other than Oko: the answer should give way.
    case person
    /// Oko's own voice getting past echo cancellation, with the words heard.
    case ownVoice(String)
}

extension VoiceInteractionHandling {
    func listenHandsFree(onTurnEnd: @escaping @MainActor (LiveTurnEnd) -> Void) -> Bool { false }
    func standBy(saying: @escaping @MainActor () -> String, onHeard: @escaping @MainActor (TalkOver) -> Void) {}
    func standDown() {}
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
    /// The text of all audio sent so far, while the recording goes on.
    func transcriptSoFar() async throws -> String
    func finish() async throws -> LiveTranscriptionResult
    func cancel() async
}

extension LiveTranscriptionChannel {
    func transcriptSoFar() async throws -> String { throw TranscriptionError.localInference }
}

protocol LiveTranscriptionProvider: Sendable {
    var configurationIssue: TranscriptionError? { get }
    /// Optional final clip floor, in the recorder's 16 kHz mono PCM frames.
    var minimumFinalAudioFrames: Int? { get }
    func connect(
        sessionID: UUID,
        onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void
    ) async throws -> any LiveTranscriptionChannel
}

extension LiveTranscriptionProvider {
    var minimumFinalAudioFrames: Int? { nil }
}

enum TranscriptionError: Error, Equatable, Sendable {
    case unsupportedAudio, localModelMissing, localModelLoad, localInference, localTimeout, localBacklog

    var userMessage: String {
        switch self {
        case .unsupportedAudio: "Transcription could not read the recording. Please try again."
        case .localModelMissing: "Voice models are unavailable. Open setup to enable voice."
        case .localModelLoad: "The local transcription model could not load. Open setup to check it."
        case .localInference: "Local transcription failed. Please repeat."
        case .localTimeout: "Local transcription timed out. Please retry."
        case .localBacklog: "Local transcription is busy and couldn’t buffer more audio."
        }
    }
}
