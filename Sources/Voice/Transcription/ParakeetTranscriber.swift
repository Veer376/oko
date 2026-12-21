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
    /// Readings run one at a time, in the order they were asked for.
    private var isReading = false
    private var readers = [CheckedContinuation<Void, Never>]()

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
        let text = try await read(heard)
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
            else { text = try await read(audio) }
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

    /// The words in `audio`. A worker that dies or gets stuck is replaced and asked once more:
    /// the recording is the only copy of what was said.
    private func read(_ audio: Data) async throws -> String {
        if isReading { await withCheckedContinuation { readers.append($0) } }
        isReading = true
        defer { if readers.isEmpty { isReading = false } else { readers.removeFirst().resume() } }
        try Task.checkCancellation()
        do {
            return try await runtime.transcribe(audio, session: session)
        } catch let error as TranscriptionError where error == .localInference || error == .localTimeout {
            guard !cancelled, !released else { throw CancellationError() }
            try await runtime.replaceWorker(for: session)
            return try await runtime.transcribe(audio, session: session)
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
