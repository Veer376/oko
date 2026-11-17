import XCTest
@testable import Oko

@MainActor
final class CodexModelSettingsTests: XCTestCase {
    func testNativeDirectToolCatalogPreservesMetadataAndDiscoveryCache() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("native-tool-policy-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var settings = CodexRuntimeSettings(home: root.appendingPathComponent("codex"), scratch: root.appendingPathComponent("scratch"))
        try settings.prepare()
        try settings.captureNativeToolCatalog()
        XCTAssertNil(settings.nativeToolCatalog)
        let original: JSONValue = .object(["slug": .string("native-model"), "tool_mode": .string("code_mode_only"),
            "experimental_supported_tools": .array([.string("clock"), .string("request_user_input_async"), .string("send_user_message_async"), .string("unrelated-capability")]),
            "model_messages": .object(["instructions": .string("Preserve native instructions")]),
            "apply_patch_tool_type": .string("freeform"), "context_window": .integer(200000),
            "future_metadata": .object(["keep": .bool(true)])])
        let cache = settings.home.appendingPathComponent("models_cache.json")
        let bytes = try JSONEncoder().encode(JSONValue.object(["client_version": .string(settings.expectedVersion), "models": .array([original])]))
        try bytes.write(to: cache)
        try settings.captureNativeToolCatalog()
        let model = try XCTUnwrap(settings.nativeToolCatalog?.first)
        XCTAssertEqual(model["tool_mode"].string, "direct")
        XCTAssertEqual(model["experimental_supported_tools"], .array([.string("unrelated-capability")]))
        for key in ["model_messages", "apply_patch_tool_type", "context_window", "future_metadata"] {
            XCTAssertEqual(model[key], original[key])
        }
        try settings.prepare()
        XCTAssertEqual(try Data(contentsOf: cache), bytes)
        XCTAssertTrue(settings.launchArguments.contains { $0.hasPrefix("model_catalog_json=") && $0.contains("companion-native-models.json") })
        let generated = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: settings.home.appendingPathComponent("companion-native-models.json")))
        XCTAssertEqual(generated["models"], .array([model]))
        var discovery = settings; discovery.enforceNativeToolPolicy = false; discovery.nativeToolCatalog = nil
        try discovery.captureNativeToolCatalog()
        XCTAssertNil(discovery.nativeToolCatalog)
        XCTAssertFalse(discovery.launchArguments.contains { $0.hasPrefix("model_catalog_json=") })
        try Data("{}".utf8).write(to: cache)
        XCTAssertThrowsError(try settings.captureNativeToolCatalog())
    }

    private func catalog() throws -> [CodexModel] {
        try ["gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-5.5", "hidden-model"].map { name in
            try CodexModel(.object([
                "id": .string(name), "model": .string(name), "displayName": .string(name), "hidden": .bool(name == "hidden-model"),
                "defaultReasoningEffort": .string("medium"),
                "supportedReasoningEfforts": .array(["low", "medium", "high", "xhigh", "max", "ultra", "future-level"].map {
                    .object(["reasoningEffort": .string($0)])
                })]))
        }
    }

    func testCatalogKeepsVisibleModelsAndUsesTheirEffortOptions() throws {
        let app = AppCoordinator()
        app.testModelCatalog(try catalog())
        XCTAssertEqual(app.openAICodexModels.count, 7)
        XCTAssertFalse(app.openAICodexModels.contains { $0.hidden })
        XCTAssertTrue(app.codexReasoningOptions.contains(.ultra))
        XCTAssertTrue(app.codexReasoningOptions.contains(.init(rawValue: "future-level")))
        let selected = app.selectedOpenAIModel, effort = app.selectedReasoningEffort
        app.selectOpenAIModel("not-advertised")
        app.selectReasoningEffort(.init(rawValue: "not-advertised"))
        XCTAssertEqual(app.selectedOpenAIModel, selected)
        XCTAssertEqual(app.selectedReasoningEffort, effort)
        let model = try XCTUnwrap(app.openAICodexModels.first)
        XCTAssertEqual(model.preferredEffort(nil), .low)
        XCTAssertEqual(model.preferredEffort(.ultra), .ultra)
        XCTAssertEqual(model.preferredEffort(CodexReasoningEffort.none), .low)
        XCTAssertNil(CodexReasoningEffort(rawValue: "future-level").diagnosticValue)
        let decoded = try JSONDecoder().decode(CodexReasoningEffort.self, from: Data("\"future-level\"".utf8))
        XCTAssertEqual(decoded.rawValue, "future-level")
    }

    func testMissingReasoningLevelsUseModelDefaultOnlyForAnAvailableModel() throws {
        let app = AppCoordinator()
        XCTAssertFalse(app.usesModelDefaultReasoning)
        app.testModelCatalog([try CodexModel(id: app.selectedOpenAIModel, name: "Model default", defaultEffort: nil,
                                            efforts: [], inputModalities: ["text", "image"])])
        XCTAssertTrue(app.usesModelDefaultReasoning)
        XCTAssertTrue(app.codexReasoningOptions.isEmpty)
        XCTAssertTrue(app.thinkingChoices.isEmpty)
        XCTAssertEqual(app.modelChoices.count, 1)
        XCTAssertTrue(app.modelChoices[0].available)
    }

}
