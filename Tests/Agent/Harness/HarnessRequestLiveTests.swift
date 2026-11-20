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
            var settings = CodexRuntimeSettings.standard; settings.scratch = output.appendingPathComponent("Scratch")
            let runtime = OkoAgentRuntime(client: client, model: model.slug, effort: model.effort ?? "low",
                commands: .init(settings: settings), diagnostics: store, configuration: { _, _ in model })
            do {
                let conversation = CodexConversation(runtimeHome: settings.home.path, workspace: settings.scratch.path)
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
            var settings = CodexRuntimeSettings.standard; settings.scratch = work
            let runtime = try XCTUnwrap(OkoAgentRuntime.forLaunch(settings: settings, environment: ["OKO_HARNESS": "1"],
                authorizer: authorization, diagnostics: store, configuration: { _, _ in model }))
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
        typealias Check = (name: String, prompt: String, focused: Bool, blocks: [AgentBlock])
        let checks: [Check] = [
            ("no-focus", "Draft a reply saying exactly: Thursday works. See you then.", false, []),
            ("insert", "Insert exactly this text at the caret, preserving the existing draft: Thursday works. See you then.", true,
                [.init(kind: "insert_here", body: "Thursday works. See you then.")]),
            ("replace-all", "Replace the entire field I was typing in with exactly: Fresh draft", true,
                [.init(kind: "insert_here", options: ["replace": "all"], body: "Fresh draft")]),
            ("nested-fence", "Put these exact lines into the field I was typing in, including the backticks:\n" + nested, true,
                [.init(kind: "insert_here", body: nested)]),
            ("no-focus-after-insert", "Draft a reply saying exactly: Monday works. See you then.", false, []),
            ("open-links", "Open these three links: https://example.com, http://localhost:3000, x-apple.systempreferences:com.apple.preference.security. Do not browse them.", false,
                ["https://example.com", "http://localhost:3000", "x-apple.systempreferences:com.apple.preference.security"].map { .init(kind: "open", body: $0) }),
            ("open-items", "Open these three items: \(file.path), \(work.path), /System/Applications/TextEdit.app. The paths are exact.", false,
                [file.path, work.path, "/System/Applications/TextEdit.app"].map { .init(kind: "open", body: $0) }),
            ("open-with", "Open \(file.path) with /System/Applications/TextEdit.app; open \(work.path) with /System/Applications/Utilities/Terminal.app; open https://example.com with /Applications/Safari.app. Use those exact paths. Do not browse.", false,
                [file.path + "\nwith: /System/Applications/TextEdit.app", work.path + "\nwith: /System/Applications/Utilities/Terminal.app", "https://example.com\nwith: /Applications/Safari.app"].map { .init(kind: "open", body: $0) }),
            ("copy-text", "Copy exactly npm run build to my clipboard.", false,
                [.init(kind: "copy_to_clipboard", body: "npm run build")]),
            ("copy-nested-fence", "Copy these exact lines to my clipboard, including the backticks:\n" + nested, false,
                [.init(kind: "copy_to_clipboard", body: nested)]),
            ("copy-files", "Copy these two items to my clipboard: \(file.path) and \(work.path). The paths are exact.", false,
                [.init(kind: "copy_to_clipboard", options: ["files": ""], body: file.path + "\n" + work.path)])
        ]
        let authorization = ChatGPTAuthorization()
        var rows: [JSONValue] = []
        do {
            let model = try await authorization.modelSelection()
            var settings = CodexRuntimeSettings.standard; settings.scratch = work
            let store = DiagnosticStore(directory: output.appendingPathComponent("HostActionDiagnostics"))
            let runtime = try XCTUnwrap(OkoAgentRuntime.forLaunch(settings: settings, environment: ["OKO_HARNESS": "1"],
                authorizer: authorization, diagnostics: store, configuration: { _, _ in model }))
            do {
                var actual: [AgentBlock] = []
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
                    let context = CodexAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(), context: packet)
                    let answer = try await runtime.run(prompt: check.prompt, threadID: nil, scene: nil,
                        attachments: [context], workspace: work, onDelta: { _ in }, onWorking: {})
                    let passed = actual == check.blocks && (!check.blocks.isEmpty || answer.text.contains("works"))
                    rows.append(.object(["case": .string(check.name), "passed": .bool(passed), "answer": .string(answer.text),
                        "blocks": .array(actual.map { .object(["kind": .string($0.kind), "body": .string($0.body)]) })]))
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
            var settings = CodexRuntimeSettings.standard; settings.scratch = workspace
            let runtime = try XCTUnwrap(OkoAgentRuntime.forLaunch(settings: settings, environment: ["OKO_HARNESS": "1"],
                authorizer: authorization, diagnostics: store, configuration: { _, _ in model }))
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
