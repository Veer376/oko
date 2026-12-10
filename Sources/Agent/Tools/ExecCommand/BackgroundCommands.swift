import Darwin
import Foundation
import OSLog
import Synchronization

/// One harness home owns the job numbers and one runner per live job.
///
///     admit → reserve number on disk → spawn → return job number to the turn
///                                       └─ pipe chunks → live snapshot
///                                          process end → ledger → onEnded → wake
@MainActor
final class BackgroundCommands {
    private struct Ledger: Codable {
        var nextID = 1
        var jobs: [BackgroundCommandJob] = []

        mutating func trim() {
            // Terminal records are appended in completion order. Running reservations always survive.
            let expired = jobs.filter { $0.status != .running }.dropLast(50)
            let ids = Set(expired.map(\.id))
            jobs.removeAll { ids.contains($0.id) }
        }
    }

    private struct Running {
        let task: Task<Void, Never>
        let snapshot: () -> CommandOutput
        var stopRequested = false
    }

    private static let log = Logger(subsystem: "app.oko", category: "BackgroundCommands")
    private let file: URL
    private var writer: FileHandle?
    private var ledger = Ledger()
    private var running: [Int: Running] = [:]
    private var closed = false
    var onEnded: (() -> Void)?

    init(home: URL) {
        file = home.appendingPathComponent("background-commands.json")
        if FileManager.default.fileExists(atPath: file.path) { openLedger() }
    }

    private func openLedger() {
        let home = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // A second Oko instance must neither reuse a number nor recover the first instance's live jobs.
            // The lock has a stable inode across atomic ledger replacements and is released by the OS on exit.
            let fd = open(home.appendingPathComponent("background-commands.lock").path,
                          O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            writer = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            let saved = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file))
            guard saved.nextID > (saved.jobs.map(\.id).max() ?? 0) else { throw CocoaError(.fileReadCorruptFile) }
            ledger = saved
        } catch let error as CocoaError where writer != nil && error.code == .fileReadNoSuchFile {
            return
        } catch {
            closed = true // Never replace an unreadable ledger and reuse its job numbers.
            writer = nil
            Self.log.error("Could not load background command ledger (code \((error as NSError).code))")
            return
        }
        let interrupted = ledger.jobs.filter { $0.status == .running }
        if !interrupted.isEmpty {
            ledger.jobs.removeAll { $0.status == .running }
            for var job in interrupted {
                job.status = .lost
                job.reason = "Oko stopped while it ran"
                job.reported = false
                ledger.jobs.append(job)
            }
            ledger.trim()
            persistChanges()
        }
    }

    func job(_ id: Int, in conversation: UUID) -> BackgroundCommandJob? {
        ledger.jobs.first { $0.id == id && $0.conversation == conversation }
    }

    func unreported(in conversation: UUID) -> [BackgroundCommandJob] {
        ledger.jobs.filter { $0.conversation == conversation && $0.status != .running && !$0.reported }
            .sorted { $0.id < $1.id }
    }

    func start(_ request: CommandRequest, command: String, description: String, conversation: UUID,
               trace: HarnessCommandTrace = .init(nil, nil)) async -> HarnessCommandOutput {
        if writer == nil && !closed { openLedger() }
        guard !closed, ledger.nextID < Int.max else { return .notExecuted("Background commands are unavailable.") }
        guard !Task.isCancelled else { return .notExecuted("request interrupted", interrupted: true) }
        guard running.count < 4 else { return .notExecuted("Four background jobs are running. Stop one or wait for one to finish.") }
        guard (0...CommandProcess.maximumOutputByteLimit).contains(request.outputByteLimit) else {
            return .notExecuted("Invalid command output limit.")
        }
        let id = ledger.nextID
        let job = BackgroundCommandJob(id: id, conversation: conversation, command: String(command.prefix(300)), description: description)
        ledger.nextID += 1
        ledger.jobs.append(job)
        do { try save() } catch {
            ledger.jobs.removeLast()
            Self.log.error("Could not reserve a background job (code \((error as NSError).code))")
            return .notExecuted("Could not save the background job before launch.")
        }
        var admitted = request
        admitted.pollMilliseconds = 100
        let buffer = Mutex(CommandOutputBuffer(capacity: admitted.outputByteLimit))
        return await withCheckedContinuation { started in
            // This unstructured task belongs to the job. A cancelled turn only stops its own runner.
            let task = Task { @MainActor in
                let result = await CommandRunner().run(admitted, onSpawn: { pid in
                    trace.spawned(pid)
                    started.resume(returning: .init(text: "Started in the background as job \(id): \(description). Oko will report when it ends.",
                                                   status: "completed", processID: pid))
                }, onOutput: { bytes in buffer.withLock { $0.append(bytes) } })
                let active = running.removeValue(forKey: id)
                var ended = job
                ended.finish(result, quitting: closed, stoppedByAgent: active?.stopRequested == true)
                ledger.jobs.removeAll { $0.id == id }
                ledger.jobs.append(ended)
                ledger.trim()
                persistChanges()
                if result.processID == nil {
                    started.resume(returning: .notExecuted(ended.statusLine))
                } else {
                    trace.ended(result, durationMS: Int(ended.seconds * 1000), outputBytes: Int(clamping: result.combined.totalBytes),
                                truncated: result.combined.droppedBytes > 0)
                }
                if !ended.reported && !closed { onEnded?() }
            }
            running[id] = Running(task: task, snapshot: { buffer.withLock { $0.output } })
        }
    }

    func read(_ id: Int, in conversation: UUID, stop: Bool, outputTokens: Int) async -> HarnessCommandOutput {
        guard let record = job(id, in: conversation) else { return .notExecuted("No job \(id) in this chat.") }
        let bytes = min(max(0, outputTokens), HarnessCommandTool.captureBytes / 4) * 4
        if let active = running[id] {
            if !stop { return record.reply(bytes: bytes, liveOutput: active.snapshot()) }
            running[id]?.stopRequested = true
            active.task.cancel()
            await active.task.value
        }
        guard let ended = job(id, in: conversation) else { return .notExecuted("Job \(id) is no longer retained.") }
        if !closed { markReported([id]) }
        return ended.reply(bytes: bytes)
    }

    func markReported(_ ids: [Int]) {
        guard !closed else { return }
        let selected = Set(ids)
        let changed = ledger.jobs.indices.filter { selected.contains(ledger.jobs[$0].id) && !ledger.jobs[$0].reported && ledger.jobs[$0].status != .running }
        for index in changed { ledger.jobs[index].reported = true }
        if !changed.isEmpty { persistChanges() }
    }

    func shutdown() async {
        closed = true
        let tasks = running.values.map(\.task)
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
        writer = nil
    }

    private func save() throws {
        try JSONEncoder().encode(ledger).write(to: file, options: .atomic)
    }

    private func persistChanges() {
        do { try save() } catch { Self.log.error("Could not save background command ledger (code \((error as NSError).code))") }
    }
}
