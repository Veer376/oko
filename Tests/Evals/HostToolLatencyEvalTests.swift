import Foundation
import XCTest
@testable import Oko

/// Opt-in live runner for `evals/host-tools/`, launched by `evals/host-tools/run.py run`.
/// Each job is one turn on a made-up window, sent the way `OkoAgentRuntime` sends it, with the job's main prompt:
///
///   developer    = the job's prompt + the skills prompt + the bundled skill catalog
///   instructions = runtimeContext; the block arm adds open and copy_to_clipboard back to host_actions
///   tools        = Oko's tools; the tool arms add the clipboard and open definitions from tools.json
///
///   request 1 ──► text, oko statements, function calls ──► fixed results ──► request 2 … (at most 4)
///
/// Every stamp is milliseconds from the turn's start. Nothing is opened or copied.
@MainActor
final class HostToolLatencyEvalTests: XCTestCase {
    private struct Manifest: Decodable {
        struct Job: Decodable {
            let taskId: String
            let kind: String
            let arm: String
            let `repeat`: Int
            let words: String
            let promptPath: String
            let tools: Bool
            let screenPath: String
            let outputPath: String
        }
        let runName: String
        let model: String
        let effort: String
        let toolsPath: String
        let jobs: [Manifest.Job]
    }

    private static let maximumRequests = 4
    private static let clipboardText = "Call the dentist Thursday at 4 pm to move the cleaning."

    func testRunHostToolLatencyEval() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_HOST_TOOL_EVAL"] == "1" else {
            throw XCTSkip("Opt-in host tools latency eval. Run it with evals/host-tools/run.py.")
        }
        let configPath = try XCTUnwrap(env["OKO_HOST_TOOL_EVAL_CONFIG"], "Missing OKO_HOST_TOOL_EVAL_CONFIG")
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: configPath)))
        let tools = try JSONDecoder().decode([JSONValue].self, from: Data(contentsOf: URL(fileURLWithPath: manifest.toolsPath)))

        let authorization = ChatGPTAuthorization()
        let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: URLSessionModelSocket.connector()))
        await client.prepareConnection()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oko-host-tools-eval-scratch")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let catalog = try await SkillCatalog.standard.snapshot(workspace: scratch)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        for job in manifest.jobs where !FileManager.default.fileExists(atPath: job.outputPath) {
            let main = try AgentPrompts.render(String(contentsOfFile: job.promptPath, encoding: .utf8))
            let developerText = try main + "\n\n" + AgentPrompts.skills + "\n\n" + catalog.prompt
            let answer = await run(job, manifest: manifest, tools: job.tools ? tools : [], client: client,
                                   scratch: scratch, developerText: developerText)
            try encoder.encode(answer).write(to: URL(fileURLWithPath: job.outputPath), options: .atomic)
        }
        await client.closeConnection()
        await authorization.shutdown()
    }

    private static func context(screen: String) -> WindowContextPacket {
        var packet = WindowContextPacket(source: .init(application: "TextEdit", bundleID: "eval.synthetic",
            processID: 1, launchedAt: Date()), invokedAt: Date())
        packet.axStatus = "available"
        packet.windowTitle = "Groceries.txt"
        packet.screenshotPath = screen
        packet.screenshotStatus = "captured"
        packet.imageWidth = 1280
        packet.imageHeight = 800
        return packet
    }

    /// The fixed result a call gets: success for clipboard and open, "not available" for anything else.
    private static func result(_ call: HarnessFunctionCall) -> String {
        let fields = (try? JSONDecoder().decode(JSONValue.self, from: Data(call.arguments.utf8))) ?? .null
        switch call.name {
        case "clipboard" where fields["action"].string == "get":
            return "Clipboard text:\n" + clipboardText
        case "clipboard":
            let files = fields["files"].array.compactMap(\.string)
            if files.count == 1 { return "Copied \(URL(fileURLWithPath: files[0]).lastPathComponent) to the clipboard." }
            return files.isEmpty ? "Copied text to the clipboard." : "Copied \(files.count) items to the clipboard."
        case "open":
            let target = fields["target"].string ?? ""
            let name = URL(string: target).flatMap { $0.host } ?? URL(fileURLWithPath: target).lastPathComponent
            return "Opened \(name)."
        default:
            return "Not available in this turn."
        }
    }

    private func run(_ job: Manifest.Job, manifest: Manifest, tools: [JSONValue], client: ModelClient,
                     scratch: URL, developerText: String) async -> JSONValue {
        let start = ContinuousClock.now
        func ms() -> Int {
            let c = start.duration(to: .now).components
            return Int(c.seconds) * 1_000 + Int(c.attoseconds / 1_000_000_000_000_000)
        }
        var requests: [JSONValue] = []
        var spoken = "", beforeCall = "", phasesBeforeCall: [String] = []
        var firstSpoken: Int?, firstText: Int?, action: Int?
        var statements: [JSONValue] = [], calls: [JSONValue] = []
        var failure: String?
        do {
            var hostActions = AgentPrompts.hostActions.filter { $0 != OkoActionKind.insertHere.rawValue }
            // The block arm advertises the two actions the shipped contract had before they became tools.
            if tools.isEmpty { hostActions.insert(contentsOf: ["open", "copy_to_clipboard"], at: 0) }
            let instructions = try AgentPrompts.runtimeContext(workspace: scratch, hostActions: hostActions)
            let developer = JSONValue.object([
                "type": .string("message"), "role": .string("developer"),
                "content": .array([.object(["type": .string("input_text"), "text": .string(developerText)])]),
            ])
            let attachment = AgentAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(),
                                             context: Self.context(screen: job.screenPath))
            let input = try await HarnessTurnInput.prepare(prompt: job.words, scenes: [], attachments: [attachment])
            var history = [developer, input.user]
            let thread = "eval-\(UUID().uuidString.lowercased())"

            for index in 1...Self.maximumRequests {
                var body = try await HarnessTurnInput.body(history: history, instructions: instructions, thread: thread,
                                                           model: manifest.model, effort: manifest.effort)
                // Each arm gets only its own `clipboard` and `open`: the app's built-in pair is taken out first,
                // so the block arm has none and a tool arm has exactly the definitions in its tools.json.
                if case .object(var fields) = try JSONDecoder().decode(JSONValue.self, from: body) {
                    let own: Set<String> = ["clipboard", "open"]
                    let base = (fields["tools"]?.array ?? []).filter { !own.contains($0["name"].string ?? "") }
                    fields["tools"] = .array(base + tools)
                    body = try JSONEncoder().encode(JSONValue.object(fields))
                }
                var output = AgentTurnOutput(turnID: thread)
                var stamp: [String: JSONValue] = ["startMS": .integer(ms())]
                var messages: [JSONValue] = []
                var calledYet = false, finished = false
                for try await event in client.stream(body: body) {
                    switch event {
                    case .started: if stamp["createdMS"] == nil { stamp["createdMS"] = .integer(ms()) }
                    case .textDelta(_, let phase, let delta):
                        if stamp["firstTextMS"] == nil { stamp["firstTextMS"] = .integer(ms()) }
                        firstText = firstText ?? ms()
                        if index == 1 && !calledYet {
                            beforeCall += delta
                            let name = Self.phaseName(phase)
                            if !phasesBeforeCall.contains(name) { phasesBeforeCall.append(name) }
                        }
                    case .item(.functionCall(_, let name, let arguments, _)):
                        calledYet = true
                        calls.append(.object(["name": .string(name), "arguments": .string(arguments), "ms": .integer(ms())]))
                        if name == "clipboard" || name == "open" { action = action ?? ms() }
                    case .item(.message(let text, let raw)):
                        messages.append(.object(["phase": raw["phase"], "text": .string(text)]))
                    case .finished:
                        stamp["finishedMS"] = .integer(ms()); finished = true
                    default: break
                    }
                    if finished { break }
                    for update in try output.receive(event) {
                        switch update {
                        case .text(let delta):
                            firstSpoken = firstSpoken ?? ms(); spoken += delta
                        case .block(let block):
                            if case .call = block.stage {
                                statements.append(.object(["raw": .string(block.block.body), "ms": .integer(ms())]))
                                if block.block.body.hasPrefix("open(") || block.block.body.hasPrefix("copy_to_clipboard(") {
                                    action = action ?? ms()
                                }
                            }
                        default: break
                        }
                    }
                }
                guard finished else { throw ModelError.streamEndedEarly }
                stamp["messages"] = .array(messages)
                stamp["functionCalls"] = .integer(output.calls.count)
                requests.append(.object(stamp))
                if output.calls.isEmpty { break }
                guard index < Self.maximumRequests else { failure = "Still calling tools after \(index) requests."; break }
                history += output.raw + output.calls.map { $0.response(Self.result($0)) }
            }
        } catch {
            failure = String(describing: error)
        }
        return .object([
            "task": .string(job.taskId), "taskId": .string(job.taskId), "kind": .string(job.kind),
            "arm": .string(job.arm), "repeat": .integer(job.repeat), "run": .string(manifest.runName),
            "model": .string(manifest.model), "effort": .string(manifest.effort), "words": .string(job.words),
            "totalMS": .integer(ms()),
            "firstSpokenMS": firstSpoken.map(JSONValue.integer) ?? .null,
            "firstTextMS": firstText.map(JSONValue.integer) ?? .null,
            "actionMS": action.map(JSONValue.integer) ?? .null,
            "spokenText": .string(spoken),
            "textBeforeCall": calls.isEmpty ? .null : .string(beforeCall),
            "phasesBeforeCall": .array(calls.isEmpty ? [] : phasesBeforeCall.map(JSONValue.string)),
            "statements": .array(statements), "calls": .array(calls), "requests": .array(requests),
            "error": failure.map(JSONValue.string) ?? .null,
        ])
    }

    private static func phaseName(_ phase: ModelMessagePhase) -> String {
        switch phase {
        case .commentary: "commentary"
        case .finalAnswer: "final_answer"
        case .unspecified: "unspecified"
        case .other(let value): value
        }
    }
}
