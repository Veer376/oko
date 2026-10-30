import Foundation
import Darwin

/// The serial queue owns all mutable subprocess resources. Blocking reads and
/// writes never run on the main actor or Swift's cooperative executor.
private final class CodexProcessIO: @unchecked Sendable {
    private let queue = DispatchQueue(label: "companion.codex.io")
    private var process: Process?
    private var processGroup: pid_t?
    private var input: FileHandle?
    private var generation: UUID?
    private var lastClosedGeneration: UUID?
    private var stream: AsyncThrowingStream<Data, Error>.Continuation?
    private let diagnostics: DiagnosticStore?
    private var diagnosticContext: DiagnosticContext?
    private let writeDeadline: TimeInterval
    init(diagnostics: DiagnosticStore?, writeDeadline: TimeInterval) { self.diagnostics = diagnostics; self.writeDeadline = writeDeadline }

    func open(_ settings: CodexRuntimeSettings, generation: UUID, context: DiagnosticContext?, redactor: DiagnosticRedactor? = nil) async throws -> AsyncThrowingStream<Data, Error> {
        try await withCheckedThrowingContinuation { waiter in
            queue.async { [self] in
                do {
                    let processContext = DiagnosticContext(launchID: context?.launchID ?? diagnostics?.launchID ?? UUID(), connectionID: generation)
                    diagnosticContext = processContext
                    diagnostics?.emit("processLaunching", subsystem: .process, context: processContext, details: .init(outcome: .started))
                    guard lastClosedGeneration != generation else { throw CodexAgentError.interrupted }
                    guard process == nil, let binary = settings.executable else { throw CodexAgentError.executableMissing }
                    try settings.prepare()
                    let child = Process(), stdout = Pipe(), stdin = Pipe(), stderr = Pipe()
                    child.executableURL = binary
                    child.arguments = settings.launchArguments
                    child.currentDirectoryURL = settings.scratch
                    child.environment = settings.environment
                    child.standardInput = stdin; child.standardOutput = stdout; child.standardError = stderr
                    // stdout is newline-delimited JSON-RPC. stderr is drained
                    // separately for diagnostics; mixing it into stdout corrupts
                    // framing, and leaving it unread can block the child process.
                    let pair = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(256))
                    child.terminationHandler = { [weak self, diagnostics] ended in
                        diagnostics?.emit(ended.terminationReason == .uncaughtSignal ? "processSignalled" : "processExited", subsystem: .process, context: processContext,
                            details: .init(code: Int(ended.terminationStatus), pid: ended.processIdentifier, running: false))
                        self?.ended(generation)
                    }
                    try child.run()
                    guard getpgid(child.processIdentifier) == child.processIdentifier else {
                        child.terminate(); child.waitUntilExit()
                        throw CodexAgentError.turnFailed("Codex could not establish an owned process group.")
                    }
                    diagnostics?.emit("processLaunched", subsystem: .process, context: processContext,
                                      details: .init(outcome: .completed, pid: child.processIdentifier, running: true))
                    process = child; processGroup = child.processIdentifier; input = stdin.fileHandleForWriting
                    if let descriptor = input?.fileDescriptor {
                        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
                        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
                    }
                    self.generation = generation; stream = pair.continuation
                    let output = stdout.fileHandleForReading, errors = stderr.fileHandleForReading
                    DispatchQueue.global(qos: .userInitiated).async { [weak self, diagnostics] in
                        var framer = CodexLineFramer()
                        do {
                            while true {
                                let chunk = output.availableData
                                if chunk.isEmpty { diagnostics?.emit("stdoutEOF", subsystem: .process, context: processContext); break }
                                for frame in try framer.append(chunk) {
                                    if case .dropped = pair.continuation.yield(frame) {
                                        diagnostics?.emit("frameOverflow", subsystem: .process, context: processContext,
                                                          details: .init(outcome: .dropped)); throw CodexAgentError.invalidResponse
                                    }
                                }
                            }
                            guard framer.pending.isEmpty else { throw CodexAgentError.invalidResponse }
                            pair.continuation.finish()
                        } catch {
                            diagnostics?.emit("framingFailed", subsystem: .process, context: processContext,
                                              details: .init(outcome: .failed, byteCount: framer.pending.count))
                            pair.continuation.finish(throwing: error)
                        }
                        try? output.close()
                        self?.ended(generation)
                    }
                    // Always drain; persist sanitized text only during an explicit capture.
                    DispatchQueue.global(qos: .utility).async { [diagnostics] in
                        let reader = DiagnosticStderrReader(store: diagnostics, context: processContext, redactor: redactor ?? settings.apiSnapshot?.redactor ?? .init())
                        while true { let data = errors.availableData; if data.isEmpty { break }; reader.append(data) }
                        reader.finish()
                        try? errors.close()
                    }
                    waiter.resume(returning: pair.stream)
                } catch {
                    diagnostics?.emit("processLaunchFailed", subsystem: .process, context: diagnosticContext,
                                      details: .init(outcome: .failed, code: (error as NSError).code))
                    waiter.resume(throwing: error)
                }
            }
        }
    }

    func send(_ data: Data, generation: UUID) async throws {
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    guard self.generation == generation, let input else { throw CodexAgentError.serverClosed }
                    let descriptor = input.fileDescriptor
                    let deadline = ContinuousClock.now.advanced(by: .seconds(writeDeadline))
                    try data.withUnsafeBytes { bytes in
                        guard let base = bytes.baseAddress else { return }
                        var offset = 0
                        var reportedBlocked = false
                        while offset < bytes.count {
                            guard ContinuousClock.now < deadline else {
                                diagnostics?.emit("processWriteTimedOut", subsystem: .process, context: diagnosticContext,
                                                  details: .init(outcome: .timedOut, byteCount: bytes.count - offset))
                                throw CodexAgentError.serverClosed
                            }
                            let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                            if count > 0 { offset += count; continue }
                            if count < 0 && errno == EINTR { continue }
                            guard count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) else { throw CodexAgentError.serverClosed }
                            if !reportedBlocked {
                                reportedBlocked = true
                                diagnostics?.emit("processWriteBlocked", subsystem: .process, context: diagnosticContext,
                                                  details: .init(byteCount: bytes.count - offset))
                            }
                            var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                            _ = poll(&pollDescriptor, 1, 50)
                        }
                    }
                    waiter.resume()
                } catch {
                    diagnostics?.emit("processWriteFailed", subsystem: .process, context: diagnosticContext,
                                      details: .init(outcome: .failed, code: Int(errno)))
                    waiter.resume(throwing: CodexAgentError.serverClosed)
                }
            }
        }
    }

    func close(generation: UUID) async {
        await withCheckedContinuation { waiter in
            queue.async { [self] in
                lastClosedGeneration = generation
                guard self.generation == generation else { waiter.resume(); return }
                closeOwnedProcess()
                waiter.resume()
            }
        }
    }

    private func ended(_ generation: UUID) {
        queue.async { [self] in
            guard self.generation == generation else { return }
            // Stdout EOF, not termination notification, ends the stream; final
            // frames already in the pipe must still be delivered in order.
            if process?.isRunning == true { closeOwnedProcess() }
        }
    }

    private func closeOwnedProcess() {
        try? input?.close(); input = nil
        if let process {
            if let group = processGroup { kill(-group, SIGTERM) }
            else if process.isRunning { process.terminate() }
            let end = Date().addingTimeInterval(2)
            while process.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
            if let group = processGroup { kill(-group, SIGKILL) }
            else if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            diagnostics?.emit("processReaped", subsystem: .process, context: diagnosticContext,
                              details: .init(outcome: .completed, code: Int(process.terminationStatus), pid: process.processIdentifier, running: false))
        }
        process = nil; processGroup = nil; generation = nil
        stream?.finish(); stream = nil
    }
}

actor CodexTransport {
    private let io: CodexProcessIO
    private let diagnostics: DiagnosticStore?
    private var groqBridge: (generation: UUID, bridge: GroqResponsesBridge)?
    init(diagnostics: DiagnosticStore? = nil, writeDeadline: TimeInterval = 20) {
        self.diagnostics = diagnostics
        io = CodexProcessIO(diagnostics: diagnostics, writeDeadline: writeDeadline)
    }
    func open(_ settings: CodexRuntimeSettings, generation: UUID, context: DiagnosticContext? = nil) async throws -> AsyncThrowingStream<Data, Error> {
        guard let snapshot = settings.apiSnapshot, snapshot.connection.providerKind == .groq else {
            return try await io.open(settings, generation: generation, context: context)
        }
        guard groqBridge == nil else { throw CodexAgentError.turnFailed("Previous Groq transport is still open.") }
        let bridge = try GroqResponsesBridge(snapshot: snapshot, toolAliases: settings.apiToolAliases,
            diagnostics: diagnostics, diagnosticContext: context.map { value in
                var value = value; value.connectionID = generation; return value
            } ?? diagnostics.map { DiagnosticContext(launchID: $0.launchID, connectionID: generation) })
        groqBridge = (generation, bridge)
        do {
            let endpoint = try await bridge.start()
            try Task.checkCancellation()
            guard groqBridge?.generation == generation else { throw CodexAgentError.interrupted }
            var routed = settings, connection = snapshot.connection
            connection.baseURL = endpoint.absoluteString; connection.authentication = .bearer; connection.headerNames = []
            routed.apiSnapshot = .init(connection: connection, secrets: .init(apiKey: bridge.token), model: snapshot.model)
            routed.arguments += ["-c", "model_providers.\(connection.providerID).request_max_retries=0", "-c", "model_providers.\(connection.providerID).stream_max_retries=0"]
            return try await io.open(routed, generation: generation, context: context, redactor: .init(secrets: snapshot.redactor.secrets + [bridge.token]))
        } catch {
            await bridge.stop()
            if groqBridge?.generation == generation { groqBridge = nil }
            throw error
        }
    }
    func send(_ packet: CodexPacket, generation: UUID) async throws {
        try await io.send(packet.framed(), generation: generation)
    }
    func close(generation: UUID) async {
        await io.close(generation: generation)
        if let selected = groqBridge, selected.generation == generation {
            groqBridge = nil; await selected.bridge.stop()
        }
    }
}
