import Foundation

/// Claude through the person's own Anthropic API key. Its models appear only while a key is
/// saved; requests go to the Messages API over HTTP (`ModelWire.claudeMessages`).
final class ClaudeProvider: ModelProvider, Sendable {
    struct CatalogEntry: Sendable {
        let id: String
        let name: String
    }

    /// Answers when no model from the catalog is chosen.
    static let standard = CatalogEntry(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5")
    /// Every current line, lightest first. A model is listed once it has answered Oko's own kind
    /// of request: a picture, a tool, a follow-up and a web search.
    static let catalog: [CatalogEntry] = [
        .init(id: "claude-haiku-5-5", name: "Claude Haiku 5.5"),
        standard,
        .init(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6"),
        .init(id: "claude-opus-5-6", name: "Claude Opus 5.6"),
        .init(id: "claude-fable-5-2", name: "Claude Fable 5.2"),
    ]
    static let efforts: [AgentReasoningEffort] = [.low, .medium, .high]

    let id = ClaudeStreamParser.provider
    let displayName = "Claude"
    let authorizer: any ModelAuthorizing
    private let keys: ClaudeAPIKeyStore

    init(keys: ClaudeAPIKeyStore) {
        self.keys = keys
        authorizer = ClaudeAuthorization(keys: keys)
    }

    func owns(modelID: String) -> Bool { modelID.hasPrefix("claude-") }

    func models(refresh: Bool) async throws -> [AgentModel] {
        guard keys.hasKey else { return [] }
        return try Self.catalog.map {
            try AgentModel(id: $0.id, name: $0.name, defaultEffort: .low, efforts: Self.efforts, inputModalities: ["text", "image"])
        }
    }

    func modelSelection(model: String?, effort: String?) async throws -> ChatGPTModelSelection {
        guard keys.hasKey else {
            throw AgentError.localRequestFailed("Add a Claude API key in Settings → Account to use Claude.")
        }
        let entry = Self.catalog.first { $0.id == model } ?? Self.standard
        let models = try await models(refresh: false)
        let selected = models.first { $0.id == entry.id }
        let level = selected?.preferredEffort(effort.map { AgentReasoningEffort(rawValue: $0) }) ?? .low
        return .init(slug: entry.id, name: entry.name, effort: level.rawValue, providerID: id)
    }

    func shutdown() async {}
}

/// The Anthropic API's addresses, version and beta features in one place.
enum ClaudeAPI {
    static let messages = URL(string: "https://api.anthropic.com/v1/messages")!
    static let models = URL(string: "https://api.anthropic.com/v1/models")!
    static let version = "2026-10-21"
    /// Server-side refusal fallback, and dropping thinking that no longer matches its
    /// conversation. `ClaudeRequest` sends the fields; without the header each is refused.
    static let betas = "server-side-fallback-2026-07-01,thinking-binding-controls-2026-08-01"

    static func headers(key: String) -> [String: String] {
        ["x-api-key": key, "anthropic-version": version, "anthropic-beta": betas]
    }

    enum KeyCheck: Equatable { case accepted, rejected, unknown }

    /// Asks the free models endpoint whether the key works, before Oko saves it.
    static func check(key: String, session: URLSession = .shared) async -> KeyCheck {
        var request = URLRequest(url: models, timeoutInterval: 10)
        for (field, value) in headers(key: key) where field != "anthropic-beta" { request.setValue(value, forHTTPHeaderField: field) }
        guard let (_, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return .unknown }
        switch http.statusCode {
        case 200: return .accepted
        case 401, 403: return .rejected
        default: return .unknown
        }
    }
}

private struct ClaudeAuthorization: ModelAuthorizing {
    let keys: ClaudeAPIKeyStore

    func authorization() async throws -> ModelAuthorization {
        guard let key = keys.load() else { throw ModelError.authorizationNotConfigured }
        return ModelAuthorization(endpoint: ClaudeAPI.messages, headers: ClaudeAPI.headers(key: key),
                                  supportsSocket: false, wire: .claudeMessages)
    }
}
