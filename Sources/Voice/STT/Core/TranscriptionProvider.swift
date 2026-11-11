import Foundation

enum TranscriptionError: Error, Equatable, Sendable {
    case notConfigured
    case unauthorized
    case rateLimited(retryAfter: TimeInterval?)
    case unsupportedAudio
    case serviceUnavailable
    case network
    case timeout
    case invalidResponse
    case empty
    case localModelMissing, localModelLoad, localInference, localTimeout, localBacklog

    var userMessage: String {
        switch self {
        case .notConfigured: "Transcription API key not configured."
        case .unauthorized: "Transcription authorization failed. Check your provider API key."
        case .rateLimited: "Live transcription paused — Groq rate limit."
        case .unsupportedAudio: "The transcription provider rejected the audio."
        case .serviceUnavailable: "Transcription service is temporarily unavailable."
        case .network: "Transcription network error. Please retry."
        case .timeout: "Final transcription timed out. Please try again."
        case .invalidResponse: "Transcription provider returned an invalid response."
        case .empty: "No recognizable speech was returned."
        case .localModelMissing: "Local transcription engine is not installed. Run scripts/voice/setup-local-asr.sh."
        case .localModelLoad: "Local transcription model could not load. Check its installation."
        case .localInference: "Local transcription failed. Please repeat."
        case .localTimeout: "Local transcription timed out. Please retry."
        case .localBacklog: "Local transcription could not keep up with recording. Please repeat."
        }
    }

    var previewMessage: String {
        switch self {
        case .timeout: "Live transcript update delayed. Recording continues."
        case .network: "Live transcript temporarily unavailable. Recording continues."
        default: userMessage
        }
    }

    static func from(status: Int, retryAfter: String?) -> Self {
        switch status {
        case 401, 403: .unauthorized
        case 429:
            .rateLimited(retryAfter: retryAfter.flatMap(Double.init).map { min(max($0, 1), 3_600) })
        case 400, 413, 415, 422: .unsupportedAudio
        case 500...599: .serviceUnavailable
        default: .invalidResponse
        }
    }
}

enum TranscriptPurpose: Sendable {
    case preview
    case final
}

protocol TranscriptionProvider: Sendable {
    var configurationIssue: TranscriptionError? { get }
    /// Optional final clip floor, in the recorder's 16 kHz mono PCM frames.
    var minimumFinalAudioFrames: Int? { get }
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) async throws -> String
}

extension TranscriptionProvider {
    var configurationIssue: TranscriptionError? { nil }
    var minimumFinalAudioFrames: Int? { nil }
}

protocol TranscriptionHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct SessionHTTPTransport: TranscriptionHTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TranscriptionError.invalidResponse }
        return (data, http)
    }
}
