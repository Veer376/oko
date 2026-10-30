import Foundation
import XCTest
@testable import MacVoiceCompanion

func apiFixture(reasoning: String? = nil) -> APIConnectionSnapshot {
    let model = APIModel(id: "fixture-model", enabled: true, reasoningLevels: reasoning.map { [$0] } ?? [], defaultReasoning: reasoning)
    let c = APIConnection(name: "Fixture API", baseURL: "http://127.0.0.1:18877/v1", headerNames: ["X-Fixture"], models: [model])
    return .init(connection: c, secrets: .init(apiKey: "fixture-secret", headers: ["X-Fixture": "fixture-header-secret"]), model: model)
}
final class MemoryAPISecrets: APISecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UUID: APIConnectionSecrets] = [:]
    var fail = false
    var writesRemaining: Int?
    func read(_ id: UUID) throws -> APIConnectionSecrets { lock.lock(); defer { lock.unlock() }; if fail { throw APIConnectionError.secretStore }; return values[id] ?? .init() }
    func write(_ value: APIConnectionSecrets, id: UUID) throws { lock.lock(); defer { lock.unlock() }; if fail || writesRemaining == 0 { throw APIConnectionError.secretStore }; if let remaining = writesRemaining { writesRemaining = remaining - 1 }; values[id] = value }
    func remove(_ id: UUID) throws { lock.lock(); defer { lock.unlock() }; if fail { throw APIConnectionError.secretStore }; values[id] = nil }
}
private final class APIFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.lastPathComponent == "slow" {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) { self.respond() }
        } else { respond() }
    }
    private func respond() {
        let path = request.url!.lastPathComponent
        let status = path == "unauthorized" ? 401 : 200
        let text: String
        switch path {
        case "invalid": text = "{}"
        case "empty": text = #"{"data":[]}"#
        default: text = #"{"data":[{"id":"one"},{"id":"one"},{"id":"two"}]}"#
        }
        if path == "plain", request.value(forHTTPHeaderField: "Authorization") != nil {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired)); return
        }
        if path == "models" {
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-secret",
                  request.value(forHTTPHeaderField: "X-Fixture") == "fixture-header-secret" else {
                client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired)); return
            }
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class APIConnectionTests: XCTestCase {
    @MainActor func testProviderPresetsAndLegacyRegistryCompatibility() throws {
        let f = apiFixture()
        XCTAssertEqual(f.connection.providerKind, .custom)
        XCTAssertEqual(APIProvider.openAI.baseURL, "https://api.openai.com/v1")
        XCTAssertEqual(APIProvider.groq.baseURL, "https://api.groq.com/openai/v1")
        XCTAssertEqual(APIProvider.allCases.map(\.title), ["OpenAI", "Groq", "Custom"])
        var value = f.connection; value.provider = .groq; value.name = "Work"
        XCTAssertEqual(value.sourceLabel, "Groq · Work")
        let roundtrip = try JSONDecoder().decode(APIConnection.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(roundtrip, value)
        let legacy = try JSONDecoder().decode(APIConnection.self, from: JSONEncoder().encode(f.connection))
        XCTAssertEqual(legacy.providerKind, .custom); XCTAssertEqual(legacy.sourceLabel, f.connection.name)
        let id = value.id
        XCTAssertTrue(value.selectProvider(.openAI))
        XCTAssertEqual(value.id, id); XCTAssertEqual(value.baseURL, APIProvider.openAI.baseURL)
        XCTAssertTrue(value.models.isEmpty); XCTAssertTrue(value.headerNames.isEmpty)
        XCTAssertFalse(value.selectProvider(.openAI))
    }

    func testGroqNormalizationPreservesContentToolsAndReasoning() throws {
        let body = CodexJSON.object(["model": .string("exact/id"), "stream": .bool(true),
            "input": .array([.object(["role": .string("user"), "content": .string("Same input")]),
                .object(["type": .string("function_call_output"), "call_id": .string("call"), "output": .string("Result")])]),
            "tools": .array([.object(["type": .string("function"), "name": .string("fixture")])]),
            "reasoning": .object(["effort": .string("low")]), "store": .bool(false), "include": .array([.string("reasoning.encrypted_content")]),
            "prompt_cache_key": .string("private-cache-id"), "truncation": .string("disabled")])
        let result = try JSONDecoder().decode(CodexJSON.self, from: GroqResponsesBridge.requestBody(JSONEncoder().encode(body), models: ["exact/id"]))
        XCTAssertEqual(result["input"], body["input"]); XCTAssertEqual(result["tools"], body["tools"])
        XCTAssertEqual(result["reasoning"], body["reasoning"]); XCTAssertEqual(result["model"], body["model"])
        XCTAssertEqual(result["include"], .null); XCTAssertEqual(result["store"], .null); XCTAssertEqual(result["prompt_cache_key"], .null)
        for (key, value) in [("previous_response_id", CodexJSON.string("response")), ("prompt", .object(["id": .string("hidden-input")])), ("truncation", .string("auto"))] {
            guard case .object(var fields) = body else { return XCTFail("Invalid fixture") }; fields[key] = value
            XCTAssertThrowsError(try GroqResponsesBridge.requestBody(JSONEncoder().encode(CodexJSON.object(fields)), models: ["exact/id"]))
        }
    }

    func testEndpointPathHeadersAndModelValidation() throws {
        let fixture = apiFixture(); try fixture.validate()
        for endpoint in ["https://api.example/v1", "http://localhost:123/v1", "http://127.0.0.2:123/v1", "http://LOCALHOST:123/v1", "http://[::1]:123/v1"] {
            var c = fixture.connection; c.baseURL = endpoint; XCTAssertNoThrow(try c.validate())
        }
        for endpoint in ["ftp://api.example/v1", "https://a:b@api.example/v1", "https://api.example/v1?key=x", "https://api.example/v1#x", "http://api.example/v1"] {
            var c = fixture.connection; c.baseURL = endpoint; XCTAssertThrowsError(try c.validate())
        }
        var c = fixture.connection; c.baseURL = "http://api.example/v1"; c.allowInsecureHTTP = true; try c.validate()
        for path in ["https://evil.example/models", "//evil.example/models", "../models", "%2e%2e/models", "models?key=a", "/models", "%zz"] {
            c = fixture.connection; c.discoveryPath = path; XCTAssertThrowsError(try c.validate(), path)
        }
        for headers in [["Host"], ["Authorization"], ["X-A", "x-a"], ["X-Bad\nValue"]] {
            c = fixture.connection; c.headerNames = headers; XCTAssertThrowsError(try c.validate())
        }
        c = fixture.connection; c.models.append(c.models[0]); XCTAssertThrowsError(try c.validate())
    }
    func testSelectionIdentityUsesConnectionIDAndExactModelID() {
        let a = UUID(), b = UUID(), model = "vendor/model:variant"
        XCTAssertNotEqual(APIConnection.selection(a, model: model), APIConnection.selection(b, model: model))
        let parsed = APIConnection.parseSelection(APIConnection.selection(a, model: model))
        XCTAssertEqual(parsed?.0, a); XCTAssertEqual(parsed?.1, model)
    }
    func testDiscoveryAuthenticationDeduplicationAndFailureStates() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [APIFixtureProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        var c = apiFixture().connection
        let ids = try await APIConnectionStore.discover(c, credentials: apiFixture().secrets, session: session)
        XCTAssertEqual(ids, ["one", "two"])
        c.authentication = .none; c.headerNames = []; c.discoveryPath = "plain"
        let plain = try await APIConnectionStore.discover(c, credentials: .init(), session: session)
        XCTAssertEqual(plain, ["one", "two"])
        c.discoveryPath = "empty"
        let empty = try await APIConnectionStore.discover(c, credentials: .init(), session: session)
        XCTAssertTrue(empty.isEmpty)
        for (path, expected) in [("invalid", APIConnectionError.invalidResponse), ("unauthorized", .authentication)] {
            c.discoveryPath = path
            do { _ = try await APIConnectionStore.discover(c, credentials: .init(), session: session); XCTFail("Expected error") }
            catch { XCTAssertEqual(error as? APIConnectionError, expected) }
        }
    }
    @MainActor func testRegistrySecretsSnapshotsDisabledDeletionAndReload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("connections.json"), secrets = MemoryAPISecrets()
        let store = APIConnectionStore(url: url, secrets: secrets)
        let f = apiFixture(), selection = APIConnection.selection(f.connection.id, model: f.model.id)
        try store.save(f.connection, credentials: f.secrets)
        let bytes = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(bytes.contains("fixture-secret")); XCTAssertFalse(bytes.contains("fixture-header-secret"))
        let snapshot = try store.snapshot(selection: selection)
        let restored = APIConnectionStore(url: url, secrets: secrets)
        XCTAssertEqual(restored.connections, store.connections)
        var changed = store.connections[0]; changed.name = "Renamed"; changed.enabled = false
        try store.save(changed, credentials: f.secrets)
        XCTAssertThrowsError(try store.snapshot(selection: selection))
        XCTAssertTrue(snapshot.connection.enabled, "Accepted runtime snapshots cannot change under an active turn")
        try store.delete(changed.id)
        XCTAssertTrue(store.connections.isEmpty)
        XCTAssertEqual(try secrets.read(changed.id), .init())
    }
    @MainActor func testCredentialAndRegistryFailuresPreserveSettings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = MemoryAPISecrets(), f = apiFixture()
        let store = APIConnectionStore(url: root.appendingPathComponent("connections.json"), secrets: secrets)
        secrets.fail = true
        XCTAssertThrowsError(try store.save(f.connection, credentials: f.secrets)); XCTAssertTrue(store.connections.isEmpty)
        secrets.fail = false
        try store.save(f.connection, credentials: f.secrets)
        let original = store.connections
        secrets.fail = true; XCTAssertThrowsError(try store.delete(f.connection.id)); XCTAssertEqual(store.connections, original)
        secrets.fail = false
        let badStore = APIConnectionStore(url: URL(fileURLWithPath: "/dev/null/connections.json"), secrets: secrets)
        var changed = f.secrets; changed.apiKey = "new-secret"
        XCTAssertThrowsError(try badStore.save(f.connection, credentials: changed))
        XCTAssertEqual(try secrets.read(f.connection.id), f.secrets)
    }
    @MainActor func testRollbackFailureIsExplicitAndCorruptRegistryIsNotReplaced() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let secrets = MemoryAPISecrets(), f = apiFixture()
        secrets.writesRemaining = 1
        let failed = APIConnectionStore(url: URL(fileURLWithPath: "/dev/null/connections.json"), secrets: secrets)
        XCTAssertThrowsError(try failed.save(f.connection, credentials: f.secrets)) { XCTAssertEqual($0 as? APIConnectionError, .recoveryRequired) }
        XCTAssertTrue(failed.error?.contains("credentials could not be restored") == true)
        let url = root.appendingPathComponent("connections.json"), data = Data("{invalid registry}".utf8)
        try data.write(to: url)
        let corrupt = APIConnectionStore(url: url, secrets: MemoryAPISecrets())
        XCTAssertNotNil(corrupt.error)
        XCTAssertThrowsError(try corrupt.save(f.connection, credentials: f.secrets))
        XCTAssertThrowsError(try corrupt.delete(f.connection.id))
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    @MainActor func testRefreshCannotPublishAfterEditDeletionOrCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [APIFixtureProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        let store = APIConnectionStore(url: root.appendingPathComponent("connections.json"), secrets: MemoryAPISecrets())
        var c = apiFixture().connection; c.discoveryPath = "slow"
        for action in ["edit", "delete", "cancel"] {
            try store.save(c, credentials: apiFixture().secrets)
            let refresh = Task { await store.refresh(c.id, importModels: true, session: session) }
            while !store.loading.contains(c.id) { await Task.yield() }
            if action == "delete" { try store.delete(c.id) }
            else if action == "edit" { var changed = c; changed.name = "Edited during refresh"; try store.save(changed, credentials: apiFixture().secrets) }
            else { refresh.cancel() }
            await refresh.value
            XCTAssertFalse(store.loading.contains(c.id))
            XCTAssertFalse(store.connections.flatMap(\.models).contains { $0.id == "one" })
            if action == "edit" { XCTAssertEqual(store.connections[0].name, "Edited during refresh") }
            if action == "delete" { XCTAssertTrue(store.connections.isEmpty) }
        }
    }

    func testSnapshotCatalogAndArgumentsNeverContainSecrets() throws {
        let f = apiFixture(); var settings = CodexRuntimeSettings.standard
        settings.select(APIConnection.selection(f.connection.id, model: f.model.id)); settings.apiSnapshot = f
        let text = settings.launchArguments.joined(separator: " ")
        XCTAssertFalse(text.contains(f.secrets.apiKey)); XCTAssertFalse(text.contains("fixture-header-secret"))
        XCTAssertEqual(settings.environment["COMPANION_API_KEY"], f.secrets.apiKey)
        XCTAssertFalse(text.contains("model_reasoning_effort="))
        let catalog = String(decoding: try JSONEncoder().encode(CodexJSON.object(f.model.catalogEntry)), as: UTF8.self)
        XCTAssertFalse(catalog.contains("secret")); XCTAssertEqual(f.model.catalogEntry["input_modalities"], .array([.string("text")]))
    }
}
