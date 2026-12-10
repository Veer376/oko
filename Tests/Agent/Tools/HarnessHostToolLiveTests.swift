import AppKit
import XCTest
@testable import Oko

/// Opt-in: the signed-in model with Oko's real instructions, the real clipboard and the real opener.
/// Each ask runs in a fresh runtime; a card is answered the way the case says. The user's clipboard is
/// saved first and put back at the end. Results are written to `OKO_HOST_TOOL_LIVE_OUTPUT/live.json`.
///
/// ```
/// ask ──► model ──► clipboard / open ──► card? (answered here) ──► result ──► model ──► answer
///                                                           live.json ◄── items, card, clipboard, times
/// ```
@MainActor
final class HarnessHostToolLiveTests: XCTestCase {
    private struct Case {
        var name: String
        let prompt: String
        var clipboard: String? = nil
        var answer: ResourcePermissionDecision? = nil
    }

    func testLiveCopyReadOpenAndNotNow() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_HOST_TOOL_LIVE"] == "1" else { throw XCTSkip("Opt-in live host tools.") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_HOST_TOOL_LIVE_OUTPUT"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let notes = output.appendingPathComponent("Meeting notes.txt")
        try "Agenda: launch checklist.".write(to: notes, atomically: true, encoding: .utf8)
        let backup = output.appendingPathComponent("Backup")
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        let cases = [
            Case(name: "copy", prompt: "Copy the command git status --short so I can paste it."),
            Case(name: "copy-file", prompt: "Copy the file \(notes.path) so I can attach it in Slack."),
            Case(name: "copy-to-folder", prompt: "Make a copy of \(notes.path) in \(backup.path)."),
            Case(name: "read-once", prompt: "What's on my clipboard?", clipboard: "Pick up the dry cleaning before 6.", answer: .once),
            Case(name: "open-folder", prompt: "Open my Downloads folder."),
            Case(name: "open-app", prompt: "Open Calculator."),
            Case(name: "open-settings", prompt: "Open the Sound settings."),
            Case(name: "open-with", prompt: "Open \(notes.path) in TextEdit."),
            Case(name: "open-named-site", prompt: "Open withoko.com"),
            Case(name: "read-not-now", prompt: "Read my clipboard and tell me what it says.", clipboard: "Locker code 4417.", answer: .notNow),
            Case(name: "unnamed-site-not-now", prompt: "Open the page with the latest macOS release notes.", answer: .notNow),
        ]
        let saved = Self.saveClipboard()
        defer { Self.restore(saved) }
        let authorization = ChatGPTAuthorization()
        let model = try await authorization.modelSelection()
        var records: [JSONValue] = []
        // OKO_HOST_TOOL_LIVE_CASES picks cases by name (comma-separated); OKO_HOST_TOOL_LIVE_REPEATS runs each more than once.
        let chosen = env["OKO_HOST_TOOL_LIVE_CASES"].map { Set($0.split(separator: ",").map(String.init)) }
        let repeats = max(1, Int(env["OKO_HOST_TOOL_LIVE_REPEATS"] ?? "") ?? 1)
        for item in cases where chosen?.contains(item.name) ?? true {
            for index in 1...repeats {
                var named = item
                if repeats > 1 { named.name += "-\(index)" }
                records.append(try await run(named, model: model, authorization: authorization, output: output))
            }
        }
        await authorization.shutdown()
        let report: JSONValue = .object(["model": .string(model.slug), "effort": .string(model.effort ?? "low"), "cases": .array(records)])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: output.appendingPathComponent("live.json"), options: .atomic)
    }

    private func run(_ item: Case, model: ChatGPTModelSelection, authorization: ChatGPTAuthorization, output: URL) async throws -> JSONValue {
        let folder = output.appendingPathComponent(item.name)
        let store = ResourcePermissionStore(storageURL: folder.appendingPathComponent("permissions/grants.json"),
                                            protectedPaths: [], protectedReadablePaths: [], promptTimeout: 60)
        let diagnostics = DiagnosticStore(directory: folder.appendingPathComponent("Diagnostics"))
        var settings = AgentRuntimeSettings.standard; settings.scratch = folder.appendingPathComponent("Scratch")
        try FileManager.default.createDirectory(at: settings.scratch, withIntermediateDirectories: true)
        let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: URLSessionModelSocket.connector()))
        let runtime = OkoAgentRuntime(client: client, model: model.slug, effort: model.effort ?? "low",
                                      commands: .init(settings: settings), permissionStore: store, diagnostics: diagnostics,
                                      configuration: { _, _ in model }, hostTools: HarnessHostTools(diagnostics: diagnostics))
        if let text = item.clipboard {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        }
        var items: [JSONValue] = [], spoken = "", firstSpoken: Int?
        runtime.observeContent { event in
            if case .item(_, let value, true) = event { items.append(value) }
        }
        let start = ContinuousClock.now
        func ms() -> Int { Int((ContinuousClock.now - start) / .milliseconds(1)) }
        let turn = Task { @MainActor in
            try await runtime.run(prompt: item.prompt, threadID: nil, scene: nil, workspace: settings.scratch,
                                  onDelta: { if firstSpoken == nil { firstSpoken = ms() }; spoken += $0 }, onWorking: {})
        }
        var card: JSONValue = .null
        if let answer = item.answer {
            for _ in 0..<1200 where store.pending.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
            if let pending = store.pending.first {
                card = .object(["ask": .string(pending.ask), "detail": .string(pending.detail),
                                "address": pending.address.map(JSONValue.string) ?? .null, "answered": .string(answer.rawValue)])
                store.resolve(pending.id, decision: answer)
            }
        }
        let answer: String
        do { answer = try await turn.value.text } catch { answer = "error: \(error)" }
        let finished = ms()
        await runtime.shutdown(); await diagnostics.flush()
        let clipboard = NSPasteboard.general.string(forType: .string)
        let files = (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .map(\.path) ?? []
        return .object([
            "name": .string(item.name), "prompt": .string(item.prompt), "answer": .string(answer), "spoken": .string(spoken),
            "firstSpokenMS": firstSpoken.map { .integer($0) } ?? .null, "finishedMS": .integer(finished),
            "card": card, "clipboardAfter": clipboard.map(JSONValue.string) ?? .null,
            "clipboardFilesAfter": .array(files.map(JSONValue.string)),
            "items": .array(items.map { value in
                .object(["type": value["type"], "tool": value["tool"], "status": value["status"], "title": value["title"],
                         "arguments": value["arguments"], "command": value["command"]])
            }),
        ])
    }

    private static func saveClipboard() -> [[NSPasteboard.PasteboardType: Data]] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            item.types.reduce(into: [:]) { result, type in result[type] = item.data(forType: type) }
        }
    }
    private static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]]) {
        NSPasteboard.general.clearContents()
        let items = saved.map { values in
            let item = NSPasteboardItem()
            for (type, data) in values { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
    }
}
