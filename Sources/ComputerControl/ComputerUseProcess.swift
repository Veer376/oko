import Darwin
import Foundation

/// Owns exactly one direct child. Its stderr goes to /dev/null, and its stdout
/// is bounded JSON lines. No raw driver output is sent to diagnostics.
final class ComputerUseProcess: @unchecked Sendable {
    let frames: AsyncThrowingStream<Data, Error>
    private let input: ComputerUseProcessInput
    private let lock = NSLock()
    private var child: pid_t?
    private var retirement: Task<Bool, Error>?
    private let exitTimeout: Duration

    init(executable: URL, arguments: [String], environment: [String: String], exitTimeout: Duration, bufferedFrames: Int = 8) throws {
        guard executable.isFileURL, exitTimeout > .zero, (1...128).contains(bufferedFrames),
              FileManager.default.isExecutableFile(atPath: executable.path),
              !arguments.contains(where: { $0.contains("\0") }),
              environment.allSatisfy({ !$0.key.contains("=") && !$0.key.contains("\0") && !$0.value.contains("\0") }) else {
            throw ComputerUseProcessFailure.unavailable
        }
        let stdin = try Self.pipe()
        var owned = stdin
        defer { owned.forEach { Darwin.close($0) } }
        let stdout = try Self.pipe(); owned += stdout
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw Self.unavailable }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw Self.unavailable }
        defer { posix_spawnattr_destroy(&attributes) }
        // Deliberately inherit Oko's macOS responsibility. No daemon, shell,
        // LaunchServices handoff or POSIX_SPAWN_DISCLAIM flag is involved.
        guard [posix_spawn_file_actions_adddup2(&actions, stdin[0], STDIN_FILENO),
               posix_spawn_file_actions_adddup2(&actions, stdout[1], STDOUT_FILENO),
               posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0),
               posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))].allSatisfy({ $0 == 0 }) else { throw Self.unavailable }
        let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        let envp = environment.sorted(by: { $0.key < $1.key }).map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        let result = argv.withUnsafeBufferPointer { args in
            envp.withUnsafeBufferPointer { vars in
                posix_spawn(&pid, executable.path, &actions, &attributes,
                            UnsafeMutablePointer(mutating: args.baseAddress!), UnsafeMutablePointer(mutating: vars.baseAddress!))
            }
        }
        guard result == 0 else { throw Self.unavailable }
        child = pid
        input = ComputerUseProcessInput(stdin[1])
        self.exitTimeout = exitTimeout
        Darwin.close(stdin[0]); Darwin.close(stdout[1]); owned = []
        let pair = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(bufferedFrames))
        frames = pair.stream
        Self.read(stdout[0], into: pair.continuation)
    }

    deinit {
        input.retire()
        if let child {
            let timeout = exitTimeout
            Task.detached { _ = try? await Self.reap(child, timeout: timeout) }
        }
    }

    func send(_ data: Data, admission: NativeDriverAdmission? = nil) async throws { try await input.send(data, admission: admission) }
    func fence() { input.retire() }
    var acceptsInput: Bool { input.acceptsInput }
    var processIdentifier: pid_t? { lock.withLock { child } }

    /// Fence writes synchronously, then EOF/drain, TERM and KILL if needed.
    /// A false result confirms process exit, but not graceful native cleanup.
    func finish() async throws -> Bool {
        let task = lock.withLock {
            if let retirement { return retirement }
            input.retire()
            let task = Task { [self] in
                guard let pid = lock.withLock({ child }) else { return true }
                let clean = try await Self.reap(pid, timeout: exitTimeout)
                lock.withLock { child = nil }
                return clean
            }
            retirement = task
            return task
        }
        return try await task.value
    }

    private static var unavailable: ComputerUseProcessFailure { .unavailable }
    private static func pipe() throws -> [Int32] {
        var values: [Int32] = [0, 0]
        guard Darwin.pipe(&values) == 0 else { throw unavailable }
        defer { values.forEach { Darwin.close($0) } }
        let first = fcntl(values[0], F_DUPFD_CLOEXEC, 10)
        guard first >= 0 else { throw unavailable }
        let second = fcntl(values[1], F_DUPFD_CLOEXEC, 10)
        guard second >= 0 else { Darwin.close(first); throw unavailable }
        return [first, second]
    }
    private static func read(_ descriptor: Int32, into stream: AsyncThrowingStream<Data, Error>.Continuation) {
        DispatchQueue.global(qos: .userInitiated).async {
            defer { Darwin.close(descriptor) }
            var pending = Data(), bytes = [UInt8](repeating: 0, count: 65_536)
            while true {
                let count = Darwin.read(descriptor, &bytes, bytes.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { stream.finish(throwing: unavailable); return }
                pending.append(contentsOf: bytes.prefix(count))
                while let newline = pending.firstIndex(of: 10) {
                    let line = Data(pending[..<newline]); pending.removeSubrange(...newline)
                    guard line.count <= 16 * 1024 * 1024 else { stream.finish(throwing: unavailable); return }
                    if !line.isEmpty, case .dropped = stream.yield(line) { stream.finish(throwing: unavailable); return }
                }
                guard pending.count <= 16 * 1024 * 1024 else { stream.finish(throwing: unavailable); return }
            }
        }
    }
    private static func reap(_ pid: pid_t, timeout: Duration) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var status: Int32 = 0
                func wait(until deadline: ContinuousClock.Instant) throws -> Bool {
                    repeat {
                        let result = waitpid(pid, &status, WNOHANG)
                        if result == pid { return true }
                        if result < 0 && errno != EINTR { throw ComputerUseProcessFailure.cleanupUnconfirmed }
                        usleep(10_000)
                    } while ContinuousClock.now < deadline
                    return false
                }
                do {
                    if try wait(until: .now.advanced(by: timeout)) { continuation.resume(returning: status == 0); return }
                    // Only signal our unreaped child. No other client/daemon is touched.
                    kill(pid, SIGTERM)
                    if try !wait(until: .now.advanced(by: .seconds(1))) {
                        kill(pid, SIGKILL)
                        guard try wait(until: .now.advanced(by: .seconds(2))) else {
                            throw ComputerUseProcessFailure.cleanupUnconfirmed
                        }
                    }
                    continuation.resume(returning: false)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}

/// The queue owns the descriptor; the lock fences queued/partial writes before
/// Stop returns to the actor. Nonblocking writes have their own short deadline.
private final class ComputerUseProcessInput: @unchecked Sendable {
    private let queue = DispatchQueue(label: "oko.computer-use.stdin")
    private let lock = NSLock()
    private var descriptor: Int32
    private var retired = false
    var acceptsInput: Bool { lock.withLock { !retired && descriptor >= 0 } }
    init(_ descriptor: Int32) {
        self.descriptor = descriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
    }
    func retire() {
        lock.withLock { retired = true }
        queue.async { [self] in
            lock.withLock {
                if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
            }
        }
    }
    func send(_ data: Data, admission: NativeDriverAdmission?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
                    try data.withUnsafeBytes { bytes in
                        guard let base = bytes.baseAddress else { return }
                        var offset = 0
                        while offset < bytes.count {
                            guard ContinuousClock.now < deadline else { throw ComputerUseProcessFailure.timedOut }
                            let count: Int = try lock.withLock {
                                guard !retired, descriptor >= 0 else { throw ComputerUseProcessFailure.retired }
                                let remaining = bytes.count - offset
                                if let admission {
                                    return try admission.write { Darwin.write(descriptor, base.advanced(by: offset), remaining) }
                                }
                                return Darwin.write(descriptor, base.advanced(by: offset), remaining)
                            }
                            if count > 0 { offset += count; continue }
                            if lock.withLock({ retired }) { throw ComputerUseProcessFailure.retired }
                            if count < 0 && errno == EINTR { continue }
                            guard count < 0 && [EAGAIN, EWOULDBLOCK].contains(errno) else {
                                throw ComputerUseProcessFailure.unavailable
                            }
                            var pollFD = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                            _ = poll(&pollFD, 1, 20)
                        }
                    }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}

enum ComputerUseProcessFailure: Error { case unavailable, retired, timedOut, cleanupUnconfirmed }
