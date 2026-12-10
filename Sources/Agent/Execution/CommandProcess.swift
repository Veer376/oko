import Darwin
import Foundation

/// Sole owner of the PID and descriptors, confined to CommandRunner's GCD lane.
/// A command runs as the user, with the user's own access: there is no sandbox around it.
enum CommandProcess {
    /// The only variables a command inherits; provider keys and unrelated tool roots never reach it.
    static let environmentNames = ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "TMPPREFIX", "LANG", "LC_ALL"]
    static let terminationGrace: Duration = .milliseconds(250) // Let TERM handlers flush, but bound Stop latency.
    static let outputDrain: Duration = .milliseconds(250) // Descendants may keep the leader's pipes open forever.
    static let readChunkBytes = 16 * 1024 // Bound each drain pass so a flood cannot starve timeout/Stop.
    static let maximumOutputByteLimit = 16 * 1024 * 1024 // Defensive allocation ceiling; this is not a tool default.

    static func run(_ request: CommandRequest, cancellation: CommandCancellation, onSpawn: (@Sendable (Int32) -> Void)? = nil,
                    onOutput: (@Sendable (UnsafeRawBufferPointer) -> Void)? = nil) -> CommandResult {
        if request.authority?.isValid == false { return .empty(.accessRevoked) }
        if cancellation.isCancelled { return .empty(.stopped) }
        guard !request.arguments.isEmpty, !request.arguments.contains(where: { $0.contains("\0") }),
              request.timeout > .zero, request.pollMilliseconds > 0, (0...maximumOutputByteLimit).contains(request.outputByteLimit),
              request.environment.allSatisfy({ !$0.key.contains("\0") && !$0.value.contains("\0") && !$0.key.contains("=") }) else {
            return .empty(.couldNotStart(.invalidRequest))
        }
        let environment = request.environment.filter { environmentNames.contains($0.key) }
        guard let cwd = directory(request.workingDirectory) else { return .empty(.couldNotStart(.invalidRequest)) }
        guard let executable = executable(request.arguments[0], cwd: cwd, environment: environment) else {
            return .empty(.couldNotStart(.programUnavailable))
        }
        let launchArguments = [executable] + request.arguments.dropFirst()
        if cancellation.isCancelled { return .empty(.stopped) }
        let started = ContinuousClock.now
        var owned: [Int32] = []
        defer { owned.forEach { Darwin.close($0) } }
        let pid: pid_t, stdout: Int32, stderr: Int32
        do {
            let out = try pipe()
            owned += out
            let err = try pipe()
            owned += err
            stdout = out[0]; stderr = err[0]
            let launch = {
                try spawn(launchArguments, cwd: cwd, environment: environment, stdout: out[1], stderr: err[1])
            }
            let startedPID: pid_t? = try cancellation.whileActive {
                if let authority = request.authority { return try authority.whileValid(launch) }
                return try launch()
            } ?? nil
            guard let startedPID else { return .empty(request.authority?.isValid == false ? .accessRevoked : .stopped) }
            pid = startedPID
            onSpawn?(pid)
            Darwin.close(out[1]); Darwin.close(err[1]); owned = [stdout, stderr]
        } catch let error as POSIXFailure {
            return .empty(.couldNotStart(.system(error.code)))
        } catch { return .empty(.couldNotStart(.invalidRequest)) }

        var buffers = (0..<3).map { _ in CommandOutputBuffer(capacity: request.outputByteLimit) }
        var pipes = [pollfd(fd: stdout, events: Int16(POLLIN), revents: 0), pollfd(fd: stderr, events: Int16(POLLIN), revents: 0)]
        var bytes = [UInt8](repeating: 0, count: readChunkBytes)
        var issues: [CommandResult.Issue] = []
        var end: CommandResult.End?
        var leaderExitedAt: ContinuousClock.Instant?
        var escalateAt: ContinuousClock.Instant?
        var killed = false
        var waitFailed = false
        while true {
            let now = ContinuousClock.now
            if leaderExitedAt == nil {
                // WNOWAIT reserves the leader's PID/PGID until our last group signal has been sent.
                var info = siginfo_t()
                let result = waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT)
                if result == 0 && info.si_pid == pid {
                    leaderExitedAt = now
                    if end == nil { end = info.si_code == CLD_EXITED ? .exited(info.si_status) : .signalled(info.si_status) }
                } else if result < 0 && errno != EINTR {
                    issues.append(.wait(errno)); waitFailed = errno == ECHILD
                    break // Do not signal a PGID whose leader we no longer own.
                }
            }
            if end == nil && (request.authority?.isValid == false || cancellation.isCancelled || now >= started.advanced(by: request.timeout)) {
                end = request.authority?.isValid == false ? .accessRevoked : (cancellation.isCancelled ? .stopped : .timedOut)
                if let error = signalGroup(pid, SIGTERM) { issues.append(.signal(error)) }
                escalateAt = now.advanced(by: terminationGrace)
            }
            if let deadline = escalateAt, now >= deadline, !killed {
                if let error = signalGroup(pid, SIGKILL) { issues.append(.signal(error)) }
                killed = true
            }
            if let exited = leaderExitedAt {
                let drained = pipes.allSatisfy { $0.fd < 0 }
                let expired = now >= exited.advanced(by: outputDrain)
                // Even an early-exiting TERM handler may have a TERM-ignoring descendant.
                if (drained || expired) && (escalateAt == nil || killed) {
                    if expired && !drained { issues.append(.outputDrainExpired) }
                    break
                }
            }
            let result = poll(&pipes, nfds_t(pipes.count), request.pollMilliseconds)
            if result < 0 && errno != EINTR {
                issues.append(.outputRead(errno))
                // Cleanup after an I/O failure is not a user Stop; wait records the actual signal/exit.
                if escalateAt == nil { escalateAt = now }
            }
            for index in pipes.indices where pipes[index].fd >= 0 {
                // Nonblocking reads, one fixed-size chunk per stream per iteration, preserve fairness.
                let count = Darwin.read(pipes[index].fd, &bytes, bytes.count)
                if count > 0 {
                    bytes.withUnsafeBytes { all in
                        let part = UnsafeRawBufferPointer(rebasing: all[..<count])
                        buffers[index].append(part); buffers[2].append(part)
                        onOutput?(part)
                    }
                } else if count == 0 {
                    pipes[index].fd = -1
                } else if ![EINTR, EAGAIN, EWOULDBLOCK].contains(errno) {
                    issues.append(.outputRead(errno)); pipes[index].fd = -1
                }
            }
        }
        if !waitFailed {
            // This also cleans up background children after a successful leader exit. Never signal after reap.
            if !killed, let error = signalGroup(pid, SIGKILL) { issues.append(.signal(error)) }
            var status: Int32 = 0
            var result: pid_t
            repeat { result = waitpid(pid, &status, 0) } while result < 0 && errno == EINTR
            if result != pid { issues.append(.wait(errno)) }
            else if end == nil { end = status & 0x7f == 0 ? .exited((status >> 8) & 0xff) : .signalled(status & 0x7f) }
        }
        return .init(end: end ?? .statusUnavailable, stdout: buffers[0].output, stderr: buffers[1].output,
                     combined: buffers[2].output, duration: started.duration(to: .now), processID: pid, issues: issues)
    }

    private struct POSIXFailure: Error { let code: Int32 }

    private static func pipe() throws -> [Int32] {
        var raw: [Int32] = [0, 0]
        guard Darwin.pipe(&raw) == 0 else { throw POSIXFailure(code: errno) }
        defer { raw.forEach { Darwin.close($0) } }
        var promoted: [Int32] = []
        for fd in raw {
            let copy = fcntl(fd, F_DUPFD_CLOEXEC, 3)
            guard copy >= 0 else {
                let error = errno; promoted.forEach { Darwin.close($0) }; throw POSIXFailure(code: error)
            }
            promoted.append(copy)
        }
        guard fcntl(promoted[0], F_SETFL, O_NONBLOCK) == 0 else {
            let error = errno; promoted.forEach { Darwin.close($0) }; throw POSIXFailure(code: error)
        }
        return promoted
    }

    private static func spawn(_ arguments: [String], cwd: String, environment: [String: String], stdout: Int32, stderr: Int32) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        func check(_ code: Int32) throws { if code != 0 { throw POSIXFailure(code: code) } }
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
        try check(posix_spawn_file_actions_adddup2(&actions, stdout, STDOUT_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, stderr, STDERR_FILENO))
        try check(posix_spawn_file_actions_addchdir_np(&actions, cwd))
        try check(posix_spawnattr_setpgroup(&attributes, 0))
        var empty = sigset_t(); sigemptyset(&empty)
        var defaults = sigset_t(); sigfillset(&defaults)
        try check(posix_spawnattr_setsigmask(&attributes, &empty))
        try check(posix_spawnattr_setsigdefault(&attributes, &defaults))
        try check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)))
        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.sorted(by: { $0.key < $1.key }).map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        guard argv.dropLast().allSatisfy({ $0 != nil }), envp.dropLast().allSatisfy({ $0 != nil }) else { throw POSIXFailure(code: ENOMEM) }
        var child: pid_t = 0
        try argv.withUnsafeBufferPointer { args in
            try envp.withUnsafeBufferPointer { env in
                try check(posix_spawn(&child, arguments[0], &actions, &attributes,
                                      UnsafeMutablePointer(mutating: args.baseAddress!), UnsafeMutablePointer(mutating: env.baseAddress!)))
            }
        }
        return child
    }

    /// The physical path of an existing folder, or nil.
    private static func directory(_ url: URL) -> String? {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0"), let pointer = realpath(url.path, nil) else { return nil }
        defer { free(pointer) }
        var info = stat()
        guard stat(pointer, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return String(cString: pointer)
    }

    private static func executable(_ name: String, cwd: String, environment: [String: String]) -> String? {
        guard !name.isEmpty else { return nil }
        let candidates = name.contains("/") ? [name.hasPrefix("/") ? name : cwd + "/" + name] :
            (environment["PATH"] ?? "").split(separator: ":", omittingEmptySubsequences: false).map { component in
                let directory = component.isEmpty ? cwd : String(component)
                return (directory.hasPrefix("/") ? directory : cwd + "/" + directory) + "/" + name
            }
        return candidates.first { path in
            var info = stat()
            return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && access(path, X_OK) == 0
        }
    }

    /// Codex's macOS fallback: a denied group signal can still succeed for individual members.
    private static func signalGroup(_ pid: pid_t, _ signal: Int32) -> Int32? {
        if kill(-pid, signal) == 0 || errno == ESRCH { return nil }
        guard errno == EPERM else { return errno }
        var members = [pid_t](repeating: 0, count: 16)
        while true {
            let count = proc_listpgrppids(pid, &members, Int32(members.count * MemoryLayout<pid_t>.size))
            guard count >= 0 else { return errno }
            if count < members.count { members = Array(members.prefix(Int(count))); break }
            members += [pid_t](repeating: 0, count: members.count)
        }
        var failure: Int32?
        for member in members.sorted(by: { ($0 == pid ? 1 : 0) < ($1 == pid ? 1 : 0) }) where member > 0 {
            if getpgid(member) == pid && kill(member, signal) != 0 && errno != ESRCH { failure = errno }
        }
        return failure
    }
}
