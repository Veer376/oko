import Foundation
import Security
import XCTest
@testable import MacVoiceCompanion

/// Explicit opt-in: uses the selected Groq connection and consumes provider quota.
/// Run in a normally signed app host. No credential export, real tool effects or chat replay.
final class GroqLiveTests: XCTestCase {
    private func snapshot() throws -> APIConnectionSnapshot {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LIVE_GROQ_TEST"] == "1" else {
            throw XCTSkip("Opt in to signed live Groq verification; consumes provider quota")
        }
        struct Registry: Decodable { let connections: [APIConnection] }
        let root = CodexRuntimeSettings.standard.home.deletingLastPathComponent()
        let registry = try JSONDecoder().decode(Registry.self, from: Data(contentsOf: root.appendingPathComponent("APIConnections/connections.json")))
        let selection = try XCTUnwrap(UserDefaults.standard.string(forKey: "Codex.localModel").flatMap(APIConnection.parseSelection))
        let connection = try XCTUnwrap(registry.connections.first { $0.id == selection.0 && $0.providerKind == .groq })
        let model = try XCTUnwrap(connection.models.first { $0.id == selection.1 })
        // Refuse rather than prompt or change an ACL if this test host is not already trusted.
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.macvoicecompanion.api-connections", kSecAttrAccount as String: connection.id.uuidString,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        guard status == errSecSuccess, let data = value as? Data else {
            throw NSError(domain: "LiveGroqKeychain", code: Int(status))
        }
        let snapshot = APIConnectionSnapshot(connection: connection,
            secrets: try JSONDecoder().decode(APIConnectionSecrets.self, from: data), model: model)
        try snapshot.validate()
        return snapshot
    }

    func testLiveSystemDeveloperAndUserRoles() async throws {
        let snapshot = try snapshot()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration); defer { session.invalidateAndCancel() }
        for role in ["user", "system", "developer", "instructions", "late-developer"] {
            var input: [CodexJSON] = [.object(["role": .string(role), "content": .string("Answer with OK only.")])]
            if role != "user" { input.append(.object(["role": .string("user"), "content": .string("Test.")])) }
            var fields: [String: CodexJSON] = ["model": .string(snapshot.model.id), "stream": .bool(true),
                "max_output_tokens": .integer(32), "input": .array(input)]
            if role == "instructions" {
                fields["instructions"] = .string("Answer with OK only.")
                fields["input"] = .array([.object(["role": .string("user"), "content": .string("Test.")])])
            } else if role == "late-developer" {
                fields["input"] = .array([.object(["role": .string("user"), "content": .string("Hello")]),
                    .object(["role": .string("assistant"), "content": .string("Hello")]),
                    .object(["role": .string("developer"), "content": .string("Answer with OK only.")]),
                    .object(["role": .string("user"), "content": .string("Test.")])])
            }
            let body: CodexJSON = .object(fields)
            var request = URLRequest(url: URL(string: snapshot.connection.baseURL + "/responses")!)
            request.httpMethod = "POST"
            request.httpBody = try GroqResponsesBridge.requestBody(JSONEncoder().encode(body), models: [snapshot.model.id])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer " + snapshot.secrets.apiKey, forHTTPHeaderField: "Authorization")
            for (name, value) in snapshot.secrets.headers { request.setValue(value, forHTTPHeaderField: name) }
            let (data, response) = try await session.data(for: request, delegate: APIHTTPRedirectPolicy())
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            print("Groq live role \(role): HTTP \(http.statusCode)")
            XCTAssertEqual(http.statusCode, 200, snapshot.redactor.redact(String(decoding: data.prefix(1024), as: UTF8.self)))
            if http.statusCode == 200 { XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("response.completed")) }
        }
    }

    func testLiveProductionToolRoundTripAndSameThreadResumption() async throws {
        let snapshot = try snapshot()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("GroqLive-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var settings = CodexRuntimeSettings.standard
        settings.home = root.appendingPathComponent("codex"); settings.scratch = root.appendingPathComponent("scratch")
        settings.executionSandbox = .readOnly
        settings.select(APIConnection.selection(snapshot.connection.id, model: snapshot.model.id)); settings.apiSnapshot = snapshot
        let calls = LiveGroqCalls()
        let tool = CodexDynamicTool(name: "companion_probe", description: "Return a synthetic verification token. No external effects.",
            inputSchema: .object(["type": .string("object"), "properties": .object(["token": .object(["type": .string("string")])]),
                "required": .array([.string("token")]), "additionalProperties": .bool(false)])) { arguments in
                await calls.record(arguments["token"].string)
                return .array([.object(["type": .string("inputText"), "text": .string("PROBE_ACK_ALPINE")])])
            }
        let computer = ComputerUseBridge(configuration: .init(executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: [], environment: [:]))
        let computerTools = computer.tools.map { tool in
            CodexDynamicTool(name: tool.name, legacyNames: tool.legacyNames, directAlias: tool.directAlias,
                legacyDirectAliases: tool.legacyDirectAliases, description: tool.description, inputSchema: tool.inputSchema) { _ in
                throw CodexAgentError.turnFailed("Live verification must not execute computer actions.")
            }
        }
        let tools = [tool] + computerTools
        let client = CodexClient(settings: settings, tools: tools)
        let first: (String, String)
        do {
            first = try await client.run(prompt: "Synthetic compatibility test. Remember ALPINE. Call only companion_probe once with token ALPINE, then reply with its returned token only. Do not use any other tool.",
                threadID: nil, diagnosticContext: .init(launchID: UUID(), submissionID: UUID())) { _ in }
        } catch { await client.close(); throw error }
        await client.close()
        XCTAssertTrue(first.0.contains("PROBE_ACK_ALPINE"))
        let recorded = await calls.tokens
        XCTAssertEqual(recorded, ["ALPINE"])
        let resumed = CodexClient(settings: settings, tools: tools)
        do {
            let next = try await resumed.run(prompt: "Without tools, reply only with the remembered word from the previous request.", threadID: first.1) { _ in }
            XCTAssertEqual(next.1, first.1)
            XCTAssertTrue(next.0.contains("ALPINE"))
            let history = try await resumed.readHistory(threadID: first.1)
            XCTAssertTrue(history.contains { $0.text.contains("Synthetic compatibility test") })
            print("Groq live production tool round trip and same-thread resumption passed")
        } catch { await resumed.close(); throw error }
        await resumed.close()
    }
}

private actor LiveGroqCalls {
    var tokens: [String] = []
    func record(_ token: String?) { tokens.append(token ?? "missing") }
}
