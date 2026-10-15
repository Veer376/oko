import Darwin
import Foundation

struct LocalSpeechConfiguration: Sendable {
    let python: URL
    let script: URL
    let model: URL
    var environment: [String: String] = ProcessInfo.processInfo.environment
    var idleSeconds: Double = 30
    var loadTimeout: Double = 30
    var chunkTimeout: Double = 15

    static func development() -> Self? {
        let env = ProcessInfo.processInfo.environment
        guard let script = Bundle.main.url(forResource: "local_tts_worker", withExtension: "py") else { return nil }
        return Self(
            python: URL(fileURLWithPath: env["COMPANION_TTS_PYTHON"] ?? "/Library/Frameworks/Python.framework/Versions/3.14/bin/python3"),
            script: script,
            model: URL(fileURLWithPath: env["COMPANION_CHATTERBOX_MODEL"] ?? NSHomeDirectory() + "/.cache/huggingface/hub/models--mlx-community--chatterbox-turbo-4bit/snapshots/c63817725071d7b5269c7b558772d6e8cbf59cec"))
    }
}

/// Owns exactly one child and its pipes. Blocking pipe reads, writes and reap run
/// off MainActor. The lock only protects launch/stop, never an inference/read.
final class LocalSpeechWorker: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let lock = NSLock()
    private let terminated = DispatchSemaphore(value: 0)
    private let readQueue = DispatchQueue(label: "Companion.localSpeech.read")
    private let writeQueue = DispatchQueue(label: "Companion.localSpeech.write")
    private var stopped = false
    private var launched = false
    private var pending = Data() // readQueue only
    let identity = UUID()

    init(configuration: LocalSpeechConfiguration) {
        let terminated = terminated
        process.terminationHandler = { _ in terminated.signal() }
        process.executableURL = configuration.python
        process.arguments = ["-u", configuration.script.path, configuration.model.path]
        var env = configuration.environment
        env["HF_HUB_OFFLINE"] = "1"; env["TRANSFORMERS_OFFLINE"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1"; env["TOKENIZERS_PARALLELISM"] = "false"
        process.environment = env
        process.standardInput = input; process.standardOutput = output; process.standardError = errors
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func launch() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async { [self] in
                do {
                    try lock.withLock {
                        guard !stopped else { throw CancellationError() }
                        try process.run(); launched = true
                    }
                    // Drain without retaining/logging model output or dependency paths.
                    let handle = errors.fileHandleForReading
                    DispatchQueue.global(qos: .utility).async {
                        defer { try? handle.close() }
                        while let data = try? handle.read(upToCount: 8192), !data.isEmpty { }
                    }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func send(_ data: Data) async throws {
        guard data.count <= 4096 else { throw SpeechFailure.localSynthesis }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async { [self] in
                do {
                    guard !lock.withLock({ stopped }) else { throw CancellationError() }
                    try input.fileHandleForWriting.write(contentsOf: data)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func read(timeout: Double) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            readQueue.async { [self] in
                do {
                    let deadline = ProcessInfo.processInfo.systemUptime + timeout
                    while true {
                        if let newline = pending.firstIndex(of: 10) {
                            guard pending.distance(from: pending.startIndex, to: newline) <= 16_384 else { throw SpeechFailure.invalidAudio }
                            let line = Data(pending[..<newline]); pending.removeSubrange(...newline)
                            continuation.resume(returning: line); return
                        }
                        guard pending.count <= 16_384 else { throw SpeechFailure.invalidAudio }
                        guard !lock.withLock({ stopped }) else { throw CancellationError() }
                        let remaining = deadline - ProcessInfo.processInfo.systemUptime
                        guard remaining > 0 else { throw SpeechFailure.timedOut }
                        var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
                        let ready = poll(&descriptor, 1, Int32(min(remaining * 1000, 250)))
                        if ready < 0 { if errno == EINTR { continue }; throw SpeechFailure.localSynthesis }
                        if ready == 0 { continue }
                        var bytes = [UInt8](repeating: 0, count: 8192)
                        let count = Darwin.read(descriptor.fd, &bytes, bytes.count)
                        if count < 0, errno == EINTR { continue }
                        guard count > 0 else { throw SpeechFailure.localSynthesis }
                        pending.append(contentsOf: bytes.prefix(count))
                    }
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// Nonblocking interruption; reap() must always follow, including failed launch.
    func requestStop() {
        lock.withLock {
            stopped = true
            if launched, process.isRunning { process.terminate() }
        }
    }

    func reap() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { [self] in
                requestStop()
                if lock.withLock({ launched }) {
                    // Foundation's termination callback observes/reaps the child.
                    // Avoid waitUntilExit's run-loop race for a long-idle worker.
                    if terminated.wait(timeout: .now() + 1) == .timedOut {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                        terminated.wait()
                    }
                }
                // No next worker launches until all reads/writes have unwound.
                writeQueue.sync { try? input.fileHandleForWriting.close() }
                readQueue.sync { try? output.fileHandleForReading.close() }
                continuation.resume()
            }
        }
    }
}
