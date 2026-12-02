import Foundation
import XCTest
@testable import Oko

/// Opt-in live runner for `evals/visual-formats/`, launched by `evals/visual-formats/run.py run`.
/// It sends each job the way `OkoAgentRuntime` sends a turn and records what came back, in order:
///
///   developer = the run's assembled prompt   instructions = runtime context with the format's host actions
///   user      = the task's words + the made-up screenshot as a captured scene
///   tools     = Oko's own; a tool call is answered "not available" and the model continues (≤ 2 times)
///   followUps = more user turns in the same conversation, each sent once the turn before it ends:
///               history = developer, user, answer, follow-up, answer, …
///               instructions gain `open_canvases`: the canvases the earlier turns opened
///
///   model events ──► raw (the answer as written, `oko` block included)
///                ──AgentTurnOutput──► text (answer prose) ──SpokenResponseFormatter──► spoken
///                                    ► block calls (answer or commentary) ► statement / blockEnd
///                                    ► commentary text, tool calls, activity
///
/// A request whose reply is still arriving after `requestTimeLimit` is cut off: the answer keeps
/// what was recorded and ends in an error, so one reply that never ends cannot hold up a run.
///
/// Every event carries `ms` since the job's first request. Nothing is scored here.
@MainActor
final class VisualFormatEvalTests: XCTestCase {
    private struct Manifest: Decodable {
        struct Job: Decodable {
            let taskId: String
            let format: String
            let withSkill: Bool?
            let `repeat`: Int
            let promptPath: String
            let userMessage: String
            let followUps: [String]?
            let screenPath: String
            let screenApp: String
            let screenTitle: String
            let outputPath: String
        }
        let runName: String
        let model: String
        let effort: String
        let endpoint: String?
        let bundledSkillsRoot: String?
        let hostActions: [String: [String]]
        let jobs: [Job]
    }

    private struct StaticEndpointAuthorizer: ModelAuthorizing {
        let endpoint: URL
        let headers: [String: String]

        func authorization() async throws -> ModelAuthorization {
            ModelAuthorization(endpoint: endpoint, headers: headers)
        }
    }

    private static let maximumRounds = 5
    private static let requestTimeLimit: Duration = .seconds(120)
    private static let maximumSkillReadBytes = 128_000
    private static let refusedToolReply = "Refused: only reads of bundled skill files are allowed in this eval."

    struct SkillReadOutcome: Equatable {
        let allowed: Bool
        let reply: String
        let recordedPath: String?
        let bytes: Int
    }

    /// Serves read-only access strictly to regular files inside `skillsRoot`; refuses all other tools and paths.
    static func serveBundledSkillRead(call: HarnessFunctionCall, skillsRoot: URL?) -> SkillReadOutcome {
        guard let skillsRoot else {
            return SkillReadOutcome(allowed: false, reply: refusedToolReply, recordedPath: nil, bytes: 0)
        }
        guard let data = call.arguments.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return SkillReadOutcome(allowed: false, reply: refusedToolReply, recordedPath: nil, bytes: 0)
        }
        let candidatePath: String?
        if let p = json["path"] as? String { candidatePath = p }
        else if let p = json["file_path"] as? String { candidatePath = p }
        else if let cmd = json["cmd"] as? String { candidatePath = extractReadOnlyPath(from: cmd) }
        else if let cmd = json["command"] as? String { candidatePath = extractReadOnlyPath(from: cmd) }
        else { candidatePath = nil }

        guard let rawPath = candidatePath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawPath.isEmpty else {
            return SkillReadOutcome(allowed: false, reply: refusedToolReply, recordedPath: nil, bytes: 0)
        }
        let rootResolved = skillsRoot.standardizedFileURL.resolvingSymlinksInPath()
        let targetURL = (rawPath.hasPrefix("/")
            ? URL(fileURLWithPath: rawPath)
            : rootResolved.appendingPathComponent(rawPath)).standardizedFileURL.resolvingSymlinksInPath()
        guard targetURL.path.hasPrefix(rootResolved.path + "/") else {
            return SkillReadOutcome(allowed: false, reply: refusedToolReply, recordedPath: rawPath, bytes: 0)
        }
        let relative = String(targetURL.path.dropFirst(rootResolved.path.count + 1))
        guard let fileData = try? Data(contentsOf: targetURL),
              fileData.count <= maximumSkillReadBytes,
              let text = String(data: fileData, encoding: .utf8) else {
            return SkillReadOutcome(allowed: false, reply: refusedToolReply, recordedPath: relative, bytes: 0)
        }
        return SkillReadOutcome(allowed: true, reply: text, recordedPath: relative, bytes: fileData.count)
    }

    /// The canvases earlier turns opened, as the app lists them for the next turn. Place and height are
    /// stand-ins: the eval has no screen, and a follow-up only needs each canvas's `id` and title.
    static func openCanvases(in events: [JSONValue]) -> [OpenCanvasSummary] {
        func argument(_ pattern: String, in text: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
        var open: [OpenCanvasSummary] = []
        for event in events where event["type"].string == "statement" {
            guard let raw = event["raw"].string?.trimmingCharacters(in: .whitespacesAndNewlines), raw.hasPrefix("canvas("),
                  let id = argument(#"\bid:\s*"([^"]+)""#, in: raw) else { continue }
            open.removeAll { $0.id == id }
            open.append(OpenCanvasSummary(id: id, title: argument(#"\btitle:\s*"([^"]*)""#, in: raw) ?? "",
                                          x: 640, y: 90, w: argument(#"\bw:\s*(\d+)"#, in: raw).flatMap(Int.init) ?? 420,
                                          h: 420, collapsed: false))
        }
        return open
    }

    /// Extracts a single file path from simple read-only shell commands (`cat`, `head`, `sed -n`).
    private static func extractReadOnlyPath(from command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = [";", "|", "&", ">", "<", "`", "$("]
        guard !forbidden.contains(where: { trimmed.contains($0) }) else { return nil }
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count == 2, ["cat", "head"].contains(tokens[0]) else { return nil }
        return tokens[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    func testServeBundledSkillReadAllowsOnlyBundledSkillFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-skill-eval-\(UUID().uuidString)", isDirectory: true)
        let skills = root.appendingPathComponent("Skills", isDirectory: true)
        let canvas = skills.appendingPathComponent("canvas", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: canvas, withIntermediateDirectories: true)
        let skillFile = canvas.appendingPathComponent("SKILL.md")
        try "# Canvas Skill".write(to: skillFile, atomically: true, encoding: .utf8)
        let outside = root.appendingPathComponent("secret.txt")
        try "nope".write(to: outside, atomically: true, encoding: .utf8)

        let ok = Self.serveBundledSkillRead(
            call: .init(id: "1", name: "read_file", arguments: #"{"path":"canvas/SKILL.md"}"#),
            skillsRoot: skills
        )
        XCTAssertTrue(ok.allowed)
        XCTAssertEqual(ok.reply, "# Canvas Skill")
        XCTAssertEqual(ok.recordedPath, "canvas/SKILL.md")

        let okExecCmd = Self.serveBundledSkillRead(
            call: .init(id: "1b", name: "exec_command", arguments: "{\"cmd\":\"cat '\(skillFile.path)'\"}"),
            skillsRoot: skills
        )
        XCTAssertTrue(okExecCmd.allowed)
        XCTAssertEqual(okExecCmd.reply, "# Canvas Skill")
        XCTAssertEqual(okExecCmd.recordedPath, "canvas/SKILL.md")

        let deniedOutside = Self.serveBundledSkillRead(
            call: .init(id: "2", name: "read_file", arguments: "{\"path\":\"\(outside.path)\"}"),
            skillsRoot: skills
        )
        XCTAssertFalse(deniedOutside.allowed)

        let deniedExec = Self.serveBundledSkillRead(
            call: .init(id: "3", name: "run_command", arguments: #"{"command":"cat canvas/SKILL.md && id"}"#),
            skillsRoot: skills
        )
        XCTAssertFalse(deniedExec.allowed)
    }

    func testRunVisualFormatEval() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_VISUAL_FORMAT_EVAL"] == "1" else {
            throw XCTSkip("Opt-in visual format eval. Run it with evals/visual-formats/run.py.")
        }
        let configPath = try XCTUnwrap(env["OKO_VISUAL_FORMAT_EVAL_CONFIG"], "Missing OKO_VISUAL_FORMAT_EVAL_CONFIG")
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: configPath)))

        let rawEndpoint = (env["OKO_VISUAL_FORMAT_EVAL_ENDPOINT"] ?? manifest.endpoint)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let chatGPTAuth: ChatGPTAuthorization?
        let client: ModelClient
        if let rawEndpoint, !rawEndpoint.isEmpty {
            let url = try XCTUnwrap(URL(string: rawEndpoint), "Invalid eval endpoint URL: \(rawEndpoint)")
            var headers: [String: String] = [:]
            if let key = env["OKO_VISUAL_FORMAT_EVAL_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                headers["Authorization"] = "Bearer \(key)"
            }
            chatGPTAuth = nil
            // Custom HTTP gateways (e.g. CLIProxyAPI) use plain HTTP/SSE rather than Codex WebSockets.
            client = ModelClient(authorizer: StaticEndpointAuthorizer(endpoint: url, headers: headers), socket: nil)
        } else {
            let authorization = ChatGPTAuthorization()
            chatGPTAuth = authorization
            client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: URLSessionModelSocket.connector()))
        }
        await client.prepareConnection()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oko-visual-eval-scratch")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        for job in manifest.jobs where !FileManager.default.fileExists(atPath: job.outputPath) {
            let answer = await run(job, manifest: manifest, client: client, scratch: scratch)
            try encoder.encode(answer).write(to: URL(fileURLWithPath: job.outputPath), options: .atomic)
        }
        await client.closeConnection()
        await chatGPTAuth?.shutdown()
    }

    private func run(_ job: Manifest.Job, manifest: Manifest, client: ModelClient, scratch: URL) async -> JSONValue {
        let start = ContinuousClock.now
        func ms() -> Int {
            let c = start.duration(to: .now).components
            return Int(c.seconds) * 1_000 + Int(c.attoseconds / 1_000_000_000_000_000)
        }
        var events: [JSONValue] = []
        var usages: [JSONValue] = []
        var answerText = ""
        var statementCount = 0
        var firstTextMS: Int?
        var firstStatementMS: Int?
        var failure: String?
        var spoken = SpokenResponseFormatter()

        func record(_ type: String, _ fields: [String: JSONValue]) {
            var object = fields
            object["ms"] = .integer(ms())
            object["type"] = .string(type)
            events.append(.object(object))
        }

        do {
            let developer = JSONValue.object([
                "type": .string("message"), "role": .string("developer"),
                "content": .array([.object(["type": .string("input_text"),
                                            "text": .string(try String(contentsOfFile: job.promptPath, encoding: .utf8))])]),
            ])
            let now = Date()
            let scene = SceneEvidence.captured(.init(
                id: UUID(), invokedAt: now, capturedAt: now,
                target: .init(processID: 1, processLaunchedAt: now, bundleID: "eval.synthetic",
                              application: job.screenApp, windowID: 1, title: job.screenTitle,
                              bounds: CGRect(x: 0, y: 0, width: 1280, height: 800)),
                imageWidth: 1280, imageHeight: 800, imagePath: job.screenPath))
            let input = try await HarnessTurnInput.prepare(prompt: job.userMessage, scenes: [scene], attachments: [])
            let hostActions = manifest.hostActions[job.format] ?? AgentPrompts.hostActions
            var instructions = try AgentPrompts.runtimeContext(workspace: scratch, hostActions: hostActions)
            var history = [developer, input.user]
            let thread = "eval-\(UUID().uuidString.lowercased())"
            var commentaryItems = Set<String>()

            let skillsRoot: URL? = (job.withSkill == false)
                ? nil
                : (manifest.bundledSkillsRoot.map { URL(fileURLWithPath: $0, isDirectory: true) }
                    ?? SkillCatalog.bundledDirectory())

            for (turn, followUp) in ([nil] + (job.followUps ?? []).map(Optional.some)).enumerated() {
              if let followUp {
                guard failure == nil else { break }
                history.append(try await HarnessTurnInput.prepare(prompt: followUp, scenes: [], attachments: []).user)
                instructions = try AgentPrompts.runtimeContext(workspace: scratch, hostActions: hostActions,
                                                               openCanvases: Self.openCanvases(in: events))
                spoken = SpokenResponseFormatter()
                record("followUp", ["turn": .integer(turn), "text": .string(followUp)])
              }
              for round in 1...Self.maximumRounds {
                if round > 1 { record("request", ["round": .integer(round)]) }
                let body = try await HarnessTurnInput.body(history: history, instructions: instructions, thread: thread,
                                                           model: manifest.model, effort: manifest.effort, computerUse: false)
                var output = AgentTurnOutput(turnID: thread, emitPartialCalls: true)
                let stream = client.stream(body: body)
                var finished = false
                let requested = ContinuousClock.now
                for try await event in stream {
                    guard requested.duration(to: .now) < Self.requestTimeLimit else {
                        throw ReplyDidNotEnd(seconds: Int(Self.requestTimeLimit.components.seconds))
                    }
                    if case .finished(let usage) = event {
                        usages.append((try? JSONValue(encoding: usage)) ?? .null)
                        finished = true
                        break
                    }
                    // The reply exactly as the model wrote it, `oko` block included, for scoring a format
                    // Oko's scanner cannot read. Commentary and unknown channels are not the answer.
                    if case .textDelta(_, let phase, let delta) = event, phase == .finalAnswer || phase == .unspecified {
                        record("raw", ["text": .string(delta)])
                    }
                    for update in try output.receive(event) {
                        switch update {
                        case .text(let delta):
                            if firstTextMS == nil { firstTextMS = ms() }
                            answerText += delta
                            record("text", ["text": .string(delta)])
                            let said = spoken.append(delta)
                            if !said.isEmpty { record("spoken", ["text": .string(said)]) }
                        case .item(_, let value, false):
                            if value["phase"].string == "commentary", let id = value["id"].string { commentaryItems.insert(id) }
                        case .itemDelta(_, let itemID, "agentMessage", let delta) where commentaryItems.contains(itemID):
                            record("commentary", ["text": .string(delta)])
                        case .block(let block):
                            switch block.stage {
                            case .partialCall:
                                record("partialStatement", ["raw": .string(block.block.body), "index": .integer(statementCount),
                                                            "block": .integer(block.position), "source": .string(block.source.rawValue)])
                            case .call:
                                if firstStatementMS == nil { firstStatementMS = ms() }
                                record("statement", ["raw": .string(block.block.body), "index": .integer(statementCount),
                                                     "block": .integer(block.position), "source": .string(block.source.rawValue)])
                                statementCount += 1
                            case .finished:
                                record("blockEnd", ["block": .integer(block.position), "closed": .bool(block.block.closed),
                                                    "source": .string(block.source.rawValue)])
                            case .opened:
                                break
                            }
                        case .activity(let name):
                            record("activity", ["name": .string(name)])
                        default:
                            break
                        }
                    }
                }
                guard finished else { throw ModelError.streamEndedEarly }
                if output.calls.isEmpty { history += output.raw; break }
                var replies: [JSONValue] = []
                for call in output.calls {
                    let outcome = Self.serveBundledSkillRead(call: call, skillsRoot: skillsRoot)
                    record("toolCall", [
                        "name": .string(call.name),
                        "arguments": .string(call.arguments),
                        "allowed": .bool(outcome.allowed),
                    ])
                    if let path = outcome.recordedPath {
                        record("skillRead", [
                            "path": .string(path),
                            "allowed": .bool(outcome.allowed),
                            "bytes": .integer(outcome.bytes),
                        ])
                    }
                    replies.append(call.response(outcome.reply))
                }
                if round == Self.maximumRounds { failure = "Still calling tools after \(round) requests."; break }
                history += output.raw + replies
              }
              let said = spoken.complete()
              if !said.isEmpty { record("spoken", ["text": .string(said)]) }
            }
        } catch {
            failure = String(describing: error)
        }

        func total(_ key: String) -> JSONValue {
            .integer(usages.reduce(0) { $0 + ($1[key].integerValue ?? 0) })
        }
        return .object([
            "task": .string(job.taskId),
            "format": .string(job.format),
            "repeat": .integer(job.repeat),
            "run": .string(manifest.runName),
            "model": .string(manifest.model),
            "effort": .string(manifest.effort),
            "firstTextMS": firstTextMS.map(JSONValue.integer) ?? .null,
            "firstStatementMS": firstStatementMS.map(JSONValue.integer) ?? .null,
            "totalMS": .integer(ms()),
            "requests": .array(usages),
            "usage": .object(["inputTokens": total("inputTokens"), "cachedInputTokens": total("cachedInputTokens"),
                              "outputTokens": total("outputTokens"), "reasoningTokens": total("reasoningTokens")]),
            "answerText": .string(answerText),
            "events": .array(events),
            "error": failure.map(JSONValue.string) ?? .null,
        ])
    }
}

private struct ReplyDidNotEnd: Error, CustomStringConvertible {
    let seconds: Int
    var description: String { "The reply was still arriving after \(seconds) s and was cut off." }
}

private extension JSONValue {
    init<T: Encodable>(encoding value: T) throws {
        self = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    var integerValue: Int? {
        switch self {
        case .integer(let value): value
        case .number(let value): Int(value)
        default: nil
        }
    }
}
