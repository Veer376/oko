import Foundation
import Darwin

struct ComputerUseConfiguration: Equatable, Sendable {
    let executable: URL
    let arguments: [String]
    let environment: [String: String]
    var requestTimeout: Duration = .seconds(40)
    var profileURL: URL? = nil
}

enum ComputerUseFailure: Error, Equatable, LocalizedError {
    case unavailable, invalidResponse, timedOut, retired, cleanupUnconfirmed
    var errorDescription: String? {
        switch self {
        case .cleanupUnconfirmed: return "Computer-use cleanup is unconfirmed. Choose Reconnect to retry exact-session cleanup. If its control channel is lost, native retirement evidence is required; ordinary chat remains available. Do not replay input."
        case .unavailable: return "Computer use is unavailable. Check the helper connection and macOS permissions."
        case .invalidResponse: return "Computer use returned an invalid response. Reconnect; do not replay uncertain input."
        case .timedOut: return "Computer-use transport timed out. Cleanup may be unconfirmed; use Reconnect to inspect recovery."
        case .retired: return "This computer-use turn has ended. Start a fresh request with fresh observations."
        }
    }
}

/// Display-only ownership information; this never conveys input authority.
struct ComputerUseBlocker: Sendable, Equatable {
    let kind: String
    let pid: Int?
    init?(_ value: CodexJSON) {
        guard case .object(let fields) = value, let kind = fields["kind"]?.string,
              ["executing_request", "registered_connection", "desktop_owner", "bootstrap"].contains(kind) else { return nil }
        if let rawPID = fields["pid"] {
            guard case .integer(let pid) = rawPID, pid > 0 else { return nil }
            self.pid = pid
        } else { self.pid = nil }
        self.kind = kind
    }
    var wireValue: CodexJSON {
        var fields: [String: CodexJSON] = ["kind": .string(kind)]
        if let pid { fields["pid"] = .integer(pid) }
        return .object(fields)
    }
    var displayName: String {
        let name: String
        switch kind {
        case "executing_request": name = "executing or retiring request"
        case "registered_connection": name = "registered MCP connection"
        case "desktop_owner": name = "desktop ownership"
        default: name = "bootstrap"
        }
        return pid.map { "\(name) (PID \($0))" } ?? name
    }
}

/// Validated, content-free error envelope shared with the MCP runtime.
struct ComputerUseIssue: Error, Sendable, Equatable, LocalizedError {
    let code: String, phase: String, delivery: String, cleanup: String, recovery: String, correlationID: String
    let blocker: ComputerUseBlocker?
    init?(_ value: CodexJSON) {
        guard let code = value["code"].string, code.range(of: "^[a-z_]{1,64}$", options: .regularExpression) != nil,
              let phase = value["phase"].string, ["bootstrap", "readiness", "authorization", "dispatch", "evaluation", "cleanup", "transport"].contains(phase),
              let delivery = value["delivery"].string, ["not_dispatched", "dispatched", "unknown"].contains(delivery),
              let cleanup = value["cleanup"].string, ["not_required", "pending", "confirmed", "unconfirmed"].contains(cleanup),
              let recovery = value["recovery"].string, ["reconnect", "fresh_observation", "approve_app", "grant_macos_permission", "wait_for_owner", "inspect_native_retirement", "update_helper", "repair_configuration", "none"].contains(recovery),
              let correlationID = value["correlationID"].string, UUID(uuidString: correlationID) != nil else { return nil }
        if case .object(let fields) = value, let rawBlocker = fields["blocker"] {
            guard let blocker = ComputerUseBlocker(rawBlocker) else { return nil }
            self.blocker = blocker
        } else { self.blocker = nil }
        self.code = code; self.phase = phase; self.delivery = delivery; self.cleanup = cleanup; self.recovery = recovery; self.correlationID = correlationID
    }
    var wireValue: CodexJSON {
        var fields: [String: CodexJSON] = ["code": .string(code), "phase": .string(phase), "delivery": .string(delivery), "cleanup": .string(cleanup), "recovery": .string(recovery), "correlationID": .string(correlationID)]
        if let blocker { fields["blocker"] = blocker.wireValue }
        return .object(fields)
    }
    var errorDescription: String? {
        let action: String
        switch recovery {
        case "approve_app": action = "Add this app to the saved native app list, then reconnect."
        case "grant_macos_permission": action = "Enable the helper's Accessibility and Screen Recording permissions."
        case "fresh_observation": action = code == "native_context_reset" ? "Create fresh bindings and observe again; the submitted cell was not evaluated." : "Inspect the last effect and take a fresh observation before further input."
        case "wait_for_owner":
            action = blocker?.kind == "registered_connection"
                ? "Disconnect the incompatible registered MCP client normally before reconnecting; an older or unresolved connection blocks safe transfer."
                : blocker?.kind == "desktop_owner"
                    ? "Wait for the owning controller to finish or stop it from its own client; this client cannot release another controller."
                    : "Wait for the owning request to retire, or use Stop; unresolved ownership remains fenced."
        case "inspect_native_retirement": action = "Native retirement evidence is required before recovery; ordinary chat remains available."
        case "update_helper": action = "Install the matching helper and runtime together after confirmed retirement."
        case "repair_configuration": action = "Repair the saved helper policy; automatic renewal is unavailable."
        case "none": action = "No recovery action is required."
        default: action = "Choose Reconnect to retry exact-session cleanup and readiness."
        }
        let owner = blocker.map { " Owner: \($0.displayName)." } ?? ""
        return "Computer use: \(code) during \(phase).\(owner) \(action) Input: \(delivery); cleanup: \(cleanup). Reference: \(correlationID)."
    }
}

private enum ComputerUseChannel: Sendable { case mcp, host }
private struct ComputerUseFrame: Sendable { let channel: ComputerUseChannel; let data: Data }

/// A value snapshot keeps late events attached to their original owner. It never
/// carries authority and does not participate in admission or cancellation.
struct ComputerUseTrace: Sendable {
    let store: DiagnosticStore
    let context: DiagnosticContext
    func child() -> Self {
        var next = context; next.parentSpanID = context.spanID; next.spanID = UUID()
        return .init(store: store, context: next)
    }
    func emit(_ event: String, operation: ComputerUseExecutionDiagnostic.Operation,
              channel: ComputerUseExecutionDiagnostic.Channel? = nil, outcome: DiagnosticOutcome,
              since start: ContinuousClock.Instant? = nil, error: (any Error)? = nil) {
        let issue = error as? ComputerUseIssue
        let elapsed = start.map { $0.duration(to: .now).components }
        let duration = elapsed.map { max(0, Int($0.seconds * 1_000 + $0.attoseconds / 1_000_000_000_000_000)) }
        store.emit(event, subsystem: .control, context: context, details: .init(outcome: outcome, durationMS: duration,
            computerUse: .init(operation: operation, channel: channel,
                failureCorrelationID: issue.flatMap { UUID(uuidString: $0.correlationID) },
                delivery: issue.flatMap { .init(rawValue: $0.delivery) },
                cleanup: issue.flatMap { .init(rawValue: $0.cleanup) })))
    }
}

/// Each writer has its own lane so a blocked agent write cannot queue ahead of host Stop.
private final class ComputerUseWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "companion.computer-use.write")
    private var descriptor: Int32
    private let socket: Bool
    init(_ descriptor: Int32, socket: Bool = false) {
        self.descriptor = descriptor; self.socket = socket
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
    }
    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    guard descriptor >= 0 else { throw ComputerUseFailure.retired }
                    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
                    try data.withUnsafeBytes { bytes in
                        guard let base = bytes.baseAddress else { return }
                        var offset = 0
                        while offset < bytes.count {
                            guard ContinuousClock.now < deadline else { throw ComputerUseFailure.timedOut }
                            let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                            if count > 0 { offset += count; continue }
                            if count < 0 && errno == EINTR { continue }
                            guard count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) else { throw ComputerUseFailure.unavailable }
                            var pollFD = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                            _ = poll(&pollFD, 1, 20)
                        }
                    }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    func close() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if descriptor >= 0 {
                    if socket { _ = Darwin.shutdown(descriptor, SHUT_WR) }
                    Darwin.close(descriptor); descriptor = -1
                }
                continuation.resume()
            }
        }
    }
}

/// Owns exactly one child and two independent protocols. Never records raw frames,
/// capabilities, evaluated code or environment values in diagnostics.
actor ComputerUseTransport {
    private struct Pending {
        let continuation: CheckedContinuation<CodexJSON, Error>
        let deadline: Task<Void, Never>
        let trace: ComputerUseTrace?
        let operation: ComputerUseExecutionDiagnostic.Operation
        let channel: ComputerUseExecutionDiagnostic.Channel
        let started: ContinuousClock.Instant
    }
    private var pid: pid_t?
    private var mcpWriter: ComputerUseWriter?
    private var hostWriter: ComputerUseWriter?
    private var reader: Task<Void, Never>?
    private var stream: AsyncThrowingStream<ComputerUseFrame, Error>.Continuation?
    private var sequence = 0
    private var mcpPending: [Int: Pending] = [:]
    private var hostPending: [Int: Pending] = [:]
    private var ready: CheckedContinuation<Void, Error>?
    private var hostReady = false
    private var closing: Task<Void, Error>?
    private var failure: (any Error)?
    private var timeout: Duration = .seconds(20)
    private var openingTrace: ComputerUseTrace?
    private var childReaped = false

    var canReuse: Bool { pid != nil && hostReady && closing == nil && failure == nil }
    var childTerminationConfirmed: Bool { childReaped }

    func open(_ configuration: ComputerUseConfiguration, trace: ComputerUseTrace? = nil) async throws {
        let started = ContinuousClock.now
        let bootstrapTrace = trace?.child()
        openingTrace = trace
        defer { openingTrace = nil }
        var opened = false
        bootstrapTrace?.emit("computerUseBootstrapStarted", operation: .bootstrap, outcome: .started)
        defer { bootstrapTrace?.emit("computerUseBootstrapFinished", operation: .bootstrap,
            outcome: opened ? .completed : .failed, since: started, error: failure) }
        guard pid == nil, closing == nil, failure == nil else { throw ComputerUseFailure.unavailable }
        guard configuration.executable.isFileURL, configuration.executable.path.hasPrefix("/"),
              FileManager.default.isExecutableFile(atPath: configuration.executable.path),
              !configuration.arguments.contains(where: { $0.contains("\0") }),
              configuration.environment.allSatisfy({ !$0.key.contains("=") && !$0.key.contains("\0") && !$0.value.contains("\0") }) else { throw ComputerUseFailure.unavailable }
        timeout = configuration.requestTimeout
        var input: [Int32] = [], output: [Int32] = [], host: [Int32] = []
        var owned: [Int32] = []
        do {
            input = try Self.descriptors(socket: false); owned += input
            output = try Self.descriptors(socket: false); owned += output
            host = try Self.descriptors(socket: true); owned += host
            var actions: posix_spawn_file_actions_t?
            var attributes: posix_spawnattr_t?
            guard posix_spawn_file_actions_init(&actions) == 0 else { throw ComputerUseFailure.unavailable }
            defer { posix_spawn_file_actions_destroy(&actions) }
            guard posix_spawnattr_init(&attributes) == 0 else { throw ComputerUseFailure.unavailable }
            defer { posix_spawnattr_destroy(&attributes) }
            let operations = [posix_spawn_file_actions_adddup2(&actions, input[0], STDIN_FILENO),
                              posix_spawn_file_actions_adddup2(&actions, output[1], STDOUT_FILENO),
                              posix_spawn_file_actions_adddup2(&actions, host[1], 3),
                              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0),
                              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))]
            guard operations.allSatisfy({ $0 == 0 }) else { throw ComputerUseFailure.unavailable }
            var environment = configuration.environment; environment["COMPANION_CUA_HOST_FD"] = "3"
            let argv = ([configuration.executable.path] + configuration.arguments).map { strdup($0) } + [nil]
            let envp = environment.sorted(by: { $0.key < $1.key }).map { strdup($0.key + "=" + $0.value) } + [nil]
            defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
            var child: pid_t = 0
            let result = argv.withUnsafeBufferPointer { args in
                envp.withUnsafeBufferPointer { vars in
                    posix_spawn(&child, configuration.executable.path, &actions, &attributes,
                                UnsafeMutablePointer(mutating: args.baseAddress!), UnsafeMutablePointer(mutating: vars.baseAddress!))
                }
            }
            guard result == 0 else { throw ComputerUseFailure.unavailable }
            pid = child
            bootstrapTrace?.emit("computerUseProcessStarted", operation: .bootstrap, outcome: .started)
            Darwin.close(input[0]); Darwin.close(output[1]); Darwin.close(host[1]); owned = [output[0]]
            mcpWriter = ComputerUseWriter(input[1]); hostWriter = ComputerUseWriter(host[0], socket: true)
            let hostRead = dup(host[0])
            guard hostRead >= 0 else { throw ComputerUseFailure.unavailable }
            _ = fcntl(hostRead, F_SETFD, FD_CLOEXEC)
            let pair = AsyncThrowingStream<ComputerUseFrame, Error>.makeStream(bufferingPolicy: .bufferingOldest(8))
            stream = pair.continuation
            Self.read(output[0], channel: .mcp, continuation: pair.continuation)
            owned = []
            Self.read(hostRead, channel: .host, continuation: pair.continuation)
            reader = Task { [weak self] in
                do { for try await frame in pair.stream { await self?.receive(frame) } }
                catch { await self?.failed(ComputerUseFailure.unavailable) }
            }
            try await withCheckedThrowingContinuation { continuation in
                if hostReady { continuation.resume(); return }
                ready = continuation
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    await self?.readyTimedOut()
                }
            }
            let initialized = try await request(channel: .mcp, method: "initialize", params: .object([
                "protocolVersion": .string("2025-11-25"), "capabilities": .object([:]),
                "clientInfo": .object(["name": .string("mac_voice_companion"), "version": .string("0.3.0")])]))
            guard initialized["protocolVersion"].string == "2025-11-25",
                  initialized["serverInfo"]["name"].string == "companion-computer-use" else { throw ComputerUseFailure.invalidResponse }
            try await notify("notifications/initialized")
            try Task.checkCancellation()
            bootstrapTrace?.emit("computerUseMCPReady", operation: .initialize, channel: .mcp, outcome: .completed)
            opened = true
        } catch {
            owned.forEach { Darwin.close($0) }
            await failed(ComputerUseFailure.unavailable)
            throw error
        }
    }
    func control(_ method: String, fields: [String: CodexJSON] = [:], trace: ComputerUseTrace? = nil) async throws -> CodexJSON {
        try await request(channel: .host, method: method, params: .object(fields), trace: trace)
    }
    func call(_ name: String, arguments: CodexJSON, diagnosticEnvelope: CodexJSON? = nil, trace: ComputerUseTrace? = nil) async throws -> CodexJSON {
        var params: [String: CodexJSON] = ["name": .string(name), "arguments": arguments]
        if let diagnosticEnvelope { params["_meta"] = .object(["dev.macvoicecompanion/diagnostics": diagnosticEnvelope]) }
        // The agent may request up to 90 s of JavaScript evaluation, whereas
        // startup, host admission and cleanup have independent deadlines.
        // Do not let the default 40 s transport timer invalidate an otherwise
        // valid 60–90 s cell. Only the JS call receives the extended budget.
        let deadline = Self.evaluationTransportTimeout(name: name, arguments: arguments, base: timeout)
        return try await request(channel: .mcp, method: "tools/call", params: .object(params),
                                 trace: trace, deadlineOverride: deadline)
    }
    static func evaluationTransportTimeout(name: String, arguments: CodexJSON, base: Duration) -> Duration {
        guard name == "js", case .integer(let milliseconds) = arguments["timeout_ms"],
              (1...90_000).contains(milliseconds) else { return base }
        let requested = Duration.milliseconds(milliseconds + 15_000)
        return requested > base ? requested : base
    }
    private func notify(_ method: String) async throws {
        var data = try JSONEncoder().encode(CodexJSON.object(["jsonrpc": .string("2.0"), "method": .string(method)])); data.append(10)
        try await mcpWriter?.send(data)
    }
    private func request(channel: ComputerUseChannel, method: String, params: CodexJSON,
                         trace requestTrace: ComputerUseTrace? = nil, deadlineOverride: Duration? = nil) async throws -> CodexJSON {
        try Task.checkCancellation()
        guard pid != nil, closing == nil, failure == nil else { throw failure ?? ComputerUseFailure.retired }
        let id = sequence + 1; sequence = id
        var message: [String: CodexJSON] = ["id": .integer(id), "method": .string(method)]
        if channel == .mcp { message["jsonrpc"] = .string("2.0"); message["params"] = params }
        else if case .object(let fields) = params { message.merge(fields) { first, _ in first } }
        var data = try JSONEncoder().encode(CodexJSON.object(message)); data.append(10)
        guard data.count <= 2 * 1024 * 1024 else { throw ComputerUseFailure.invalidResponse }
        let writer = channel == .mcp ? mcpWriter : hostWriter
        let frameData = data
        let operation: ComputerUseExecutionDiagnostic.Operation
        switch method == "tools/call" ? params["name"].string ?? "" : method {
        case "initialize": operation = .initialize
        case "begin": operation = .begin
        case "end": operation = .end
        case "js": operation = .js
        case "js_reset": operation = .reset
        case "get_status": operation = .status
        default: operation = .unknown
        }
        let diagnosticChannel: ComputerUseExecutionDiagnostic.Channel = channel == .mcp ? .mcp : .host
        let pendingTrace = (requestTrace ?? openingTrace)?.child(), started = ContinuousClock.now
        pendingTrace?.emit("computerUseRequestStarted", operation: operation, channel: diagnosticChannel, outcome: .started)
        // The bridge owns cancellation/retirement. Cancelling an MCP waiter must
        // not destroy the independent host lane before its Stop acknowledgement.
        let effectiveTimeout = deadlineOverride ?? timeout
        return try await withCheckedThrowingContinuation { continuation in
            let deadline = Task { [weak self, effectiveTimeout] in
                do { try await Task.sleep(for: effectiveTimeout) } catch { return }
                await self?.failed(ComputerUseFailure.timedOut)
            }
            let pending = Pending(continuation: continuation, deadline: deadline, trace: pendingTrace,
                operation: operation, channel: diagnosticChannel, started: started)
            if channel == .mcp { mcpPending[id] = pending } else { hostPending[id] = pending }
            Task { [weak self, writer, frameData] in
                do { try await writer?.send(frameData) } catch { await self?.failed(ComputerUseFailure.unavailable) }
            }
        }
    }
    private func receive(_ frame: ComputerUseFrame) async {
        guard failure == nil, closing == nil else { return }
        do {
            let message = try JSONDecoder().decode(CodexJSON.self, from: frame.data)
            if frame.channel == .host, message["event"].string == "startup_failed", !hostReady,
               let issue = ComputerUseIssue(message["error"]) {
                await failed(issue); return
            }
            if frame.channel == .host, message["event"].string == "ready" {
                guard !hostReady, message["protocol"] == .integer(1) else { throw ComputerUseFailure.invalidResponse }
                hostReady = true; openingTrace?.emit("computerUseHostReady", operation: .bootstrap, channel: .host, outcome: .completed)
                ready?.resume(); ready = nil; return
            }
            guard case .integer(let id) = message["id"] else {
                if frame.channel == .mcp, message["method"].string?.hasPrefix("notifications/") == true { return }
                throw ComputerUseFailure.invalidResponse
            }
            let pending = frame.channel == .mcp ? mcpPending.removeValue(forKey: id) : hostPending.removeValue(forKey: id)
            guard let pending else { throw ComputerUseFailure.invalidResponse }
            pending.deadline.cancel()
            let issue = ComputerUseIssue(message["result"]["structuredContent"]["error"]) ?? ComputerUseIssue(message["result"]["error"])
            let hostFailure = frame.channel == .host &&
                (message["result"]["phase"] == .string("failed") || message["result"]["cleanup"] == .string("unconfirmed"))
            let responseFailed = message["error"] != .null || message["result"]["isError"] == .bool(true) || issue != nil || hostFailure
            pending.trace?.emit("computerUseResponseReceived", operation: pending.operation, channel: pending.channel,
                outcome: responseFailed ? .failed : .completed,
                since: pending.started, error: issue)
            if message["error"] != .null { pending.continuation.resume(throwing: ComputerUseFailure.invalidResponse) }
            else { pending.continuation.resume(returning: message["result"]) }
        } catch { await failed(ComputerUseFailure.invalidResponse) }
    }
    private func readyTimedOut() async { if ready != nil { await failed(ComputerUseFailure.timedOut) } }
    private func failed(_ error: any Error) async {
        if failure == nil { failure = error }
        let failureTrace = mcpPending.values.first?.trace ?? hostPending.values.first?.trace ?? openingTrace
        ready?.resume(throwing: error); ready = nil
        for pending in Array(mcpPending.values) + Array(hostPending.values) {
            pending.trace?.emit("computerUseRequestFailed", operation: pending.operation, channel: pending.channel,
                outcome: error as? ComputerUseFailure == .timedOut ? .timedOut : .failed, since: pending.started, error: error)
            pending.deadline.cancel(); pending.continuation.resume(throwing: error)
        }
        mcpPending.removeAll(); hostPending.removeAll()
        try? await close(trace: failureTrace)
    }
    func close(trace: ComputerUseTrace? = nil) async throws {
        if let closing { return try await closing.value }
        let closeTrace = (trace ?? openingTrace)?.child(), started = ContinuousClock.now
        closeTrace?.emit("computerUseCloseStarted", operation: .close, outcome: .started)
        failure = failure ?? ComputerUseFailure.retired
        ready?.resume(throwing: ComputerUseFailure.retired); ready = nil
        for pending in Array(mcpPending.values) + Array(hostPending.values) {
            pending.trace?.emit("computerUseRequestRetired", operation: pending.operation, channel: pending.channel, outcome: .cancelled, since: pending.started)
            pending.deadline.cancel(); pending.continuation.resume(throwing: ComputerUseFailure.retired)
        }
        mcpPending.removeAll(); hostPending.removeAll()
        let child = pid, mcp = mcpWriter, host = hostWriter
        mcpWriter = nil; hostWriter = nil
        let task = Task {
            async let a: Void = mcp?.close() ?? (); async let b: Void = host?.close() ?? (); _ = await (a, b)
            if let child {
                let clean = try await Self.reap(child)
                childReaped = true
                if !clean { throw ComputerUseFailure.cleanupUnconfirmed }
            } else { childReaped = true }
        }
        closing = task
        defer { reader?.cancel(); reader = nil; stream?.finish(); stream = nil; pid = nil }
        do {
            try await task.value
            closeTrace?.emit("computerUseCloseCompleted", operation: .close, outcome: .completed, since: started)
        } catch {
            closeTrace?.emit("computerUseCloseFailed", operation: .close, outcome: .failed, since: started, error: error)
            throw error
        }
    }
    private static func descriptors(socket: Bool) throws -> [Int32] {
        var values: [Int32] = [0, 0]
        guard (socket ? socketpair(AF_UNIX, SOCK_STREAM, 0, &values) : pipe(&values)) == 0 else { throw ComputerUseFailure.unavailable }
        var promoted: [Int32] = []
        for value in values {
            let next = fcntl(value, F_DUPFD_CLOEXEC, 10)
            if next < 0 { values.forEach { Darwin.close($0) }; promoted.forEach { Darwin.close($0) }; throw ComputerUseFailure.unavailable }
            promoted.append(next)
        }
        values.forEach { Darwin.close($0) }; return promoted
    }
    private static func read(_ descriptor: Int32, channel: ComputerUseChannel, continuation: AsyncThrowingStream<ComputerUseFrame, Error>.Continuation) {
        DispatchQueue.global(qos: .userInitiated).async {
            defer { Darwin.close(descriptor) }
            var pending = Data()
            do {
                var bytes = [UInt8](repeating: 0, count: 65536)
                while true {
                    var pollFD = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                    let polled = poll(&pollFD, 1, 1000)
                    if polled < 0 && errno == EINTR { continue }
                    guard polled >= 0 else { throw ComputerUseFailure.unavailable }
                    if polled == 0 { continue }
                    let count = Darwin.read(descriptor, &bytes, bytes.count)
                    if count < 0 && [EINTR, EAGAIN, EWOULDBLOCK].contains(errno) { continue }
                    guard count >= 0 else { throw ComputerUseFailure.unavailable }
                    if count == 0 { break }
                    pending.append(contentsOf: bytes.prefix(count))
                    while let newline = pending.firstIndex(of: 10) {
                        let line = Data(pending[..<newline]); pending.removeSubrange(...newline)
                        guard line.count <= 16 * 1024 * 1024 else { throw ComputerUseFailure.invalidResponse }
                        if case .dropped = continuation.yield(.init(channel: channel, data: line)) { throw ComputerUseFailure.invalidResponse }
                    }
                    guard pending.count <= 16 * 1024 * 1024 else { throw ComputerUseFailure.invalidResponse }
                }
                continuation.finish(throwing: ComputerUseFailure.unavailable)
            } catch { continuation.finish(throwing: ComputerUseFailure.unavailable) }
        }
    }
    private static func reap(_ pid: pid_t) async throws -> Bool {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
            DispatchQueue.global(qos: .utility).async {
                var status: Int32 = 0
                let deadline = ContinuousClock.now.advanced(by: .seconds(20))
                while ContinuousClock.now < deadline {
                    let result = waitpid(pid, &status, WNOHANG)
                    if result == pid { continuation.resume(returning: status == 0); return }
                    if result < 0 && errno != EINTR { continuation.resume(throwing: ComputerUseFailure.cleanupUnconfirmed); return }
                    usleep(10000)
                }
                // Kill only our unreaped child; forced exit never confirms native cleanup.
                kill(pid, SIGKILL)
                var result: pid_t
                repeat { result = waitpid(pid, &status, 0) } while result < 0 && errno == EINTR
                if result == pid { continuation.resume(returning: false) }
                else { continuation.resume(throwing: ComputerUseFailure.cleanupUnconfirmed) }
            }
        }
    }
}
