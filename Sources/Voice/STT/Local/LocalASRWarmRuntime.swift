import Foundation

/// One warm local worker, owned by Companion rather than individual recordings.
/// The worker never receives microphone permission: it only reads short-lived
/// local WAV snapshots and emits one JSON line per request.
actor LocalASRWarmRuntime {
    private let idleSeconds: Double
    private var engine: VoiceProviderChoice?
    private var process: Process?
    private var stdin: FileHandle?
    private var stdout: FileHandle?
    private var epoch = 0
    private var users = Set<UUID>()
    private var pending: [String: CheckedContinuation<String, Error>] = [:]
    private var outputBuffer = Data()
    private var ready = false
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []
    private var idleTask: Task<Void, Never>?

    init(idleSeconds: Double = 30) { self.idleSeconds = idleSeconds }

    func runningPID() -> Int32? { process?.isRunning == true ? process?.processIdentifier : nil }

    func acquire(_ model: VoiceProviderChoice, session: UUID) async throws {
        guard model.isLocal else { throw TranscriptionError.notConfigured }
        idleTask?.cancel()
        idleTask = nil
        if engine != model || process?.isRunning != true {
            stop()
            try launch(model)
        }
        if !ready {
            let generation = epoch
            let watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                await self?.failStartup(generation)
            }
            defer { watchdog.cancel() }
            try await withCheckedThrowingContinuation { continuation in
                if ready { continuation.resume() }
                else { readyWaiters.append(continuation) }
            }
        }
        users.insert(session)
    }

    private func failStartup(_ generation: Int) {
        if epoch == generation && !ready { stop() }
    }

    func transcribe(_ samples: Data, model: VoiceProviderChoice,
                    session: UUID, vocabulary: [String]) async throws -> String {
        guard engine == model, users.contains(session), process?.isRunning == true else {
            throw TranscriptionError.localInference
        }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("companion-asr-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try LocalASRWave.encode(samples).write(to: file, options: .atomic)
        let id = UUID().uuidString
        let object: [String: Any] = [
            "id": id, "path": file.path, "vocabulary": vocabulary
        ]
        let data = try JSONSerialization.data(withJSONObject: object) + Data([10])
        let generation = epoch
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            await self?.timedOut(id, generation: generation)
        }
        defer { watchdog.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                guard let stdin else { throw TranscriptionError.localInference }
                try stdin.write(contentsOf: data)
            } catch {
                pending.removeValue(forKey: id)
                continuation.resume(throwing: TranscriptionError.localInference)
            }
        }
    }

    private func timedOut(_ id: String, generation: Int) {
        guard generation == epoch, pending[id] != nil else { return }
        if let continuation = pending.removeValue(forKey: id) {
            continuation.resume(throwing: TranscriptionError.localTimeout)
        }
        stop()
    }

    func release(_ session: UUID, keepWarm: Bool) {
        guard users.remove(session) != nil else { return }
        guard users.isEmpty else { return }
        if !keepWarm {
            stop()
            return
        }
        idleTask?.cancel()
        let token = epoch
        let timeout = idleSeconds
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            await self?.retireIfIdle(token)
        }
    }

    func shutdown() { stop() }

    func shutdownIfIdle() {
        if users.isEmpty { stop() }
    }

    func shutdownIfEngine(_ model: VoiceProviderChoice) {
        if engine == model && users.isEmpty { stop() }
    }

    private func retireIfIdle(_ token: Int) {
        if epoch == token && users.isEmpty { stop() }
    }

    private func launch(_ model: VoiceProviderChoice) throws {
        let child = Process()
        if model == .parakeet {
            child.executableURL = LocalASRPaths.parakeetWorker
            child.arguments = []
        } else {
            child.executableURL = LocalASRPaths.python
            child.arguments = [
                LocalASRPaths.qwenWorker.path,
                model == .qwen06 ? "mlx-community/Qwen3-ASR-0.6B-bf16" :
                    "mlx-community/Qwen3-ASR-1.7B-bf16", "--serve"
            ]
        }
        let input = Pipe()
        let output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        do { try child.run() }
        catch { throw TranscriptionError.localModelLoad }
        process = child
        stdin = input.fileHandleForWriting
        engine = model
        ready = false
        let generation = epoch
        let reader = output.fileHandleForReading
        stdout = reader
        reader.readabilityHandler = { [weak self] handle in
            // A pipe's read(upToCount:) can wait for more bytes than a short
            // JSON-line response. availableData reads only currently ready bytes.
            let bytes = handle.availableData
            Task { [weak self] in
                if bytes.isEmpty {
                    await self?.closed(generation: generation)
                } else {
                    await self?.read(bytes, generation: generation)
                }
            }
        }
    }

    private func read(_ bytes: Data, generation: Int) {
        guard generation == epoch else { return }
        outputBuffer.append(bytes)
        while let newline = outputBuffer.firstIndex(of: 10) {
            let line = outputBuffer.prefix(upTo: newline)
            outputBuffer.removeSubrange(...newline)
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
            else { continue }
            if object["error"] as? String == "load" {
                stop()
                return
            }
            if object["ready"] as? Bool == true {
                ready = true
                let callbacks = readyWaiters
                readyWaiters.removeAll()
                callbacks.forEach { $0.resume() }
                continue
            }
            guard let id = object["id"] as? String,
                  let continuation = pending.removeValue(forKey: id) else { continue }
            if let text = object["text"] as? String {
                continuation.resume(returning: text)
            } else {
                continuation.resume(throwing: TranscriptionError.localInference)
            }
        }
        if outputBuffer.count > 1_000_000 { stop() }
    }

    private func closed(generation: Int) {
        if generation == epoch { stop() }
    }

    private func stop() {
        epoch += 1
        idleTask?.cancel()
        idleTask = nil
        users.removeAll()
        ready = false
        let waiters = readyWaiters
        readyWaiters.removeAll()
        waiters.forEach { $0.resume(throwing: TranscriptionError.localModelLoad) }
        outputBuffer.removeAll(keepingCapacity: false)
        let outstanding = pending
        pending.removeAll()
        for (_, continuation) in outstanding {
            continuation.resume(throwing: TranscriptionError.localInference)
        }
        stdin?.closeFile()
        stdin = nil
        stdout?.readabilityHandler = nil
        stdout = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        engine = nil
    }
}

enum LocalASRWave {
    static func encode(_ pcm: Data) -> Data {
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
