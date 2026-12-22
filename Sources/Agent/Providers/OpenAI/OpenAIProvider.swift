import Foundation

/// OpenAI's models, reached two ways. The person's ChatGPT plan comes first; their own API key
/// answers only while no plan can, so a saved key never bills somebody whose plan is connected.
///
///   request ── plan connected? ── yes ──► ChatGPT sign-in         "chatgpt"
///                             └── no ─── key saved? ── yes ──► API key   "openai"
///                                                  └── no ──► the sign-in says what is missing
///
/// The names on the right go into a chat's history: encrypted reasoning made on one way cannot
/// be read on the other, so it is left out when the way changes.
struct OpenAIProvider: ModelProvider {
    let id = "chatgpt"
    let displayName = "OpenAI"
    let authorizer: any ModelAuthorizing
    private let plan: ChatGPTAuthorization
    private let keys: ProviderKeyStore

    init(plan: ChatGPTAuthorization, keys: ProviderKeyStore) {
        self.plan = plan
        self.keys = keys
        authorizer = OpenAIAuthorization(plan: plan, keys: keys)
    }

    func owns(modelID: String) -> Bool {
        ["gpt-", "o1", "o3", "o4", "chatgpt-"].contains { modelID.hasPrefix($0) }
    }

    func models(refresh: Bool) async throws -> [AgentModel] {
        guard await usesKey else { return try await plan.models(refresh: refresh) }
        return try OpenAIAPI.catalog.map {
            try AgentModel(id: $0.id, name: $0.name, defaultEffort: .low, efforts: OpenAIAPI.efforts, inputModalities: ["text", "image"])
        }
    }

    func modelSelection(model: String?, effort: String?) async throws -> ChatGPTModelSelection {
        guard await usesKey else { return try await plan.modelSelection(model: model, effort: effort) }
        let models = try await models(refresh: false)
        guard let selected = models.first(where: { $0.id == model }) ?? models.first else { throw ChatGPTAuthError.noModels }
        return .init(slug: selected.id, name: selected.name,
                     effort: selected.preferredEffort(effort.map { .init(rawValue: $0) }).rawValue, providerID: KeyedProvider.openAI.id)
    }

    func shutdown() async { await plan.shutdown() }

    private var usesKey: Bool {
        get async { keys.hasKey ? await !plan.isConnected : false }
    }
}

private struct OpenAIAuthorization: ModelAuthorizing {
    let plan: ChatGPTAuthorization
    let keys: ProviderKeyStore

    func authorization() async throws -> ModelAuthorization {
        guard let key = keys.load(), await !plan.isConnected else { return try await plan.authorization() }
        return .init(endpoint: OpenAIAPI.responses, headers: OpenAIAPI.headers(key: key),
                     rejection: .http(status: 401, message: "OpenAI did not accept the API key."))
    }
}

/// The OpenAI API's addresses, and the models a key can choose.
enum OpenAIAPI {
    static let responses = URL(string: "https://api.openai.com/v1/responses")!
    static let models = URL(string: "https://api.openai.com/v1/models")!
    static let efforts: [AgentReasoningEffort] = [.low, .medium, .high]
    /// Lightest first. A key gets only ids from the models endpoint, so the list is written by
    /// hand; a model is listed once it has answered Oko's own kind of request with a key: a
    /// picture, a tool, a follow-up and a web search.
    static let catalog: [(id: String, name: String)] = [
        ("gpt-6-luna", "GPT-6 Luna"),
        ("gpt-6.1-terra", "GPT-6.1 Terra"),
        ("gpt-6.2-sol", "GPT-6.2 Sol"),
        ("gpt-6.3-astra", "GPT-6.3 Astra"),
    ]

    static func headers(key: String) -> [String: String] { ["Authorization": "Bearer " + key] }
}

extension KeyedProvider {
    /// A key limited to answering questions may not list models (403), so only 401 refuses it.
    static let openAI = KeyedProvider(
        id: "openai", name: "OpenAI", company: "OpenAI", keyFile: "openai-api-key",
        keyPage: URL(string: "https://platform.openai.com/api-keys")!, starterModel: OpenAIAPI.catalog[0].id,
        rule: "While a ChatGPT plan is connected, OpenAI’s models use the plan and this key rests.",
        check: { await verdict(OpenAIAPI.models, headers: OpenAIAPI.headers(key: $0), refused: [401]) })
}
