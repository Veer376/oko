import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor final class APIConnectionIntegrationTests: XCTestCase {
    func testAppModelChangesPreserveDraftAttachmentsChatAndThreadAndDeferEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("APIApp-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = APIConnectionStore(url: root.appendingPathComponent("connections.json"), secrets: MemoryAPISecrets())
        let first = apiFixture(), second = apiFixture(reasoning: "minimal")
        try store.save(first.connection, credentials: first.secrets)
        try store.save(second.connection, credentials: second.secrets)
        let worker = APIAppWorker()
        weak var owner: AppCoordinator?
        let agent = CodexAgentCoordinator(defaults: UserDefaults(suiteName: "APIApp-" + UUID().uuidString)!, makeWorker: { worker }) { owner?.testAgentDisplay($0) }
        let app = AppCoordinator(voiceHandler: APIAppVoice(), display: .init(), agent: agent, apiConnections: store)
        owner = app
        app.testLocalCatalog([.init(name: "local-fixture", capabilities: ["tools"], contextWindow: 65536)])
        app.testModelCatalog([try CodexModel(.object(["model": .string(CodexRuntimeSettings.model), "supportedReasoningEfforts": .array([.object(["reasoningEffort": .string("low")])])]))])
        agent.submit("Existing history")
        for _ in 0..<200 { if worker.pending != nil { break }; try await Task.sleep(for: .milliseconds(5)) }
        worker.complete()
        for _ in 0..<200 { if agent.canNavigate { break }; try await Task.sleep(for: .milliseconds(5)) }
        let id = agent.conversationID, thread = agent.threadID
        let composer = app.testPanelComposer
        composer.text = "Keep this draft"
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        await composer.stagePastedImage(png)
        defer { composer.reset() }
        let attachments = composer.attachments
        XCTAssertEqual(attachments.count, 1)
        for selection in [APIConnection.selection(first.connection.id, model: first.model.id), APIConnection.selection(second.connection.id, model: second.model.id), "local-fixture", nil] {
            app.selectCodexModel(selection)
            XCTAssertEqual(app.selectedCodexModel, selection)
            XCTAssertEqual(agent.conversationID, id); XCTAssertEqual(agent.threadID, thread)
            XCTAssertEqual(composer.text, "Keep this draft"); XCTAssertEqual(composer.attachments, attachments)
            XCTAssertTrue(agent.timeline.items.contains { $0.text == "Existing history" })
        }
        let selected = APIConnection.selection(first.connection.id, model: first.model.id)
        app.selectCodexModel(APIConnection.selection(second.connection.id, model: second.model.id))
        XCTAssertTrue(app.selectThinking(.providerDefault))
        XCTAssertEqual(app.currentThinkingSelection, .providerDefault)
        XCTAssertTrue(app.selectThinking(.effort(.minimal)))
        XCTAssertFalse(app.selectThinking(.effort(.ultra)))
        app.selectCodexModel(selected)
        XCTAssertEqual(app.currentThinkingSelection, .providerDefault)
        app.selectCodexModel(APIConnection.selection(second.connection.id, model: second.model.id))
        XCTAssertEqual(app.currentThinkingSelection, .effort(.minimal), "Per-model thinking is restored by exact connection/model identity")
        app.selectCodexModel(selected)
        agent.submit("Accepted before edit")
        for _ in 0..<200 { if worker.pending != nil { break }; try await Task.sleep(for: .milliseconds(5)) }
        var changed = first.connection; changed.name = "Edited while active"; changed.enabled = false
        try store.save(changed, credentials: first.secrets)
        XCTAssertTrue(app.apiConfigurationPending)
        app.selectCodexModel("local-fixture")
        XCTAssertEqual(app.selectedCodexModel, selected, "Active work blocks model switching")
        worker.complete()
        for _ in 0..<200 { if agent.canNavigate && !app.apiConfigurationPending { break }; try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(app.apiConfigurationPending)
        XCTAssertFalse(agent.canAcceptSubmission())
        XCTAssertEqual(app.selectedCodexModel, selected)
        XCTAssertEqual(composer.text, "Keep this draft"); XCTAssertEqual(composer.attachments, attachments)
        app.selectCodexModel(nil)
        XCTAssertTrue(agent.canAcceptSubmission())
        await agent.shutdown()
    }
}

@MainActor private final class APIAppVoice: VoiceInteractionHandling {
    var recordingID: UUID? { nil }
    func setTrace(_ trace: InteractionTraceSession?) {}
    func press() {}
    func release() {}
    func cancel() {}
    func interruptForLimit() {}
}
@MainActor private final class APIAppWorker: CodexRunning {
    var pending: CheckedContinuation<(text: String, threadID: String), Error>?
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        onWorking(); return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func complete() { let waiter = pending; pending = nil; waiter?.resume(returning: ("Fixture answer", "same-thread")) }
    func stop() { let waiter = pending; pending = nil; waiter?.resume(throwing: CodexAgentError.interrupted) }
}
