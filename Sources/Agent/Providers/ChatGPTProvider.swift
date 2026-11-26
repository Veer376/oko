import Foundation

/// Wraps Oko's ChatGPT OAuth session behind the provider-neutral `ModelProvider` contract.
struct ChatGPTProvider: ModelProvider {
    let id = "chatgpt"
    let displayName = "ChatGPT"
    private let session: ChatGPTAuthorization

    init(authorization: ChatGPTAuthorization) {
        self.session = authorization
    }

    var authorizer: any ModelAuthorizing { session }

    func owns(modelID: String) -> Bool {
        modelID.hasPrefix("gpt-")
            || modelID.hasPrefix("o1")
            || modelID.hasPrefix("o3")
            || modelID.hasPrefix("o4")
            || modelID.hasPrefix("chatgpt-")
    }

    func models(refresh: Bool) async throws -> [AgentModel] {
        try await session.models(refresh: refresh)
    }

    func modelSelection(model: String?, effort: String?) async throws -> ChatGPTModelSelection {
        try await session.modelSelection(model: model, effort: effort)
    }

    func shutdown() async {
        await session.shutdown()
    }
}
