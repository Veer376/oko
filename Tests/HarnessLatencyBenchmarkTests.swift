import Darwin
import Foundation
import Synchronization
import XCTest
@testable import Oko

final class HarnessLatencyBenchmarkTests: XCTestCase {
    func testLiveBenchmark() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_HARNESS_BENCHMARK"] == "live" else { throw XCTSkip("Use scripts/benchmark-harness-latency.py --live.") }
        guard let path = env["OKO_HARNESS_BENCHMARK_OUTPUT"], let capturePath = env["OKO_HARNESS_CAPTURE_ROOT"],
              let port = env["OKO_HARNESS_CAPTURE_PORT"].flatMap(UInt16.init), port > 0 else { throw HarnessBenchmarkIssue.invalidOutput }
        var benchmark = HarnessLatencyBenchmark(output: URL(fileURLWithPath: path, isDirectory: true))
        do {
            if env["OKO_HARNESS_FIXTURES_ONLY"] == "1" {
                try await benchmark.captureFixturesOnly()
            } else {
                try await benchmark.run(captureRoot: URL(fileURLWithPath: capturePath, isDirectory: true), port: port)
            }
        } catch {
            // Never pass a server error, request, or credential to XCTest.
            let failure = error as? HarnessBenchmarkFailure
            let issue = failure?.issue ?? (error as? HarnessBenchmarkIssue)
            benchmark.results.stopReason = issue?.rawValue ?? "benchmarkError"
            benchmark.results.stopMessage = failure.map { benchmark.credential.sanitize($0.message) }
            try benchmark.save()
            if issue == .signInExpired {
                XCTFail("Sign-in expired. Open Oko once so it can refresh, then rerun the benchmark.")
            } else if issue != .rateLimited {
                XCTFail("Benchmark stopped: \(benchmark.results.stopReason ?? "benchmarkError"). See results.json.")
            }
            return
        }
        try benchmark.save()
    }

    func testSyntheticCohortsUseAppImageInputAndFixedSeedHistory() throws {
        let temporary = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporary) }
        let prompts = try HarnessBenchmarkRequests.prompts(workspace: temporary)
        XCTAssertEqual(Dictionary(grouping: prompts, by: \.cohort).mapValues(\.count), ["short": 6, "image": 3, "follow-up": 3])
        let style = JSONValue.object(["type": .string("text"), "text": .string("short")])
        for prompt in prompts.filter({ $0.cohort == "image" }) {
            let path = try XCTUnwrap(prompt.codexInput(style: style).last?["path"].string)
            XCTAssertEqual(prompt.codexInput(style: style).last?["type"].string, "localImage")
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), prompt.image)
            XCTAssertTrue(prompt.message(style: style)["content"].array.last?["image_url"].string?.hasPrefix("data:image/png;base64,") == true)
        }
        XCTAssertEqual(HarnessBenchmarkRequests.seedHistory(style: style).map { $0["role"].string }, Array(repeating: ["user", "assistant"], count: 5).flatMap { $0 })
        XCTAssertEqual(Set((0..<3).map { HarnessLatencyBenchmark.order(round: $0, index: 0)[0] }), Set(HarnessLatencyBenchmark.variants))
    }

    func testReplayPreservesCaptureBytesAndRejectsMismatchedEffort() throws {
        let directory = try Self.temporaryDirectory(), turn = UUID()
        defer { try? FileManager.default.removeItem(at: directory) }
        let body = #"{ "model":"gpt-6-luna", "reasoning":{"effort":"low"}, "store":false,"stream":true,"input":[{"role":"user","content":"seed"}]}"#
        let file = directory.appendingPathComponent(turn.uuidString.lowercased() + ".json")
        try Data(body.utf8).write(to: file)
        XCTAssertEqual(try HarnessBenchmarkCapture.read(root: directory, turn: turn.uuidString).body, Data(body.utf8))
        try Data(body.replacingOccurrences(of: "low", with: "high").utf8).write(to: file)
        XCTAssertThrowsError(try HarnessBenchmarkCapture.read(root: directory, turn: turn.uuidString))
    }

    func testLivePreflightRefusesRunningOko() throws {
        XCTAssertNoThrow(try HarnessBenchmarkPreflight.check(okoProcessIDs: [], currentProcessID: 100))
        XCTAssertNoThrow(try HarnessBenchmarkPreflight.check(okoProcessIDs: [100], currentProcessID: 100))
        XCTAssertThrowsError(try HarnessBenchmarkPreflight.check(okoProcessIDs: [100, 200], currentProcessID: 100)) {
            XCTAssertEqual($0 as? HarnessBenchmarkIssue, .okoRunning)
        }
    }

    func testWarmupFailureStopsAndRedactsItsMessage() throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var benchmark = HarnessLatencyBenchmark(output: directory)
        let sample = HarnessLatencyBenchmark.Sample(round: 0, prompt: "short-1", cohort: "short", variant: "direct-same",
                                                    error: "http400", message: "Bad request", httpStatus: 400)
        XCTAssertThrowsError(try benchmark.recordSample(sample)) {
            XCTAssertEqual($0 as? HarnessBenchmarkIssue, .warmupFailed)
        }
        XCTAssertEqual(benchmark.results.samples.count, 1)
        XCTAssertEqual(benchmark.results.samples.first?.httpStatus, 400)
        let redacted = HarnessBenchmarkCredential.sanitize("secret account user@example.com /Users/example/private", secrets: ["secret", "account"])
        XCTAssertFalse(redacted.contains("secret"))
        XCTAssertFalse(redacted.contains("account"))
        XCTAssertFalse(redacted.contains("user@example.com"))
        XCTAssertFalse(redacted.contains("/Users/"))
    }

    func testMeasuringLaunchPreparesOnlyTemporaryFiles() throws {
        let root = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("ExistingOkoHome")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        let standard = CodexRuntimeSettings(home: home, scratch: root, executable: URL(fileURLWithPath: "/usr/bin/false"))
        let measurement = try HarnessLatencyBenchmark.settings(standard, root: root, workspace: root.appendingPathComponent("Synthetic"), capturePort: nil)
        try measurement.prepare()
        XCTAssertNotEqual(measurement.home, home)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: home.path).isEmpty)
        XCTAssertFalse(measurement.launchArguments.contains { $0.contains("cli_auth_credentials_store") })
        let launcher = try String(contentsOf: XCTUnwrap(measurement.executable), encoding: .utf8)
        XCTAssertTrue(launcher.contains("export CODEX_HOME='\(home.path)'"))
        let capture = try HarnessLatencyBenchmark.settings(standard, root: root, workspace: root, capturePort: 1234)
        XCTAssertTrue(capture.launchArguments.contains("cli_auth_credentials_store=\"ephemeral\""))
        XCTAssertFalse(try String(contentsOf: XCTUnwrap(capture.executable), encoding: .utf8).contains("export CODEX_HOME="))
    }

    private static func temporaryDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("oko-harness-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return path
    }
}

private struct HarnessLatencyBenchmark {
    struct RequestSize: Encodable {
        let instructionsBytes: Int
        let developerBytes: Int
        let toolNames: [String]
        let toolBytes: Int
        let fields: [String]

        init(_ request: JSONValue) {
            let tools = HarnessBenchmarkRequests.tools(in: request)
            instructionsBytes = request["instructions"].string?.utf8.count ?? 0
            developerBytes = request["input"].array.filter { $0["role"].string == "developer" }.flatMap { $0["content"].array }
                .compactMap { $0["text"].string?.utf8.count }.reduce(0, +)
            toolNames = tools.compactMap { $0["name"].string ?? $0["type"].string }
            toolBytes = (try? JSONEncoder().encode(tools).count) ?? 0
            if case .object(let fields) = request { self.fields = fields.keys.sorted() } else { fields = [] }
        }
    }

    struct Sample: Encodable {
        let round: Int, prompt: String, cohort: String, variant: String
        var outcome = "failed"
        var error: String? = nil
        var message: String? = nil
        var httpStatus: Int? = nil
        var request: RequestSize? = nil
        var replay: String? = nil
        var firstTextMS: Double? = nil
        var completedMS: Double? = nil
        var dispatchedMS: Double? = nil
        var acknowledgedMS: Double? = nil
        var firstReasoningMS: Double? = nil
        var responseHeadersMS: Double? = nil
        var usage: ModelUsage? = nil
        var retryAt: Date? = nil
        var effort: String? = nil
    }

    struct Results: Encodable {
        var mode = "live"
        let startedAt = Date()
        var roundsRequested = 5
        var roundsPlanned = 5
        var stopReason: String? = nil
        var stopMessage: String? = nil
        let model = CodexRuntimeSettings.model
        let effort = "low"
        let codexVersion = "0.157.0"
        let hardware = Self.hardwareModel()
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let endpoint = HarnessBenchmarkCredential.endpoint.absoluteString
        let nativeTransport = "built-in provider defaults to WebSocket with HTTP fallback; actual live transport not observed"
        let directTransport = "HTTPS / SSE"
        var samples: [Sample] = []

        private static func hardwareModel() -> String {
            var length = 0
            guard sysctlbyname("hw.model", nil, &length, nil, 0) == 0, length > 0 else { return "unknown" }
            var bytes = [UInt8](repeating: 0, count: length)
            guard sysctlbyname("hw.model", &bytes, &length, nil, 0) == 0 else { return "unknown" }
            return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    let output: URL
    let credential = HarnessBenchmarkCredential(home: CodexRuntimeSettings.standard.home)
    var results = Results()
    static let variants = ["codex-app", "direct-same", "direct-lean"]

    static func order(round: Int, index: Int) -> [String] {
        let shift = (round + index) % variants.count
        return Array(variants[shift...] + variants[..<shift])
    }

    func save() throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(results).write(to: output.appendingPathComponent("results.json"), options: .atomic)
    }

    mutating func captureFixturesOnly() async throws {
        try HarnessBenchmarkPreflight.requireOkoStopped()
        results.mode = "fixture_capture"
        results.roundsRequested = 0; results.roundsPlanned = 0
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 120
        let direct = ModelClient(authorizer: credential, configuration: configuration)
        try await captureFixtures(direct: direct, needed: ["text", "reasoning", "function"])
    }

    mutating func run(captureRoot: URL, port: UInt16) async throws {
        try HarnessBenchmarkPreflight.requireOkoStopped()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("oko-harness-live-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let workspace = root.appendingPathComponent("Synthetic")
        try fm.createDirectory(at: workspace, withIntermediateDirectories: false)
        let prompts = try HarnessBenchmarkRequests.prompts(workspace: workspace)
        let style = try AgentInstructions.responseInput(for: .init(responseMode: .voiceAssistant))
        let instructions = try AgentInstructions.general, tools = HarnessBenchmarkRequests.appTools
        var standard = CodexRuntimeSettings.standard
        guard standard.home.resolvingSymlinksInPath() == standard.home.standardizedFileURL else { throw HarnessBenchmarkIssue.invalidOutput }
        try standard.captureNativeToolCatalog()
        guard standard.nativeToolCatalog != nil else { throw HarnessBenchmarkIssue.nativeStartup }
        let captureSettings = try Self.settings(standard, root: root, workspace: workspace, capturePort: port)
        var capture = try await HarnessBenchmarkCodex.launch(captureSettings, childHome: captureSettings.home, capture: true)
        var captured: [String: HarnessBenchmarkCapture] = [:], followThread: String?
        do {
            for prompt in prompts {
                let thread = try await prepare(prompt: prompt, codex: &capture, followThread: &followThread, workspace: workspace, tools: tools, style: style)
                let turn = try await capture.run(thread: thread, input: prompt.codexInput(style: style))
                guard let id = turn.id, turn.outcome == "completed" else { throw HarnessBenchmarkIssue.captureUnavailable }
                captured[prompt.id] = try HarnessBenchmarkCapture.read(root: captureRoot, turn: id)
            }
        } catch { await capture.close(); throw error }
        await capture.close()
        guard let baseline = prompts.compactMap({ captured[$0.id] }).first else { throw HarnessBenchmarkIssue.captureUnavailable }
        let leanTools = try HarnessBenchmarkRequests.leanTools(codexBody: baseline.request, appTools: tools)
        // The capture child is gone before an actual token is read or a live child starts.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 120
        let direct = ModelClient(authorizer: credential, configuration: configuration)
        let measureSettings = try Self.settings(standard, root: root, workspace: workspace, capturePort: nil)
        var codex = try await HarnessBenchmarkCodex.launch(measureSettings, childHome: standard.home, capture: false)
        do {
            try await measure(codex: &codex, direct: direct, credential: credential, captured: captured, leanTools: leanTools,
                              baseline: baseline.request, prompts: prompts, workspace: workspace, style: style, instructions: instructions, tools: tools)
        } catch { await codex.close(); throw error }
        await codex.close()
    }

    private mutating func measure(codex: inout HarnessBenchmarkCodex, direct: ModelClient, credential: HarnessBenchmarkCredential,
                                  captured: [String: HarnessBenchmarkCapture], leanTools: [JSONValue], baseline: JSONValue,
                                  prompts: [HarnessBenchmarkRequests.Prompt], workspace: URL, style: JSONValue, instructions: String,
                                  tools: [CodexDynamicTool]) async throws {
        var leanBodies: [String: Data] = [:], leanHistory = HarnessBenchmarkRequests.seedHistory(style: style)
        var fixturesWritten = Set<String>()
        var followThread: String?
        for prompt in prompts {
            try await nativeSample(codex: &codex, followThread: &followThread, workspace: workspace, tools: tools, style: style,
                                   prompt: prompt, round: 0, capture: captured[prompt.id])
            if let capture = captured[prompt.id] {
                let probePhase = prompt.id == prompts.first?.id
                let same = await Self.directSample(direct, body: capture.body, round: 0, prompt: prompt, variant: "direct-same",
                                                   replay: HarnessBenchmarkCapture.kind, captureFrames: probePhase)
                // Preserve the first real phase envelope even if its shape fails warm-up.
                if probePhase, !same.frames.isEmpty { try writeFixture("phase", frames: same.frames, credential: credential) }
                try record(same)
            } else { try missingCapture(prompt: prompt, round: 0) }
            let input = prompt.message(style: style)
            let request = ModelRequest(model: results.model, instructions: instructions,
                                       input: (prompt.cohort == "follow-up" ? leanHistory : []) + [input], tools: leanTools,
                                       reasoning: .init(effort: results.effort, summary: baseline["reasoning"]["summary"].string),
                                       promptCacheKey: "oko-harness-bench-" + prompt.cohort)
            let body = try request.encoded(); leanBodies[prompt.id] = body
            let lean = await Self.directSample(direct, body: body, round: 0, prompt: prompt, variant: "direct-lean", captureFrames: true)
            try record(lean)
            if prompt.cohort == "follow-up" {
                guard lean.sample.outcome == "completed" else { throw HarnessBenchmarkIssue.nativeProtocol }
                leanHistory += [input] + lean.items
            }
            if lean.sample.outcome == "completed" {
                let kind = lean.items.contains { $0["type"].string == "reasoning" } ? "reasoning" : "text"
                if fixturesWritten.insert(kind).inserted { try writeFixture(kind, frames: lean.frames, credential: credential) }
            }
        }

        var round = 1
        while round <= results.roundsPlanned {
            followThread = nil
            for (index, prompt) in prompts.enumerated() {
                for variant in Self.order(round: round, index: index) {
                    if variant == "codex-app" {
                        try await nativeSample(codex: &codex, followThread: &followThread, workspace: workspace, tools: tools, style: style,
                                               prompt: prompt, round: round, capture: captured[prompt.id])
                    } else if variant == "direct-same", let capture = captured[prompt.id] {
                        let result = await Self.directSample(direct, body: capture.body, round: round, prompt: prompt, variant: variant, replay: HarnessBenchmarkCapture.kind)
                        try record(result)
                    } else if variant == "direct-lean", let body = leanBodies[prompt.id] {
                        let result = await Self.directSample(direct, body: body, round: round, prompt: prompt, variant: variant)
                        try record(result)
                    } else { try missingCapture(prompt: prompt, round: round) }
                }
            }
            round += 1
        }

        guard results.roundsPlanned == 5 else { return } // Do not spend extra quota on fixture probes near the limit.
        try await captureFixtures(direct: direct, needed: Set(["text", "reasoning", "function"]).subtracting(fixturesWritten))
    }

    private mutating func captureFixtures(direct: ModelClient, needed: Set<String>) async throws {
        let instructions = try AgentInstructions.general
        let style = try AgentInstructions.responseInput(for: .init(responseMode: .voiceAssistant))
        let dummy = HarnessBenchmarkRequests.function("benchmark_accept_word", "Return the word from the request.",
                                                      HarnessBenchmarkRequests.schema(["word": "string"], required: ["word"]))
        for kind in ["text", "reasoning", "function"] where needed.contains(kind) {
            let text: String
            switch kind {
            case "text": text = "Reply with exactly: Sky."
            case "reasoning": text = "Find the smallest positive integer that leaves remainders 2, 3, and 4 when divided by 5, 7, and 9 respectively. Reply with just the integer."
            default: text = "Call benchmark_accept_word with the word sky."
            }
            // This separate parser fixture is excluded from every latency distribution.
            let effort = kind == "reasoning" ? "medium" : "low"
            let prompt = HarnessBenchmarkRequests.Prompt(id: "fixture-" + kind, cohort: "fixture", text: text)
            let body = try ModelRequest(model: results.model, instructions: instructions, input: [prompt.message(style: style)],
                                        tools: kind == "function" ? [dummy] : [], reasoning: .init(effort: effort)).encoded()
            var fixture = await Self.directSample(direct, body: body, round: 0, prompt: prompt, variant: "direct-lean", captureFrames: true)
            fixture.sample.effort = effort
            try record(fixture)
            let hasReasoning = fixture.items.contains { $0["type"].string == "reasoning" }
            let matches = kind == "function" ? fixture.items.contains(where: { $0["type"].string == "function_call" })
                : fixture.sample.outcome == "completed" && (kind == "reasoning" ? hasReasoning : !hasReasoning)
            guard matches, fixture.sample.completedMS != nil else {
                throw HarnessBenchmarkFailure(issue: .captureUnavailable, httpStatus: nil,
                                              message: "The \(kind) fixture did not contain the expected completed output.")
            }
            try writeFixture(kind, frames: fixture.frames, credential: credential)
            if fixture.nearLimit { return }
        }
    }

    static func settings(_ standard: CodexRuntimeSettings, root: URL, workspace: URL, capturePort: UInt16?) throws -> CodexRuntimeSettings {
        guard let executable = standard.executable else { throw HarnessBenchmarkIssue.nativeStartup }
        func quote(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let tag = capturePort == nil ? "Measure" : "Capture"
        let launcher = root.appendingPathComponent("launch-" + tag)
        // Credentials never enter the launcher, environment, or command line.
        let capture = capturePort == nil ? "" : " -c 'model_provider=\"harness_capture\"'"
        let childHome = capturePort == nil ? "export CODEX_HOME=" + quote(standard.home.path) + "\n" : ""
        let script = "#!/bin/sh\nulimit -c 0\nexport RUST_LOG=off\n" + childHome + "exec " + quote(executable.path) + " \"$@\"" + capture + "\n"
        try Data(script.utf8).write(to: launcher, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        var settings = standard
        settings.executable = launcher
        // CodexTransport.prepare writes only here (catalog/config/scratch). The measuring
        // launcher sets CODEX_HOME to the existing app home before exec; verify it at initialize.
        settings.home = root.appendingPathComponent("Codex-" + tag)
        settings.scratch = workspace
        settings.executionSandbox = .readOnly
        settings.arguments += ["-c", "analytics.enabled=false", "-c", "feedback.enabled=false",
            "-c", "default_permissions=\"harness-benchmark\"",
            // Codex splits -c paths on dots; quoted map keys belong inside the TOML value.
            "-c", "permissions.harness-benchmark={filesystem={\":minimal\"=\"read\",\":workspace_roots\"=\"read\"},network={enabled=false}}"]
        if let capturePort {
            settings.arguments += ["-c", "cli_auth_credentials_store=\"ephemeral\"", "-c", "model_providers.harness_capture.name=\"OpenAI\"",
                "-c", "model_providers.harness_capture.base_url=\"http://127.0.0.1:\(capturePort)\"",
                "-c", "model_providers.harness_capture.wire_api=\"responses\"", "-c", "model_providers.harness_capture.requires_openai_auth=false",
                "-c", "model_providers.harness_capture.supports_websockets=false", "-c", "model_providers.harness_capture.supports_standalone_web_search=true",
                "-c", "model_providers.harness_capture.request_max_retries=0", "-c", "model_providers.harness_capture.stream_max_retries=0"]
        }
        return settings
    }

    private func prepare(prompt: HarnessBenchmarkRequests.Prompt, codex: inout HarnessBenchmarkCodex, followThread: inout String?,
                         workspace: URL, tools: [CodexDynamicTool], style: JSONValue) async throws -> String {
        if prompt.cohort == "follow-up", let followThread { return followThread }
        let thread = try await codex.prepare(workspace: workspace, tools: tools)
        if prompt.cohort == "follow-up" {
            for seed in HarnessBenchmarkRequests.seeds {
                let result = try await codex.run(thread: thread, input: HarnessBenchmarkRequests.seedPrompt(seed).codexInput(style: style))
                guard result.outcome == "completed" else {
                    if result.error == "rateLimitExceeded" || result.error == "usageLimitExceeded" { throw HarnessBenchmarkIssue.rateLimited }
                    throw HarnessBenchmarkFailure(issue: .nativeProtocol, httpStatus: result.httpStatus,
                                                  message: result.message ?? "A seed exchange failed.")
                }
            }
            followThread = thread
        }
        return thread
    }

    private mutating func nativeSample(codex: inout HarnessBenchmarkCodex, followThread: inout String?, workspace: URL, tools: [CodexDynamicTool],
                                       style: JSONValue, prompt: HarnessBenchmarkRequests.Prompt, round: Int, capture: HarnessBenchmarkCapture?) async throws {
        var sample = Sample(round: round, prompt: prompt.id, cohort: prompt.cohort, variant: "codex-app", request: capture.map { .init($0.request) })
        do {
            let thread = try await prepare(prompt: prompt, codex: &codex, followThread: &followThread, workspace: workspace, tools: tools, style: style)
            let turn = try await codex.run(thread: thread, input: prompt.codexInput(style: style))
            sample.outcome = turn.outcome; sample.error = turn.error
            sample.message = turn.message; sample.httpStatus = turn.httpStatus
            sample.firstTextMS = turn.firstTextMS; sample.completedMS = turn.completedMS; sample.dispatchedMS = turn.dispatchedMS
            sample.acknowledgedMS = turn.acknowledgedMS; sample.firstReasoningMS = turn.firstReasoningMS; sample.usage = turn.usage
        } catch {
            let failure = error as? HarnessBenchmarkFailure
            sample.error = failure?.issue.rawValue ?? (error as? HarnessBenchmarkIssue)?.rawValue ?? "nativeProtocol"
            sample.httpStatus = failure?.httpStatus
            sample.message = failure?.message ?? "Native sample failed before completion."
            try recordSample(sample)
            throw error
        }
        if codex.approachingRateLimit { results.roundsPlanned = min(results.roundsPlanned, 3) }
        try recordSample(sample)
    }

    private mutating func missingCapture(prompt: HarnessBenchmarkRequests.Prompt, round: Int) throws {
        try recordSample(.init(round: round, prompt: prompt.id, cohort: prompt.cohort, variant: "direct-same",
                               error: "captureUnavailable", message: "No matching request capture is available."))
    }

    private struct DirectResult {
        var sample: Sample
        var items: [JSONValue]
        var frames: [JSONValue]
        var nearLimit: Bool
    }

    private struct StreamObservation {
        var headers: ModelClient.ResponseHeaders?
        var frames: [JSONValue] = []
    }

    private static func directSample(_ client: ModelClient, body: Data, round: Int, prompt: HarnessBenchmarkRequests.Prompt, variant: String,
                                     replay: String? = nil, captureFrames: Bool = false) async -> DirectResult {
        var sample = Sample(round: round, prompt: prompt.id, cohort: prompt.cohort, variant: variant, replay: replay)
        if let request = try? JSONDecoder().decode(JSONValue.self, from: body) { sample.request = .init(request) }
        let observations = Mutex(StreamObservation())
        let started = ProcessInfo.processInfo.systemUptime
        let recorder: (@Sendable (JSONValue) -> Void)? = captureFrames ? { @Sendable frame in
            observations.withLock { $0.frames.append(frame) }
        } : nil
        let stream = client.stream(body: body, onHeaders: { headers in observations.withLock { $0.headers = headers } }, record: recorder)
        var items: [JSONValue] = [], tool = false
        do {
            for try await event in stream {
                switch event {
                case .textDelta(_, let phase, let text):
                    if phase == .finalAnswer, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, sample.firstTextMS == nil {
                        sample.firstTextMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    }
                case .item(let item):
                    items.append(item.raw)
                    switch item {
                    case .functionCall, .webSearch: tool = true
                    case .other(let raw): if raw["type"].string?.hasSuffix("_call") == true { tool = true }
                    default: break
                    }
                case .finished(let usage): sample.completedMS = (ProcessInfo.processInfo.systemUptime - started) * 1000; sample.usage = usage
                default: break
                }
            }
        } catch ModelError.signInExpired {
            sample.error = "signInExpired"; sample.httpStatus = 401; sample.message = "Sign-in expired. Open Oko once before rerunning."
        } catch ModelError.rateLimited(let at) {
            sample.error = "rateLimited"; sample.httpStatus = 429; sample.retryAt = at; sample.message = "The direct request was rate limited."
        }
        catch let error as ModelError {
            switch error {
            case .http(let status, let message): sample.error = "http\(status)"; sample.httpStatus = status; sample.message = message
            case .failed(let code, let message):
                sample.message = message
                sample.error = ["rate_limit_exceeded", "slow_down", "insufficient_quota", "usage_limit_reached", "subscription_sharing_usage_limit_exceeded"]
                    .contains(code ?? "") ? "rateLimited" : "streamFailed"
            case .incomplete(let reason): sample.error = "streamIncomplete"; sample.message = reason
            case .streamEndedEarly: sample.error = "streamEndedEarly"; sample.message = "Stream closed before completion."
            default: sample.error = "transportError"; sample.message = "The direct transport or stream parser failed."
            }
        } catch { sample.error = "transportError"; sample.message = "The direct request did not complete." }
        return observations.withLock { observed in
            sample.responseHeadersMS = observed.headers.map { ($0.uptime - started) * 1000 }
            if tool { sample.outcome = "toolUsing" }
            else if sample.error == nil, sample.completedMS != nil, sample.firstTextMS != nil { sample.outcome = "completed" }
            else if sample.error == nil { sample.error = "noAnswerDelta"; sample.message = "No typed final-answer text delta was received; the phase may be missing or unsupported." }
            return .init(sample: sample, items: items, frames: observed.frames, nearLimit: observed.headers?.approachingRateLimit ?? false)
        }
    }

    private mutating func record(_ result: DirectResult) throws {
        if result.nearLimit { results.roundsPlanned = min(results.roundsPlanned, 3) }
        try recordSample(result.sample)
    }

    mutating func recordSample(_ value: Sample) throws {
        var sample = value
        sample.message = sample.message.map { credential.sanitize($0) }
        results.samples.append(sample); try save()
        if sample.httpStatus == 401 || sample.error == "signInExpired" { throw HarnessBenchmarkIssue.signInExpired }
        if sample.httpStatus == 429 || ["rateLimited", "rateLimitExceeded", "usageLimitExceeded"].contains(sample.error ?? "") {
            throw HarnessBenchmarkIssue.rateLimited
        }
        if sample.round == 0 && sample.outcome == "failed" { throw HarnessBenchmarkIssue.warmupFailed }
    }

    private func writeFixture(_ name: String, frames: [JSONValue], credential: HarnessBenchmarkCredential) throws {
        let approved = Set(["response.created", "response.output_item.added", "response.output_text.delta", "response.output_item.done",
                            "response.function_call_arguments.delta", "response.function_call_arguments.done", "response.completed"])
        let deltas = frames.compactMap { $0["delta"].string }.joined()
        guard credential.sanitize(deltas) == deltas else { return }
        func scrub(_ value: JSONValue) -> JSONValue {
            switch value {
            case .string(let text): return .string(credential.sanitize(text))
            case .array(let rows): return .array(rows.map(scrub))
            case .object(let fields):
                return .object(Dictionary(uniqueKeysWithValues: fields.compactMap { key, value in
                    guard ["type", "response", "id", "content", "role", "status", "phase", "text", "item", "item_id", "call_id", "name", "arguments",
                           "output", "output_index", "content_index", "sequence_number", "delta", "summary", "encrypted_content", "usage",
                           "input_tokens", "input_tokens_details", "cached_tokens", "output_tokens", "output_tokens_details", "reasoning_tokens"].contains(key) else { return nil }
                    return (key, key == "encrypted_content" ? .string("fixture-opaque") : scrub(value))
                }))
            default: return value
            }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for frame in frames where approved.contains(frame["type"].string ?? "") {
            data.append(contentsOf: "data: ".utf8); data.append(try encoder.encode(scrub(frame))); data.append(contentsOf: "\n\n".utf8)
        }
        try data.write(to: output.appendingPathComponent("recorded-\(name).sse"), options: .atomic)
    }
}
