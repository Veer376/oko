// File: SpeechContracts.swift
// Shared protocols and value types for Oko's TTS synthesis and 24 kHz PCM playback pipeline,
// including beat-boundary observation hooks for stage synchronization.

import Foundation

enum SpeechFailure: Error, Equatable {
    case connection
    case invalidAudio
    case playback
    case timedOut
    case backlog
    case localNotConfigured
    case localSynthesis

    var userMessage: String {
        switch self {
        case .connection: "Speech synthesis is unavailable. The text answer is still available."
        case .invalidAudio: "Speech synthesis returned invalid audio. The text answer is still available."
        case .playback: "Audio output is unavailable. The text answer is still available."
        case .timedOut: "Speech timed out. The text answer is still available."
        case .backlog: "Speech could not keep up. The text answer is still available."
        case .localNotConfigured: "Local speech is unavailable. Open setup to check the voice models. The text answer is still available."
        case .localSynthesis: "On-device speech synthesis failed. The text answer is still available."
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
    var playbackGain: Float { get }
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
    var playbackGain: Float { 1.00 }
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
    /// Its voice falls silent, then keeps its place until `resume`.
    func hold()
    func resume()
    func setDiagnosticContext(_ context: DiagnosticContext?)
    /// Records where a `say()` beat starts in the 24 kHz audio timeline.
    func markBeatStart(_ beatIndex: Int, estimatedDuration: Double)
    /// Subscribes `StagePacer` to beat start and actual PCM duration updates.
    func observeBeats(
        onStarted: @escaping @MainActor (Int, Double) -> Void,
        onDurationUpdated: @escaping @MainActor (Int, Double) -> Void
    )
}
extension SpeechAudioPlaying {
    func setDiagnosticContext(_ context: DiagnosticContext?) {}
    func markBeatStart(_ beatIndex: Int, estimatedDuration: Double) {}
    func observeBeats(
        onStarted: @escaping @MainActor (Int, Double) -> Void,
        onDurationUpdated: @escaping @MainActor (Int, Double) -> Void
    ) {}
}
