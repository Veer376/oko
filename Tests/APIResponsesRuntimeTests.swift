import Foundation
import XCTest
@testable import MacVoiceCompanion

final class APIResponsesRuntimeTests: XCTestCase {
    func testNativeToolPolicyOverridesModelDrivenWrappersClockAndGoalsOnWire() async throws {
        try await verifyNativeToolPolicy(responsesLite: false)
    }
    func testNativeToolPolicyAlsoAppliesToResponsesLiteDirectNamespaces() async throws {
        try await verifyNativeToolPolicy(responsesLite: true)
    }
    private func verifyNativeToolPolicy(responsesLite: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DirectToolInventory-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var settings = CodexRuntimeSettings.standard
        guard let executable = settings.executable else { throw XCTSkip("Installed runtime unavailable") }
        settings.home = root.appendingPathComponent("codex"); settings.scratch = root.appendingPathComponent("scratch")
        settings.openAIModel = "fixture-model"
        var original = apiFixture().model.catalogEntry
        original["slug"] = .string("fixture-model")
        original["tool_mode"] = .string("code_mode_only")
        original["multi_agent_version"] = .string("v2")
        original["use_responses_lite"] = .bool(responsesLite)
        original["experimental_supported_tools"] = .array([.string("clock"), .string("send_user_message_async"), .string("request_user_input_async")])
        settings.nativeToolCatalog = [try CodexRuntimeSettings.directToolModel(.object(original))]
        try settings.prepare()
        let bridge = ComputerUseBridge(configuration: .init(executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: [], environment: [:]))
        let launch: CodexJSON = .object(["executable": .string(executable.path),
            "model": .string("fixture-model"),
            "path": .string(settings.environment["PATH"] ?? "/usr/bin:/bin"),
            "arguments": .array(settings.launchArguments.map(CodexJSON.string)),
            "tools": .array(CodexDynamicTool.definitions(bridge.tools))])
        try JSONEncoder().encode(launch).write(to: root.appendingPathComponent("launch.json"))
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/direct_tool_inventory.py").path, root.path]
        let failureLog = root.appendingPathComponent("fixture-error")
        FileManager.default.createFile(atPath: failureLog.path, contents: nil)
        let errors = try FileHandle(forWritingTo: failureLog); defer { try? errors.close() }
        process.standardOutput = FileHandle.nullDevice; process.standardError = errors
        try process.run()
        await Task.detached { process.waitUntilExit() }.value
        guard process.terminationStatus == 0 else {
            return XCTFail((try? String(contentsOf: failureLog, encoding: .utf8)) ?? "Inventory fixture failed")
        }
        XCTAssertEqual(process.terminationStatus, 0)
        let tools = try JSONDecoder().decode(CodexJSON.self, from: Data(contentsOf: root.appendingPathComponent("inventory.json"))).array
        let names = Set(tools.compactMap { $0["name"].string })
        XCTAssertTrue(names.isSuperset(of: ["exec_command", "write_stdin", "request_user_input", "view_image", "cua_repl_js", "cua_repl_js_reset"]))
        XCTAssertTrue(names.isDisjoint(with: ["exec", "wait", "get_goal", "create_goal", "update_goal", "curr_time", "sleep", "spawn_agent", "request_user_input_async", "send_message_to_user_async"]))
        XCTAssertFalse(tools.contains { $0["type"].string == "namespace" })
        XCTAssertEqual(tools.filter { $0["name"].string == "cua_repl_js" }.count, 1)
    }
    /// Exercises the production adapter and installed Codex against localhost, without account auth.
    func testResponsesStreamingToolsReasoningAndSameThreadAcrossConnections() async throws { try await verifyResponses(provider: nil) }
    func testGroqStreamingToolsReasoningAndSameThreadAcrossConnections() async throws { try await verifyResponses(provider: .groq) }
    private func verifyResponses(provider: APIProvider?) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ResponsesFixture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/responses_api.py")
        let server = Process(); server.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); server.arguments = [fixture.path, root.path]
        server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
        try server.run(); defer { server.terminate(); server.waitUntilExit() }
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("port").path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let port = try String(contentsOf: root.appendingPathComponent("port"), encoding: .utf8)
        var settings = CodexRuntimeSettings.standard
        guard let executable = settings.executable, FileManager.default.isExecutableFile(atPath: executable.path) else { throw XCTSkip("Installed Codex runtime unavailable") }
        settings.home = root.appendingPathComponent("codex"); settings.scratch = root.appendingPathComponent("scratch")
        settings.executionSandbox = .readOnly
        var first = apiFixture(); var c = first.connection
        c.provider = provider
        c.baseURL = "http://127.0.0.1:" + port + "/v1" + (provider == .groq ? "/groq" : "")
        var firstModel = first.model
        firstModel.supportsImages = provider == .groq
        c.models = [firstModel]
        first = .init(connection: c, secrets: first.secrets, model: firstModel)
        var attachments: [CodexAttachment] = []
        if provider == .groq {
            let path = root.appendingPathComponent("fixture.png")
            try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!.write(to: path)
            attachments = [.init(id: UUID(), name: "fixture.png", path: path.path, kind: .image, createdAt: .now)]
        }
        settings.select(APIConnection.selection(c.id, model: first.model.id)); settings.apiSnapshot = first
        do { _ = try await APIConnectionStore.discover(c, credentials: first.secrets); XCTFail("Discovery must refuse redirects") }
        catch { XCTAssertEqual(error as? APIConnectionError, .invalidResponse) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("redirect-followed").path))
        let computer = ComputerUseBridge(configuration: .init(executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: [], environment: [:]))
        let productionTools = computer.tools.map { tool in
            CodexDynamicTool(name: tool.name, legacyNames: tool.legacyNames, directAlias: tool.directAlias, legacyDirectAliases: tool.legacyDirectAliases,
                description: tool.description, inputSchema: tool.inputSchema) { arguments in
                XCTAssertEqual(arguments["code"].string, "TOOL_ARGUMENT_MARKER")
                return .array([.object(["type": .string("inputText"), "text": .string("TOOL_RESULT_MARKER")])])
            }
        }
        let client = CodexClient(settings: settings, tools: productionTools, diagnostics: nil, questionRequest: { _, _ in
            .object(["answers": .object(["destination": .object(["answers": .array([.string("A")])])])])
        })
        let initial: (String, String)
        do { initial = try await client.run(prompt: "FIRST_CONTEXT_MARKER", threadID: nil, attachments: attachments,
            diagnosticContext: .init(launchID: UUID(), submissionID: UUID())) { _ in } }
        catch { await client.close(); throw error }
        await client.close()
        XCTAssertTrue(initial.0.contains("Fixture answer"))
        func captured(_ index: Int) throws -> CodexJSON { try JSONDecoder().decode(CodexJSON.self, from: Data(contentsOf: root.appendingPathComponent("request-\(index).json"))) }
        let wire = try captured(1)
        XCTAssertEqual(wire["path"].string, provider == .groq ? "/v1/groq/responses" : "/v1/responses")
        XCTAssertEqual(wire["body"]["model"].string, first.model.id)
        XCTAssertEqual(wire["headers"]["authorization"].string, "Bearer fixture-secret")
        XCTAssertEqual(wire["headers"]["x-fixture"].string, "fixture-header-secret")
        XCTAssertEqual(wire["body"]["stream"], .bool(true))
        if provider == .groq {
            guard case .object(let fields) = wire["body"] else { return XCTFail("Expected request object") }
            XCTAssertFalse(wire["body"]["input"].array.contains { $0["role"].string == "developer" })
            XCTAssertTrue(wire["body"]["input"].array.contains { $0["role"].string == "system" })
            XCTAssertNil(fields["client_metadata"])
            let tools = wire["body"]["tools"].array
            XCTAssertFalse(tools.isEmpty)
            XCTAssertEqual(tools.filter { $0["name"].string == "cua_repl_js" }.count, 1)
            XCTAssertEqual(tools.filter { $0["name"].string == "cua_repl_js_reset" }.count, 1)
            XCTAssertTrue(tools.allSatisfy { $0["type"].string == "function" }, "Groq tool types: " + tools.compactMap { $0["type"].string }.joined(separator: ","))
            let disabled = Set(["get_goal", "create_goal", "update_goal", "curr_time", "sleep", "exec", "wait"])
            XCTAssertTrue(Set(tools.compactMap { $0["name"].string }).isDisjoint(with: disabled))
            let images = wire["body"]["input"].array.flatMap { $0["content"].array }
                .filter { $0["type"].string == "input_image" }.compactMap { $0["image_url"].string }
            XCTAssertEqual(images.count, 1)
            XCTAssertTrue(images.first?.hasPrefix("data:image/") == true)
            XCTAssertTrue(images.first?.contains(";base64,") == true)
        } else {
            XCTAssertTrue(wire["body"]["input"].array.contains { $0["role"].string == "developer" })
        }
        XCTAssertEqual(wire["body"]["reasoning"]["effort"], .null)
        XCTAssertEqual(wire["body"]["reasoning"]["summary"], .null)
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("request-2.json"), encoding: .utf8).contains("function_call_output"))
        if provider == .groq {
            XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("request-2.json"), encoding: .utf8).contains("TOOL_RESULT_MARKER"))
        }
        var second = apiFixture(reasoning: "minimal"); var next = second.connection
        next.provider = provider
        next.baseURL = c.baseURL
        second = .init(connection: next, secrets: .init(apiKey: "other-fixture-key", headers: ["X-Fixture": "other-header"]), model: second.model)
        settings.select(APIConnection.selection(next.id, model: second.model.id)); settings.apiSnapshot = second; settings.effort = .minimal
        let resumed = CodexClient(settings: settings, tools: productionTools, diagnostics: nil)
        do {
            let result = try await resumed.run(prompt: "SECOND_CONTEXT_MARKER", threadID: initial.1) { _ in }
            XCTAssertEqual(result.1, initial.1)
        } catch { await resumed.close(); throw error }
        let stored = try await resumed.readHistory(threadID: initial.1)
        XCTAssertTrue(stored.contains { $0.text == "FIRST_CONTEXT_MARKER" })
        XCTAssertTrue(stored.contains { $0.text == "SECOND_CONTEXT_MARKER" })
        await resumed.close()
        let nextWire = try captured(3)
        XCTAssertEqual(nextWire["headers"]["authorization"].string, "Bearer other-fixture-key")
        XCTAssertEqual(nextWire["body"]["reasoning"]["effort"].string, "minimal")
        let context = try String(contentsOf: root.appendingPathComponent("request-3.json"), encoding: .utf8)
        XCTAssertTrue(context.contains("FIRST_CONTEXT_MARKER")); XCTAssertTrue(context.contains("SECOND_CONTEXT_MARKER"))
        XCTAssertTrue(context.contains("Fixture answer 2"))
        var plain = next; plain.id = UUID(); plain.authentication = .none; plain.headerNames = []
        let defaultModel = second.model
        plain.models = [defaultModel]
        settings.select(APIConnection.selection(plain.id, model: defaultModel.id))
        settings.apiSnapshot = .init(connection: plain, secrets: .init(), model: defaultModel)
        settings.apiThinking = .providerDefault
        let unauthenticated = CodexClient(settings: settings, tools: productionTools, diagnostics: nil)
        do {
            let result = try await unauthenticated.run(prompt: "NO_AUTH_CONTEXT_MARKER", threadID: initial.1) { _ in }
            XCTAssertEqual(result.1, initial.1)
        } catch { await unauthenticated.close(); throw error }
        await unauthenticated.close()
        XCTAssertEqual(try captured(4)["headers"]["authorization"], .null)
        XCTAssertEqual(try captured(4)["body"]["reasoning"]["effort"], .null)
        XCTAssertEqual(try captured(4)["body"]["reasoning"]["summary"], .null)
        settings.select(APIConnection.selection(next.id, model: second.model.id)); settings.effort = .minimal
        next.baseURL = c.baseURL + "/error"
        settings.apiSnapshot = .init(connection: next, secrets: second.secrets, model: second.model)
        let rejected = CodexClient(settings: settings, tools: productionTools, diagnostics: nil)
        do { _ = try await rejected.run(prompt: "REJECT_CONTEXT_MARKER", threadID: initial.1) { _ in }; XCTFail("Context rejection must stay visible") }
        catch {
            let message = try XCTUnwrap(error as? CodexAgentError).userMessage
            XCTAssertTrue(message.contains("Fixture context rejected"))
            XCTAssertFalse(message.contains("other-fixture-key")); XCTAssertFalse(message.contains("other-header"))
        }
        await rejected.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("request-6.json").path), "No fallback or replay after rejection")
        next.baseURL = c.baseURL + "/cancel"
        settings.apiSnapshot = .init(connection: next, secrets: second.secrets, model: second.model)
        let cancelled = CodexClient(settings: settings, tools: productionTools, diagnostics: nil)
        let run = Task { try await cancelled.run(prompt: "CANCEL_CONTEXT_MARKER", threadID: initial.1) { _ in } }
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("request-6.json").path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        run.cancel()
        do { _ = try await run.value; XCTFail("Cancellation must not succeed") } catch { }
        await cancelled.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("request-7.json").path), "Cancellation must not replay")
        if provider == .groq {
            next.baseURL = c.baseURL + "/redirect"
            settings.apiSnapshot = .init(connection: next, secrets: second.secrets, model: second.model)
            let redirected = CodexClient(settings: settings, tools: productionTools, diagnostics: nil)
            do { _ = try await redirected.run(prompt: "REDIRECT_CONTEXT_MARKER", threadID: initial.1) { _ in }; XCTFail("Redirect must be rejected") }
            catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("redirected") == true) }
            await redirected.close()
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("redirect-followed").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("request-8.json").path))
        }
    }
}
