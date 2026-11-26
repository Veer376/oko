import Foundation
import Synchronization
import XCTest
@testable import Oko

final class ModelProviderTests: XCTestCase {
    private func stubConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProviderStubProtocol.self]
        return config
    }

    func testCLIProxyProviderFiltersToCuratedGeminiModelsAndDisablesSocket() async throws {
        let baseURL = URL(string: "http://proxy-test-\(UUID().uuidString).local:18878")!
        let modelsURL = baseURL.appendingPathComponent("v1/models")
        let catalogJSON = Data("""
        {
          "object": "list",
          "data": [
            {"id": "gpt-6-luna", "owned_by": "openai"},
            {"id": "claude-opus-4-6-thinking", "owned_by": "antigravity"},
            {"id": "gemini-3.1-flash-image", "owned_by": "antigravity"},
            {"id": "gemini-4-hydrogen-xhigh", "owned_by": "antigravity"}
          ]
        }
        """.utf8)
        ProviderStubProtocol.enqueue(url: modelsURL, reply: .init(status: 200, body: catalogJSON))

        let provider = CLIProxyProvider(baseURL: baseURL, configuration: stubConfiguration())
        let models = try await provider.models(refresh: true)
        XCTAssertEqual(models.map(\.id), ["gemini-4-hydrogen-xhigh"])
        XCTAssertEqual(models.map(\.name), ["Gemini 4 Hydrogen"])
        XCTAssertEqual(models[0].defaultEffort, .low)
        XCTAssertEqual(models[0].efforts, [.minimal, .low, .medium, .high, .xhigh])
        XCTAssertEqual(models[0].inputModalities, ["text", "image"])

        let mediumSelection = try await provider.modelSelection(model: "gemini-4-hydrogen-xhigh", effort: "medium")
        XCTAssertEqual(mediumSelection, .init(slug: "gemini-4-hydrogen-xhigh", name: "Gemini 4 Hydrogen", effort: "medium"))
        let minimalSelection = try await provider.modelSelection(model: "gemini-4-hydrogen-xhigh", effort: "minimal")
        XCTAssertEqual(minimalSelection, .init(slug: "gemini-4-hydrogen-xhigh", name: "Gemini 4 Hydrogen", effort: "minimal"))
        let defaultSelection = try await provider.modelSelection(model: "gemini-4-hydrogen-xhigh", effort: nil)
        XCTAssertEqual(defaultSelection, .init(slug: "gemini-4-hydrogen-xhigh", name: "Gemini 4 Hydrogen", effort: "low"))
        let fallbackSelection = try await provider.modelSelection(model: "gemini-4-hydrogen-xhigh", effort: "unsupported")
        XCTAssertEqual(fallbackSelection, .init(slug: "gemini-4-hydrogen-xhigh", name: "Gemini 4 Hydrogen", effort: "low"))

        let auth = try await provider.authorizer.authorization()
        XCTAssertEqual(auth.endpoint, baseURL.appendingPathComponent("v1/responses"))
        XCTAssertFalse(auth.supportsSocket)
        XCTAssertTrue(provider.owns(modelID: "gemini-4-hydrogen-xhigh"))
        XCTAssertFalse(provider.owns(modelID: "gpt-6-luna"))
    }

    func testCLIProxyProviderReturnsNilEffortWhenModelDeclaresNoEfforts() async throws {
        let baseURL = URL(string: "http://proxy-test-default-\(UUID().uuidString).local:18878")!
        let modelsURL = baseURL.appendingPathComponent("v1/models")
        ProviderStubProtocol.enqueue(url: modelsURL, reply: .init(status: 200, body: Data("""
        {"data":[{"id":"gemini-default-only"}]}
        """.utf8)))

        let provider = CLIProxyProvider(
            baseURL: baseURL,
            curatedModels: [.init(id: "gemini-default-only", name: "Gemini Default")],
            configuration: stubConfiguration()
        )
        let selection = try await provider.modelSelection(model: "gemini-default-only", effort: "high")
        XCTAssertEqual(selection, .init(slug: "gemini-default-only", name: "Gemini Default", effort: nil))
    }

    func testCLIProxyProviderClearsCacheWhenRefreshFails() async throws {
        let baseURL = URL(string: "http://proxy-fail-\(UUID().uuidString).local:18878")!
        let modelsURL = baseURL.appendingPathComponent("v1/models")
        ProviderStubProtocol.enqueue(url: modelsURL, reply: .init(status: 200, body: Data("""
        {"data":[{"id":"gemini-4-hydrogen-xhigh"}]}
        """.utf8)))

        let provider = CLIProxyProvider(baseURL: baseURL, configuration: stubConfiguration())
        let initial = try await provider.models(refresh: false)
        XCTAssertEqual(initial.count, 1)

        ProviderStubProtocol.enqueue(url: modelsURL, reply: .init(networkError: .cannotConnectToHost))
        do {
            _ = try await provider.models(refresh: true)
            XCTFail("Expected offline proxy error")
        } catch {}

        ProviderStubProtocol.enqueue(url: modelsURL, reply: .init(networkError: .cannotConnectToHost))
        do {
            _ = try await provider.models(refresh: false)
            XCTFail("Stale cached models should not survive a failed refresh")
        } catch {}
    }

    func testRegistryRoutesByModelOwnershipAndIsolatesProviderFailures() async throws {
        let primaryModel = try AgentModel(id: "gpt-6-luna", name: "GPT-6 Luna", defaultEffort: .low, efforts: [.low], inputModalities: ["text"])
        let geminiModel = try AgentModel(id: "gemini-4-hydrogen-xhigh", name: "Gemini 4 Hydrogen", defaultEffort: .low, efforts: [.minimal, .low, .medium, .high, .xhigh], inputModalities: ["text", "image"])

        let primary = StubProvider(
            id: "primary",
            endpoint: URL(string: "https://primary.invalid/v1/responses")!,
            supportsSocket: true,
            prefix: "gpt-",
            modelsResult: .failure(ChatGPTAuthError.signInRequired)
        )
        let secondary = StubProvider(
            id: "secondary",
            endpoint: URL(string: "http://127.0.0.1:18878/v1/responses")!,
            supportsSocket: false,
            prefix: "gemini-",
            modelsResult: .success([geminiModel])
        )

        let registry = ModelProviderRegistry(providers: [primary, secondary], initialModelID: "gpt-6-luna")
        let discovered = try await registry.models(refresh: true)
        XCTAssertEqual(discovered, [geminiModel])

        registry.select(modelID: "gemini-4-hydrogen-xhigh")
        let secondaryAuth = try await registry.authorization()
        XCTAssertEqual(secondaryAuth.endpoint.absoluteString, "http://127.0.0.1:18878/v1/responses")
        XCTAssertFalse(secondaryAuth.supportsSocket)

        // When primary signs in, both providers merge cleanly and route independently.
        await primary.setModels(.success([primaryModel]))
        let merged = try await registry.models(refresh: true)
        XCTAssertEqual(merged, [primaryModel, geminiModel])

        registry.select(modelID: "gpt-6-luna")
        let primaryAuth = try await registry.authorization()
        XCTAssertEqual(primaryAuth.endpoint.absoluteString, "https://primary.invalid/v1/responses")
        XCTAssertTrue(primaryAuth.supportsSocket)

        let primarySelection = try await registry.modelSelection(model: "gpt-6-luna", effort: "low")
        XCTAssertEqual(primarySelection, .init(slug: "gpt-6-luna", name: "GPT-6 Luna", effort: "low", providerID: "primary"))

        let geminiSelection = try await registry.modelSelection(model: "gemini-4-hydrogen-xhigh", effort: "medium")
        XCTAssertEqual(geminiSelection, .init(slug: "gemini-4-hydrogen-xhigh", name: "Gemini 4 Hydrogen", effort: "medium", providerID: "secondary"))
        let geminiAuth = try await registry.authorization()
        XCTAssertEqual(geminiAuth.endpoint.absoluteString, "http://127.0.0.1:18878/v1/responses")
        XCTAssertFalse(geminiAuth.supportsSocket)
    }

    func testRegistryThrowsOnlyWhenAllProvidersFail() async {
        let failing = StubProvider(
            id: "failing",
            endpoint: URL(string: "https://failing.invalid/v1/responses")!,
            supportsSocket: true,
            prefix: "gpt-",
            modelsResult: .failure(ChatGPTAuthError.signInRequired)
        )
        let registry = ModelProviderRegistry(providers: [failing])
        do {
            _ = try await registry.models(refresh: true)
            XCTFail("Expected registry to surface error when no provider returns models")
        } catch {
            XCTAssertEqual(error as? ChatGPTAuthError, .signInRequired)
        }
    }

    func testModelClientSkipsSocketForHTTPOnlyAuthorizations() async throws {
        let endpoint = URL(string: "http://http-only-\(UUID().uuidString).local:18878/v1/responses")!
        let sse = ModelStreamParserTests.sse(
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":"Hi"}"#,
            ModelStreamParserTests.completed
        )
        ProviderStubProtocol.enqueue(url: endpoint, reply: .init(status: 200, headers: ["Content-Type": "text/event-stream"], body: sse))

        let socketAttempts = Mutex(0)
        let socket = ModelSocket(connector: { _ in
            socketAttempts.withLock { $0 += 1 }
            throw URLError(.cannotConnectToHost)
        })
        let client = ModelClient(
            authorizer: StaticAuth(auth: ModelAuthorization(endpoint: endpoint, headers: [:], supportsSocket: false)),
            configuration: stubConfiguration(),
            socket: socket
        )

        await client.prepareConnection()
        let connections = Mutex<[ModelConnection]>([])
        var events: [ModelEvent] = []
        for try await event in client.stream(body: Data(#"{}"#.utf8), onConnection: { connection in
            connections.withLock { $0.append(connection) }
        }) {
            events.append(event)
        }

        XCTAssertEqual(socketAttempts.withLock { $0 }, 0)
        XCTAssertEqual(connections.withLock { $0 }, [.init(transport: .http)])
        XCTAssertEqual(events.first, .textDelta(itemID: "msg_1", phase: .unspecified, text: "Hi"))
    }

    func testModelSocketClosesOpenSocketWhenSwitchingToHTTPOnlyProvider() async {
        let opened = Mutex(0), closed = Mutex(0)
        final class RecordingSocket: ModelSocketConnection {
            let onClose: @Sendable () -> Void
            init(onClose: @escaping @Sendable () -> Void) { self.onClose = onClose }
            func send(_ message: Data) async throws {}
            func receive() async throws -> Data { try await Task.sleep(for: .seconds(10)); throw CancellationError() }
            func ping() async throws {}
            func close() { onClose() }
        }
        final class SwitchingAuth: ModelAuthorizing {
            let current = Mutex(ModelAuthorization(endpoint: URL(string: "https://socket.invalid/v1/responses")!, headers: [:], supportsSocket: true))
            func authorization() async throws -> ModelAuthorization { current.withLock { $0 } }
        }
        let auth = SwitchingAuth()
        let socket = ModelSocket(connector: { _ in
            opened.withLock { $0 += 1 }
            return RecordingSocket(onClose: { closed.withLock { $0 += 1 } })
        })
        await socket.prepare(using: auth)
        for _ in 0..<100 where opened.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(opened.withLock { $0 }, 1)

        auth.current.withLock {
            $0 = ModelAuthorization(endpoint: URL(string: "http://127.0.0.1:18878/v1/responses")!, headers: [:], supportsSocket: false)
        }
        await socket.prepare(using: auth)
        for _ in 0..<100 where closed.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(opened.withLock { $0 }, 1)
        XCTAssertEqual(closed.withLock { $0 }, 1)
    }

    @MainActor
    func testAppCoordinatorAllowsSelectingAvailableModelsWhenChatGPTIsSignedOut() throws {
        let suite = "ProviderSettings." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let signedOutAccount = AccountStore(
            read: {
                .init(summary: .init(accounts: [], activeID: nil, email: nil, signedIn: false,
                                     permitsInference: false, signingIn: false, model: nil, message: nil))
            },
            login: { URL(string: "https://chatgpt.com/auth")! },
            logout: {}
        )
        let app = AppCoordinator(
            voiceHandler: StubVoice(),
            display: .init(),
            agent: AgentCoordinator(defaults: defaults, publish: { _ in }),
            setup: .completedFixture(),
            account: signedOutAccount
        )
        XCTAssertFalse(app.canSelectModel)
        let model = try AgentModel(
            id: "gemini-4-hydrogen-xhigh",
            name: "Gemini 4 Hydrogen",
            defaultEffort: .low,
            efforts: [.minimal, .low, .medium, .high, .xhigh],
            inputModalities: ["text", "image"]
        )
        app.testModelCatalog([model])
        XCTAssertTrue(app.canSelectModel)
        app.selectOpenAIModel("gemini-4-hydrogen-xhigh")
        XCTAssertEqual(app.selectedOpenAIModel, "gemini-4-hydrogen-xhigh")
        XCTAssertEqual(app.reasoningOptions, [.minimal, .low, .medium, .high, .xhigh])
        XCTAssertTrue(app.selectThinking(.medium))
        XCTAssertEqual(app.selectedReasoningEffort, .medium)
        app.selectReasoningEffort(.xhigh)
        XCTAssertEqual(app.selectedReasoningEffort, .xhigh)
    }

    @MainActor
    func testAppCoordinatorPreservesSelectedChatGPTModelWhileAwaitingLogin() async throws {
        let suite = "AwaitingLoginModel." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let gptModel = try AgentModel(id: "gpt-6.2-sol", name: "GPT-6.2 Sol", defaultEffort: .medium,
                                      efforts: [.low, .medium], inputModalities: ["text", "image"])
        let geminiModel = try AgentModel(id: "gemini-4-hydrogen-xhigh", name: "Gemini 4 Hydrogen", defaultEffort: .low,
                                         efforts: [.low, .medium], inputModalities: ["text", "image"])
        let worker = CatalogStubWorker()
        await MainActor.run { worker.catalog = [gptModel, geminiModel] }

        let summary = Mutex(ChatGPTAccountSummary(accounts: [], activeID: nil, email: "user@example.com", signedIn: true,
                                                  permitsInference: true, signingIn: false, model: nil, message: nil))
        let store = AccountStore(
            read: { .init(summary: summary.withLock { $0 }) },
            login: { URL(string: "https://chatgpt.com/auth")! },
            logout: {},
            openLoginURL: { _ in true }
        )
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: StubVoice(), display: .init(), agent: agent,
                                 setup: .completedFixture(), account: store)

        store.refresh()
        for _ in 0..<100 where store.isRefreshing || app.loadingModelCatalog { try await Task.sleep(for: .milliseconds(10)) }
        app.selectOpenAIModel("gpt-6.2-sol")
        XCTAssertEqual(app.selectedOpenAIModel, "gpt-6.2-sol")

        // Signing in clears active inference tokens until browser OAuth finishes; interim polling
        // must not overwrite the user's selected ChatGPT model with the proxy fallback.
        worker.catalog = [geminiModel]
        summary.withLock {
            $0 = .init(accounts: [], activeID: nil, email: nil, signedIn: false,
                      permitsInference: false, signingIn: true, model: nil, message: nil)
        }
        store.signIn()
        for _ in 0..<100 where store.isChangingAccount { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(store.isAwaitingLogin)

        store.refresh(includeDetails: false)
        for _ in 0..<100 where store.isRefreshing || app.loadingModelCatalog { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(app.selectedOpenAIModel, "gpt-6.2-sol")
        XCTAssertNil(app.modelCatalogMessage)

        worker.catalog = [gptModel, geminiModel]
        summary.withLock {
            $0 = .init(accounts: [], activeID: nil, email: "user@example.com", signedIn: true,
                      permitsInference: true, signingIn: false, model: nil, message: nil)
        }
        store.refresh(includeDetails: false)
        for _ in 0..<100 where store.isRefreshing || app.loadingModelCatalog { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(store.isAwaitingLogin)
        XCTAssertEqual(store.identityState, .connected)
        XCTAssertEqual(app.selectedOpenAIModel, "gpt-6.2-sol")
        await agent.shutdown()
    }
}

@MainActor
private final class CatalogStubWorker: AgentRunning {
    var catalog: [AgentModel] = []
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        ("", "")
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        ("", "")
    }
    func prepare(conversation: AgentConversation) async throws -> String? { conversation.threadID }
    func listModels(refresh: Bool) async throws -> [AgentModel] { catalog }
    func observeContent(_ handler: @escaping @MainActor (AgentClientEvent) -> Void) {}
    func readHistory(threadID: String) async throws -> [AgentTimelineItem] { [] }
    func stop() {}
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) {}
}

@MainActor
private final class StubVoice: VoiceInteractionHandling {
    var recordingID: UUID?
    func setTrace(_ trace: InteractionTraceSession?) {}
    func press() {}
    func release() {}
    func cancel() {}
}

private struct StaticAuth: ModelAuthorizing {
    let auth: ModelAuthorization
    func authorization() async throws -> ModelAuthorization { auth }
}

private actor StubProvider: ModelProvider {
    nonisolated let id: String
    nonisolated let displayName: String
    nonisolated let authorizer: any ModelAuthorizing
    private let prefix: String
    private var modelsResult: Result<[AgentModel], Error>

    init(id: String, endpoint: URL, supportsSocket: Bool, prefix: String, modelsResult: Result<[AgentModel], Error>) {
        self.id = id
        self.displayName = id
        self.authorizer = StaticAuth(auth: ModelAuthorization(endpoint: endpoint, headers: [:], supportsSocket: supportsSocket))
        self.prefix = prefix
        self.modelsResult = modelsResult
    }

    nonisolated func owns(modelID: String) -> Bool { modelID.hasPrefix(prefix) }
    func setModels(_ result: Result<[AgentModel], Error>) { modelsResult = result }
    func models(refresh: Bool) async throws -> [AgentModel] { try modelsResult.get() }
    func modelSelection(model: String?, effort: String?) async throws -> ChatGPTModelSelection {
        let list = try modelsResult.get()
        let selected = list.first { $0.id == model } ?? list[0]
        return .init(slug: selected.id, name: selected.name, effort: selected.efforts.isEmpty ? nil : effort)
    }
}

private final class ProviderStubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()
        var networkError: URLError.Code?
    }

    private static let replies = Mutex<[URL: [Reply]]>([:])

    static func enqueue(url: URL, reply: Reply) {
        replies.withLock { $0[url, default: []].append(reply) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return host.hasPrefix("proxy-test-") || host.hasPrefix("proxy-fail-") || host.hasPrefix("http-only-")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let reply = Self.replies.withLock({ map in
                  guard var queue = map[url], !queue.isEmpty else { return nil as Reply? }
                  let first = queue.removeFirst()
                  map[url] = queue
                  return first
              }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if let code = reply.networkError {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !reply.body.isEmpty { client?.urlProtocol(self, didLoad: reply.body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
