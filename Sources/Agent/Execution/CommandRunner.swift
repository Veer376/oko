import Foundation
import Synchronization

struct CommandRequest: Sendable {
    let arguments: [String]
    let workingDirectory: URL
    /// Supply AgentRuntimeSettings.environment. The runner filters again at the boundary.
    let environment: [String: String]
    let timeout: Duration
    /// Per stdout, stderr and combined capture.
    let outputByteLimit: Int
    var authority: ResourcePermissionLease?
    var pollMilliseconds: Int32 = 10
}

struct CommandResult: Sendable {
    enum End: Sendable, Equatable {
        case exited(Int32), signalled(Int32), timedOut, stopped, accessRevoked, couldNotStart(StartFailure)
        case statusUnavailable // A failed wait must not invent an exit code or signal.
    }
    enum StartFailure: Sendable, Equatable {
        case busy, shutDown, invalidRequest, programUnavailable, system(Int32)
    }
    enum Issue: Sendable, Equatable {
        case outputRead(Int32), outputDrainExpired, signal(Int32), wait(Int32)
    }
    let end: End
    let stdout: CommandOutput
    let stderr: CommandOutput
    /// Observed pipe-read order, not a guarantee of the child's inter-stream write order.
    let combined: CommandOutput
    let duration: Duration
    let processID: Int32?
    let issues: [Issue]

    static func empty(_ end: End) -> Self {
        let empty = CommandOutput(head: Data(), tail: Data(), totalBytes: 0)
        return .init(end: end, stdout: empty, stderr: empty, combined: empty, duration: .zero, processID: nil, issues: [])
    }
}

/// One command per instance. Admission and cancellation are synchronous; all POSIX I/O is on a GCD lane.
final class CommandRunner: Sendable {
    private struct State {
        var active: CommandCancellation?
        var closed = false
        var shutdownWaiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "oko.harness.command", qos: .userInitiated)

    func run(_ request: CommandRequest, onSpawn: (@Sendable (Int32) -> Void)? = nil,
             onOutput: (@Sendable (UnsafeRawBufferPointer) -> Void)? = nil) async -> CommandResult {
        let cancellation = CommandCancellation()
        return await withTaskCancellationHandler {
            if Task.isCancelled { cancellation.cancel() }
            return await withCheckedContinuation { continuation in
                let failure: CommandResult.End? = state.withLock { state in
                    if state.closed { return .couldNotStart(.shutDown) }
                    if state.active != nil { return .couldNotStart(.busy) }
                    state.active = cancellation
                    return nil
                }
                if let failure { continuation.resume(returning: .empty(failure)); return }
                queue.async { [self] in
                    let result = CommandProcess.run(request, cancellation: cancellation, onSpawn: onSpawn, onOutput: onOutput)
                    let waiters = state.withLock { state in
                        state.active = nil
                        let waiters = state.shutdownWaiters
                        state.shutdownWaiters.removeAll()
                        return waiters
                    }
                    continuation.resume(returning: result)
                    waiters.forEach { $0.resume() }
                }
            }
        } onCancel: { cancellation.cancel() }
    }

    /// Permanently closes admission, stops any current command and waits for its descriptors and leader to be reclaimed.
    func shutdown() async {
        await withCheckedContinuation { continuation in
            let idle = state.withLock { state in
                state.closed = true
                guard let active = state.active else { return true }
                active.cancel()
                state.shutdownWaiters.append(continuation)
                return false
            }
            if idle { continuation.resume() }
        }
    }
}

final class CommandCancellation: Sendable {
    private let cancelled = Mutex(false)
    var isCancelled: Bool { cancelled.withLock { $0 } }
    func cancel() { cancelled.withLock { $0 = true } }
    /// Linearizes Stop with posix_spawn: if launch wins, normal group cleanup owns the child.
    func whileActive<T: Sendable>(_ body: () throws -> T) rethrows -> T? {
        try cancelled.withLock { value in try value ? nil : body() }
    }
}
