import Foundation

/// Keeps WebSocket details out of the speech UI and permits deterministic wire tests.
protocol GeminiSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func close() async
}

actor SystemGeminiSocket: GeminiSocket {
    private let socket: URLSessionWebSocketTask

    init(key: String) throws {
        var components = URLComponents(
            string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        )!
        components.queryItems = [URLQueryItem(name: "key", value: key)]
        guard let url = components.url else { throw TranscriptionError.notConfigured }
        // Development-only direct authentication. Never log the URL, whose
        // query contains the key. Distribution must use ephemeral auth tokens.
        socket = URLSession.shared.webSocketTask(with: url)
        socket.resume()
    }

    func send(_ text: String) async throws {
        try await socket.send(.string(text))
    }

    func receive() async throws -> Data {
        switch try await socket.receive() {
        case .data(let data): return data
        case .string(let text): return Data(text.utf8)
        @unknown default: throw TranscriptionError.invalidResponse
        }
    }

    func close() {
        socket.cancel(with: .normalClosure, reason: nil)
    }
}

enum GeminiWire {
    static let model = "gemini-3.5-transcribe-live"

    static func setup() -> String {
        #"{"setup":{"model":"models/gemini-3.5-transcribe-live","generationConfig":{"responseModalities":["TEXT"]},"inputAudioTranscription":{"languageCodes":[],"mode":"VERBATIM"},"realtimeInputConfig":{"automaticActivityDetection":{"disabled":true}}}}"#
    }

    static let activityStart = #"{"realtimeInput":{"activityStart":{}}}"#
    static let activityEnd = #"{"realtimeInput":{"activityEnd":{}}}"#

    static func audio(_ pcm: Data) -> String {
        #"{"realtimeInput":{"audio":{"data":"\#(pcm.base64EncodedString())","mimeType":"audio/pcm;rate=16000"}}}"#
    }

    struct Parsed: Equatable {
        var setupComplete = false
        var interim: String?
        var final: String?
        var turnComplete = false
        var goAway = false
        var error: String?
    }

    static func parse(_ data: Data) throws -> Parsed {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranscriptionError.invalidResponse
        }
        var parsed = Parsed()
        parsed.setupComplete = root["setupComplete"] != nil
        parsed.goAway = root["goAway"] != nil
        if let server = root["serverContent"] as? [String: Any] {
            parsed.interim = (server["interimInputTranscription"] as? [String: Any])?["text"] as? String
            parsed.final = (server["inputTranscription"] as? [String: Any])?["text"] as? String
            parsed.turnComplete = server["turnComplete"] as? Bool ?? false
        }
        parsed.error = (root["error"] as? [String: Any])?["message"] as? String
        return parsed
    }
}

struct GeminiLiveProvider: LiveTranscriptionProvider {
    let key: String?
    // Preserve Companion's existing 200 ms admission floor for this provider.
    var minimumFinalAudioFrames: Int? { AudioClip.minimumUsableFrames }
    var configurationIssue: TranscriptionError? {
        key == nil || key?.isEmpty == true ? .notConfigured : nil
    }

    init(key: String? = DevelopmentCredentials.geminiKey()) {
        self.key = key
    }

    func connect(
        sessionID: UUID,
        onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void
    ) async throws -> any LiveTranscriptionChannel {
        guard let key, !key.isEmpty else { throw TranscriptionError.notConfigured }
        let io = try SystemGeminiSocket(key: key)
        let channel = GeminiLiveChannel(socket: io, onEvent: onEvent)
        do {
            try await channel.connect()
            return channel
        } catch {
            await channel.cancel()
            throw error
        }
    }
}

/// Each instance belongs to exactly one press-to-talk session.
/// Socket reads, writes, terminal state and the transcript accumulator are
/// protected by actor isolation; cancellation terminates the transport.
actor GeminiLiveChannel: LiveTranscriptionChannel {
    private let socket: any GeminiSocket
    private let onEvent: @Sendable (LiveTranscriptEvent) -> Void
    private var receiver: Task<Void, Never>?
    private var connectWatchdog: Task<Void, Never>?
    private var finishWatchdog: Task<Void, Never>?
    private var finishWaiter: CheckedContinuation<String, Error>?
    private var pendingFinishResult: Result<String, Error>?
    private var settleTask: Task<Void, Never>?
    private var transcript = GeminiTranscriptAccumulator()
    private var revision: UInt64 = 0
    private var connected = false
    private var ending = false
    private var closed = false

    init(socket: any GeminiSocket, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) {
        self.socket = socket
        self.onEvent = onEvent
    }

    func connect() async throws {
        guard !closed, !connected else { throw TranscriptionError.invalidResponse }
        // Do not leave a key hold stalled forever on a socket that never handshakes.
        connectWatchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled else { return }
            await self?.timeoutConnection()
        }
        do {
            try await socket.send(GeminiWire.setup())
            var ready = false
            while !ready, !closed {
                let value = try GeminiWire.parse(await socket.receive())
                if value.error != nil || value.goAway { throw TranscriptionError.serviceUnavailable }
                ready = value.setupComplete
            }
            guard !closed else { throw TranscriptionError.timeout }
            connectWatchdog?.cancel()
            connected = true
            try await socket.send(GeminiWire.activityStart)
            receiver = Task { [weak self] in await self?.receiveLoop() }
        } catch {
            connectWatchdog?.cancel()
            await socket.close()
            throw error is TranscriptionError ? error : TranscriptionError.network
        }
    }

    private func timeoutConnection() async {
        guard !connected else { return }
        closed = true
        await socket.close()
    }

    func sendPCM(_ bytes: Data) async throws {
        guard connected, !closed, !ending else { throw TranscriptionError.network }
        guard !bytes.isEmpty else { return }
        try await socket.send(GeminiWire.audio(bytes))
    }

    func finish() async throws -> LiveTranscriptionResult {
        guard connected, !closed, !ending else { throw TranscriptionError.network }
        ending = true
        do { try await socket.send(GeminiWire.activityEnd) }
        catch { throw TranscriptionError.network }
        let text: String = try await withCheckedThrowingContinuation { continuation in
            if let result = pendingFinishResult {
                pendingFinishResult = nil
                continuation.resume(with: result)
                return
            }
            finishWaiter = continuation
            finishWatchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await self?.completeFinishOnTimeout()
            }
        }
        return .transcript(text)
    }

    private func completeFinishOnTimeout() async {
        guard finishWaiter != nil else { return }
        if !transcript.committed.isEmpty, transcript.interim.isEmpty {
            resolveFinish(.success(transcript.committed))
        } else {
            resolveFinish(.failure(TranscriptionError.timeout))
        }
        await socket.close()
        closed = true
    }

    private func resolveFinish(_ result: Result<String, Error>) {
        finishWatchdog?.cancel()
        guard let waiter = finishWaiter else {
            pendingFinishResult = result
            return
        }
        finishWaiter = nil
        waiter.resume(with: result)
    }

    private func receiveLoop() async {
        while !closed, !Task.isCancelled {
            do {
                let parsed = try GeminiWire.parse(await socket.receive())
                if parsed.goAway || parsed.error != nil {
                    fail(.serviceUnavailable)
                    break
                }
                if let text = parsed.interim, !text.isEmpty {
                    transcript.apply(.interim(text))
                    publishSnapshot()
                }
                if let text = parsed.final, !text.isEmpty {
                    transcript.apply(.final(text))
                    publishSnapshot()
                    if ending {
                        // Segment finality can precede turnComplete; wait briefly
                        // for another segment instead of forcing a 5-second delay.
                        settleTask?.cancel()
                        settleTask = Task { [weak self] in
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled else { return }
                            await self?.settleFinal()
                        }
                    }
                }
                if parsed.turnComplete, ending, !transcript.committed.isEmpty {
                    resolveFinish(.success(transcript.committed))
                }
            } catch {
                if !closed { fail(.network) }
                break
            }
        }
    }

    private func publishSnapshot() {
        revision += 1
        onEvent(.snapshot(.init(text: transcript.displayText,
            provisional: !transcript.interim.isEmpty, revision: revision)))
    }

    private func settleFinal() {
        guard ending, finishWaiter != nil, !transcript.committed.isEmpty else { return }
        resolveFinish(.success(transcript.committed))
    }

    private func fail(_ error: TranscriptionError) {
        guard !closed else { return }
        onEvent(.failure(error))
        resolveFinish(.failure(error))
        closed = true
        Task { await socket.close() }
    }

    func cancel() async {
        guard !closed else { return }
        closed = true
        connectWatchdog?.cancel()
        finishWatchdog?.cancel()
        receiver?.cancel()
        settleTask?.cancel()
        resolveFinish(.failure(CancellationError()))
        await socket.close()
    }
}
