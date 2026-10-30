import AppKit
import SwiftUI
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexModelSettingsTests: XCTestCase {
    func testNativeDirectToolCatalogPreservesMetadataAndDiscoveryCache() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("native-tool-policy-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var settings = CodexRuntimeSettings(home: root.appendingPathComponent("codex"), scratch: root.appendingPathComponent("scratch"))
        try settings.prepare()
        try settings.captureNativeToolCatalog()
        XCTAssertNil(settings.nativeToolCatalog)
        let original: CodexJSON = .object(["slug": .string("native-model"), "tool_mode": .string("code_mode_only"),
            "experimental_supported_tools": .array([.string("clock"), .string("request_user_input_async"), .string("send_user_message_async"), .string("unrelated-capability")]),
            "model_messages": .object(["instructions": .string("Preserve native instructions")]),
            "apply_patch_tool_type": .string("freeform"), "context_window": .integer(200000),
            "future_metadata": .object(["keep": .bool(true)])])
        let cache = settings.home.appendingPathComponent("models_cache.json")
        let bytes = try JSONEncoder().encode(CodexJSON.object(["client_version": .string(settings.expectedVersion), "models": .array([original])]))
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
        let generated = try JSONDecoder().decode(CodexJSON.self, from: Data(contentsOf: settings.home.appendingPathComponent("companion-native-models.json")))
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

    func testDeveloperSettingsAndEditorFixtures() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("api-settings-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = APIConnectionStore(url: root.appendingPathComponent("connections.json"), secrets: MemoryAPISecrets())
        var fixture = apiFixture(reasoning: "minimal")
        var groq = fixture.connection; groq.provider = .groq; groq.baseURL = APIProvider.groq.baseURL
        fixture = .init(connection: groq, secrets: fixture.secrets, model: fixture.model)
        try store.save(fixture.connection, credentials: fixture.secrets)
        let directory = URL(fileURLWithPath: "/private/tmp/companion-developer-evidence")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for width in [360, 680] {
            for dark in [false, true] {
                for kind in ["settings", "list", "editor"] {
                    let view: AnyView
                    if kind == "settings" { view = AnyView(CompanionSettingsView(coordinator: AppCoordinator(), initialSection: .developer)) }
                    else if kind == "list" { view = AnyView(ScrollView { APIConnectionsSettings(store: store, changesPending: true).padding(20) }) }
                    else { view = AnyView(APIConnectionEditor(store: store, connection: fixture.connection, onSaved: {})) }
                    let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light)
                        .frame(width: CGFloat(width), height: 650).background(Color(nsColor: .windowBackgroundColor)))
                    let window = NSPanel(contentRect: .init(x: 0, y: 0, width: width, height: 650), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host; window.orderBack(nil)
                    for _ in 0..<5 { try await Task.sleep(for: .milliseconds(25)); host.layoutSubtreeIfNeeded() }
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(kind)-\(width)-\(dark ? "dark" : "light").png"))
                    XCTAssertEqual(host.bounds.width, CGFloat(width))
                    window.orderOut(nil); window.contentView = nil
                }
            }
        }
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
