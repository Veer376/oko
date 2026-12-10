import Foundation
@testable import Oko

/// Exercise the real client, parser and runtime. Each reply has its own stub
/// URL, so even unexpected retries cannot silently consume the same response.
struct HarnessTestModel {
    private actor Endpoints: ModelAuthorizing {
        var urls: [URL]
        init(_ urls: [URL]) { self.urls = urls }
        func authorization() throws -> ModelAuthorization {
            guard !urls.isEmpty else { throw ModelError.invalidResponse }
            return .init(endpoint: urls.removeFirst(), headers: [:])
        }
    }
    static func recording(_ kind: String) throws -> Data {
        try Data(contentsOf: TestPaths.fixture("model-recorded-\(kind).sse"))
    }
    @MainActor static func runtime(_ replies: [StubModelProtocol.Reply], commands: HarnessCommandTool? = nil,
                                  permissionStore: ResourcePermissionStore? = nil, diagnostics: DiagnosticStore? = nil, skills: SkillCatalog = .empty,
                                  historyStore: ConversationStore? = nil,
                                  retry: ModelRetryPolicy = .disabled, reviewer: (any CommandReviewing)? = nil,
                                  configuration: (@Sendable (String, String?) async throws -> ChatGPTModelSelection)? = nil,
                                  modelCatalog: (@Sendable (Bool) async throws -> [AgentModel])? = nil,
                                  hostTools: HarnessHostTools = .init(), memory: MemoryStore? = nil,
                                  backgroundCommands: BackgroundCommands? = nil) -> OkoAgentRuntime {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [StubModelProtocol.self]
        let client = ModelClient(authorizer: Endpoints(replies.map(StubModelProtocol.register)), configuration: sessionConfiguration, retry: retry)
        let work = FileManager.default.temporaryDirectory
        return .init(client: client, model: "fixture", effort: "low", commands: commands ?? .init(workspace: work,
            environment: ["PATH": "/usr/bin:/bin", "HOME": work.path, "SHELL": "/bin/sh"]),
                     skills: skills, permissionStore: permissionStore, diagnostics: diagnostics, reviewer: reviewer, historyStore: historyStore,
                     configuration: configuration, modelCatalog: modelCatalog, hostTools: hostTools, memory: memory,
                     backgroundCommands: backgroundCommands)
    }
}
