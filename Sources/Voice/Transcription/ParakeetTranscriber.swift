import Foundation

struct ParakeetTranscriber: LiveTranscriptionProvider {
    let runtime: ParakeetWorkerRuntime

    var minimumFinalAudioFrames: Int? { WAVEncoding.rate * 3 / 10 }
    var configurationIssue: TranscriptionError? { runtime.configurationIssue }

    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void)
        async throws -> any LiveTranscriptionChannel {
        _ = onEvent
        try await runtime.acquire(session: sessionID)
        return ParakeetChannel(session: sessionID, runtime: runtime)
    }
}

/// Buffers all 16 kHz mono PCM for the active session and runs one full-recording
/// recognition pass on `finish()`, giving Parakeet complete audio context without
/// intermediate preview passes. Hands-free listening also asks for the text so far at
/// each pause; `finish()` reuses that text when no audio has arrived since.
private actor ParakeetChannel: LiveTranscriptionChannel {
    private let session: UUID
    private let runtime: ParakeetWorkerRuntime
    private var audio = Data()
    /// The latest text so far and how many audio bytes it covers.
    private var latest: (bytes: Int, text: String)?
    private var finished = false
    private var cancelled = false
    private var released = false

    init(session: UUID, runtime: ParakeetWorkerRuntime) {
        self.session = session
        self.runtime = runtime
    }

    func sendPCM(_ bytes: Data) throws {
        guard !cancelled, !finished else { throw CancellationError() }
        guard bytes.count.isMultiple(of: 2) else {
            throw TranscriptionError.unsupportedAudio
        }
        audio.append(bytes)
    }

    func transcriptSoFar() async throws -> String {
        guard !cancelled, !finished else { throw CancellationError() }
        if let latest, latest.bytes == audio.count { return latest.text }
        let heard = audio
        let text = try await runtime.transcribe(heard, session: session)
        guard !cancelled else { throw CancellationError() }
        if heard.count >= (latest?.bytes ?? 0) { latest = (heard.count, text) }
        return text
    }

    func finish() async throws -> LiveTranscriptionResult {
        guard !finished, !cancelled else { throw CancellationError() }
        finished = true
        guard !cancelled, !Task.isCancelled else { throw CancellationError() }
        guard !audio.isEmpty else {
            await release(keepWarm: true)
            return .noSpeech
        }
        do {
            let text: String
            if let latest, latest.bytes == audio.count { text = latest.text }
            else { text = try await runtime.transcribe(audio, session: session) }
            guard !cancelled, !Task.isCancelled else { throw CancellationError() }
            await release(keepWarm: true)
            guard !cancelled, !Task.isCancelled else { throw CancellationError() }
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? .noSpeech : .transcript(text)
        } catch {
            await release(keepWarm: false)
            throw error
        }
    }

    func cancel() async {
        cancelled = true
        audio.removeAll()
        await release(keepWarm: false)
    }

    private func release(keepWarm: Bool) async {
        guard !released else { return }
        released = true
        await runtime.release(session, keepWarm: keepWarm)
    }
}
