import Foundation

/// JSONSerialization returns a newly allocated value tree that we never mutate
/// after parsing. This envelope is the only isolation-crossing RPC value.
private struct CodexRPCResult: @unchecked Sendable {
    let object: [String: Any]
}

@MainActor
protocol CodexRunning: AnyObject {
    func run(
        prompt: String,
        threadID: String?,
        onDelta: @escaping @MainActor (String) -> Void,
        onWorking: @escaping @MainActor () -> Void
    ) async throws -> (text: String, threadID: String)
    func stop()
}

/// One supervised stdio process per conversational turn. Codex persists
/// non-ephemeral thread state, so follow-ups resume by thread ID. This choice
/// makes interruption and crash recovery deterministic: kill the old process
/// instead of allowing a stuck turn to poison the next PTT interaction.
@MainActor
final class CodexAppServer: CodexRunning {
    private func trace(_ stage: String) {
        guard ProcessInfo.processInfo.environment["COMPANION_CODEX_TRACE"] == "1" else { return }
        // Stage only. Never log prompts, authentication, raw JSON or file contents.
        fputs("codex_m2_stage: \(stage)\n", stderr)
    }
    private var process: Process?
    private var input: FileHandle?
    private var receiveTask: Task<Void, Never>?
    private var pending = [Int: CheckedContinuation<CodexRPCResult, Error>]()
    private var requestNumber = 0
    private var turnContinuation: CheckedContinuation<String, Error>?
    private var terminalBeforeWait: (turn: String, status: String, error: String?)?
    private var currentThread: String?
    private var currentTurn: String?
    private var streamedText = ""
    private var finalMessage = ""
    private var textObserver: (@MainActor (String) -> Void)?
    private var hasClosed = false
    private var completionWatchdog: Task<Void, Never>?

    static let instructions = """
    You are the reasoning assistant of a small, push-to-talk macOS companion.
    In this milestone, answer questions using your general knowledge. Do not
    access local files, execute commands, call tools, make changes, or attempt
    computer control. If asked to act on the Mac, explain that actions and
    screen access have not been enabled yet. Be concise and conversational.
    User speech is transcribed text; infer spoken punctuation naturally.
    """

    /// Only report generic errors to the UI; never display stderr, auth tokens,
    /// tool outputs, or raw RPC diagnostics in the floating panel.
    static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let candidates = [
            home + "/.npm-global/bin/codex",
            home + "/.local/bin/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex"
        ] + path.split(separator: ":").map { String($0) + "/codex" }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:))
            .map { URL(fileURLWithPath: $0) }
    }

    private static func workingDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-voice-companion-codex-m2", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func run(
        prompt: String,
        threadID: String?,
        onDelta: @escaping @MainActor (String) -> Void,
        onWorking: @escaping @MainActor () -> Void = {}
    ) async throws -> (text: String, threadID: String) {
        guard prompt.trimmingCharacters(in: .whitespacesAndNewlines).count > 0 else {
            throw CodexAgentError.invalidResponse
        }
        let workspace = try Self.workingDirectory()
        try launch()
        trace("launched")
        textObserver = onDelta
        streamedText = ""
        finalMessage = ""
        do {
            trace("initialize_send")
            _ = try await call(
                "initialize",
                params: ["clientInfo": ["name": "mac_voice_companion", "title": "Companion", "version": "0.2.0"]],
                timeout: 12
            )
            trace("initialize_ok")
            try send(["method": "initialized"])
            let selectedThread: String
            if let threadID, !threadID.isEmpty {
                do {
                    let response = try await call("thread/resume", params: [
                        "threadId": threadID,
                        "approvalPolicy": "never",
                        "sandbox": "read-only",
                        "cwd": workspace.path
                    ], timeout: 20)
                    selectedThread = (response["thread"] as? [String: Any])?["id"] as? String ?? threadID
                } catch {
                    // Retain identity honesty: if Codex cannot resume the old
                    // thread, do not silently start a fresh thread as a follow-up.
                    throw CodexAgentError.turnFailed("Conversation could not resume. Start a new conversation.")
                }
            } else {
                let response = try await call("thread/start", params: [
                    "cwd": workspace.path,
                    "ephemeral": false,
                    "model": "gpt-6-luna", // Verified against local authenticated Codex.
                    "approvalPolicy": "never",
                    "sandbox": "read-only",
                    "developerInstructions": Self.instructions
                ], timeout: 25)
                guard let identifier = (response["thread"] as? [String: Any])?["id"] as? String else {
                    throw CodexAgentError.invalidResponse
                }
                selectedThread = identifier
            }
            currentThread = selectedThread
            trace("thread_ready")
            onWorking()
            let response = try await call("turn/start", params: [
                "threadId": selectedThread,
                "input": [["type": "text", "text": String(prompt.prefix(16_000))]]
            ], timeout: 20)
            guard let turn = response["turn"] as? [String: Any],
                  let turnID = turn["id"] as? String else {
                throw CodexAgentError.invalidResponse
            }
            currentTurn = turnID
            trace("turn_started")
            let result = try await waitForTurn(turnID: turnID, timeout: 100)
            trace("turn_completed")
            return (result, selectedThread)
        } catch {
            trace("run_failed_\(String(describing: type(of: error)))")
            throw (error as? CodexAgentError) ?? CodexAgentError.launchFailed
        }
    }

    func stop() {
        guard !hasClosed else { return }
        // Best-effort cancellation request, followed by immediate process teardown.
        if let thread = currentThread, let turn = currentTurn {
            try? send(["id": nextID(), "method": "turn/interrupt", "params": [
                "threadId": thread, "turnId": turn
            ]])
        }
        hasClosed = true
        completionWatchdog?.cancel()
        receiveTask?.cancel()
        failPending(CodexAgentError.interrupted)
        input = nil
        if let process, process.isRunning { process.terminate() }
        self.process = nil
    }

    private func launch() throws {
        guard let binary = Self.executable() else { throw CodexAgentError.executableMissing }
        let proc = Process()
        proc.executableURL = binary
        proc.arguments = ["app-server"]
        proc.standardError = FileHandle.nullDevice
        let stdout = Pipe(), stdin = Pipe()
        proc.standardInput = stdin
        proc.standardOutput = stdout
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = [
            environment["PATH"] ?? "",
            FileManager.default.homeDirectoryForCurrentUser.path + "/.npm-global/bin",
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"
        ].joined(separator: ":")
        proc.environment = environment
        do { try proc.run() }
        catch { throw CodexAgentError.launchFailed }
        process = proc
        input = stdin.fileHandleForWriting
        hasClosed = false

        let stream = AsyncStream<Data> { continuation in
            // Exactly one reader owns stdout. Its frame boundaries do not align
            // with JSONL boundaries, so fragments are accumulated on that thread.
            let handle = stdout.fileHandleForReading
            DispatchQueue.global(qos: .userInitiated).async {
                var framer = CodexLineFramer()
                do {
                    while true {
                        // With Foundation's pipe implementation, availableData
                        // returns the next available chunk instead of waiting
                        // for the requested byte count/EOF. Do not use
                        // read(upToCount: 16K) for latency-sensitive JSONL.
                        let chunk = handle.availableData
                        if chunk.isEmpty { break }
                        for line in try framer.append(chunk) {
                            continuation.yield(line)
                        }
                    }
                } catch {
                    // Closing the stream fails outstanding RPCs through the
                    // consumer, without exposing raw system errors to UI.
                }
                continuation.finish()
            }
        }
        receiveTask = Task { [weak self] in
            for await line in stream {
                guard let self, !self.hasClosed else { break }
                self.trace("received_line_\(line.count)")
                do { self.accept(try CodexWire.parse(line)) }
                catch { self.failPending(CodexAgentError.invalidResponse) }
            }
            guard let self, !self.hasClosed else { return }
            self.trace("reader_finished")
            self.hasClosed = true
            self.failPending(CodexAgentError.serverClosed)
        }
    }

    private func nextID() -> Int {
        requestNumber += 1
        return requestNumber
    }

    private func send(_ packet: [String: Any]) throws {
        guard !hasClosed, let input else { throw CodexAgentError.serverClosed }
        do { try input.write(contentsOf: CodexWire.encode(packet)) }
        catch { throw CodexAgentError.serverClosed }
    }

    private func call(_ method: String, params: [String: Any], timeout: Double) async throws -> [String: Any] {
        let id = nextID()
        let envelope: CodexRPCResult = try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do { try send(CodexWire.request(id: id, method: method, params: params)) }
            catch {
                pending.removeValue(forKey: id)?.resume(throwing: error)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                guard !Task.isCancelled else { return }
                self?.trace("rpc_timeout_\(method)")
                self?.pending.removeValue(forKey: id)?.resume(throwing: CodexAgentError.timedOut)
            }
        }
        return envelope.object
    }

    private func waitForTurn(turnID: String, timeout: Double) async throws -> String {
        if let early = terminalBeforeWait, early.turn == turnID {
            terminalBeforeWait = nil
            currentTurn = nil
            return try completion(status: early.status, error: early.error)
        }
        return try await withCheckedThrowingContinuation { continuation in
            turnContinuation = continuation
            completionWatchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                guard !Task.isCancelled else { return }
                self?.turnContinuation?.resume(throwing: CodexAgentError.timedOut)
                self?.turnContinuation = nil
            }
        }
    }

    private func completion(status: String, error: String?) throws -> String {
        switch status {
        case "completed":
            let answer = streamedText.isEmpty ? finalMessage : streamedText
            guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CodexAgentError.invalidResponse
            }
            return answer
        case "interrupted": throw CodexAgentError.interrupted
        default:
            let detail = error.flatMap { message -> String? in
                // Avoid surfacing server diagnostic JSON or credentials.
                if message.contains("not supported when using Codex") {
                    return "Selected Codex model is unavailable with this account."
                }
                if message.lowercased().contains("auth") { return "Sign in to Codex CLI and retry." }
                return nil
            } ?? "The reasoning request did not complete."
            throw CodexAgentError.turnFailed(detail)
        }
    }

    private func accept(_ event: CodexWire.Message) {
        switch event {
        case .response(let id, let result, let error):
            guard let waiter = pending.removeValue(forKey: id) else { return }
            if let error { waiter.resume(throwing: CodexAgentError.turnFailed(String(error.prefix(180)))) }
            else if let result { waiter.resume(returning: CodexRPCResult(object: result)) }
            else { waiter.resume(throwing: CodexAgentError.invalidResponse) }
        case .delta(let thread, let turn, let text):
            guard !hasClosed, thread == currentThread,
                  currentTurn == nil || turn == currentTurn else { return }
            if streamedText.count < 60_000 {
                streamedText += String(text.prefix(4_000))
                textObserver?(text)
            }
        case .messageCompleted(let thread, let turn, let text):
            guard thread == currentThread, currentTurn == nil || turn == currentTurn else { return }
            finalMessage = text
            if streamedText.isEmpty, !text.isEmpty {
                textObserver?(text)
            }
        case .turnCompleted(let thread, let turn, let status, let error):
            guard thread == currentThread else { return }
            if let waiter = turnContinuation, currentTurn == turn {
                turnContinuation = nil
                currentTurn = nil
                completionWatchdog?.cancel()
                do { waiter.resume(returning: try completion(status: status, error: error)) }
                catch { waiter.resume(throwing: error) }
            } else {
                terminalBeforeWait = (turn, status, error)
            }
        case .serverRequest(let id, _):
            // Fail closed. No approvals or hosted tools are available in M2.
            try? send(["id": id, "error": [
                "code": -32601, "message": "Companion M2 does not permit tool calls or approvals."
            ]])
        case .forbiddenTool(let thread, _, let type):
            guard thread == currentThread else { return }
            failPending(CodexAgentError.unexpectedRequest(type))
            stop()
        case .serverError:
            // turn/completed is authoritative; don't convert transient
            // retries into terminal UI states.
            break
        case .ignored: break
        }
    }

    private func failPending(_ error: CodexAgentError) {
        let waiters = pending
        pending.removeAll()
        for (_, continuation) in waiters { continuation.resume(throwing: error) }
        if let turnContinuation {
            self.turnContinuation = nil
            turnContinuation.resume(throwing: error)
        }
    }
}

/// Process lifecycle and thread identity are separate concerns. The agent owns
/// the last thread ID; replacing a turn never leaks a previous response into
/// the current pill. Explicit New Conversation deletes this pointer.
@MainActor
final class CodexAgentCoordinator {
    private var worker: (any CodexRunning)?
    private var task: Task<Void, Never>?
    private var generation = 0
    private(set) var threadID: String?
    private(set) var display = CodexAgentDisplay() {
        didSet { publish(display) }
    }
    private let publish: @MainActor (CodexAgentDisplay) -> Void
    /// Unthrottled text events are independent of the UI's 75 ms render batching.
    /// Speech must never infer deltas by comparing accumulated UI strings.
    private let onRawDelta: @MainActor (String) -> Void
    private let onCompleted: @MainActor (String) -> Void
    private let onFailed: @MainActor () -> Void
    private let makeWorker: @MainActor () -> any CodexRunning
    private let defaults: UserDefaults
    private var dismissTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var recentDelta = ""
    private var currentTrace: InteractionTraceSession?
    private var firstTokenGeneration: Int?

    init(
        defaults: UserDefaults = .standard,
        makeWorker: @escaping @MainActor () -> any CodexRunning = { CodexAppServer() },
        onRawDelta: @escaping @MainActor (String) -> Void = { _ in },
        onCompleted: @escaping @MainActor (String) -> Void = { _ in },
        onFailed: @escaping @MainActor () -> Void = {},
        publish: @escaping @MainActor (CodexAgentDisplay) -> Void
    ) {
        self.publish = publish
        self.onRawDelta = onRawDelta
        self.onCompleted = onCompleted
        self.onFailed = onFailed
        self.makeWorker = makeWorker
        self.defaults = defaults
        threadID = defaults.string(forKey: "companionCodexThread")
    }

    func submit(_ prompt: String, trace: InteractionTraceSession? = nil) {
        interrupt()
        currentTrace = trace
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let current = generation
        trace?.event(.codexSubmitted)
        trace?.event(.codexConnecting)
        display = CodexAgentDisplay(phase: .connecting, question: text, threadID: threadID)
        let connection = makeWorker()
        worker = connection
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await connection.run(
                    prompt: text, threadID: threadID,
                    onDelta: { [weak self] delta in
                        self?.receive(delta: delta, generation: current)
                    },
                    onWorking: { [weak self] in
                        guard let self, generation == current else { return }
                        trace?.event(.codexWorking)
                        if display.phase == .connecting { display.phase = .working }
                    }
                )
                guard !Task.isCancelled, generation == current else { return }
                threadID = result.threadID
                defaults.set(result.threadID, forKey: "companionCodexThread")
                flushDeltas()
                display.answer = result.text
                display.threadID = result.threadID
                display.phase = .completed
                onCompleted(result.text)
                trace?.event(.codexCompleted)
                trace?.event(.interactionCompleted)
                scheduleDismissal(after: 25, generation: current)
                connection.stop()
            } catch {
                guard !Task.isCancelled, generation == current else { return }
                flushDeltas()
                display.phase = .failed
                display.error = (error as? CodexAgentError)?.userMessage ?? CodexAgentError.launchFailed.userMessage
                onFailed()
                trace?.event(.interactionFailed,
                             failure: (error as? CodexAgentError ?? .launchFailed).traceFailure)
                scheduleDismissal(after: 20, generation: current)
                connection.stop()
            }
        }
    }

    private func receive(delta: String, generation: Int) {
        guard self.generation == generation else { return }
        if !delta.isEmpty { onRawDelta(delta) }
        if firstTokenGeneration != generation, !delta.isEmpty {
            firstTokenGeneration = generation
            currentTrace?.event(.codexFirstToken)
        }
        recentDelta += delta
        guard renderTask == nil else { return }
        renderTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(75))
            self?.flushDeltas()
        }
    }

    private func flushDeltas() {
        renderTask?.cancel()
        renderTask = nil
        guard !recentDelta.isEmpty else { return }
        if display.answer.count < 60_000 {
            display.answer += String(recentDelta.prefix(4_000))
            if display.phase == .connecting { display.phase = .working }
        }
        recentDelta = ""
    }

    func interrupt() {
        if display.phase == .connecting || display.phase == .working {
            currentTrace?.event(.codexInterrupted)
        }
        generation += 1
        task?.cancel()
        task = nil
        worker?.stop()
        worker = nil
        recentDelta = ""
        firstTokenGeneration = nil
        currentTrace = nil
        renderTask?.cancel()
        renderTask = nil
        dismissTask?.cancel()
        dismissTask = nil
        if display.phase == .connecting || display.phase == .working {
            display.phase = .interrupted
            scheduleDismissal(after: 8, generation: generation)
        }
    }

    func newConversation() {
        interrupt()
        threadID = nil
        defaults.removeObject(forKey: "companionCodexThread")
        display = CodexAgentDisplay()
    }

    func dismiss() {
        guard display.phase != .working, display.phase != .connecting else { return }
        display.phase = .idle
    }

    private func scheduleDismissal(after seconds: Double, generation: Int) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.generation == generation else { return }
            self.dismiss()
        }
    }
}
