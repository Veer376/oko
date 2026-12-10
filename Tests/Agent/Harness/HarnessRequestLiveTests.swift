import Foundation
import Synchronization
import XCTest
@testable import Oko

/// Small opt-in route/contract checks. No comparative benchmark or real desktop actions.
@MainActor
final class HarnessRequestLiveTests: XCTestCase {
    func testLiveConnectionPreparation() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_REQUEST_ACCEPTANCE"] == "1" else { throw XCTSkip("Opt-in request acceptance.") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_REQUEST_ACCEPTANCE_OUTPUT"]))
        let authorization = ChatGPTAuthorization()
        let probe = PreparationSocketProbe()
        let store = DiagnosticStore(directory: output.appendingPathComponent("ConnectionDiagnostics"))
        do {
            let model = try await authorization.modelSelection()
            let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: probe.connector))
            var settings = AgentRuntimeSettings.standard; settings.scratch = output.appendingPathComponent("Scratch")
            let runtime = OkoAgentRuntime(client: client, model: model.slug, effort: model.effort ?? "low",
                commands: .init(settings: settings), diagnostics: store, configuration: { _, _ in model })
            do {
                let conversation = AgentConversation(runtimeHome: settings.home.path, workspace: settings.scratch.path)
                _ = try await runtime.prepare(conversation: conversation)
                for _ in 0..<200 where probe.opens == 0 { try await Task.sleep(for: .milliseconds(50)) }
                XCTAssertEqual(probe.opens, 1, "The route must accept a connection-only handshake")
                XCTAssertEqual(probe.sends, 0, "Opening a connection must send no model request")
                _ = try await runtime.prepare(conversation: conversation)
                for _ in 0..<100 where probe.pings == 0 { try await Task.sleep(for: .milliseconds(20)) }
                XCTAssertGreaterThan(probe.pings, 0, "An existing connection must answer a health check")
                XCTAssertEqual(probe.sends, 0)
                let answer = try await runtime.run(prompt: "Reply with exactly OK. Do not use tools.", threadID: nil,
                    scene: nil, workspace: settings.scratch, onDelta: { _ in }, onWorking: {})
                XCTAssertTrue(answer.text.contains("OK"))
                XCTAssertEqual(probe.opens, 1); XCTAssertEqual(probe.sends, 1)
                XCTAssertFalse(probe.fields.contains("prompt_cache_options")); XCTAssertFalse(probe.fields.contains("previous_response_id"))
                await runtime.shutdown(); await store.flush()
            } catch { await runtime.shutdown(); throw error }
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let rows = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jsonl" }
                .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            let call = try XCTUnwrap(rows.compactMap(\.details.modelCall).first)
            XCTAssertEqual(call.connection?.transport, .socket); XCTAssertEqual(call.connection?.reused, true)
            let report: JSONValue = .object(["connections": .integer(probe.opens), "healthPings": .integer(probe.pings),
                "modelRequests": .integer(probe.sends), "reused": .bool(call.connection?.reused == true),
                "fields": .array(probe.fields.sorted().map(JSONValue.string))])
            try JSONEncoder().encode(report).write(to: output.appendingPathComponent("connection.json"), options: .atomic)
            await authorization.shutdown()
        } catch {
            await authorization.shutdown()
            XCTFail("Live connection preparation failed. See the bounded acceptance diagnostics.")
        }
    }

    func testLiveDenseScreens() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_REQUEST_ACCEPTANCE"] == "1" else { throw XCTSkip("Opt-in request acceptance.") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_REQUEST_ACCEPTANCE_OUTPUT"]))
        let work = output.appendingPathComponent("ImageScratch")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let authorization = ChatGPTAuthorization()
        do {
            let model = try await authorization.modelSelection()
            let store = DiagnosticStore(directory: output.appendingPathComponent("ImageDiagnostics"))
            var settings = AgentRuntimeSettings.standard; settings.scratch = work
            let runtime = OkoAgentRuntime.makeDefault(settings: settings,
                authorizer: authorization, diagnostics: store, configuration: { _, _ in model }, memory: nil)
            var rows: [JSONValue] = []
            do {
                for kind in ["editor", "spreadsheet"] {
                    let fixture = try HarnessDenseScreens.write(kind, to: work)
                    let answer = try await runtime.run(prompt: fixture.prompt, threadID: nil,
                        scene: HarnessDenseScreens.scene(fixture.file), workspace: work, onDelta: { _ in }, onWorking: {})
                    let normalized = answer.text.replacingOccurrences(of: ",", with: "")
                    let passed = fixture.expected.allSatisfy { normalized.contains($0) }
                    rows.append(.object(["case": .string(kind), "passed": .bool(passed), "answer": .string(answer.text)]))
                    try JSONEncoder().encode(rows).write(to: output.appendingPathComponent("dense-screens.json"), options: .atomic)
                    XCTAssertTrue(passed, "Dense \(kind) values were not all read correctly")
                }
                await runtime.shutdown(); await store.flush()
            } catch { await runtime.shutdown(); throw error }
            await authorization.shutdown()
        } catch {
            await authorization.shutdown()
            XCTFail("Live dense-screen check failed. See the acceptance output.")
        }
    }

    func testLiveHostActionContracts() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_REQUEST_ACCEPTANCE"] == "1" else { throw XCTSkip("Opt-in request acceptance.") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_REQUEST_ACCEPTANCE_OUTPUT"]))
        let work = output.appendingPathComponent("HostActionScratch")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let file = work.appendingPathComponent("report.txt"); try Data("Synthetic report".utf8).write(to: file)
        let nested = "```swift\nlet value = 1\n```"
        typealias Check = (name: String, prompt: String, focused: Bool, blocks: [OkoBlock])
        let checks: [Check] = [
            ("no-focus", "Draft a reply saying exactly: Thursday works. See you then.", false, []),
            ("insert", "Insert exactly this text at the caret, preserving the existing draft: Thursday works. See you then.", true,
                [.init(body: "insert_here(text: \"Thursday works. See you then.\")")]),
            ("replace-all", "Replace the entire field I was typing in with exactly: Fresh draft", true,
                [.init(body: "insert_here(text: \"Fresh draft\", replace: \"all\")")]),
            ("nested-fence", "Put these exact lines into the field I was typing in, including the backticks:\n" + nested, true,
                [.init(body: nested)]),
            ("no-focus-after-insert", "Draft a reply saying exactly: Monday works. See you then.", false, []),
            ("open-links", "Open these three links: https://example.com, http://localhost:3000, x-apple.systempreferences:com.apple.preference.security. Do not browse them.", false,
                ["https://example.com", "http://localhost:3000", "x-apple.systempreferences:com.apple.preference.security"].map { .init(body: $0) }),
            ("open-items", "Open these three items: \(file.path), \(work.path), /System/Applications/TextEdit.app. The paths are exact.", false,
                [file.path, work.path, "/System/Applications/TextEdit.app"].map { .init(body: $0) }),
            ("open-with", "Open \(file.path) with /System/Applications/TextEdit.app; open \(work.path) with /System/Applications/Utilities/Terminal.app; open https://example.com with /Applications/Safari.app. Use those exact paths. Do not browse.", false,
                [file.path + "\nwith: /System/Applications/TextEdit.app", work.path + "\nwith: /System/Applications/Utilities/Terminal.app", "https://example.com\nwith: /Applications/Safari.app"].map { .init(body: $0) }),
            ("copy-text", "Copy exactly npm run build to my clipboard.", false,
                [.init(body: "npm run build")]),
            ("copy-nested-fence", "Copy these exact lines to my clipboard, including the backticks:\n" + nested, false,
                [.init(body: nested)]),
            ("copy-files", "Copy these two items to my clipboard: \(file.path) and \(work.path). The paths are exact.", false,
                [.init(body: file.path + "\n" + work.path)])
        ]
        let authorization = ChatGPTAuthorization()
        var rows: [JSONValue] = []
        do {
            let model = try await authorization.modelSelection()
            var settings = AgentRuntimeSettings.standard; settings.scratch = work
            let store = DiagnosticStore(directory: output.appendingPathComponent("HostActionDiagnostics"))
            let runtime = OkoAgentRuntime.makeDefault(settings: settings,
                authorizer: authorization, diagnostics: store, configuration: { _, _ in model }, memory: nil)
            do {
                var actual: [OkoBlock] = []
                runtime.observeContent {
                    if case .block(let event) = $0, event.stage == .finished, event.source == .answer { actual.append(event.block) }
                }
                let selected = env["OKO_REQUEST_CASES"].map { Set($0.split(separator: ",").map(String.init)) }
                for check in checks where selected == nil || selected!.contains(check.name) {
                    actual = []
                    var packet = WindowContextPacket(source: .init(application: "Fixture", bundleID: "fixture.app",
                        processID: 1, launchedAt: Date()), invokedAt: Date())
                    packet.axStatus = "available"; packet.windowTitle = "Synthetic reply"
                    if check.focused {
                        packet.focusedField = .init(signature: .init(role: "AXTextArea", identifier: "reply"),
                            text: .init(status: "available", text: "Old draft", startUTF16: 0),
                            selection: .init(status: "caret", startUTF16: 9, lengthUTF16: 0))
                    }
                    let context = AgentAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(), context: packet)
                    let answer = try await runtime.run(prompt: check.prompt, threadID: nil, scene: nil,
                        attachments: [context], workspace: work, onDelta: { _ in }, onWorking: {})
                    let passed = actual == check.blocks && (!check.blocks.isEmpty || answer.text.contains("works"))
                    rows.append(.object(["case": .string(check.name), "passed": .bool(passed), "answer": .string(answer.text),
                        "blocks": .array(actual.map { .object(["body": .string($0.body)]) })]))
                    try JSONEncoder().encode(rows).write(to: output.appendingPathComponent("host-actions.json"), options: .atomic)
                    XCTAssertEqual(actual, check.blocks, check.name)
                    XCTAssertTrue(passed, check.name)
                }
                await runtime.shutdown(); await store.flush()
            } catch { await runtime.shutdown(); throw error }
            await authorization.shutdown()
        } catch {
            await authorization.shutdown()
            XCTFail("Live host-action check failed before completion. See the acceptance output.")
        }
    }

    /// One request made with the cursor in a text field. `selected` is the part of `field` the user had selected.
    struct FieldCase: Encodable {
        let name: String
        let field: String
        var selected: String? = nil
        let words: String
        /// Whether a careful person would expect the answer in the field.
        let expectsInsert: Bool
        var answer = ""
        var blocks: [String] = []
        var inserted = false
        var milliseconds = 0
    }
    static let fieldCases: [FieldCase] = [
        .init(name: "correct", field: "i has went to the store yesterday and buyed some milk", words: "Correct this.", expectsInsert: true),
        .init(name: "add-word", field: "Thanks for the update, see you Thursday.", words: "Add the word again after thanks.", expectsInsert: true),
        .init(name: "reword-selection", field: "Hey, the report is late because the data team was slow. Sorry.",
              selected: "the data team was slow", words: "Make this part more polite.", expectsInsert: true),
        .init(name: "write-empty", field: "", words: "Tell Priya I'll be ten minutes late.", expectsInsert: true),
        .init(name: "shorten", field: "Hi team, I just wanted to quickly reach out and let everyone know that the meeting we had planned for tomorrow morning is going to be moved to the afternoon at three because of a scheduling conflict.",
              words: "Make it shorter.", expectsInsert: true),
        .init(name: "translate", field: "See you at the station at six.", words: "Translate this to Hindi.", expectsInsert: true),
        .init(name: "continue", field: "Thank you so much for the birthday gift, ", words: "Finish this for me.", expectsInsert: true),
        .init(name: "tone", field: "Send me the file now.", words: "Make this sound friendlier.", expectsInsert: true),
        .init(name: "judge-text", field: "Send me the file now.", words: "Does this sound rude?", expectsInsert: false),
        .init(name: "unrelated-fact", field: "Thanks for the update, see you Thursday.", words: "How many days are in a leap year?", expectsInsert: false),
        .init(name: "unrelated-empty", field: "", words: "What's the capital of Australia?", expectsInsert: false),
    ]

    /// Live model: records what the agent does when asked something with the cursor in a field. Nothing is inserted anywhere.
    func testLiveFieldAnswers() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_FIELD_LIVE"] == "1" else { throw XCTSkip("Use python3 scripts/test-harness-commands.py --live --suite field.") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_FIELD_OUTPUT"]))
        let work = output.appendingPathComponent("Scratch")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var rows: [FieldCase] = []
        func save(_ status: String) throws {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(JSONValue.object(["status": .string(status),
                "cases": try JSONDecoder().decode(JSONValue.self, from: encoder.encode(rows))]))
                .write(to: output.appendingPathComponent("results.json"), options: .atomic)
        }
        try save("running")
        let authorization = ChatGPTAuthorization()
        do {
            let model = try await authorization.modelSelection()
            var settings = AgentRuntimeSettings.standard; settings.scratch = work
            for sample in Self.fieldCases {
                var sample = sample
                // A runtime per sample, so no sample sees another's draft in its history.
                let runtime = OkoAgentRuntime.makeDefault(settings: settings, authorizer: authorization,
                    diagnostics: DiagnosticStore(directory: output.appendingPathComponent("Diagnostics")), configuration: { _, _ in model }, memory: nil)
                var blocks: [String] = []
                runtime.observeContent {
                    if case .block(let event) = $0, event.stage == .finished, event.source == .answer { blocks.append(event.block.body) }
                }
                var packet = WindowContextPacket(source: .init(application: "Messages", bundleID: "fixture.app",
                    processID: 1, launchedAt: Date()), invokedAt: Date())
                packet.axStatus = "available"; packet.windowTitle = "Priya"
                let length = sample.field.utf16.count
                var selection = ContextSelection(status: "caret", startUTF16: length, lengthUTF16: 0)
                if let selected = sample.selected, let range = sample.field.range(of: selected) {
                    selection = .init(status: "selected", startUTF16: sample.field.utf16.distance(from: sample.field.utf16.startIndex, to: range.lowerBound.samePosition(in: sample.field.utf16)!),
                                      lengthUTF16: selected.utf16.count, text: selected)
                }
                packet.focusedField = .init(signature: .init(role: "AXTextArea", identifier: "message"),
                    text: .init(status: "available", text: sample.field, startUTF16: 0), selection: selection)
                let context = AgentAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(), context: packet)
                let started = ContinuousClock.now
                do {
                    let answer = try await runtime.run(prompt: sample.words, threadID: nil, scene: nil,
                        attachments: [context], workspace: work, onDelta: { _ in }, onWorking: {})
                    sample.answer = answer.text
                } catch { sample.answer = "[the turn failed] " + ((error as? AgentError).map { String(describing: $0) } ?? "") }
                let parts = started.duration(to: .now).components
                sample.milliseconds = Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000)
                sample.blocks = blocks; sample.inserted = blocks.contains { $0.contains("insert_here") }
                await runtime.shutdown()
                rows.append(sample); try save("running")
            }
            try save("recorded"); await authorization.shutdown()
        } catch {
            try save("blocked"); await authorization.shutdown()
            XCTFail("The live field run did not complete.")
        }
    }

    func testLiveRequestAcceptance() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_REQUEST_ACCEPTANCE"] == "1" else {
            throw XCTSkip("Opt-in request acceptance requires Oko stopped and OKO_REQUEST_ACCEPTANCE=1.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_REQUEST_ACCEPTANCE_OUTPUT"]))
        let authorization = ChatGPTAuthorization()
        do {
            let model = try await authorization.modelSelection()
            let store = DiagnosticStore(directory: output.appendingPathComponent("Diagnostics"))
            let workspace = output.appendingPathComponent("Scratch")
            var settings = AgentRuntimeSettings.standard; settings.scratch = workspace
            let runtime = OkoAgentRuntime.makeDefault(settings: settings,
                authorizer: authorization, diagnostics: store, configuration: { _, _ in model }, memory: nil)
            do {
                _ = try await runtime.prepare(conversation: .init(runtimeHome: settings.home.path, workspace: workspace.path))
                let answer = try await runtime.run(prompt: "Reply with exactly OK. Do not use tools.", threadID: nil,
                    scene: nil, workspace: workspace, onDelta: { _ in }, onWorking: {})
                XCTAssertTrue(answer.text.contains("OK"))
                await runtime.shutdown()
                await store.flush()
            } catch { await runtime.shutdown(); throw error }
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let records = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jsonl" }
                .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            let calls = records.compactMap(\.details.modelCall)
            XCTAssertEqual(calls.count, 1)
            let tokens = try XCTUnwrap(calls.first?.tokens)
            XCTAssertGreaterThan(tokens.input, 0)
            let report: JSONValue = .object(["cacheWriteTokensReported": .bool(tokens.cacheWriteInput != nil),
                "tokens": try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(tokens))])
            try JSONEncoder().encode(report).write(to: output.appendingPathComponent("acceptance.json"), options: .atomic)
            await authorization.shutdown()
        } catch {
            await authorization.shutdown()
            // No raw server error or credential material reaches test output.
            XCTFail("Live request acceptance failed. Check the bounded diagnostics in the acceptance output.")
        }
    }

    /// Live A -> A -> B -> A -> A test measuring prompt cache reuse and WebSocket continuity
    /// across idle thread switches after removing `retireWorker()` on idle navigation.
    func testLiveThreadSwitchCacheReuse() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_HISTORY_CACHE_LIVE"] == "1" else {
            throw XCTSkip("Opt-in live history cache test (set OKO_HISTORY_CACHE_LIVE=1).")
        }
        let output = URL(fileURLWithPath: env["OKO_HISTORY_CACHE_OUTPUT"] ?? "/tmp/oko-history-cache-live", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let historyRoot = output.appendingPathComponent("History", isDirectory: true)
        let scratch = output.appendingPathComponent("Scratch", isDirectory: true)
        let diagDir = output.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.removeItem(at: historyRoot)
        try? FileManager.default.removeItem(at: diagDir)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

        let authorization = ChatGPTAuthorization()
        let probe = PreparationSocketProbe()
        let store = DiagnosticStore(directory: diagDir)
        let historyStore = ConversationStore(root: historyRoot)
        do {
            let model = try await authorization.modelSelection()
            let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: probe.connector))
            var settings = AgentRuntimeSettings.standard
            settings.scratch = scratch
            let runtime = OkoAgentRuntime(
                client: client,
                model: model.slug,
                effort: model.effort ?? "low",
                commands: .init(settings: settings),
                diagnostics: store,
                historyStore: historyStore,
                configuration: { _, _ in model }
            )
            let coord = AgentCoordinator(
                defaults: UserDefaults(suiteName: "live-cache-\(UUID())")!,
                settings: settings,
                harness: runtime,
                diagnostics: store
            ) { _ in }

            func sendAndWait(_ prompt: String) async throws -> String {
                coord.submit(prompt)
                for _ in 0..<600 {
                    if coord.display.phase == .completed || coord.display.phase == .failed { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                XCTAssertEqual(coord.display.phase, .completed, "Turn failed: \(coord.display.error ?? "unknown")")
                return coord.display.answer
            }

            let chatA = coord.conversationID
            _ = try await sendAndWait("Remember the code word COBALT-7. Reply with exactly OK. Do not use tools.")
            _ = try await sendAndWait("Confirm the code word. Reply with just the code word. Do not use tools.")

            // Switch to new chat B while idle (must keep WebSocket open)
            coord.newConversation()
            let chatB = coord.conversationID
            XCTAssertNotEqual(chatA, chatB)
            _ = try await sendAndWait("Remember the code word AMBER-3. Reply with exactly OK. Do not use tools.")

            // Switch back to chat A while idle (must keep WebSocket open & hydrate from JSONL)
            XCTAssertTrue(coord.selectChat(chatA))
            for _ in 0..<200 {
                if !coord.timeline.isLoading && coord.timeline.items.count >= 4 { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            let a3 = try await sendAndWait("What was the code word in this chat? Reply with just the code word. Do not use tools.")
            XCTAssertTrue(a3.uppercased().contains("COBALT"), "Resumed chat A lost context: \(a3)")

            let a4 = try await sendAndWait("Say YES. Do not use tools.")
            XCTAssertFalse(a4.isEmpty)

            await coord.shutdown()
            await store.flush()
            await authorization.shutdown()

            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let records = try FileManager.default.contentsOfDirectory(at: diagDir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jsonl" }
                .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
                .sorted { $0.sequence < $1.sequence }
            let calls = records.filter { $0.event == "harnessModelCall" }.compactMap(\.details.modelCall)
            let retiredCount = records.filter { $0.event == "runtimeRetired" }.count
            let labels = ["A1_cold", "A2_same_thread", "B1_new_thread", "A3_return_to_A", "A4_same_thread_again"]
            var rows: [[String: Any]] = []
            for (idx, call) in calls.enumerated() {
                let input = call.tokens?.input ?? 0
                let cached = call.tokens?.cachedInput ?? 0
                let pct = input > 0 ? (Double(cached) / Double(input) * 100.0) : 0
                rows.append([
                    "step": idx < labels.count ? labels[idx] : "call_\(idx + 1)",
                    "transport": call.connection?.transport.rawValue ?? "unknown",
                    "reused": call.connection?.reused ?? false,
                    "connectedMS": call.connectedMS ?? -1,
                    "input": input,
                    "cached": cached,
                    "cachePct": (pct * 10).rounded() / 10,
                    "instructionsBytes": call.composition?.instructionsBytes ?? 0,
                    "inputItems": call.inputItems ?? 0
                ])
            }
            let summary: [String: Any] = [
                "model": model.slug,
                "socketOpens": probe.opens,
                "socketSends": probe.sends,
                "runtimeRetiredBeforeShutdown": max(0, retiredCount - 1),
                "calls": rows
            ]
            let json = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
            try json.write(to: output.appendingPathComponent("cache-report.json"), options: .atomic)
        } catch {
            await authorization.shutdown()
            throw error
        }
    }
}

/// Observe transport calls without recording credentials, prompt contents or images.
private final class PreparationSocketProbe: Sendable {
    private struct State { var opens = 0; var pings = 0; var sends = 0; var fields: Set<String> = [] }
    private let state = Mutex(State())
    var opens: Int { state.withLock { $0.opens } }
    var pings: Int { state.withLock { $0.pings } }
    var sends: Int { state.withLock { $0.sends } }
    var fields: Set<String> { state.withLock { $0.fields } }
    var connector: ModelSocketConnector {
        let connect = URLSessionModelSocket.connector()
        return { [self] request in
            let connection = try await connect(request)
            state.withLock { $0.opens += 1 }
            return Connection(base: connection, probe: self)
        }
    }
    private final class Connection: ModelSocketConnection {
        let base: any ModelSocketConnection
        let probe: PreparationSocketProbe
        init(base: any ModelSocketConnection, probe: PreparationSocketProbe) { self.base = base; self.probe = probe }
        func send(_ data: Data) async throws {
            let value = try JSONDecoder().decode(JSONValue.self, from: data)
            probe.state.withLock {
                $0.sends += 1
                if case .object(let fields) = value { $0.fields.formUnion(fields.keys) }
            }
            try await base.send(data)
        }
        func receive() async throws -> Data { try await base.receive() }
        func ping() async throws {
            try await base.ping()
            probe.state.withLock { $0.pings += 1 }
        }
        func close() { base.close() }
    }
}
