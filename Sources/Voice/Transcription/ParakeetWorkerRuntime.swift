import Foundation

/// Owns the native helper and its short-lived WAV requests. Session IDs fence
/// cancellation and reply delivery when a new recording follows Stop.
actor ParakeetWorkerRuntime {
    private let idleSeconds: Double
    /// The longest a reading of this many seconds of audio may take before its worker counts as stuck.
    private let patience: @Sendable (Double) -> Double
    private let paths: VoiceModelPaths
    private var process: Process?
    private var stdin: FileHandle?
    private var stdout: FileHandle?
    private var reader: Task<Void, Never>?
    private var epoch = 0
    private var owner: UUID?
    private var pending: [String: CheckedContinuation<String, Error>] = [:]
    private var outputBuffer = Data()
    private var ready = false
    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var idleTask: Task<Void, Never>?

    /// Measured on 21 Dec 2026 (M5): ten minutes of speech are read in 4 s, and of sounds without
    /// words, which take longest, 145 s in 5 s. The default leaves a slow Mac several times that.
    init(paths: VoiceModelPaths = .bundled, idleSeconds: Double = 30,
         patience: @escaping @Sendable (Double) -> Double = { 15 + $0 / 4 }) {
        self.paths = paths
        self.idleSeconds = idleSeconds
        self.patience = patience
    }

    nonisolated var configurationIssue: TranscriptionError? {
        do { _ = try paths.invocation(for: .parakeet); return nil }
        catch VoiceModelError.notInstalled { return .localModelMissing }
        catch { return .localModelLoad }
    }

    func runningPID() -> Int32? { process?.isRunning == true ? process?.processIdentifier : nil }

    func acquire(session: UUID) async throws {
        try Task.checkCancellation()
        idleTask?.cancel()
        idleTask = nil
        if owner != nil || process?.isRunning != true {
            stop()
            try launch()
        }
        let generation = epoch
        owner = session
        do {
            if !ready {
                let watchdog = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled else { return }
                    await self?.failStartup(generation)
                }
                defer { watchdog.cancel() }
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                        else if epoch != generation || owner != session {
                            continuation.resume(throwing: TranscriptionError.localModelLoad)
                        } else if ready { continuation.resume() }
                        else { readyWaiter = continuation }
                    }
                } onCancel: {
                    Task { await self.release(session, keepWarm: false) }
                }
            }
            try Task.checkCancellation()
            guard epoch == generation, owner == session, ready else {
                throw TranscriptionError.localModelLoad
            }
        } catch {
            release(session, keepWarm: false)
            try Task.checkCancellation()
            throw error
        }
    }

    /// A new worker for a session whose own died, got stuck or failed to read, unless another
    /// session has the transcriber by now.
    func replaceWorker(for session: UUID) async throws {
        guard owner == nil || owner == session else { throw CancellationError() }
        stop()
        try await acquire(session: session)
    }

    private func failStartup(_ generation: Int) {
        if epoch == generation && !ready { stop() }
    }

    func transcribe(_ samples: Data, session: UUID) async throws -> String {
        try Task.checkCancellation()
        guard owner == session, process?.isRunning == true, ready else {
            throw TranscriptionError.localInference
        }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("oko-asr-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try samples.withUnsafeBytes(WAVEncoding.wrapPCM16).write(to: file, options: .atomic)
        let id = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "path": file.path]) + Data([10])
        let generation = epoch
        let limit = patience(Double(samples.count / 2) / Double(WAVEncoding.rate))
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled else { return }
            await self?.timedOut(id, generation: generation)
        }
        defer { watchdog.cancel() }
        let text = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            pending[id] = continuation
            do {
                guard let stdin else { throw TranscriptionError.localInference }
                try stdin.write(contentsOf: data)
            } catch {
                pending.removeValue(forKey: id)
                continuation.resume(throwing: TranscriptionError.localInference)
            }
        }
        try Task.checkCancellation()
        guard generation == epoch, owner == session else { throw TranscriptionError.localInference }
        return text
    }

    private func timedOut(_ id: String, generation: Int) {
        guard generation == epoch, let request = pending.removeValue(forKey: id) else { return }
        request.resume(throwing: TranscriptionError.localTimeout)
        stop()
    }

    func release(_ session: UUID, keepWarm: Bool) {
        guard owner == session else { return }
        guard keepWarm && ready && pending.isEmpty else { stop(); return }
        owner = nil
        idleTask?.cancel()
        let token = epoch
        let timeout = idleSeconds
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            await self?.retireIfIdle(token)
        }
    }

    func shutdown() { stop() }

    private func retireIfIdle(_ token: Int) {
        if !Task.isCancelled && epoch == token && owner == nil { stop() }
    }

    private func launch() throws {
        let worker: VoiceWorkerInvocation
        do { worker = try paths.invocation(for: .parakeet) }
        catch VoiceModelError.notInstalled { throw TranscriptionError.localModelMissing }
        catch { throw TranscriptionError.localModelLoad }

        let child = Process()
        child.executableURL = worker.executable
        child.arguments = worker.arguments
        let input = Pipe(), output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        do { try child.run() }
        catch { throw TranscriptionError.localModelLoad }
        process = child
        stdin = input.fileHandleForWriting
        let generation = epoch
        let handle = output.fileHandleForReading
        stdout = handle

        // One consumer keeps pipe fragments and EOF in wire order.
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        handle.readabilityHandler = { handle in
            let bytes = handle.availableData
            if bytes.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else { continuation.yield(bytes) }
        }
        reader = Task { [weak self] in
            for await bytes in stream {
                guard !Task.isCancelled else { return }
                await self?.read(bytes, generation: generation)
            }
            await self?.closed(generation: generation)
        }
    }

    private func read(_ bytes: Data, generation: Int) {
        guard generation == epoch else { return }
        outputBuffer.append(bytes)
        while let newline = outputBuffer.firstIndex(of: 10) {
            guard newline - outputBuffer.startIndex <= 1_000_000 else { stop(); return }
            let line = outputBuffer.prefix(upTo: newline)
            outputBuffer.removeSubrange(...newline)
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
            else { continue }
            if object["error"] as? String == "load" { stop(); return }
            if object["ready"] as? Bool == true {
                ready = true
                readyWaiter?.resume()
                readyWaiter = nil
                continue
            }
            guard let id = object["id"] as? String,
                  let request = pending.removeValue(forKey: id) else { continue }
            if let text = object["text"] as? String {
                request.resume(returning: text)
            } else {
                request.resume(throwing: TranscriptionError.localInference)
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
        owner = nil
        ready = false
        readyWaiter?.resume(throwing: TranscriptionError.localModelLoad)
        readyWaiter = nil
        let outstanding = pending
        pending.removeAll()
        outstanding.values.forEach { $0.resume(throwing: TranscriptionError.localInference) }
        outputBuffer.removeAll()
        stdin?.closeFile()
        stdin = nil
        reader?.cancel()
        reader = nil
        stdout?.readabilityHandler = nil
        stdout = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
    }
}
