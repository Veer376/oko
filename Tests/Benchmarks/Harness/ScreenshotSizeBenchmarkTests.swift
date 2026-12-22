import AppKit
import Foundation
import Synchronization
import XCTest
@testable import Oko

/// Opt-in live runner for `docs/oko-harness/benchmark/screenshot-size/`: how small can the picture of the
/// screen be, and when should an old one leave the chat? It asks and writes down; scoring is `score.py`.
/// Started by that folder's `run.py`, through `scripts/test-harness-commands.py --suite screenshot-size`.
///
///   jobs.json   [{id, effort, lane, thread, keepsPictures, turns: [{ask, screen, size, quality, …}]}]
///        │      a finished id is skipped, so a run that was stopped goes on where it was
///        ▼
///   HarnessTurnInput.prepare(size, quality)      the app's own path: words, window context, picture
///        ▼
///   HarnessHistory ── keepsPictures ? stored : requestItems      all pictures, or notes as the app sends
///        ▼
///   lane http    up to `parallel` jobs at once       lane socket   one at a time on one open connection
///        ▼
///   answers.jsonl   one line per job: words, pointer, tokens, bytes, times
///
/// It stops by itself at the time or request limit, and at once when ChatGPT reports a usage limit.
/// A Claude model is asked with the API key in the folder `OKO_SCREENSHOT_SIZE_CLAUDE_KEY` names, any
/// other with the ChatGPT sign-in.
@MainActor
final class ScreenshotSizeBenchmarkTests: XCTestCase {
    struct Plan: Decodable, Sendable {
        struct Screen: Decodable, Sendable { let png: String; let app: String; let title: String; let pixels: [Int] }
        let model: String
        let answers: String
        let pictures: String
        let maximumRequests: Int
        let stopAfterSeconds: Int
        let parallel: Int
        /// Stop when this much of the plan's short usage window is gone, so its owner keeps some.
        let stopAtPlanPercent: Double
        let screens: [String: Screen]
        let jobs: [Job]
    }
    struct Job: Decodable, Sendable {
        enum Lane: String, Decodable, Sendable { case http, socket }
        struct Turn: Decodable, Sendable {
            let ask: String
            var screen: String?
            /// Long side in pixels; 0 sends the window's name without a picture.
            var size: Int?
            var quality: Double?
            /// A picture made beforehand, for a format macOS cannot write.
            var file: String?
            var fileType: String?
            /// A scripted answer: the turn goes into the chat without a request.
            var say: String?
        }
        let id: String
        let effort: String
        let lane: Lane
        let thread: String
        let keepsPictures: Bool
        /// Lets `view_image` open an earlier screen of this chat, as in the app.
        let opensPictures: Bool
        let maximumRequestsPerTurn: Int
        let turns: [Turn]
    }

    struct Request: Encodable, Sendable {
        var usage: ModelUsage?
        var bodyBytes = 0
        /// Milliseconds after the request was handed to the client.
        var sentMS: Int?, createdMS: Int?, firstWordMS: Int?, doneMS: Int?
        var retries = 0
        var transport: String?
        var connectionReused: Bool?
        var providerMS: Double?
    }
    struct TurnRecord: Encodable, Sendable {
        var answer = ""
        var statements: [String] = []
        var pointed: [Double]?
        var tools: [String] = []
        var picture: [Int]?
        var pictureBytes: Int?
        var requests: [Request] = []
    }
    private struct Record: Encodable {
        let id: String, model: String, effort: String, at: String
        var turns: [TurnRecord] = []
        var planPercent: Double?, planWeekPercent: Double?
        var error: String?
    }

    /// What the jobs in flight share: which is next, how much was sent, and why to stop.
    @MainActor
    private final class Progress {
        let plan: Plan
        let clock = ContinuousClock.now
        private var queue: [Job]
        private let total: Int
        private let report: URL
        var sent = 0, finished = 0, failuresInARow = 0
        var usage: ModelCallDiagnostic.PlanUsage?
        var stop: String?

        init(plan: Plan, waiting: [Job], report: URL) {
            self.plan = plan; queue = waiting; total = waiting.count; self.report = report
        }

        func next(in lane: Job.Lane) -> Job? {
            if clock.duration(to: .now) > .seconds(plan.stopAfterSeconds) { stop = stop ?? "time" }
            if sent >= plan.maximumRequests { stop = stop ?? "requests" }
            if let used = usage?.primaryUsedPercent, used >= plan.stopAtPlanPercent { stop = stop ?? "plan" }
            guard stop == nil, let index = queue.firstIndex(where: { $0.lane == lane }) else { return nil }
            return queue.remove(at: index)
        }

        func save(running: Bool) throws {
            let status = running ? "running" : finished == total ? "recorded" : "recorded-partly"
            let fields: JSONValue = .object(["mode": .string("live-openai-responses"), "suite": .string("screenshot-size"),
                "status": .string(status), "stopped": stop.map(JSONValue.string) ?? .null, "requests": .integer(sent),
                "finished": .integer(finished), "left": .integer(total - finished),
                "seconds": .integer(ScreenshotSizeBenchmarkTests.milliseconds(since: clock) / 1000),
                "planPercent": usage?.primaryUsedPercent.map(JSONValue.number) ?? .null,
                "planWeekPercent": usage?.secondaryUsedPercent.map(JSONValue.number) ?? .null])
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(fields).write(to: report, options: .atomic)
        }
    }

    func testLiveScreenshotSize() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_SCREENSHOT_SIZE_LIVE"] == "1" else {
            throw XCTSkip("Opt-in live benchmark. Run docs/oko-harness/benchmark/screenshot-size/run.py.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_SCREENSHOT_SIZE_OUTPUT"], "Missing output folder"))
        let jobs = URL(fileURLWithPath: try XCTUnwrap(env["OKO_SCREENSHOT_SIZE_JOBS"], "Missing jobs file"))
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: jobs))
        let answers = URL(fileURLWithPath: plan.answers)
        try FileManager.default.createDirectory(atPath: plan.pictures, withIntermediateDirectories: true)
        let done = try Self.finished(in: answers)
        let progress = Progress(plan: plan, waiting: plan.jobs.filter { !done.contains($0.id) },
                                report: output.appendingPathComponent("results.json"))
        let setup = try await Setup(plan: plan)
        defer { try? FileManager.default.removeItem(at: setup.scratch) }
        try progress.save(running: true)

        let chatGPT = ChatGPTAuthorization()
        var authorization: any ModelAuthorizing = chatGPT
        if plan.model.hasPrefix("claude-") {
            let folder = try XCTUnwrap(env["OKO_SCREENSHOT_SIZE_CLAUDE_KEY"], "Missing folder with the Claude key")
            let claude = ClaudeProvider(keys: .init(.claude, directory: URL(fileURLWithPath: folder)))
            XCTAssertTrue(claude.owns(modelID: plan.model))
            authorization = claude.authorizer
        }
        await work(through: .http, atOnce: plan.parallel, client: ModelClient(authorizer: authorization), setup: setup,
                   progress: progress, answers: answers)
        if plan.jobs.contains(where: { $0.lane == .socket }), progress.stop == nil {
            let socket = ModelClient(authorizer: authorization, socket: ModelSocket(connector: URLSessionModelSocket.connector()))
            await socket.prepareConnection()
            await work(through: .socket, atOnce: 1, client: socket, setup: setup, progress: progress, answers: answers)
            await socket.closeConnection()
        }
        await chatGPT.shutdown()
        try progress.save(running: false)
    }

    private func work(through lane: Job.Lane, atOnce: Int, client: ModelClient, setup: Setup, progress: Progress, answers: URL) async {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<max(1, atOnce) {
                group.addTask {
                    while let job = await progress.next(in: lane) {
                        await Self.finish(job, setup: setup, client: client, progress: progress, answers: answers)
                    }
                }
            }
        }
    }

    private static func finish(_ job: Job, setup: Setup, client: ModelClient, progress: Progress, answers: URL) async {
        let record = await run(job, setup: setup, client: client, progress: progress)
        do { try append(record, to: answers); try progress.save(running: true) } catch { progress.stop = "disk" }
    }

    // MARK: One job

    /// The parts every request starts with, the same as the app's, and private copies of the screens:
    /// a file name such as "spreadsheet.png" in a note would tell the model what was on it.
    private struct Setup: Sendable {
        let plan: Plan
        let scratch: URL
        let developer: JSONValue
        let instructions: String
        private(set) var files: [String: URL] = [:]

        init(plan: Plan) async throws {
            self.plan = plan
            scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oko-screenshot-size-\(UUID().uuidString)")
            let workspace = scratch.appendingPathComponent("workspace")
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
            for (name, screen) in plan.screens {
                let copy = scratch.appendingPathComponent("\(UUID().uuidString.lowercased()).png")
                try FileManager.default.copyItem(at: URL(fileURLWithPath: screen.png), to: copy)
                files[name] = copy
            }
            let catalog = try await SkillCatalog.standard.snapshot(workspace: workspace)
            developer = .object(["type": .string("message"), "role": .string("developer"),
                "content": .array([.object(["type": .string("input_text"),
                                           "text": .string(try AgentPrompts.shared + "\n\n" + catalog.prompt)])])])
            instructions = try AgentPrompts.runtimeContext(workspace: workspace,
                hostActions: AgentPrompts.hostActions.filter { $0 != OkoActionKind.insertHere.rawValue })
        }
    }

    private static func run(_ job: Job, setup: Setup, client: ModelClient, progress: Progress) async -> Record {
        var record = Record(id: job.id, model: setup.plan.model, effort: job.effort, at: Date().ISO8601Format())
        var history = HarnessHistory()
        do {
            for turn in job.turns {
                record.turns.append(.init())
                try await take(turn, of: job, setup: setup, client: client, progress: progress, history: &history,
                               record: &record.turns[record.turns.count - 1])
            }
            progress.finished += 1
            progress.failuresInARow = 0
        } catch {
            record.error = String(describing: error)
            progress.failuresInARow += 1
            if isUsageLimit(error) { progress.stop = "usage-limit" }
            if case ModelError.signInExpired = error { progress.stop = "sign-in" }
            if progress.failuresInARow >= 4 { progress.stop = progress.stop ?? "failures" }
        }
        record.planPercent = progress.usage?.primaryUsedPercent
        record.planWeekPercent = progress.usage?.secondaryUsedPercent
        return record
    }

    private static func take(_ turn: Job.Turn, of job: Job, setup: Setup, client: ModelClient, progress: Progress,
                      history: inout HarnessHistory, record: inout TurnRecord) async throws {
        let input = try await input(turn, setup: setup, record: &record)
        history.append(input)
        if let say = turn.say {
            history.append(.object(["type": .string("message"), "role": .string("assistant"),
                "content": .array([.object(["type": .string("output_text"), "text": .string(say)])])]))
            return
        }
        for number in 1...job.maximumRequestsPerTurn {
            let items = [setup.developer] + (job.keepsPictures ? history.stored : history.requestItems)
            let body = try await HarnessTurnInput.body(history: items, instructions: setup.instructions, thread: job.thread,
                                                       model: setup.plan.model, effort: job.effort, computerUse: false)
            let output = try await ask(body, client: client, progress: progress, record: &record)
            history.append(contentsOf: output.raw)
            record.tools += output.calls.map { "\($0.name) \($0.arguments)" }
            if output.calls.isEmpty || number == job.maximumRequestsPerTurn { break }
            for call in output.calls {
                // Only the test's own screens can be opened; nothing else of this Mac is read or run.
                let mine = setup.files.values.contains { call.arguments.contains($0.lastPathComponent) }
                guard job.opensPictures, call.name == HarnessImageTool.name, mine else {
                    history.append(call.response("Not available in this turn.")); continue
                }
                let shown = await HarnessImageTool.run(call, workspace: setup.scratch)
                history.append(viewedImage: shown.response, path: shown.path)
            }
        }
        record.pointed = ScreenshotQualityEvalTests.firstPoint(record.statements).map { [$0.x, $0.y] }
    }

    private static func input(_ turn: Job.Turn, setup: Setup, record: inout TurnRecord) async throws -> HarnessTurnInput {
        guard let name = turn.screen, let screen = setup.plan.screens[name], let file = setup.files[name] else {
            return try await HarnessTurnInput.prepare(prompt: turn.ask, scenes: [], attachments: [])
        }
        var packet = WindowContextPacket(source: .init(application: screen.app, bundleID: "benchmark.screen",
            processID: 1, launchedAt: Date()), invokedAt: Date())
        packet.axStatus = "unavailable"; packet.windowTitle = screen.title
        if turn.size != 0 {
            packet.screenshotPath = file.path; packet.screenshotStatus = "captured"
            packet.imageWidth = screen.pixels[0]; packet.imageHeight = screen.pixels[1]
        }
        let attachment = AgentAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(), context: packet)
        let size = turn.size ?? HarnessScreenshot.screenMaxPixelSize, quality = turn.quality ?? HarnessScreenshot.quality
        var input = try await HarnessTurnInput.prepare(prompt: turn.ask, scenes: [], attachments: [attachment],
                                                       screenshotMaxPixelSize: size, screenshotQuality: quality)
        if let ready = turn.file, let type = turn.fileType {
            input = Self.replacingPicture(in: input, with: try Data(contentsOf: URL(fileURLWithPath: ready)), type: type)
        }
        record.picture = input.images.first.flatMap { image in image.width.flatMap { width in image.height.map { [Int(width), Int($0)] } } }
        if let sent = Self.picture(in: input) {
            record.pictureBytes = sent.count
            let kind = turn.fileType ?? "jpeg"
            let copy = URL(fileURLWithPath: setup.plan.pictures)
                .appendingPathComponent("\(name)-\(size)-q\(Int((quality * 100).rounded())).\(kind == "jpeg" ? "jpg" : kind)")
            if !FileManager.default.fileExists(atPath: copy.path) { try sent.write(to: copy) }
        }
        return input
    }

    private static func ask(_ body: Data, client: ModelClient, progress: Progress, record: inout TurnRecord) async throws -> AgentTurnOutput {
        struct Seen { var sent: Int?; var connection: ModelConnection?; var plan: ModelCallDiagnostic.PlanUsage?; var provider: Double? }
        let seen = Mutex(Seen())
        let start = ContinuousClock.now
        var request = Request(bodyBytes: body.count)
        var output = AgentTurnOutput(turnID: UUID().uuidString, emitPartialCalls: false)
        progress.sent += 1
        defer {
            let last = seen.withLock { $0 }
            request.sentMS = last.sent; request.transport = last.connection?.transport.rawValue
            request.connectionReused = last.connection?.reused; request.providerMS = last.provider
            progress.usage = last.plan ?? progress.usage
            record.requests.append(request)
        }
        let stream = client.stream(body: body,
            onConnection: { connection in seen.withLock { $0.connection = connection } },
            onSent: { let at = Self.milliseconds(since: start); seen.withLock { $0.sent = $0.sent ?? at } },
            onSocketTiming: { if case .provider(let timing) = $0 { seen.withLock { $0.provider = timing.preInferenceMS } } },
            onPlanUsage: { usage in seen.withLock { $0.plan = usage } })
        for try await event in stream {
            switch event {
            case .started: request.createdMS = request.createdMS ?? Self.milliseconds(since: start)
            case .retrying: request.retries += 1; progress.sent += 1
            case .finished(let usage): request.usage = usage; request.doneMS = Self.milliseconds(since: start)
            default: break
            }
            for update in try output.receive(event) {
                switch update {
                case .text(let delta):
                    if request.firstWordMS == nil, !delta.allSatisfy(\.isWhitespace) { request.firstWordMS = Self.milliseconds(since: start) }
                    record.answer += delta
                case .block(let block):
                    if case .call = block.stage {
                        request.firstWordMS = request.firstWordMS ?? Self.milliseconds(since: start)
                        record.statements.append(block.block.body)
                    }
                default: break
                }
            }
            if request.usage != nil { break }
        }
        guard request.doneMS != nil else { throw ModelError.streamEndedEarly }
        return output
    }

    // MARK: Pieces

    /// ChatGPT answers 429, or accepts the request and then ends it with a code that names the limit.
    static func isUsageLimit(_ error: Error) -> Bool {
        switch error as? ModelError {
        case .rateLimited: true
        case .failed(let code, _): code?.contains("usage_limit") == true
        default: false
        }
    }

    private nonisolated static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let parts = start.duration(to: .now).components
        return Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    /// Ids with an answer. A failed job stays in the file, so it is counted, and is asked again.
    static func finished(in file: URL) throws -> Set<String> {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").compactMap { line in
            guard let record = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)), record["error"] == .null else { return nil }
            return record["id"].string
        })
    }

    private static func append(_ record: Record, to file: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let line = try encoder.encode(record) + Data("\n".utf8)
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    static func picture(in input: HarnessTurnInput) -> Data? {
        input.user["content"].array.lazy.compactMap { $0["image_url"].string }.first
            .flatMap { $0.split(separator: ",", maxSplits: 1).last.flatMap { Data(base64Encoded: String($0)) } }
    }

    static func replacingPicture(in input: HarnessTurnInput, with picture: Data, type: String) -> HarnessTurnInput {
        guard case .object(var user) = input.user else { return input }
        user["content"] = .array(input.user["content"].array.map { part in
            guard case .object(var fields) = part, part["type"].string == "input_image" else { return part }
            fields["image_url"] = .string("data:image/\(type);base64," + picture.base64EncodedString())
            return .object(fields)
        })
        return .init(user: .object(user), images: input.images, unavailableScenes: input.unavailableScenes,
                     capturedImages: input.capturedImages, attachedImages: input.attachedImages)
    }

    /// Runs without the model: today's size stays the default, a smaller one is really smaller, a ready-made
    /// picture takes its place, and a stopped run knows what is done.
    func testPicturesAndResumeWithoutTheModel() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("oko-size-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("screen.png")
        try XCTUnwrap(ScreenshotQualityEvalTests.screens().first).png.write(to: file)
        var packet = WindowContextPacket(source: nil, invokedAt: Date())
        packet.screenshotStatus = "captured"; packet.screenshotPath = file.path
        packet.imageWidth = 2560; packet.imageHeight = 1664
        let picture = AgentAttachment(id: UUID(), name: "Screen", path: "", kind: .file, createdAt: Date(), context: packet)

        let today = try await HarnessTurnInput.prepare(prompt: "Look", scenes: [], attachments: [picture])
        XCTAssertEqual(today.images.first?.width, UInt32(HarnessScreenshot.screenMaxPixelSize))
        let small = try await HarnessTurnInput.prepare(prompt: "Look", scenes: [], attachments: [picture], screenshotMaxPixelSize: 768)
        XCTAssertEqual(small.images.first?.width, 768); XCTAssertEqual(small.images.first?.height, 499)
        XCTAssertLessThan(try XCTUnwrap(Self.picture(in: small)).count, try XCTUnwrap(Self.picture(in: today)).count)

        let swapped = Self.replacingPicture(in: small, with: Data("webp".utf8), type: "webp")
        XCTAssertEqual(Self.picture(in: swapped), Data("webp".utf8))
        XCTAssertEqual(swapped.user["content"].array.first, small.user["content"].array.first)

        let answers = folder.appendingPathComponent("answers.jsonl")
        XCTAssertEqual(try Self.finished(in: answers), [])
        try Self.append(.init(id: "a", model: "m", effort: "low", at: ""), to: answers)
        var failed = Record(id: "b", model: "m", effort: "low", at: ""); failed.error = "streamEndedEarly"
        try Self.append(failed, to: answers)
        XCTAssertEqual(try Self.finished(in: answers), ["a"])

        XCTAssertTrue(Self.isUsageLimit(ModelError.failed(code: "subscription_sharing_usage_limit_exceeded", message: nil)))
        XCTAssertTrue(Self.isUsageLimit(ModelError.rateLimited(retryAt: nil)))
        XCTAssertFalse(Self.isUsageLimit(ModelError.failed(code: "server_error", message: nil)))
    }
}
