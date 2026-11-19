import Foundation

struct ScriptHostConfiguration: Sendable {
    let executable: URL
    var arguments: [String] = []
    var cellTimeout: Duration = .seconds(45)
    var exitTimeout: Duration = .milliseconds(100)

    static func bundled(in bundle: URL = Bundle.main.bundleURL) throws -> Self {
        let executable = bundle.resolvingSymlinksInPath().appendingPathComponent("Contents/Helpers/OkoScriptHost")
        guard executable.resolvingSymlinksInPath() == executable.standardizedFileURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { throw ComputerUseProcessFailure.unavailable }
        return .init(executable: executable)
    }
}

/// One instance is one turn. Stop is terminal; reset kills the helper and
/// clears its state/last look. A replacement waits for the previous child and
/// operation to finish. No failed cell or native operation is ever replayed.
@MainActor
final class ComputerUseScriptSession {
    private final class Cell {
        let id = UUID()
        let gate = ScriptCellCancellation()
        var continuation: CheckedContinuation<ScriptCellResult, Never>?
        var deadline: Task<Void, Never>?
        var operation: Task<Void, Never>?
        var current: ScriptHostCall?
        var currentStarted = false
        var admission: NativeDriverAdmission?
        var queued: [ScriptHostCall] = []
        var sleeps: [Int: ContinuousClock.Instant] = [:]
        var lastCallID = 0
        var receivedBytes = 0
        var result = ScriptCellResult()
    }
    private let configuration: ScriptHostConfiguration
    private let operations: ComputerUseOperations
    private var process: ComputerUseProcess?
    private var connectionID = UUID()
    private var reader: Task<Void, Never>?
    private var retirement: Task<Void, Error>?
    private var active: Cell?
    private var stopped = false
    private var lostState = false

    init(configuration: ScriptHostConfiguration, operations: ComputerUseOperations) {
        self.configuration = configuration; self.operations = operations
    }

    func evaluate(_ code: String, timeout: Duration? = nil) async -> ScriptCellResult {
        guard !stopped else { return .init(failure: .init(.stopped), stateLost: true) }
        guard active == nil else { return .init(failure: .init(.busy, message: "A cell is already running.")) }
        let deadline = min(timeout ?? configuration.cellTimeout, configuration.cellTimeout)
        guard code.utf8.count <= 512 * 1024, deadline > .zero else {
            return .init(failure: .init(.unavailable, message: "Cell exceeds its size or time limit."))
        }
        let cell = Cell(); active = cell
        cell.result.stateLost = lostState
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                cell.continuation = continuation
                let task = Task { [weak self] in await self?.start(cell, code: code) }
                cell.gate.add { task.cancel() }
                cell.deadline = Task { [weak self, timeout = deadline] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    guard let self, self.active?.id == cell.id else { return }
                    self.retire(.timedOut)
                }
            }
        } onCancel: { [weak self, gate = cell.gate, id = cell.id] in
            // Cancellation fences the native task and helper pipe synchronously,
            // even before the MainActor can process the terminal result.
            gate.cancel()
            Task { @MainActor in
                guard self?.active?.id == id else { return }
                self?.stop()
            }
        }
    }

    func stop() { stopped = true; retire(.stopped) }

    #if DEBUG
    var helperProcessIdentifier: Int32? { process?.processIdentifier }
    var isSleeping: Bool { active?.sleeps.isEmpty == false }
    #endif

    func reset() async throws {
        retire(.stopped)
        try await waitForCleanup()
    }

    func shutdown() async throws {
        stop()
        do { try await waitForCleanup() }
        catch { try? await operations.shutdown(); throw error }
        try await operations.shutdown()
    }

    private func waitForCleanup() async throws {
        if let retirement { try await retirement.value }
    }

    private func start(_ cell: Cell, code: String) async {
        do {
            try await waitForCleanup()
            guard active?.id == cell.id, !cell.gate.isCancelled, !stopped else { return }
            if process == nil {
                let child = try ComputerUseProcess(executable: configuration.executable, arguments: configuration.arguments,
                                                   environment: [:], exitTimeout: configuration.exitTimeout, bufferedFrames: 128)
                let id = UUID(); connectionID = id; process = child; lostState = false
                reader = Task { [weak self, frames = child.frames] in
                    do { for try await frame in frames { self?.receive(frame, connection: id) } }
                    catch {
                        guard let self, self.connectionID == id else { return }
                        self.retire(.helperExited)
                    }
                }
            }
            guard let process else { throw ComputerUseProcessFailure.unavailable }
            cell.gate.add { process.fence() }
            try await send(.evaluate(cell: cell.id, code: code), to: process)
        } catch {
            guard active?.id == cell.id else { return }
            retire(retirement == nil ? .unavailable : .cleanupUnconfirmed)
        }
    }

    private func receive(_ data: Data, connection: UUID) {
        guard connectionID == connection else { return }
        guard let cell = active, !cell.gate.isCancelled else { retire(.invalidMessage); return }
        cell.receivedBytes += data.count
        guard cell.receivedBytes <= 16 * 1024 * 1024,
              let event = try? JSONDecoder().decode(ScriptHostEvent.self, from: data) else { retire(.outputLimit); return }
        switch event {
        case .call(let id, let request):
            guard id == cell.id, request.method != .sleep, request.id > cell.lastCallID,
                  request.id <= 256, cell.queued.count < 32 else { retire(.invalidMessage); return }
            cell.lastCallID = request.id; cell.queued.append(request)
            dispatchNext(cell)
        case .output(let id, let output):
            guard id == cell.id, cell.result.outputs.count < 64 else { retire(.outputLimit); return }
            if case .image(let image) = output, ComputerUseObservation.image(image.data, mime: image.mimeType) != image { retire(.invalidMessage); return }
            cell.result.outputs.append(output)
        case .sleeping(let id, let call):
            guard id == cell.id, call > cell.lastCallID, call <= 256 else { retire(.invalidMessage); return }
            cell.lastCallID = call; cell.sleeps[call] = .now
        case .slept(let id, let call, let duration):
            guard id == cell.id, cell.sleeps.removeValue(forKey: call) != nil else { retire(.invalidMessage); return }
            operations.recordSleep(durationMS: duration)
        case .finished(let id, let value, let error):
            guard id == cell.id else { retire(.invalidMessage); return }
            guard cell.current == nil, cell.queued.isEmpty, cell.sleeps.isEmpty, error?.reason != .unawaitedCall else { retire(.unawaitedCall); return }
            cell.result.value = value; cell.result.failure = error
            complete(cell)
        }
    }

    private func dispatchNext(_ cell: Cell) {
        guard active?.id == cell.id, !cell.gate.isCancelled, cell.current == nil,
              !cell.queued.isEmpty, let process else { return }
        let request = cell.queued.removeFirst(); cell.current = request; cell.currentStarted = false
        let admission = NativeDriverAdmission(); cell.admission = admission
        let operations = operations
        let task = Task { [weak self] in
            guard !cell.gate.isCancelled, !Task.isCancelled else { return }
            cell.currentStarted = true
            let result = await operations.perform(request, admission: admission)
            guard let self, self.active?.id == cell.id, !cell.gate.isCancelled else { return }
            if let action = result.action { cell.result.actions.append(action) }
            cell.current = nil; cell.operation = nil; cell.admission = nil
            do {
                try await self.send(.reply(cell: cell.id, call: request.id, value: result.value), to: process)
                self.dispatchNext(cell)
            } catch {
                if self.active?.id == cell.id { self.retire(.helperExited) }
            }
        }
        cell.operation = task
        cell.gate.add { admission.fence(); task.cancel() }
    }

    private func send(_ command: ScriptHostCommand, to process: ComputerUseProcess) async throws {
        try Task.checkCancellation()
        var data = try JSONEncoder().encode(command); data.append(10)
        guard data.count <= 16 * 1024 * 1024 else { throw ComputerUseProcessFailure.unavailable }
        try await process.send(data)
    }

    private func complete(_ cell: Cell) {
        guard active?.id == cell.id else { return }
        cell.deadline?.cancel(); cell.deadline = nil
        active = nil
        let continuation = cell.continuation; cell.continuation = nil
        continuation?.resume(returning: cell.result)
    }

    private func retire(_ reason: ScriptFailure.Reason) {
        let cell = active
        cell?.gate.cancel()
        operations.invalidate()
        lostState = true
        connectionID = UUID()
        reader?.cancel(); reader = nil
        if let process {
            process.fence(); self.process = nil
            retirement = Task { [operation = cell?.operation] in
                await operation?.value
                _ = try await process.finish() // A killed JS loop is expected; reaping must still succeed.
            }
        }
        if let cell {
            if let current = cell.current {
                if !cell.currentStarted { operations.recordNotDispatched(current) }
                if current.method.mayMutate {
                    cell.result.actions.append(cell.admission?.wasMutationSent == true ? .init(effect: .unknown, dispatch: .unknown,
                        hint: "Cell ended during input. Do not retry; observe before further input.") : .refused("Cell ended before input started."))
                }
            }
            for request in cell.queued {
                operations.recordNotDispatched(request)
                if request.method.mayMutate { cell.result.actions.append(.refused("Cell ended before queued input started.")) }
            }
            for started in cell.sleeps.values {
                let duration = started.duration(to: .now).components
                operations.recordSleep(durationMS: Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000), effect: .refused)
            }
            cell.result.failure = .init(reason); cell.result.stateLost = true
            complete(cell)
        }
    }
}

/// Task cancellation handlers run off actor. This small gate gives them an
/// immediate fence and cancels a task registered after cancellation as well.
private final class ScriptCellCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var handlers: [@Sendable () -> Void] = []
    var isCancelled: Bool { lock.withLock { cancelled } }
    func add(_ handler: @escaping @Sendable () -> Void) {
        let run = lock.withLock { if cancelled { return true }; handlers.append(handler); return false }
        if run { handler() }
    }
    func cancel() {
        let pending = lock.withLock { cancelled = true; let pending = handlers; handlers = []; return pending }
        pending.forEach { $0() }
    }
}
