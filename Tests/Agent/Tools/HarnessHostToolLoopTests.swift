import AppKit
import Synchronization
import XCTest
@testable import Oko

/// `clipboard` and `open` inside the agent loop: the stubbed model calls them, the runtime runs
/// them, and the next request carries their results. The clipboard is a named pasteboard, the
/// opener records instead of opening, and permissions live in a temporary folder.
@MainActor
final class HarnessHostToolLoopTests: XCTestCase {
    private final class Requests: Sendable { let values = Mutex<[JSONValue]>([]) }
    @MainActor private final class RecordingOpener: Opening {
        var opened: [OpenTarget] = []
        func open(_ target: OpenTarget) async -> OpenResult {
            opened.append(target)
            return .opened(.init(name: "Safari", bundleID: "com.apple.Safari", processID: 7, launchedAt: "t"))
        }
    }

    private let requests = Requests()
    private var posted: [JSONValue] { requests.values.withLock { $0 } }
    private let opener = RecordingOpener()
    private var root: URL!
    private var pasteboard: NSPasteboard!
    private var store: ResourcePermissionStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("HarnessHostToolLoopTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        pasteboard = NSPasteboard(name: .init("oko.tests.loop." + UUID().uuidString))
        pasteboard.clearContents()
        pasteboard.setString("what the user copied", forType: .string)
        store = ResourcePermissionStore(storageURL: root.appendingPathComponent("permissions/grants.json"),
                                        protectedPaths: [], protectedReadablePaths: [], promptTimeout: 5)
    }
    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: root)
    }

    private func reply(_ body: Data) -> StubModelProtocol.Reply {
        .init(body: body, inspect: { [requests] request in
            do {
                let value = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(StubModelProtocol.postedBody(request)))
                requests.values.withLock { $0.append(value) }
            } catch { XCTFail("Invalid request: \(error)") }
        })
    }
    private func call(_ id: String, _ name: String, _ fields: [String: JSONValue]) -> JSONValue {
        HarnessCommandFrames.function(id, name: name,
            arguments: String(decoding: try! JSONEncoder().encode(JSONValue.object(fields)), as: UTF8.self))
    }
    private func runtime(_ calls: [JSONValue], answer: String) -> OkoAgentRuntime {
        HarnessTestModel.runtime([reply(HarnessCommandFrames.response(calls)), reply(HarnessCommandFrames.response(answer: answer))],
                                 permissionStore: store,
                                 hostTools: HarnessHostTools(pasteboard: pasteboard, opener: opener, diagnostics: nil))
    }
    /// Runs one turn; when `answer` is given, answers the first card that appears.
    private func run(_ runtime: OkoAgentRuntime, prompt: String, answer: ResourcePermissionDecision? = nil) async throws -> String {
        let task = Task { @MainActor in
            try await runtime.run(prompt: prompt, threadID: nil, scene: nil, workspace: root, onDelta: { _ in }, onWorking: {}).text
        }
        if let answer {
            for _ in 0..<400 where store.pending.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            let card = try XCTUnwrap(store.pending.first)
            store.resolve(card.id, decision: answer)
        }
        return try await task.value
    }
    private func outputs() -> [String: String] {
        let items = posted.count > 1 ? posted[1]["input"].array : []
        return items.reduce(into: [:]) { result, item in
            if item["type"].string == "function_call_output", let id = item["call_id"].string { result[id] = item["output"].string }
        }
    }

    func testRequestsOfferBothToolsAndAClipboardSaveReturnsItsResultToTheModel() async throws {
        let runtime = runtime([call("save", "clipboard", ["action": .string("save"), "text": .string("Meet at 4")])], answer: "Copied.")
        var completed: [JSONValue] = []
        runtime.observeContent { event in
            if case .item(_, let value, true) = event, value["type"].string == "hostTool" { completed.append(value) }
        }
        let answer = try await run(runtime, prompt: "Copy meet at 4")
        XCTAssertEqual(answer, "Copied.")
        XCTAssertEqual(pasteboard.string(forType: .string), "Meet at 4")
        XCTAssertEqual(outputs(), ["save": "Copied text to the clipboard."])
        let names = posted[0]["tools"].array.compactMap { $0["name"].string }
        XCTAssertTrue(names.contains("clipboard") && names.contains("open"))
        XCTAssertEqual(completed.count, 1)
        XCTAssertEqual(completed.first.flatMap { HostActionOutcome(json: $0["outcome"]) }?.kind, .copy)
        XCTAssertTrue(store.pending.isEmpty, "Saving never asks")
    }

    func testOpeningASiteTheUserNamedRunsWithoutACard() async throws {
        let runtime = runtime([call("site", "open", ["target": .string("https://withoko.com")])], answer: "Opened it.")
        _ = try await run(runtime, prompt: "open withoko.com")
        XCTAssertEqual(opener.opened.count, 1)
        XCTAssertEqual(outputs()["site"]?.hasPrefix("Opened withoko.com"), true, outputs()["site"] ?? "")
    }

    func testAllowingOnceReadsTheClipboardIntoTheNextRequest() async throws {
        let runtime = runtime([call("read", "clipboard", ["action": .string("get")])], answer: "It says what you copied.")
        _ = try await run(runtime, prompt: "What did I copy?", answer: .once)
        XCTAssertEqual(outputs(), ["read": "Clipboard text:\nwhat the user copied"])
        XCTAssertTrue(store.grants.isEmpty, "Allow once saves nothing")
    }

    func testNotNowTellsTheModelAndSkipsTheRestOfThatResponse() async throws {
        let runtime = runtime([call("read", "clipboard", ["action": .string("get")]),
                               call("save", "clipboard", ["action": .string("save"), "text": .string("replaced")]),
                               call("site", "open", ["target": .string("https://example.com")])],
                              answer: "I couldn't read your clipboard.")
        _ = try await run(runtime, prompt: "Summarise what I copied", answer: .notNow)
        let results = outputs()
        XCTAssertEqual(results["read"], "The user chose Not now, so Oko did not read the clipboard. Don't try to read it another way; carry on without it, or ask them to paste it.")
        XCTAssertEqual(results["save"], "Skipped so you can replan after the user said no.")
        XCTAssertEqual(results["site"], "Skipped so you can replan after the user said no.")
        XCTAssertEqual(pasteboard.string(forType: .string), "what the user copied", "Nothing after Not now runs")
        XCTAssertTrue(opener.opened.isEmpty)
    }
}
