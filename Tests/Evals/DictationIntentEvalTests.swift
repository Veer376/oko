import Foundation
import XCTest
@testable import Oko

/// Opt-in live runner for `evals/dictation-intent/`, launched by `evals/dictation-intent/run.py run`.
/// Each job is one voice request made with the cursor in a text field, sent the way `OkoAgentRuntime` sends it:
///
///   developer    = AgentPrompts.shared + the bundled skill catalog
///   instructions = runtimeContext with every host action, so insert_here's field guidance is included;
///                  a format other than "current" swaps the shipped guidance for the job's `guidancePath` text
///   user         = the spoken words + "Captured window context" (focused field, selection, window title)
///                  + the made-up window screenshot from the same packet
///
///   model events ──AgentTurnOutput──► answer text
///                                    ► oko statements ──OkoActionParser──► insert_here(text, replace)
///
/// A tool call is answered "not available" and the model continues (at most 3 requests). Nothing is inserted
/// anywhere and nothing is scored here: run.py score reads the answers.
@MainActor
final class DictationIntentEvalTests: XCTestCase {
    private struct Manifest: Decodable {
        struct Job: Decodable {
            let taskId: String
            let format: String
            let `repeat`: Int
            let words: String
            let field: String
            let selected: String?
            let role: String
            let app: String
            let title: String
            let screenPath: String
            let guidancePath: String?
            let outputPath: String
        }
        let runName: String
        let model: String
        let effort: String
        let jobs: [Job]
    }

    private static let maximumRequests = 3

    func testRunDictationIntentEval() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_DICTATION_EVAL"] == "1" else {
            throw XCTSkip("Opt-in dictation intent eval. Run it with evals/dictation-intent/run.py.")
        }
        let configPath = try XCTUnwrap(env["OKO_DICTATION_EVAL_CONFIG"], "Missing OKO_DICTATION_EVAL_CONFIG")
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: configPath)))

        let authorization = ChatGPTAuthorization()
        let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: URLSessionModelSocket.connector()))
        await client.prepareConnection()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oko-dictation-eval-scratch")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let catalog = try await SkillCatalog.standard.snapshot(workspace: scratch)
        let developerText = try AgentPrompts.shared + "\n\n" + catalog.prompt
        let shippedGuidance = try AgentPrompts.focusedField
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        for job in manifest.jobs where !FileManager.default.fileExists(atPath: job.outputPath) {
            let answer = await run(job, manifest: manifest, client: client, scratch: scratch,
                                   developerText: developerText, shippedGuidance: shippedGuidance)
            try encoder.encode(answer).write(to: URL(fileURLWithPath: job.outputPath), options: .atomic)
        }
        await client.closeConnection()
        await authorization.shutdown()
    }

    /// The captured context Oko attaches for a voice request in a field: caret at the end, or the selection.
    private static func context(for job: Manifest.Job) -> WindowContextPacket {
        var packet = WindowContextPacket(source: .init(application: job.app, bundleID: "eval.synthetic",
            processID: 1, launchedAt: Date()), invokedAt: Date())
        packet.axStatus = "available"
        packet.windowTitle = job.title
        var selection = ContextSelection(status: "caret", startUTF16: job.field.utf16.count, lengthUTF16: 0)
        if let selected = job.selected, let range = job.field.range(of: selected) {
            selection = .init(status: "selected",
                              startUTF16: job.field.utf16.distance(from: job.field.utf16.startIndex,
                                                                   to: range.lowerBound.samePosition(in: job.field.utf16)!),
                              lengthUTF16: selected.utf16.count, text: selected)
        }
        packet.focusedField = .init(signature: .init(role: job.role, identifier: "message"),
            text: .init(status: "available", text: job.field, startUTF16: 0), selection: selection)
        packet.screenshotPath = job.screenPath
        packet.screenshotStatus = "captured"
        packet.imageWidth = 1280
        packet.imageHeight = 800
        return packet
    }

    private func run(_ job: Manifest.Job, manifest: Manifest, client: ModelClient, scratch: URL,
                     developerText: String, shippedGuidance: String) async -> JSONValue {
        let start = ContinuousClock.now
        func ms() -> Int {
            let c = start.duration(to: .now).components
            return Int(c.seconds) * 1_000 + Int(c.attoseconds / 1_000_000_000_000_000)
        }
        var usages: [JSONValue] = []
        var answerText = ""
        var statements: [JSONValue] = []
        var toolCalls: [JSONValue] = []
        var failure: String?

        do {
            var instructions = try AgentPrompts.runtimeContext(workspace: scratch, hostActions: AgentPrompts.hostActions)
            if let guidancePath = job.guidancePath {
                let swapped = instructions.replacingOccurrences(of: shippedGuidance,
                    with: try String(contentsOfFile: guidancePath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
                guard swapped != instructions else { throw AgentError.localRequestFailed("Field guidance was not swapped.") }
                instructions = swapped
            }
            let developer = JSONValue.object([
                "type": .string("message"), "role": .string("developer"),
                "content": .array([.object(["type": .string("input_text"), "text": .string(developerText)])]),
            ])
            let attachment = AgentAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(),
                                             context: Self.context(for: job))
            let input = try await HarnessTurnInput.prepare(prompt: job.words, scenes: [], attachments: [attachment])
            guard input.hasFocusedField else { throw AgentError.localRequestFailed("The context carried no focused field.") }
            var history = [developer, input.user]
            let thread = "eval-\(UUID().uuidString.lowercased())"

            for request in 1...Self.maximumRequests {
                let body = try await HarnessTurnInput.body(history: history, instructions: instructions, thread: thread,
                                                           model: manifest.model, effort: manifest.effort, computerUse: false)
                var output = AgentTurnOutput(turnID: thread, emitPartialCalls: false)
                var finished = false
                for try await event in client.stream(body: body) {
                    if case .finished(let usage) = event {
                        usages.append((try? JSONValue(encoding: usage)) ?? .null)
                        finished = true
                        break
                    }
                    for update in try output.receive(event) {
                        switch update {
                        case .text(let delta):
                            answerText += delta
                        case .block(let block):
                            if case .call = block.stage {
                                statements.append(Self.statement(block.block.body, source: block.source.rawValue, ms: ms()))
                            }
                        default:
                            break
                        }
                    }
                }
                guard finished else { throw ModelError.streamEndedEarly }
                if output.calls.isEmpty { break }
                guard request < Self.maximumRequests else { failure = "Still calling tools after \(request) requests."; break }
                var replies: [JSONValue] = []
                for call in output.calls {
                    toolCalls.append(.object(["name": .string(call.name), "arguments": .string(call.arguments)]))
                    replies.append(call.response("Not available in this turn."))
                }
                history += output.raw + replies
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
            "totalMS": .integer(ms()),
            "usage": .object(["inputTokens": total("inputTokens"), "cachedInputTokens": total("cachedInputTokens"),
                              "outputTokens": total("outputTokens"), "reasoningTokens": total("reasoningTokens")]),
            "answerText": .string(answerText),
            "statements": .array(statements),
            "toolCalls": .array(toolCalls),
            "error": failure.map(JSONValue.string) ?? .null,
        ])
    }

    /// One `oko` statement as recorded: the raw call, plus `text` and `replace` when it parses as insert_here.
    static func statement(_ raw: String, source: String, ms: Int) -> JSONValue {
        var fields: [String: JSONValue] = ["raw": .string(raw), "source": .string(source), "ms": .integer(ms)]
        if case .success(let actions) = OkoActionParser.parse(raw), let action = actions.first {
            fields["name"] = .string(action.name)
            if action.kind == .insertHere {
                if case .string(let text)? = action.argument(named: "text", positionalIndex: 0) { fields["text"] = .string(text) }
                if case .string(let replace)? = action.argument(named: "replace") { fields["replace"] = .string(replace) }
            }
        }
        return .object(fields)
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
