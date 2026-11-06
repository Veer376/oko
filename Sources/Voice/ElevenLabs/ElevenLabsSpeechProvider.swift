import Foundation

enum ElevenLabsInboundEvent: Equatable {
    case audio(Data)
    case finished
}

/// Pure parsing seam for the provider's network envelope; it never exposes
/// raw server diagnostics, API keys, or user text in failures.
enum ElevenLabsFrameDecoder {
    static func decode(_ data: Data) throws -> [ElevenLabsInboundEvent] {
        guard data.count <= 600_000,
              let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SpeechFailure.invalidAudio
        }
        if fields["error"] != nil || fields["message"] != nil {
            throw SpeechFailure.connection
        }
        var events = [ElevenLabsInboundEvent]()
        if let base64 = fields["audio"] as? String, !base64.isEmpty {
            guard let pcm = Data(base64Encoded: base64), pcm.count <= 450_000 else {
                throw SpeechFailure.invalidAudio
            }
            events.append(.audio(pcm))
        }
        if (fields["is_final"] as? Bool) == true
            || (fields["isFinal"] as? Bool) == true {
            events.append(.finished)
        }
        return events
    }
}

struct ElevenLabsSpeechConfiguration {
    let apiKey: String
    let voiceID: String
    let modelID: String

    static func development() -> ElevenLabsSpeechConfiguration? {
        guard let key = DevelopmentCredentials.elevenLabsKey() else { return nil }
        return ElevenLabsSpeechConfiguration(
            apiKey: key,
            voiceID: DevelopmentCredentials.elevenLabsVoiceID(),
            modelID: "eleven_flash_v2_5"
        )
    }

    func request() throws -> URLRequest {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard !voiceID.isEmpty, voiceID.count <= 128,
              voiceID.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw SpeechFailure.notConfigured
        }
        var components = URLComponents()
        components.scheme = "wss"
        components.host = "api.elevenlabs.io"
        components.path = "/v1/text-to-speech/\(voiceID)/stream-input"
        components.queryItems = [
            URLQueryItem(name: "model_id", value: modelID),
            URLQueryItem(name: "output_format", value: "pcm_24000"),
            // Codex may take longer than a minute before its first sentence.
            // Allow the maximum documented idle window, while local turn
            // cancellation still closes the socket immediately.
            URLQueryItem(name: "inactivity_timeout", value: "180")
        ]
        guard let url = components.url else { throw SpeechFailure.notConfigured }
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.timeoutInterval = 12
        return request
    }
}

/// The remote socket belongs exclusively to one speech turn. No credential,
/// text, or decoded audio is logged or written to disk.
@MainActor
final class ElevenLabsSpeechProvider: SpeechStreamingProvider {
    var playbackGain: Float { SpeechPlaybackConfiguration.gain(for: .elevenLabs) }
    private let configuration: ElevenLabsSpeechConfiguration?

    init(configuration: ElevenLabsSpeechConfiguration? = .development()) {
        self.configuration = configuration
    }

    func connect(
        onAudio: @escaping @MainActor (Data) async -> Void,
        onFinished: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (SpeechFailure) -> Void
    ) async throws -> any SpeechTextSession {
        guard let configuration else { throw SpeechFailure.notConfigured }
        let socket = URLSession.shared.webSocketTask(with: try configuration.request())
        socket.maximumMessageSize = 600_000
        socket.resume()
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                // A single space opens the ElevenLabs text stream; an empty
                // string is reserved for end-of-input.
                let initMessage: [String: Any] = [
                    "text": " ",
                    "voice_settings": [
                        "stability": 0.5, "similarity_boost": 0.8,
                        "use_speaker_boost": false
                    ],
                    "generation_config": [
                        "chunk_length_schedule": [80, 120, 180, 260]
                    ]
                ]
                try await socket.send(.string(try Self.encode(initMessage)))
            } onCancel: {
                socket.cancel(with: .goingAway, reason: nil)
            }
            try Task.checkCancellation()
            let stream = ElevenLabsSpeechSession(
                socket: socket, onAudio: onAudio,
                onFinished: onFinished, onFailure: onFailure
            )
            stream.startReceiving()
            return stream
        } catch {
            socket.cancel(with: .goingAway, reason: nil)
            if error is CancellationError { throw error }
            throw SpeechFailure.connection
        }
    }

    nonisolated static func encode(_ fields: [String: Any]) throws -> String {
        guard JSONSerialization.isValidJSONObject(fields) else { throw SpeechFailure.connection }
        let data = try JSONSerialization.data(withJSONObject: fields)
        guard let text = String(data: data, encoding: .utf8) else { throw SpeechFailure.connection }
        return text
    }
}

@MainActor
final class ElevenLabsSpeechSession: SpeechTextSession {
    private let socket: URLSessionWebSocketTask
    private let onAudio: @MainActor (Data) async -> Void
    private let onFinished: @MainActor () -> Void
    private let onFailure: @MainActor (SpeechFailure) -> Void
    private var receiveTask: Task<Void, Never>?
    private var closed = false
    private var endSent = false

    init(
        socket: URLSessionWebSocketTask,
        onAudio: @escaping @MainActor (Data) async -> Void,
        onFinished: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (SpeechFailure) -> Void
    ) {
        self.socket = socket
        self.onAudio = onAudio
        self.onFinished = onFinished
        self.onFailure = onFailure
    }

    func startReceiving() {
        receiveTask = Task { [weak self] in
            guard let self else { return }
            do {
                while !Task.isCancelled && !closed {
                    let message = try await socket.receive()
                    guard !closed, !Task.isCancelled else { return }
                    switch message {
                    case .string(let text):
                        try await receiveJSON(Data(text.utf8))
                    case .data(let data):
                        try await receiveJSON(data)
                    @unknown default: throw SpeechFailure.invalidAudio
                    }
                }
            } catch {
                guard !closed, !Task.isCancelled else { return }
                fail(error as? SpeechFailure ?? .connection)
            }
        }
    }

    func send(_ phrase: SpeechPhrase, flush: Bool) async throws {
        let text = phrase.text
        guard !closed, !endSent else { throw SpeechFailure.connection }
        guard !text.isEmpty else { return }
        try await socket.send(.string(try ElevenLabsSpeechProvider.encode([
            "text": text.hasSuffix(" ") ? text : text + " ",
            "flush": flush
        ])))
        guard !closed, !Task.isCancelled else { throw CancellationError() }
    }

    func flushMessage() async throws {
        guard !closed, !endSent else { throw SpeechFailure.connection }
        // A space keeps the input stream open; an empty string would close it.
        try await socket.send(.string(try ElevenLabsSpeechProvider.encode(["text": " ", "flush": true])))
        guard !closed, !Task.isCancelled else { throw CancellationError() }
    }

    func finish() async throws {
        guard !closed, !endSent else { return }
        endSent = true
        // Empty input explicitly finalizes the stream; still drain output.
        try await socket.send(.string("{\"text\":\"\"}"))
    }

    private func receiveJSON(_ data: Data) async throws {
        for event in try ElevenLabsFrameDecoder.decode(data) {
            guard !closed, !Task.isCancelled else { return }
            switch event {
            case .audio(let pcm):
                await onAudio(pcm)
            case .finished:
                guard endSent else { throw SpeechFailure.connection }
                close()
                onFinished()
            }
        }
    }

    private func fail(_ reason: SpeechFailure) {
        guard !closed else { return }
        close()
        onFailure(reason)
    }

    private func close() {
        guard !closed else { return }
        closed = true
        receiveTask?.cancel()
        receiveTask = nil
        socket.cancel(with: .normalClosure, reason: nil)
    }

    func cancel() { close() }
}
