import Foundation

struct ParakeetTranscriber: LiveTranscriptionProvider {
    let runtime: ParakeetWorkerRuntime

    var minimumFinalAudioFrames: Int? { WAVEncoding.rate * 3 / 10 }
    var configurationIssue: TranscriptionError? { runtime.configurationIssue }

    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void)
        async throws -> any LiveTranscriptionChannel {
        try await runtime.acquire(session: sessionID)
        return ParakeetChannel(session: sessionID, runtime: runtime, onEvent: onEvent)
    }
}

/// Only the session owner can publish provisional text. A preview runs against
/// the latest cumulative audio (not disjoint chunks), so corrections replace
/// earlier wording; it never submits a partial result to the agent.
private actor ParakeetChannel: LiveTranscriptionChannel {
    private let session: UUID
    private let runtime: ParakeetWorkerRuntime
    private let onEvent: @Sendable (LiveTranscriptEvent) -> Void
    private var audio = Data()
    private var previewTask: Task<Void, Never>?
    private var lastPreviewBytes = 0
    private var revision: UInt64 = 0
    private var finished = false
    private var cancelled = false
    private var released = false

    init(session: UUID,
         runtime: ParakeetWorkerRuntime, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) {
        self.session = session
        self.runtime = runtime
        self.onEvent = onEvent
    }

    func sendPCM(_ bytes: Data) throws {
        guard !cancelled, !finished else { throw CancellationError() }
        guard bytes.count.isMultiple(of: 2) else {
            throw TranscriptionError.unsupportedAudio
        }
        audio.append(bytes)
        let minimum = WAVEncoding.rate * 2 * 2
        guard audio.count >= minimum, audio.count - lastPreviewBytes >= minimum,
              previewTask == nil else { return }
        lastPreviewBytes = audio.count
        let snapshot = audio
        previewTask = Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await runtime.transcribe(snapshot, session: session)
                await self.publishPreview(text)
            } catch { /* The final pass owns reporting inference errors. */ }
            await self.previewCompleted()
        }
    }

    private func publishPreview(_ text: String) {
        guard !finished, !cancelled, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        revision += 1
        onEvent(.snapshot(.init(text: text, provisional: true, revision: revision)))
    }

    private func previewCompleted() { previewTask = nil }

    func finish() async throws -> LiveTranscriptionResult {
        guard !finished, !cancelled else { throw CancellationError() }
        finished = true
        await previewTask?.value
        guard !cancelled, !Task.isCancelled else { throw CancellationError() }
        guard !audio.isEmpty else {
            await release(keepWarm: true)
            return .noSpeech
        }
        do {
            let text = try await runtime.transcribe(audio, session: session)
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
        previewTask?.cancel()
        await release(keepWarm: false)
    }

    private func release(keepWarm: Bool) async {
        guard !released else { return }
        released = true
        await runtime.release(session, keepWarm: keepWarm)
    }
}
