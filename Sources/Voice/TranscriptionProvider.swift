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

    var allowsFinalFallback: Bool {
        switch self {
        case .timeout, .empty, .network, .serviceUnavailable, .invalidResponse: true
        default: false
        }
    }

    var userMessage: String {
        switch self {
        case .notConfigured: "Transcription API key not configured."
        case .unauthorized: "Transcription authorization failed. Check your provider API key."
        case .rateLimited: "Live transcription paused — Groq rate limit."
        case .unsupportedAudio: "The audio was rejected by Groq."
        case .serviceUnavailable: "Transcription service is temporarily unavailable."
        case .network: "Transcription network error. Please retry."
        case .timeout: "Final transcription timed out. Please try again."
        case .invalidResponse: "Transcription provider returned an invalid response."
        case .empty: "No recognizable speech was returned."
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

/// Shared across requests and successive PTT sessions. Org limits can still be
/// stricter; HTTP 429 remains authoritative even if this local guard permits.
actor GroqRequestBudget {
    private var timestamps = [Date]()
    private let clock: @Sendable () -> Date

    init(clock: @escaping @Sendable () -> Date = Date.init) {
        self.clock = clock
    }

    func admit(_ purpose: TranscriptPurpose) throws {
        let now = clock()
        timestamps.removeAll { now.timeIntervalSince($0) >= 60 }
        // Reserve one slot for a final utterance, but never exceed 19 RPM.
        let limit = purpose == .preview ? 16 : 19
        guard timestamps.count < limit else {
            let wait = timestamps.first.map { max(1, 60 - now.timeIntervalSince($0)) } ?? 30
            throw TranscriptionError.rateLimited(retryAfter: wait)
        }
        timestamps.append(now)
    }
}

enum TranscriptPurpose: Sendable {
    case preview
    case final
}

protocol TranscriptionProvider: Sendable {
    var configurationIssue: TranscriptionError? { get }
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) async throws -> String
}

extension TranscriptionProvider {
    var configurationIssue: TranscriptionError? { nil }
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

struct GroqWhisperProvider: TranscriptionProvider {
    let apiKey: String?
    let transport: any TranscriptionHTTPTransport
    let budget: GroqRequestBudget
    var previewTimeout: TimeInterval = 10
    var model = "whisper-large-v3-turbo"
    var configurationIssue: TranscriptionError? {
        apiKey == nil || apiKey?.isEmpty == true ? .notConfigured : nil
    }

    init(
        apiKey: String? = DevelopmentCredentials.groqKey(),
        transport: any TranscriptionHTTPTransport = SessionHTTPTransport(),
        budget: GroqRequestBudget = GroqRequestBudget()
    ) {
        self.apiKey = apiKey
        self.transport = transport
        self.budget = budget
    }

    func transcribe(
        _ clip: AudioClip, purpose: TranscriptPurpose = .final, language: String? = nil
    ) async throws -> String {
        guard let key = apiKey, !key.isEmpty else { throw TranscriptionError.notConfigured }
        guard clip.isUsable, clip.wav.count <= 25_000_000 else { throw TranscriptionError.unsupportedAudio }
        try await budget.admit(purpose)
        let boundary = "Companion-" + UUID().uuidString
        var body = Data()
        body.addField("model", value: model, boundary: boundary)
        body.addField("response_format", value: "json", boundary: boundary)
        if let language { body.addField("language", value: language, boundary: boundary) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"recording.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(clip.wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = purpose == .preview ? previewTimeout : 30

        do {
            let (data, response) = try await transport.data(for: request)
            guard response.statusCode == 200 else {
                // Cloudflare bot blocking is a network/client issue, not an invalid key.
                if response.statusCode == 403,
                   let body = String(data: data.prefix(4_096), encoding: .utf8),
                   body.contains("Cloudflare") || body.contains("Error 1010") {
                    throw TranscriptionError.network
                }
                throw TranscriptionError.from(
                    status: response.statusCode,
                    retryAfter: response.value(forHTTPHeaderField: "Retry-After")
                )
            }
            struct Response: Decodable { let text: String }
            guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
                throw TranscriptionError.invalidResponse
            }
            let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw TranscriptionError.empty }
            return text
        } catch let error as TranscriptionError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .timedOut {
            throw TranscriptionError.timeout
        } catch {
            throw TranscriptionError.network
        }
    }
}

private extension Data {
    mutating func addField(_ name: String, value: String, boundary: String) {
        append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
    }
}

enum DevelopmentCredentials {
    /// Development-only env lookup; never copy a key into the app resources.
    /// A distributed build should use Keychain or a user-authenticated backend.
    static func groqKey() -> String? {
        key(named: "GROQ_API_KEY")
    }

    static func geminiKey() -> String? {
        key(named: "GEMINI_API_KEY")
            ?? key(named: "GOOGLE_API_KEY")
    }

    static func elevenLabsKey() -> String? {
        key(named: "ELEVENLABS_API_KEY")
    }

    static func elevenLabsVoiceID() -> String {
        // Public example voice (George); overridable without recompilation.
        key(named: "ELEVENLABS_VOICE_ID") ?? "JBFqnCBsd6RMkjVDRZzb"
    }

    private static func key(named name: String) -> String? {
        if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty {
            return value
        }
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".config/projects/.env")
        guard let contents = try? String(contentsOf: path, encoding: .utf8) else { return nil }
        return parseKey(named: name, contents: contents)
    }

    static func parseKey(named name: String, contents: String) -> String? {
        for line in contents.split(whereSeparator: \.isNewline) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            guard !clean.hasPrefix("#") else { continue }
            let normalized = clean.hasPrefix("export ") ? String(clean.dropFirst(7)) : clean
            let pieces = normalized.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pieces.count == 2,
                  pieces[0].trimmingCharacters(in: .whitespaces) == name else { continue }
            var value = String(pieces[1]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\""))
                || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value.removeFirst()
                value.removeLast()
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }
}
