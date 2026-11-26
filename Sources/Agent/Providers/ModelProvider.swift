import Foundation

/// One extensible model backend (for example, ChatGPT OAuth or a local CLIProxyAPI server).
/// Each provider owns its own endpoint, auth, catalog decoding, and model selection rules.
protocol ModelProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var authorizer: any ModelAuthorizing { get }
    /// Fast ownership check for a saved or requested model ID before catalog refresh finishes.
    func owns(modelID: String) -> Bool
    func models(refresh: Bool) async throws -> [AgentModel]
    func modelSelection(model: String?, effort: String?) async throws -> ChatGPTModelSelection
    func shutdown() async
}

extension ModelProvider {
    func shutdown() async {}
}
