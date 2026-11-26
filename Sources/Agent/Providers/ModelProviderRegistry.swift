import Foundation
import Synchronization

/// Single registration point and router for all configured model providers.
/// Adding or removing a provider only changes the `[any ModelProvider]` list passed at init.
final class ModelProviderRegistry: Sendable, ModelAuthorizing {
    private struct State: Sendable {
        var activeModelID: String
        var owners: [String: String] = [:]
    }

    private let providers: [any ModelProvider]
    private let state: Mutex<State>

    init(providers: [any ModelProvider], initialModelID: String = AgentRuntimeSettings.model) {
        self.providers = providers
        self.state = Mutex(State(activeModelID: initialModelID))
    }

    func select(modelID: String) {
        state.withLock { $0.activeModelID = modelID }
    }

    func authorization() async throws -> ModelAuthorization {
        let activeModelID = state.withLock { $0.activeModelID }
        guard let provider = provider(for: activeModelID) else {
            throw ModelError.authorizationNotConfigured
        }
        return try await provider.authorizer.authorization()
    }

    /// Boxed outcome avoiding tuples and `Result` values across `withTaskGroup` in Release builds.
    private struct ProviderCatalogResult: Sendable {
        let providerID: String
        let models: [AgentModel]?
        let error: Error?
    }

    func models(refresh: Bool = false) async throws -> [AgentModel] {
        guard !providers.isEmpty else { throw ModelError.authorizationNotConfigured }
        let results = await withTaskGroup(of: ProviderCatalogResult.self) { group in
            for provider in providers {
                let providerID = provider.id
                group.addTask { [provider, providerID, refresh] in
                    do {
                        let models = try await provider.models(refresh: refresh)
                        return ProviderCatalogResult(providerID: providerID, models: models, error: nil)
                    } catch {
                        return ProviderCatalogResult(providerID: providerID, models: nil, error: error)
                    }
                }
            }
            var collected: [String: ProviderCatalogResult] = [:]
            for await entry in group {
                collected[entry.providerID] = entry
            }
            return collected
        }

        var combined: [AgentModel] = []
        var newOwners: [String: String] = [:]
        var seen = Set<String>()
        var firstError: Error?

        for provider in providers {
            guard let entry = results[provider.id] else { continue }
            if let models = entry.models {
                for model in models where seen.insert(model.id).inserted {
                    combined.append(model)
                    newOwners[model.id] = provider.id
                }
            } else if let error = entry.error {
                if error is CancellationError { throw error }
                if firstError == nil { firstError = error }
            }
        }

        if combined.isEmpty, let firstError {
            throw firstError
        }
        state.withLock { $0.owners = newOwners }
        return combined
    }

    func modelSelection(model: String? = nil, effort: String? = nil) async throws -> ChatGPTModelSelection {
        let target = state.withLock { current -> String in
            let resolved = model ?? current.activeModelID
            current.activeModelID = resolved
            return resolved
        }
        guard let provider = provider(for: target) else {
            throw ModelError.authorizationNotConfigured
        }
        var selection = try await provider.modelSelection(model: target, effort: effort)
        if selection.providerID == nil { selection.providerID = provider.id }
        return selection
    }

    func shutdown() async {
        for provider in providers {
            await provider.shutdown()
        }
    }

    private func provider(for modelID: String) -> (any ModelProvider)? {
        let ownerID = state.withLock { $0.owners[modelID] }
        if let ownerID, let match = providers.first(where: { $0.id == ownerID }) {
            return match
        }
        if let claimed = providers.first(where: { $0.owns(modelID: modelID) }) {
            return claimed
        }
        return providers.first
    }
}
