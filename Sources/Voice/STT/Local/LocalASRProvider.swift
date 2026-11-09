import Foundation

/// Each recognition session owns its buffers and child process. Both engines
/// transcribe on release, not during the microphone capture.
struct LocalASRProvider: LiveTranscriptionProvider {
    let model: VoiceProviderChoice
    let vocabulary: String
    var live = false
    var warmRuntime: LocalASRWarmRuntime?

    var minimumFinalAudioFrames: Int? {
        // The pinned FluidAudio Parakeet path rejects less than 300 ms.
        model == .parakeet ? WAVEncoding.rate * 3 / 10 : nil
    }

    var presentation: LiveTranscriptionPresentation {
        .init(name: model == .parakeet ? "Parakeet Ultra" : "Qwen3-ASR",
              local: true, streaming: live)
    }

    var configurationIssue: TranscriptionError? {
        LocalASRPaths.installed(model, live: live) ? nil : .localModelMissing
    }

    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void)
        async throws -> any LiveTranscriptionChannel {
        guard model.isLocal else { throw TranscriptionError.notConfigured }
        guard LocalASRPaths.installed(model, live: live) else { throw TranscriptionError.localModelMissing }
        if live, let warmRuntime {
            try await warmRuntime.acquire(model, session: sessionID)
            return LocalASRLiveChannel(model: model,
                vocabulary: model.supportsVocabulary ? Self.terms(vocabulary) : [],
                session: sessionID, runtime: warmRuntime, onEvent: onEvent)
        }
        return LocalASRChannel(model: model, vocabulary: model.supportsVocabulary ? Self.terms(vocabulary) : [])
    }

    static func terms(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 80 && seen.insert($0.lowercased()).inserted }
            .prefix(40).map { $0 }
    }
}

enum LocalASRPaths {
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Companion/Transcription/LocalASR")
    static let python = root.appendingPathComponent(".venv/bin/python")
    static let qwenWorker = root.appendingPathComponent("qwen_transcribe.py")
    static let parakeetCLI = root.appendingPathComponent("bin/fluidaudiocli")
    static let parakeetWorker = root.appendingPathComponent("bin/CompanionParakeetWorker")

    static func installed(_ model: VoiceProviderChoice, live: Bool = false) -> Bool {
        let files = FileManager.default
        switch model {
        case .qwen06, .qwen17:
            return files.isExecutableFile(atPath: python.path) && files.fileExists(atPath: qwenWorker.path)
        case .parakeet:
            return files.isExecutableFile(atPath: (live ? parakeetWorker : parakeetCLI).path)
        case .gemini, .groq: return true
        }
    }
}

/// Only the session owner can publish provisional text. A preview runs against
/// the latest cumulative audio (not disjoint chunks), so corrections replace
/// earlier wording; it never submits a partial result to the agent.
private actor LocalASRLiveChannel: LiveTranscriptionChannel {
    private let model: VoiceProviderChoice
    private let vocabulary: [String]
    private let session: UUID
    private let runtime: LocalASRWarmRuntime
    private let onEvent: @Sendable (LiveTranscriptEvent) -> Void
    private var audio = Data()
    private var previewTask: Task<Void, Never>?
    private var lastPreviewBytes = 0
    private var revision: UInt64 = 0
    private var finished = false
    private var cancelled = false
    private var released = false

    init(model: VoiceProviderChoice, vocabulary: [String], session: UUID,
         runtime: LocalASRWarmRuntime, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) {
        self.model = model
        self.vocabulary = vocabulary
        self.session = session
        self.runtime = runtime
        self.onEvent = onEvent
    }

    func sendPCM(_ bytes: Data) throws {
        guard !cancelled, !finished else { throw CancellationError() }
        guard bytes.count.isMultiple(of: 2), audio.count + bytes.count <= 3_840_000 else {
            throw TranscriptionError.unsupportedAudio
        }
        audio.append(bytes)
        let minimum = 16_000 * 2 * 2
        guard audio.count >= minimum, audio.count - lastPreviewBytes >= minimum,
              previewTask == nil else { return }
        lastPreviewBytes = audio.count
        let snapshot = audio
        previewTask = Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await runtime.transcribe(snapshot, model: model,
                                                        session: session, vocabulary: vocabulary)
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
        guard !cancelled else { throw CancellationError() }
        guard !audio.isEmpty else {
            await release(keepWarm: true)
            return .noSpeech
        }
        do {
            let text = try await runtime.transcribe(audio, model: model,
                                                    session: session, vocabulary: vocabulary)
            guard !cancelled else { throw CancellationError() }
            await release(keepWarm: true)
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
        await release(keepWarm: finished)
    }

    private func release(keepWarm: Bool) async {
        guard !released else { return }
        released = true
        await runtime.release(session, keepWarm: keepWarm)
    }
}

private actor LocalASRChannel: LiveTranscriptionChannel {
    private let model: VoiceProviderChoice
    private let vocabulary: [String]
    private var audio = Data()
    private var process: Process?
    private var cancelled = false
    private var finished = false
    private var timedOut = false

    init(model: VoiceProviderChoice, vocabulary: [String]) {
        self.model = model
        self.vocabulary = vocabulary
    }

    func sendPCM(_ bytes: Data) throws {
        guard !cancelled, !finished else { throw CancellationError() }
        guard bytes.count.isMultiple(of: 2), audio.count + bytes.count <= 3_840_000 else {
            throw TranscriptionError.unsupportedAudio
        }
        audio.append(bytes)
    }

    func finish() async throws -> LiveTranscriptionResult {
        guard !cancelled, !finished else { throw CancellationError() }
        finished = true
        guard !audio.isEmpty else { return .noSpeech }
        let input = FileManager.default.temporaryDirectory
            .appendingPathComponent("companion-asr-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: input) }
        try Self.wav(audio).write(to: input, options: .atomic)
        audio.removeAll(keepingCapacity: false)

        let task = Process()
        task.executableURL = model == .parakeet ? LocalASRPaths.parakeetCLI : LocalASRPaths.python
        if model == .parakeet {
            task.arguments = ["transcribe", input.path, "--model-version", "ultra"]
        } else {
            task.arguments = [LocalASRPaths.qwenWorker.path,
                model == .qwen06 ? "mlx-community/Qwen3-ASR-0.6B-bf16" : "mlx-community/Qwen3-ASR-1.7B-bf16",
                input.path, "--vocabulary", vocabulary.joined(separator: ",")]
        }
        let stdout = Pipe()
        task.standardOutput = stdout
        task.standardError = FileHandle.nullDevice
        process = task
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            await self?.timeout()
        }
        defer { watchdog.cancel(); process = nil }

        let status: Int32
        do {
            status = try await withCheckedThrowingContinuation { continuation in
                task.terminationHandler = { completed in
                    continuation.resume(returning: completed.terminationStatus)
                }
                do { try task.run() }
                catch { continuation.resume(throwing: error) }
            }
        } catch { throw TranscriptionError.localModelLoad }
        if timedOut { throw TranscriptionError.localTimeout }
        guard !cancelled, !Task.isCancelled else { throw CancellationError() }
        guard status == 0 else { throw TranscriptionError.localInference }
        let text = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .noSpeech : .transcript(text)
    }

    func cancel() {
        cancelled = true
        audio.removeAll(keepingCapacity: false)
        if let process, process.isRunning { process.terminate() }
    }

    private func timeout() {
        timedOut = true
        if let process, process.isRunning { process.terminate() }
    }

    private static func wav(_ pcm: Data) -> Data {
        var wav = Data()
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var value = v.littleEndian
            withUnsafeBytes(of: &value) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8)
        appendLE(UInt32(36 + pcm.count))
        wav.append(contentsOf: "WAVEfmt ".utf8)
        appendLE(UInt32(16)); appendLE(UInt16(1)); appendLE(UInt16(1))
        appendLE(UInt32(16_000)); appendLE(UInt32(32_000))
        appendLE(UInt16(2)); appendLE(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        appendLE(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}
