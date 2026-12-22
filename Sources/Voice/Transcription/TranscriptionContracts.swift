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
    /// `onPause` is told each time the person falls quiet, before it is known whether they have
    /// finished. Returns false when there is no recording to continue.
    func listenHandsFree(onPause: @escaping @MainActor () -> Void,
                         onTurnEnd: @escaping @MainActor (LiveTurnEnd) -> Void) -> Bool
    /// Keeps the microphone open while Oko answers and reports what it hears over the answer;
    /// `oko` is Oko's own voice at that moment. The next recording continues from that
    /// microphone, words already spoken included.
    func standBy(oko: @escaping @MainActor () -> OkosVoice, onHeard: @escaping @MainActor (TalkOver) -> Void)
    func standDown()
}

extension VoiceInteractionHandling {
    func listenHandsFree(onPause: @escaping @MainActor () -> Void,
                         onTurnEnd: @escaping @MainActor (LiveTurnEnd) -> Void) -> Bool { false }
    func standBy(oko: @escaping @MainActor () -> OkosVoice, onHeard: @escaping @MainActor (TalkOver) -> Void) {}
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
    /// The words in a part of the audio sent so far, in seconds, while the recording goes on.
    func transcriptSoFar(in part: Range<TimeInterval>) async throws -> String
    /// The words of the whole recording, or of the part that is the person's request.
    func finish(_ part: Range<TimeInterval>?) async throws -> LiveTranscriptionResult
    func cancel() async
}

extension LiveTranscriptionChannel {
    func transcriptSoFar(in part: Range<TimeInterval>) async throws -> String { throw TranscriptionError.localInference }
    func finish() async throws -> LiveTranscriptionResult { try await finish(nil) }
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
