import XCTest
@testable import Oko

@MainActor
final class AgentModelSettingsTests: XCTestCase {
    private func catalog() throws -> [AgentModel] {
        try ["gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-5.5", "hidden-model"].map { name in
            try AgentModel(.object([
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
        XCTAssertEqual(app.openAIModels.count, 7)
        XCTAssertFalse(app.openAIModels.contains { $0.hidden })
        XCTAssertTrue(app.reasoningOptions.contains(.ultra))
        XCTAssertTrue(app.reasoningOptions.contains(.init(rawValue: "future-level")))
        let selected = app.selectedOpenAIModel, effort = app.selectedReasoningEffort
        app.selectOpenAIModel("not-advertised")
        app.selectReasoningEffort(.init(rawValue: "not-advertised"))
        XCTAssertEqual(app.selectedOpenAIModel, selected)
        XCTAssertEqual(app.selectedReasoningEffort, effort)
        let model = try XCTUnwrap(app.openAIModels.first)
        XCTAssertEqual(model.preferredEffort(nil), .low)
        XCTAssertEqual(model.preferredEffort(.ultra), .ultra)
        XCTAssertEqual(model.preferredEffort(AgentReasoningEffort.none), .low)
        XCTAssertNil(AgentReasoningEffort(rawValue: "future-level").diagnosticValue)
        let decoded = try JSONDecoder().decode(AgentReasoningEffort.self, from: Data("\"future-level\"".utf8))
        XCTAssertEqual(decoded.rawValue, "future-level")
    }

    func testMissingReasoningLevelsUseModelDefaultOnlyForAnAvailableModel() throws {
        let app = AppCoordinator()
        XCTAssertFalse(app.usesModelDefaultReasoning)
        app.testModelCatalog([try AgentModel(id: app.selectedOpenAIModel, name: "Model default", defaultEffort: nil,
                                            efforts: [], inputModalities: ["text", "image"])])
        XCTAssertTrue(app.usesModelDefaultReasoning)
        XCTAssertTrue(app.reasoningOptions.isEmpty)
        XCTAssertTrue(app.thinkingChoices.isEmpty)
        XCTAssertEqual(app.modelChoices.count, 1)
        XCTAssertTrue(app.modelChoices[0].available)
    }

}
