import Foundation

/// Drives Oko's shipped ParakeetWorker the way `ParakeetWorkerRuntime` and
/// `ParakeetChannel` do: JSON lines over pipes, one short-lived WAV file per
/// request, a provisional pass for each further 2 s of held audio, and a
/// full-clip pass after release that first waits for any preview in flight.
public actor ParakeetHelperTranscriber: StreamingTranscriber {
    public nonisolated let arm = "parakeet"
    /// `ParakeetChannel`: a preview needs 2 s of audio and 2 s more than the last one.
    public static let previewFrames = PCMClip.sampleRate * 2

    private let executable: URL
    private let models: URL
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var reader: Task<Void, Never>?
    private var lineBuffer = Data()
    private var ready = false
    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var pending: [String: CheckedContinuation<String, Error>] = [:]

    private var audio: [Int16] = []
    private var lastPreview = 0
    private var preview: Task<Void, Never>?
    private var finished = true
    private var onText: (@Sendable (String) -> Void)?

    public init(executable: URL, models: URL) {
        self.executable = executable
        self.models = models
    }

    public static func previewDue(total: Int, lastPreview: Int, inFlight: Bool) -> Bool {
        !inFlight && total >= previewFrames && total - lastPreview >= previewFrames
    }

    public func prepare() async throws {
        guard process == nil else { return }
        let child = Process()
        child.executableURL = executable
        child.arguments = [models.path]
        let stdin = Pipe(), stdout = Pipe()
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        try child.run()
        process = child
        input = stdin.fileHandleForWriting
        let handle = stdout.fileHandleForReading
        output = handle
        // One consumer keeps pipe fragments in order, as ParakeetWorkerRuntime does.
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        handle.readabilityHandler = { handle in
            let bytes = handle.availableData
            if bytes.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else { continuation.yield(bytes) }
        }
        reader = Task { [weak self] in
            for await bytes in stream { await self?.read(bytes) }
            await self?.closed()
        }
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            if ready { waiter.resume() } else { readyWaiter = waiter }
        }
    }

    public func begin(onText: @escaping @Sendable (String) -> Void) async throws {
        guard ready else { throw ProbeError.notStarted }
        audio.removeAll(keepingCapacity: true)
        lastPreview = 0
        preview = nil
        finished = false
        self.onText = onText
    }

    public func send(_ samples: ArraySlice<Int16>) throws {
        guard !finished else { throw ProbeError.notStarted }
        audio.append(contentsOf: samples)
        guard Self.previewDue(total: audio.count, lastPreview: lastPreview, inFlight: preview != nil) else { return }
        lastPreview = audio.count
        let snapshot = audio
        preview = Task {
            if let text = try? await transcribe(snapshot) { publishPreview(text) }
            preview = nil
        }
    }

    public func finish() async throws -> String {
        finished = true
        await preview?.value
        guard !audio.isEmpty else { return "" }
        return try await transcribe(audio)
    }

    public func inferenceProcesses() -> [pid_t] {
        process.map { [$0.processIdentifier] } ?? []
    }

    public func close() async {
        input?.closeFile()
        input = nil
        if let process, process.isRunning { process.terminate() }
        process?.waitUntilExit()
        process = nil
        reader?.cancel()
        output?.readabilityHandler = nil
    }

    private func publishPreview(_ text: String) {
        guard !finished, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onText?(text)
    }

    private func transcribe(_ samples: [Int16]) async throws -> String {
        guard let input else { throw ProbeError.helper("not running") }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("oko-asr-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try PCMClip.wav(samples[...]).write(to: file, options: .atomic)
        let id = UUID().uuidString
        let line = try JSONSerialization.data(withJSONObject: ["id": id, "path": file.path]) + Data([10])
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do { try input.write(contentsOf: line) } catch {
                pending.removeValue(forKey: id)
                continuation.resume(throwing: ProbeError.helper("write failed"))
            }
        }
    }

    private func read(_ bytes: Data) {
        lineBuffer.append(bytes)
        while let newline = lineBuffer.firstIndex(of: 10) {
            let line = Data(lineBuffer[lineBuffer.startIndex..<newline])
            lineBuffer.removeSubrange(lineBuffer.startIndex...newline)
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if object["ready"] as? Bool == true {
                ready = true
                readyWaiter?.resume()
                readyWaiter = nil
            } else if object["error"] as? String == "load" {
                readyWaiter?.resume(throwing: ProbeError.helper("model load failed"))
                readyWaiter = nil
            } else if let id = object["id"] as? String, let request = pending.removeValue(forKey: id) {
                if let text = object["text"] as? String { request.resume(returning: text) }
                else { request.resume(throwing: ProbeError.helper("inference failed")) }
            }
        }
    }

    private func closed() {
        ready = false
        readyWaiter?.resume(throwing: ProbeError.helper("exited"))
        readyWaiter = nil
        pending.values.forEach { $0.resume(throwing: ProbeError.helper("exited")) }
        pending.removeAll()
    }
}
