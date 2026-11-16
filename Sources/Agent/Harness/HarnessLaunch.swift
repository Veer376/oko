import Foundation

extension OkoAgentRuntime {
    /// An explicit development switch; credentials belong to the injected Oko session.
    static func forLaunch(settings: CodexRuntimeSettings, environment: [String: String] = ProcessInfo.processInfo.environment,
                          authorizer: (any ModelAuthorizing)? = nil,
                          configuration: (@Sendable () async throws -> ChatGPTModelSelection)? = nil) -> OkoAgentRuntime? {
        #if DEBUG
        guard environment["OKO_HARNESS"] == "1" else { return nil }
        return .init(client: ModelClient(authorizer: authorizer ?? UnconfiguredHarnessAuthorization()),
                     model: settings.openAIModel, effort: settings.effort.rawValue, configuration: configuration)
        #else
        return nil
        #endif
    }
}

private struct UnconfiguredHarnessAuthorization: ModelAuthorizing {
    func authorization() async throws -> ModelAuthorization {
        throw ModelError.authorizationNotConfigured
    }
}
