import AppKit
import SwiftUI
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexModelSettingsTests: XCTestCase {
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

    func testModelSettingsNativeFixturesStayInsideSmallAndLargeSheets() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let app = AppCoordinator()
        app.testModelCatalog(try catalog())
        let directory = URL(fileURLWithPath: "/tmp/companion-native-models-evidence", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for width in [360, 520] {
            for dark in [false, true] {
                let host = NSHostingView(rootView: CompanionSettingsView(coordinator: app)
                    .environment(\.colorScheme, dark ? .dark : .light))
                let window = NSPanel(contentRect: .init(x: 0, y: 0, width: width, height: 520),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host; window.orderBack(nil)
                for _ in 0..<5 { try await Task.sleep(for: .milliseconds(25)); host.layoutSubtreeIfNeeded() }
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent("models-\(width)-\(dark ? "dark" : "light").png"))
                XCTAssertEqual(host.bounds.width, CGFloat(width))
                XCTAssertEqual(host.bounds.height, 520)
                window.orderOut(nil); window.contentView = nil
            }
        }
    }
}
