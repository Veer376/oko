import Darwin
import Foundation
@testable import Oko

/// Runs the tasks in docs/oko-harness/benchmark through Oko's own runtimes, the way the app does:
/// prepare when the key goes down, run when it comes up, then read the app's diagnostics for the turn.
/// scripts/benchmark-harness-tasks.py starts it, grades the answers and writes the report.
@MainActor
struct HarnessTaskBenchmark {
    enum Setup: String, CaseIterable, Codable, Sendable {
        case codex, harnessHTTP = "harness-http", harnessSocket = "harness-socket"
    }

    struct BenchmarkTask: Decodable {
        struct Turn: Decodable { let say: String; let screen: String }
        let id: String, kind: String, title: String, turns: [Turn]
    }

    struct Screen: Decodable { let app: String, title: String, width: Int, height: Int }

    /// The task files, the made-up screens and the test folder, as committed.
    struct Catalog {
        let root: URL
        let tasks: [BenchmarkTask]
        let screens: [String: Screen]
        let modified: [String: Date]

        init(root: URL) throws {
            self.root = root
            let decoder = JSONDecoder()
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
                .filter { $0.range(of: #"^[A-Z][0-9]+\.json$"#, options: .regularExpression) != nil }
            let order = ["question": 0, "tool": 1, "conversation": 2]
            tasks = try names.map { try decoder.decode(BenchmarkTask.self, from: Data(contentsOf: root.appendingPathComponent($0))) }
                .sorted { (order[$0.kind] ?? 9, $0.id) < (order[$1.kind] ?? 9, $1.id) }
            screens = try decoder.decode([String: Screen].self, from: Data(contentsOf: root.appendingPathComponent("screens/screens.json")))
            struct Files: Decodable { let modified: [String: String] }
            let dates = try decoder.decode(Files.self, from: Data(contentsOf: root.appendingPathComponent("files.json"))).modified
            let parser = ISO8601DateFormatter()
            modified = try dates.mapValues { value in
                guard let date = parser.date(from: value) else { throw HarnessBenchmarkIssue.invalidOutput }
                return date
            }
        }

        var files: URL { root.appendingPathComponent("files", isDirectory: true) }
        func image(_ screen: String) -> URL { root.appendingPathComponent("screens/\(screen).png") }
    }

    struct Options {
        var live = false
        var output: URL
        var tasks = HarnessTaskBenchmark.repository.appendingPathComponent("docs/oko-harness/benchmark/tasks", isDirectory: true)
        var setups = Setup.allCases
        var rounds = 5
        var conversationRounds = 3
        var only: Set<String> = []
        var model = CodexRuntimeSettings.model
        var effort = "low"
        var holdMS = 2_100
        var gapMS = 1_500

        init(output: URL) { self.output = output }

        /// The runner passes everything as environment variables; Xcode forwards no arguments.
        init(environment env: [String: String]) throws {
            guard let output = env["OKO_TASK_BENCHMARK_OUTPUT"] else { throw HarnessBenchmarkIssue.invalidOutput }
            self.init(output: URL(fileURLWithPath: output, isDirectory: true))
            live = env["OKO_TASK_BENCHMARK"] == "live"
            if let value = env["OKO_TASK_BENCHMARK_TASKS"] { tasks = URL(fileURLWithPath: value, isDirectory: true) }
            if let value = env["OKO_TASK_BENCHMARK_SETUPS"] {
                setups = try value.split(separator: ",").map {
                    guard let setup = Setup(rawValue: String($0)) else { throw HarnessBenchmarkIssue.invalidOutput }
                    return setup
                }
            }
            func number(_ key: String) -> Int? { env[key].flatMap(Int.init) }
            rounds = number("OKO_TASK_BENCHMARK_ROUNDS") ?? rounds
            conversationRounds = number("OKO_TASK_BENCHMARK_CONVERSATION_ROUNDS") ?? conversationRounds
            holdMS = number("OKO_TASK_BENCHMARK_HOLD_MS") ?? holdMS
            gapMS = number("OKO_TASK_BENCHMARK_GAP_MS") ?? gapMS
            only = Set(env["OKO_TASK_BENCHMARK_ONLY"]?.split(separator: ",").map(String.init) ?? [])
            model = env["OKO_TASK_BENCHMARK_MODEL"] ?? model
            effort = env["OKO_TASK_BENCHMARK_EFFORT"] ?? effort
        }
    }

    /// One turn of one task on one setup. Times are milliseconds.
    struct TurnRow: Encodable {
        struct Timing: Encodable {
            var holdMS = 0
            /// From the key press: the app's key-down preparation.
            var preparedMS: Int?
            /// From the key release: what the person waits for.
            var waitedForPreparationMS: Int?
            var inputSentMS: Int?
            var turnStartedMS: Int?
            var firstToolMS: Int?
            var firstWordMS: Int?
            var finishedMS: Int?
        }
        struct Call: Encodable { var outcome: DiagnosticOutcome?; var durationMS: Int?; var call: ModelCallDiagnostic }
        struct Summary: Encodable {
            var outcome: DiagnosticOutcome?
            var durationMS: Int?
            var code: Int?
            var codex: CodexLatencyDiagnostic?
            var turn: CodexTurnDiagnostic
        }
        /// A diagnostics event, relative to the release.
        struct Mark: Encodable { var event: String; var ms: Int; var outcome: DiagnosticOutcome?; var durationMS: Int? }

        let setup: Setup, task: String, kind: String, round: Int, turn: Int, say: String, screen: String
        var outcome = "failed"
        var error: String?
        var answer: String?
        /// The bodies of the `oko` blocks the app received, such as an `insert_here` draft. Oko acts on a
        /// block instead of showing or speaking it, so `answer` never contains one. Graded with the answer.
        var blocks: [String] = []
        var timing = Timing()
        var items: [String: Int] = [:]
        var activities: [String] = []
        var calls: [Call] = []
        var summary: Summary?
        var timeline: [Mark] = []
    }

    struct Results: Encodable {
        struct Conditions: Encodable {
            let mode: String, model: String, effort: String, holdMS: Int, gapMS: Int, rounds: Int, conversationRounds: Int
            let setups: [Setup], tasks: [String], hardware: String, os: String
        }
        let startedAt = Date()
        var finishedAt: Date?
        var stopReason: String?
        let conditions: Conditions
        var turns: [TurnRow] = []
    }

    nonisolated static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    /// Diagnostics events kept in each turn's timeline. Both runtimes' milestones, nothing else.
    static let timelineEvents: Set<String> = [
        "clientRunStarted", "inputDispatched", "turnAcknowledged", "firstReasoningEvent", "firstToolActivity",
        "firstAnswerReceived", "turnTerminal", "turnSummary", "codexSignal", "harnessModelConnection", "harnessModelCall",
        "harnessCommandSpawned", "harnessCommandEnded", "harnessCommandNotStarted"]

    let options: Options
    let catalog: Catalog
    private(set) var results: Results
    private var store: DiagnosticStore?
    private var tail: DiagnosticTail?
    private var workspace: URL?
    private var screens: URL?

    init(options: Options) throws {
        self.options = options
        catalog = try Catalog(root: options.tasks)
        let selected = catalog.tasks.filter { options.only.isEmpty || options.only.contains($0.id) }
        results = Results(conditions: .init(mode: options.live ? "live" : "fixture", model: options.model, effort: options.effort,
            holdMS: options.holdMS, gapMS: options.gapMS, rounds: options.rounds, conversationRounds: options.conversationRounds,
            setups: options.setups, tasks: selected.map(\.id), hardware: Self.hardware(),
            os: ProcessInfo.processInfo.operatingSystemVersionString))
    }

    /// Rotates which setup goes first, so a slow minute does not always hit the same one.
    static func order(_ setups: [Setup], round: Int, index: Int) -> [Setup] {
        guard !setups.isEmpty else { return [] }
        let shift = (round + index) % setups.count
        return Array(setups[shift...] + setups[..<shift])
    }

    mutating func run() async throws {
        if options.live { try HarnessBenchmarkPreflight.requireOkoStopped() }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("oko-task-benchmark-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let prepared = try Self.prepare(catalog, root: root)
        workspace = prepared.workspace; screens = prepared.screens
        let diagnostics = root.appendingPathComponent("Diagnostics", isDirectory: true)
        store = DiagnosticStore(directory: diagnostics)
        tail = DiagnosticTail(directory: diagnostics)
        var runtimes: [Setup: (runtime: any CodexRunning, home: String)] = [:]
        // Both harness setups share one sign-in, as the app does.
        let authorization = options.live ? ChatGPTAuthorization(preferredModel: options.model, preferredEffort: options.effort) : nil
        do {
            for setup in options.setups {
                runtimes[setup] = try makeRuntime(setup, root: root, workspace: prepared.workspace, authorization: authorization)
            }
            try await measure(runtimes)
        } catch {
            for value in runtimes.values { await value.runtime.shutdown() }
            results.finishedAt = Date(); try save()
            throw error
        }
        for value in runtimes.values { await value.runtime.shutdown() }
        results.finishedAt = Date(); try save()
    }

    private mutating func measure(_ runtimes: [Setup: (runtime: any CodexRunning, home: String)]) async throws {
        let tasks = catalog.tasks.filter { options.only.isEmpty || options.only.contains($0.id) }
        // Round 0 warms each setup once, as a running app would be; reports leave it out.
        if let first = tasks.first {
            for setup in options.setups { try await runTask(first, round: 0, setup: setup, runtime: runtimes[setup]!) }
        }
        guard options.rounds > 0 else { return }
        for round in 1...options.rounds {
            for (index, task) in tasks.enumerated() where task.kind != "conversation" || round <= options.conversationRounds {
                for setup in Self.order(options.setups, round: round, index: index) {
                    try await runTask(task, round: round, setup: setup, runtime: runtimes[setup]!)
                }
            }
        }
    }

    private mutating func runTask(_ task: BenchmarkTask, round: Int, setup: Setup,
                                  runtime: (runtime: any CodexRunning, home: String)) async throws {
        guard let workspace else { return }
        // Codex only accepts a conversation that names its own home.
        var conversation = CodexConversation(runtimeHome: runtime.home, workspace: workspace.path)
        for (index, turn) in task.turns.enumerated() {
            let row = await runTurn(task: task, turn: turn, index: index + 1, round: round, setup: setup,
                                    runtime: runtime.runtime, conversation: &conversation)
            results.turns.append(row)
            try save()
            if let reason = Self.stopReason(results.turns) {
                results.stopReason = reason
                throw HarnessTaskBenchmarkStop(reason: reason)
            }
            try? await Task.sleep(for: .milliseconds(options.gapMS))
        }
    }

    private func runTurn(task: BenchmarkTask, turn: BenchmarkTask.Turn, index: Int, round: Int, setup: Setup,
                         runtime: any CodexRunning, conversation: inout CodexConversation) async -> TurnRow {
        var row = TurnRow(setup: setup, task: task.id, kind: task.kind, round: round, turn: index, say: turn.say, screen: turn.screen)
        guard let store, let workspace, let scene = self.scene(turn.screen) else { row.error = "benchmarkSetup"; return row }
        let runID = UUID()
        var context = store.context()
        context.runID = runID
        runtime.setDiagnosticContext(context)
        let log = TurnEventLog()
        runtime.observeContent { log.record($0) }

        // Key down: the app prepares the conversation; the harness also opens its socket here.
        let press = ContinuousClock.now
        let current = conversation
        let preparation = Task { @MainActor in
            defer { log.prepared = .now }
            return try await runtime.prepare(conversation: current)
        }
        try? await Task.sleep(for: .milliseconds(options.holdMS))
        // Key up: the words arrive.
        let release = ContinuousClock.now
        let releaseElapsed = store.elapsedMilliseconds
        row.timing.holdMS = Self.milliseconds(press, release)
        do {
            _ = try await preparation.value
            row.timing.preparedMS = log.prepared.map { Self.milliseconds(press, $0) }
            row.timing.waitedForPreparationMS = Self.milliseconds(release, .now)
            let result = try await runtime.run(prompt: turn.say, threadID: conversation.threadID, scene: scene, additionalScenes: [],
                                               attachments: [], skills: [], workspace: workspace,
                                               onDelta: { _ in log.delta() }, onWorking: {})
            conversation.threadID = result.threadID
            row.outcome = "completed"
            row.answer = String(result.text.prefix(4_000))
        } catch {
            row.outcome = error is CancellationError || error as? CodexAgentError == .interrupted ? "cancelled" : "failed"
            row.error = Self.describe(error)
            preparation.cancel()
        }
        row.timing.finishedMS = Self.milliseconds(release, .now)
        row.timing.inputSentMS = log.inputSent.map { Self.milliseconds(release, $0) }
        row.timing.turnStartedMS = log.turnStarted.map { Self.milliseconds(release, $0) }
        row.timing.firstToolMS = log.firstTool.map { Self.milliseconds(release, $0) }
        row.timing.firstWordMS = log.firstDelta.map { Self.milliseconds(release, $0) }
        row.items = log.items
        row.activities = log.activities
        row.blocks = log.blocks
        runtime.observeContent { _ in }

        await store.flush()
        let records = ((try? tail?.read()) ?? []).filter { $0.context.runID == runID }
        row.calls = records.filter { $0.event == "harnessModelCall" }.compactMap { record in
            record.details.modelCall.map { .init(outcome: record.details.outcome, durationMS: record.details.durationMS, call: $0) }
        }
        row.summary = records.last { $0.event == "turnSummary" }.flatMap { record in
            record.details.turn.map { .init(outcome: record.details.outcome, durationMS: record.details.durationMS,
                                            code: record.details.code, codex: record.details.codex, turn: $0) }
        }
        row.timeline = records.filter { Self.timelineEvents.contains($0.event) }.map {
            .init(event: $0.event, ms: ($0.details.observedElapsedMS ?? $0.elapsedMilliseconds) - releaseElapsed,
                  outcome: $0.details.outcome, durationMS: $0.details.durationMS)
        }
        return row
    }

    private func makeRuntime(_ setup: Setup, root: URL, workspace: URL,
                             authorization: ChatGPTAuthorization?) throws -> (runtime: any CodexRunning, home: String) {
        var settings = CodexRuntimeSettings.standard
        settings.openAIModel = options.model
        settings.effort = .init(rawValue: options.effort)
        settings.scratch = workspace
        settings.executionSandbox = .readOnly
        switch setup {
        case .codex:
            if options.live {
                // Codex runs in Oko's own Codex home, as in the app: its sign-in lives there, and Oko checks at
                // startup that Codex reports this home. Read-only skips Oko's config writes there.
                try settings.captureNativeToolCatalog()
                guard settings.nativeToolCatalog != nil else { throw HarnessBenchmarkIssue.nativeStartup }
                settings.arguments += HarnessBenchmarkCodex.restrictions
            } else {
                settings.home = root.appendingPathComponent("Codex-Fixture", isDirectory: true)
                settings.executable = URL(fileURLWithPath: "/usr/bin/python3")
                settings.arguments = [Self.repository.appendingPathComponent("Tests/Fixtures/codex_app_server.py").path]
            }
            return (CodexAppServer(settings: settings, diagnostics: store), settings.home.path)
        case .harnessHTTP, .harnessSocket:
            let client: ModelClient
            let configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)?
            if let authorization {
                let socket = setup == .harnessSocket ? ModelSocket(connector: URLSessionModelSocket.connector()) : nil
                client = ModelClient(authorizer: authorization, socket: socket)
                configuration = { try await authorization.modelSelection(model: $0, effort: $1) }
            } else {
                let socket = setup == .harnessSocket ? ModelSocket(connector: TaskBenchmarkFixture.socketConnector) : nil
                client = ModelClient(authorizer: TaskBenchmarkFixture.Authorizer(), configuration: TaskBenchmarkFixture.sessionConfiguration,
                                     socket: socket)
                configuration = nil
            }
            let runtime = OkoAgentRuntime(client: client, model: options.model, effort: options.effort,
                                          commands: HarnessCommandTool(settings: settings), skills: options.live ? .standard : .empty,
                                          diagnostics: store, configuration: configuration)
            return (runtime, settings.home.path)
        }
    }

    private func scene(_ name: String) -> SceneEvidence? {
        guard let screen = catalog.screens[name], let screens else { return nil }
        let now = Date()
        let target = SceneTarget(processID: 0, processLaunchedAt: now, bundleID: "benchmark." + name, application: screen.app,
                                 windowID: 0, title: screen.title, bounds: CGRect(x: 0, y: 0, width: screen.width, height: screen.height))
        return .captured(.init(id: UUID(), invokedAt: now, capturedAt: now, target: target, imageWidth: screen.width * 2,
                               imageHeight: screen.height * 2, imagePath: screens.appendingPathComponent(name + ".png").path))
    }

    /// Copies the test folder into the work folder with fixed dates, and the screens beside it.
    static func prepare(_ catalog: Catalog, root: URL) throws -> (workspace: URL, screens: URL) {
        let fm = FileManager.default
        let workspace = root.appendingPathComponent("Workspace", isDirectory: true)
        let files = workspace.appendingPathComponent("benchmark-files", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: false)
        try fm.copyItem(at: catalog.files, to: files)
        let fallback = catalog.modified["*"] ?? Date(timeIntervalSince1970: 0)
        for name in try fm.contentsOfDirectory(atPath: files.path) {
            try fm.setAttributes([.modificationDate: catalog.modified[name] ?? fallback], ofItemAtPath: files.appendingPathComponent(name).path)
        }
        let screens = root.appendingPathComponent("Screens", isDirectory: true)
        try fm.createDirectory(at: screens, withIntermediateDirectories: false)
        for name in catalog.screens.keys {
            try fm.copyItem(at: catalog.image(name), to: screens.appendingPathComponent(name + ".png"))
        }
        return (workspace, screens)
    }

    /// Ends the run early when continuing would only add failures or spend plan usage for nothing.
    static func stopReason(_ rows: [TurnRow]) -> String? {
        guard let last = rows.last else { return nil }
        switch last.summary?.turn.failure {
        case .usageLimitExceeded?: return "usageLimit"
        case .unauthorized?, .clientSignInRequired?: return "signIn"
        default: break
        }
        // A setup that cannot finish its warm-up would fail every later turn, while the others spend plan usage.
        if last.round == 0, last.outcome != "completed" { return "warmUpFailed" }
        let recent = rows.suffix(6)
        return recent.count == 6 && recent.allSatisfy({ $0.outcome == "failed" }) ? "repeatedFailures" : nil
    }

    func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
        try encoder.encode(results).write(to: options.output.appendingPathComponent("results.json"), options: .atomic)
    }

    static func describe(_ error: Error) -> String {
        let text = (error as? CodexAgentError)?.userMessage ?? String(describing: error)
        return String(HarnessBenchmarkCredential.sanitize(text, secrets: []).prefix(300))
    }

    static func milliseconds(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) -> Int {
        let parts = from.duration(to: to).components
        return Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    private static func hardware() -> String {
        var length = 0
        guard sysctlbyname("hw.model", nil, &length, nil, 0) == 0, length > 0 else { return "unknown" }
        var bytes = [UInt8](repeating: 0, count: length)
        guard sysctlbyname("hw.model", &bytes, &length, nil, 0) == 0 else { return "unknown" }
        return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
}

struct HarnessTaskBenchmarkStop: Error { let reason: String }

/// What the runtime showed the app during one turn, timestamped as it arrived.
@MainActor
final class TurnEventLog {
    var prepared: ContinuousClock.Instant?
    private(set) var inputSent: ContinuousClock.Instant?
    private(set) var turnStarted: ContinuousClock.Instant?
    private(set) var firstTool: ContinuousClock.Instant?
    private(set) var firstDelta: ContinuousClock.Instant?
    private(set) var items: [String: Int] = [:]
    private(set) var activities: [String] = []
    /// Blocks the app may act on: finished, and written in the answer.
    private(set) var blocks: [String] = []
    private var seen: Set<String> = []
    private static let tools: Set<String> = ["commandExecution", "webSearch", "mcpToolCall", "dynamicToolCall", "fileChange"]

    func delta() { if firstDelta == nil { firstDelta = .now } }

    func record(_ event: CodexClientEvent) {
        switch event {
        case .inputSent: if inputSent == nil { inputSent = .now }
        case .turnStarted: if turnStarted == nil { turnStarted = .now }
        case .item(_, let value, _):
            let type = value["type"].string ?? "unknown"
            if Self.tools.contains(type), firstTool == nil { firstTool = .now }
            if seen.insert(type + ":" + (value["id"].string ?? UUID().uuidString)).inserted { items[type, default: 0] += 1 }
        case .activity(let name): if activities.last != name { activities.append(name) }
        case .block(let event) where event.stage == .finished && event.source == .answer: blocks.append(event.block.body)
        default: break
        }
    }
}

/// Reads diagnostics records as they are appended, without rereading earlier lines.
final class DiagnosticTail {
    private let directory: URL
    private var offsets: [String: Int] = [:]
    private let decoder: JSONDecoder = { let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder }()

    init(directory: URL) { self.directory = directory }

    func read() throws -> [DiagnosticRecord] {
        var records: [DiagnosticRecord] = []
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where file.pathExtension == "jsonl" {
            let data = try Data(contentsOf: file)
            let start = offsets[file.lastPathComponent] ?? 0
            guard data.count > start, let end = data[start...].lastIndex(of: 10) else { continue }
            for line in data[start...end].split(separator: 10) {
                if let record = try? decoder.decode(DiagnosticRecord.self, from: Data(line)) { records.append(record) }
            }
            offsets[file.lastPathComponent] = end + 1
        }
        return records.sorted { $0.sequence < $1.sequence }
    }
}
