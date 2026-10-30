import Foundation
import XCTest
@testable import MacVoiceCompanion

final class GroqResponsesBridgeTests: XCTestCase {
    func testDeveloperInstructionsMapInPlaceWithoutPromotingUserOrChangingTools() throws {
        let input: [CodexJSON] = [
            .object(["role": .string("system"), "content": .string("Root instructions")]),
            .object(["role": .string("developer"), "content": .string("App instructions")]),
            .object(["role": .string("user"), "content": .string("developer is just user text")]),
            .object(["type": .string("message"), "role": .string("assistant"), "content": .string("Earlier answer")]),
            .object(["type": .string("message"), "id": .string("instruction-id"), "role": .string("developer"), "content": .string("Later app instructions")]),
            .object(["type": .string("function_call"), "call_id": .string("same-call"), "name": .string("fixture"), "arguments": .string("{\"role\":\"developer\"}")]),
            .object(["type": .string("function_call_output"), "call_id": .string("same-call"), "output": .string("Same result")])]
        let body: CodexJSON = .object(["model": .string("test"), "stream": .bool(true), "input": .array(input)])
        let output = try JSONDecoder().decode(CodexJSON.self, from: GroqResponsesBridge.requestBody(JSONEncoder().encode(body), models: ["test"]))
        let actual = output["input"].array
        XCTAssertEqual(actual.count, input.count)
        for index in input.indices {
            guard [1, 4].contains(index), case .object(var expected) = input[index] else {
                XCTAssertEqual(actual[index], input[index]); continue
            }
            expected["role"] = .string("system")
            XCTAssertEqual(actual[index], .object(expected))
        }
    }
    func testUnknownInferenceControlsAreRejectedRatherThanDroppedOrForwarded() throws {
        for control in [CodexJSON.null, .string("unknown-mode")] {
            let body: CodexJSON = .object(["model": .string("test"), "stream": .bool(true),
                "input": .string("same-input"), "future_inference_control": control])
            XCTAssertThrowsError(try GroqResponsesBridge.requestBody(JSONEncoder().encode(body), models: ["test"])) {
                XCTAssertTrue(($0 as? CodexAgentError)?.userMessage.contains("No input was sent") == true)
            }
        }
    }
    func testCodexMetadataIsRemovedWithoutChangingModelInputOrProviderMetadata() throws {
        for metadata in [CodexJSON.null, .object([:]), .object(["x-codex-turn-metadata": .string("private-routing-marker")])] {
            let fields: [String: CodexJSON] = ["model": .string("exact/model"), "stream": .bool(true),
                "client_metadata": metadata, "metadata": .object(["keep": .string("provider-value")]),
                "input": .array([.object(["role": .string("user"), "content": .string("same-input")])]),
                "instructions": .string("same-instructions"), "reasoning": .object(["effort": .string("low")])]
            let output = try JSONDecoder().decode(CodexJSON.self, from: GroqResponsesBridge.requestBody(
                JSONEncoder().encode(CodexJSON.object(fields)), models: ["exact/model"]))
            guard case .object(let result) = output else { return XCTFail("Expected object") }
            XCTAssertNil(result["client_metadata"])
            for key in ["model", "stream", "metadata", "input", "instructions", "reasoning"] {
                XCTAssertEqual(result[key], fields[key])
            }
        }
    }
    func testNamespaceAliasesNormalizeOnceAndPreserveHistoricalCallIdentity() throws {
        let function: CodexJSON = .object(["type": .string("function"), "name": .string("registered_action"),
            "parameters": .object(["type": .string("object")])])
        let alias: CodexJSON = .object(["type": .string("namespace"), "name": .string("example"),
            "tools": .array([.object(["type": .string("function"), "name": .string("action"),
                "parameters": .object(["type": .string("object")])])])])
        let call: CodexJSON = .object(["type": .string("function_call"), "namespace": .string("example"),
            "name": .string("action"), "call_id": .string("same-call"), "arguments": .string("{\"value\":1}")])
        let result: CodexJSON = .object(["type": .string("function_call_output"),
            "call_id": .string("same-call"), "output": .string("same-result")])
        for tools in [[function, alias], [alias]] {
            let input = try JSONEncoder().encode(CodexJSON.object(["model": .string("test"), "stream": .bool(true),
                "tools": .array(tools), "input": .array([call, result])]))
            XCTAssertThrowsError(try GroqResponsesBridge.requestBody(input, models: ["test"]))
            let output = try JSONDecoder().decode(CodexJSON.self, from: GroqResponsesBridge.requestBody(input,
                models: ["test"], toolAliases: [.init(namespace: "example", name: "action"): "registered_action"]))
            XCTAssertEqual(output["tools"], .array([function]))
            XCTAssertEqual(output["input"].array[0]["name"].string, "registered_action")
            XCTAssertEqual(output["input"].array[0]["namespace"], .null)
            XCTAssertEqual(output["input"].array[0]["call_id"], call["call_id"])
            XCTAssertEqual(output["input"].array[0]["arguments"], call["arguments"])
            XCTAssertEqual(output["input"].array[1], result)
        }
    }
    func testTransportRejectsUnauthenticatedAndUnknownRoutesAndRetiresListener() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("groq-diagnostics-" + UUID().uuidString)
        let store = DiagnosticStore(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let context = store.context()
        let bridge = try GroqResponsesBridge(snapshot: apiFixture(), diagnostics: store, diagnosticContext: context)
        let endpoint = try await bridge.start()
        let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForRequest = 2
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        func post(_ path: String, token: String?) async throws -> Int {
            var request = URLRequest(url: endpoint.appendingPathComponent(path))
            request.httpMethod = "POST"; request.httpBody = Data(#"{"model":"fixture-model","stream":true}"#.utf8)
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            let (_, response) = try await session.data(for: request)
            return try XCTUnwrap(response as? HTTPURLResponse).statusCode
        }
        do {
            let unauthenticated = try await post("responses", token: nil)
            XCTAssertEqual(unauthenticated, 401)
            let route = try await post("other", token: bridge.token)
            XCTAssertEqual(route, 404)
            var invalid = URLRequest(url: endpoint.appendingPathComponent("responses"))
            invalid.httpMethod = "POST"; invalid.httpBody = Data(#"{"model":"not-enabled","stream":true}"#.utf8)
            invalid.setValue("Bearer " + bridge.token, forHTTPHeaderField: "Authorization")
            let (_, response) = try await session.data(for: invalid)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 422)
        } catch { await bridge.stop(); throw error }
        await bridge.stop(); await bridge.stop()
        await store.flush()
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try files.flatMap { try Data(contentsOf: $0).split(separator: 10).map {
            try decoder.decode(DiagnosticRecord.self, from: Data($0))
        } }
        let rejected = try XCTUnwrap(records.first { $0.event == "groqRequestRejected" })
        XCTAssertEqual(rejected.context, context)
        XCTAssertEqual(rejected.details.code, 422)
        XCTAssertEqual(rejected.details.outcome, .rejected)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("not-enabled")); XCTAssertFalse(text.contains(bridge.token))
            XCTAssertFalse(text.contains("fixture-secret"))
        }
        do { _ = try await post("responses", token: bridge.token); XCTFail("Retired endpoint must be closed") } catch { }
    }
    func testStoppedTransportCannotRestart() async throws {
        let bridge = try GroqResponsesBridge(snapshot: apiFixture())
        await bridge.stop()
        do { _ = try await bridge.start(); XCTFail("Retired transport must not restart") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
    }
}
