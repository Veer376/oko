import Foundation
import XCTest
@testable import Oko

/// Opt-in live runner for `evals/visual-formats/`, launched by `evals/visual-formats/run.py run`.
/// It sends each job the way `OkoAgentRuntime` sends a turn and records what came back, in order:
///
///   developer = the run's assembled prompt   instructions = runtime context with the format's host actions
///   user      = the task's words + the made-up screenshot as a captured scene
///   tools     = Oko's own; a tool call is answered "not available" and the model continues (≤ 2 times)
///
///   model events ──AgentTurnOutput──► text (answer prose) ──SpokenResponseFormatter──► spoken
///                                    ► block calls (answer or commentary) ► statement / blockEnd
///                                    ► commentary text, tool calls, activity
///
/// Every event carries `ms` since the job's first request. Nothing is scored here.
@MainActor
final class VisualFormatEvalTests: XCTestCase {
    private struct Manifest: Decodable {
        struct Job: Decodable {
            let taskId: String
            let format: String
            let `repeat`: Int
            let promptPath: String
            let userMessage: String
            let screenPath: String
            let screenApp: String
            let screenTitle: String
            let outputPath: String
        }
        let runName: String
        let model: String
        let effort: String
        let hostActions: [String: [String]]
        let jobs: [Job]
    }

    private static let maximumRounds = 3
    private static let toolReply = "Not available in this test. Answer without tools."

    func testRunVisualFormatEval() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_VISUAL_FORMAT_EVAL"] == "1" else {
            throw XCTSkip("Opt-in visual format eval. Run it with evals/visual-formats/run.py.")
        }
        let configPath = try XCTUnwrap(env["OKO_VISUAL_FORMAT_EVAL_CONFIG"], "Missing OKO_VISUAL_FORMAT_EVAL_CONFIG")
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: configPath)))

        let authorization = ChatGPTAuthorization()
        let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: URLSessionModelSocket.connector()))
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
        await authorization.shutdown()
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
            let instructions = try AgentPrompts.runtimeContext(workspace: scratch,
                hostActions: manifest.hostActions[job.format] ?? AgentPrompts.hostActions, granted: [])
            var history = [developer, input.user]
            let thread = "eval-\(UUID().uuidString.lowercased())"
            var commentaryItems = Set<String>()

            for round in 1...Self.maximumRounds {
                if round > 1 { record("request", ["round": .integer(round)]) }
                let body = try await HarnessTurnInput.body(history: history, instructions: instructions, thread: thread,
                                                           model: manifest.model, effort: manifest.effort, computerUse: false)
                var output = AgentTurnOutput(turnID: thread)
                let stream = client.stream(body: body)
                var finished = false
                for try await event in stream {
                    if case .finished(let usage) = event {
                        usages.append((try? JSONValue(encoding: usage)) ?? .null)
                        finished = true
                        break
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
                if output.calls.isEmpty { break }
                for call in output.calls {
                    record("toolCall", ["name": .string(call.name), "arguments": .string(call.arguments)])
                }
                if round == Self.maximumRounds { failure = "Still calling tools after \(round) requests."; break }
                history += output.raw + output.calls.map { $0.response(Self.toolReply) }
            }
            let said = spoken.complete()
            if !said.isEmpty { record("spoken", ["text": .string(said)]) }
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
