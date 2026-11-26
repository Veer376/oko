import Foundation

/// Local `CLIProxyAPI` provider listening on localhost (default `http://127.0.0.1:18878`).
/// Connects directly over HTTP Responses without WebSocket upgrades and exposes a minimal curated Gemini catalog.
actor CLIProxyProvider: ModelProvider {
    struct CuratedModel: Sendable, Equatable {
        let id: String
        let name: String
        var defaultEffort: AgentReasoningEffort? = nil
        var efforts: [AgentReasoningEffort] = []
        var inputModalities: [String] = ["text", "image"]
    }

    static let defaultBaseURL = URL(string: "http://127.0.0.1:18878")!
    static let defaultCuratedModels: [CuratedModel] = [
        .init(
            id: "gemini-4-hydrogen-xhigh",
            name: "Gemini 4 Hydrogen",
            defaultEffort: .low,
            efforts: [.minimal, .low, .medium, .high, .xhigh]
        )
    ]

    nonisolated let id = "cliproxy"
    nonisolated let displayName = "Gemini (CLIProxyAPI)"
    nonisolated let authorizer: any ModelAuthorizing

    private let baseURL: URL
    private let curatedModels: [CuratedModel]
    private let session: URLSession
    private var cachedModels: [AgentModel]?

    init(baseURL: URL = CLIProxyProvider.defaultBaseURL,
         curatedModels: [CuratedModel] = CLIProxyProvider.defaultCuratedModels,
         headers: [String: String] = [:],
         configuration: URLSessionConfiguration = .ephemeral) {
        self.baseURL = baseURL
        self.curatedModels = curatedModels
        let config = configuration.copy() as! URLSessionConfiguration
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        self.session = URLSession(configuration: config)
        let endpoint = baseURL.appendingPathComponent("v1/responses")
        self.authorizer = StaticAuthorization(endpoint: endpoint, headers: headers)
    }

    deinit {
        session.invalidateAndCancel()
    }

    nonisolated func owns(modelID: String) -> Bool {
        curatedModels.contains { $0.id == modelID }
    }

    func models(refresh: Bool) async throws -> [AgentModel] {
        if !refresh, let cachedModels, !cachedModels.isEmpty {
            return cachedModels
        }
        let advertised: Set<String>
        do {
            advertised = try await fetchAdvertisedModelIDs()
        } catch {
            cachedModels = nil
            throw error
        }
        let models = try curatedModels.compactMap { entry -> AgentModel? in
            guard advertised.contains(entry.id) else { return nil }
            return try AgentModel(id: entry.id, name: entry.name, defaultEffort: entry.defaultEffort,
                                  efforts: entry.efforts, inputModalities: entry.inputModalities)
        }
        cachedModels = models
        return models
    }

    func modelSelection(model: String?, effort: String?) async throws -> ChatGPTModelSelection {
        let available = try await models(refresh: false)
        let target = model ?? curatedModels.first?.id
        guard let selected = available.first(where: { $0.id == target }) ?? available.first else {
            throw AgentError.localRequestFailed("Local Gemini proxy is unavailable on \(baseURL.absoluteString).")
        }
        let requested = effort.map { AgentReasoningEffort(rawValue: $0) }
        let level = selected.efforts.isEmpty ? nil : selected.preferredEffort(requested).rawValue
        return .init(slug: selected.id, name: selected.name, effort: level)
    }

    func shutdown() async {
        session.invalidateAndCancel()
    }

    private func fetchAdvertisedModelIDs() async throws -> Set<String> {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/models"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw AgentError.localRequestFailed("Could not reach local proxy at \(baseURL.absoluteString).")
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count <= 1_048_576,
              let decoded = try? JSONDecoder().decode(OpenAIModelsResponse.self, from: data) else {
            throw AgentError.invalidResponse
        }
        return Set(decoded.data.map(\.id))
    }

    private struct OpenAIModelsResponse: Decodable {
        struct Entry: Decodable { let id: String }
        let data: [Entry]
    }

    private struct StaticAuthorization: ModelAuthorizing {
        let endpoint: URL
        let headers: [String: String]
        func authorization() async throws -> ModelAuthorization {
            .init(endpoint: endpoint, headers: headers, supportsSocket: false)
        }
    }
}
