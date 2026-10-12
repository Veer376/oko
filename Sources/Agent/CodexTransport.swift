import Foundation
import Darwin

/// The serial queue owns all mutable subprocess resources. Blocking reads and
/// writes never run on the main actor or Swift's cooperative executor.
private final class CodexProcessIO: @unchecked Sendable {
    private let queue = DispatchQueue(label: "companion.codex.io")
    private var process: Process?
    private var input: FileHandle?
    private var generation: UUID?
    private var lastClosedGeneration: UUID?
    private var stream: AsyncThrowingStream<Data, Error>.Continuation?
    func open(_ settings: CodexRuntimeSettings, generation: UUID) async throws -> AsyncThrowingStream<Data, Error> {
        try await withCheckedThrowingContinuation { waiter in
            queue.async { [self] in
                do {
                    guard lastClosedGeneration != generation else { throw CodexAgentError.interrupted }
                    guard process == nil, let binary = settings.executable else { throw CodexAgentError.executableMissing }
                    try settings.prepare()
                    let child = Process(), stdout = Pipe(), stdin = Pipe(), stderr = Pipe()
                    child.executableURL = binary
                    child.arguments = settings.arguments
                    child.currentDirectoryURL = settings.scratch
                    child.environment = settings.environment
                    child.standardInput = stdin; child.standardOutput = stdout; child.standardError = stderr
                    let pair = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(256))
                    child.terminationHandler = { [weak self] _ in self?.ended(generation) }
                    try child.run()
                    process = child; input = stdin.fileHandleForWriting
                    if let descriptor = input?.fileDescriptor {
                        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
                        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
                    }
                    self.generation = generation; stream = pair.continuation
                    let output = stdout.fileHandleForReading, errors = stderr.fileHandleForReading
                    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                        var framer = CodexLineFramer()
                        do {
                            while true {
                                let chunk = output.availableData
                                if chunk.isEmpty { break }
                                for frame in try framer.append(chunk) {
                                    if case .dropped = pair.continuation.yield(frame) {
                                        throw CodexAgentError.invalidResponse
                                    }
                                }
                            }
                            guard framer.pending.isEmpty else { throw CodexAgentError.invalidResponse }
                            pair.continuation.finish()
                        } catch {
                            pair.continuation.finish(throwing: error)
                        }
                        try? output.close()
                        self?.ended(generation)
                    }
                    // Drain stderr without retaining its potentially sensitive contents.
                    DispatchQueue.global(qos: .utility).async {
                        while !errors.availableData.isEmpty {}
                        try? errors.close()
                    }
                    waiter.resume(returning: pair.stream)
                } catch {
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
                    let deadline = ContinuousClock.now.advanced(by: .seconds(20))
                    try data.withUnsafeBytes { bytes in
                        guard let base = bytes.baseAddress else { return }
                        var offset = 0
                        while offset < bytes.count {
                            guard ContinuousClock.now < deadline else {
                                throw CodexAgentError.serverClosed
                            }
                            let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                            if count > 0 { offset += count; continue }
                            if count < 0 && errno == EINTR { continue }
                            guard count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) else { throw CodexAgentError.serverClosed }
                            var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                            _ = poll(&pollDescriptor, 1, 50)
                        }
                    }
                    waiter.resume()
                } catch {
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
            if process.isRunning {
                process.terminate()
                let end = Date().addingTimeInterval(2)
                while process.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            process.waitUntilExit()
        }
        process = nil; generation = nil
        stream?.finish(); stream = nil
    }
}

actor CodexTransport {
    private let io: CodexProcessIO
    init() { io = CodexProcessIO() }
    func open(_ settings: CodexRuntimeSettings, generation: UUID) async throws -> AsyncThrowingStream<Data, Error> {
        try await io.open(settings, generation: generation)
    }
    func send(_ packet: CodexPacket, generation: UUID) async throws {
        try await io.send(packet.framed(), generation: generation)
    }
    func close(generation: UUID) async { await io.close(generation: generation) }
}
