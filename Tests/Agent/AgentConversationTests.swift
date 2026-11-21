import Foundation
import XCTest
@testable import Oko

@MainActor
final class AgentConversationTests: XCTestCase {
    func testModelRefreshDoesNotChangeChatOrStartTurn() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Harness"), scratch: root.appendingPathComponent("Scratch"))
        let worker = ConversationWorker()
        let session = AgentCoordinator(defaults: storage(), settings: settings, makeWorker: { worker }) { _ in }
        let selected = session.conversationID
        let models = try await session.listOpenAIModels()
        XCTAssertEqual(models.map(\.id), ["gpt-6-luna"])
        XCTAssertEqual(session.conversationID, selected)
        XCTAssertTrue(session.timeline.items.isEmpty)
        XCTAssertEqual(session.display.phase, .idle)
        await session.shutdown()
    }
    func testNativeModelAndReasoningChangesKeepTheSameChat() async {
        let defaults = storage(), worker = ConversationWorker()
        let session = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        let luna = session.conversationID
        XCTAssertTrue(session.selectModel("gpt-6-sol", effort: .ultra))
        let sol = session.conversationID
        XCTAssertEqual(sol, luna)
        XCTAssertTrue(session.selectModel("gpt-6-sol", effort: .high))
        XCTAssertEqual(session.conversationID, sol, "Effort changes keep conversation history")
        XCTAssertTrue(session.selectModel(AgentRuntimeSettings.model, effort: .low))
        XCTAssertEqual(session.conversationID, luna, "Luna's existing nil model identity must survive")
        XCTAssertTrue(session.selectModel("gpt-6-sol", effort: .ultra))
        XCTAssertEqual(session.conversationID, sol)
        session.submit("active"); await wait { worker.prompts.count == 1 }
        XCTAssertFalse(session.selectModel("gpt-6-sol", effort: .low))
        worker.complete(); await wait { session.display.phase == .completed }
        await session.shutdown()
    }
    private func storage() -> UserDefaults { UserDefaults(suiteName: "chat-index-\(UUID())")! }
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func wait(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 { if condition() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        XCTFail("Fixture did not settle")
    }
    func testModelSwitchPreservesChatThreadAndAllHistory() async throws {
        let worker = ConversationWorker(), defaults = storage()
        let session = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        let original = session.conversationID
        session.submit("one"); await wait { worker.prompts.count == 1 }
        worker.complete(); await wait { session.display.phase == .completed }
        let thread = session.threadID
        for model in ["gpt-6-sol", "gpt-6-astra", AgentRuntimeSettings.model] {
            XCTAssertTrue(session.selectModel(model, effort: .low))
            XCTAssertEqual(session.conversationID, original)
            XCTAssertEqual(session.threadID, thread)
            XCTAssertEqual(session.timeline.chats.map(\.id), [original])
            XCTAssertTrue(session.timeline.items.contains { $0.text == "one" })
        }
        session.newConversation(); let newChat = session.conversationID
        XCTAssertNotEqual(newChat, original)
        XCTAssertTrue(session.selectChat(original))
        XCTAssertEqual(session.threadID, thread)
        await session.shutdown()
    }

    func testLegacyMigrationStartsInScratchAndPreservesOriginalChat() async throws {
        let defaults = storage(), workspace = try folder(), runtime = AgentRuntimeSettings.standard
        defer { try? FileManager.default.removeItem(at: workspace) }
        let original = AgentConversation(threadID: "legacy", runtimeHome: runtime.home.path, workspace: workspace.path)
        defaults.set(try JSONEncoder().encode(original), forKey: AgentCoordinator.conversationKey)
        let worker = ConversationWorker()
        let session = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertNotEqual(session.conversationID, original.id)
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertNil(session.threadID)
        let index = try JSONDecoder().decode(AgentConversationIndex.self, from: XCTUnwrap(defaults.data(forKey: AgentCoordinator.indexKey)))
        XCTAssertEqual(index.selected, session.conversationID)
        XCTAssertEqual(index.chats.count, 2)
        XCTAssertEqual(index.chats.first { $0.conversation.id == original.id }?.conversation, original)
        await session.shutdown()
        let restored = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(restored.conversationID, index.selected)
        XCTAssertEqual(restored.timeline.chats.count, 2)
        await restored.shutdown()
    }

    func testStartupChoosesMostRecentScratchWithoutStartingWork() async throws {
        let defaults = storage(), runtime = AgentRuntimeSettings.standard, worker = ConversationWorker()
        let project = AgentConversation(threadID: "project", runtimeHome: runtime.home.path, workspace: "/project")
        let older = AgentConversation(threadID: "older", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)
        let recent = AgentConversation(threadID: "recent", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)
        let index = AgentConversationIndex(selected: project.id, chats: [
            .init(conversation: project, updatedAt: Date(timeIntervalSince1970: 30)),
            .init(conversation: older, updatedAt: Date(timeIntervalSince1970: 10)),
            .init(conversation: recent, updatedAt: Date(timeIntervalSince1970: 20))])
        defaults.set(try JSONEncoder().encode(index), forKey: AgentCoordinator.indexKey)
        let session = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(session.conversationID, recent.id)
        XCTAssertEqual(session.threadID, "recent")
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertTrue(worker.prompts.isEmpty)
        XCTAssertTrue(worker.historyReads.isEmpty)
        await session.shutdown()
    }

    func testExistingIndexUnknownFieldsKeepEveryChatAsOrdinaryHistory() async throws {
        let defaults = storage(), workspace = try folder(), runtime = AgentRuntimeSettings.standard
        defer { try? FileManager.default.removeItem(at: workspace) }
        let first = AgentConversation(threadID: "first", runtimeHome: runtime.home.path, workspace: workspace.path)
        let second = AgentConversation(threadID: "second", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)
        let index = AgentConversationIndex(selected: first.id, chats: [.init(conversation: first), .init(conversation: second)])
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(index)) as? [String: Any])
        legacy["groups"] = [["id": UUID().uuidString, "versions": [
            ["conversationID": first.id.uuidString, "turnID": "old-turn", "localItemID": "old-item"],
            ["conversationID": second.id.uuidString, "turnID": "another-turn", "localItemID": "another-item"]]]]
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: AgentCoordinator.indexKey)
        let worker = ConversationWorker(), session = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(session.conversationID, second.id)
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertEqual(Set(session.timeline.chats.map(\.id)), [first.id, second.id])
        XCTAssertTrue(worker.historyReads.isEmpty)
        XCTAssertTrue(session.selectChat(first.id))
        await wait { !session.timeline.isLoading }
        XCTAssertEqual(session.threadID, "first")
        XCTAssertEqual(worker.historyReads, ["first"])
        XCTAssertTrue(worker.prompts.isEmpty)
        let rewritten = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: AgentCoordinator.indexKey))) as? [String: Any])
        XCTAssertNil(rewritten["groups"])
        await session.shutdown()
        let restored = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(restored.conversationID, second.id)
        XCTAssertEqual(restored.timeline.chats.count, 2)
        await restored.shutdown()
    }

    func testNewConversationUsesScratchAndHistorySelectionDoesNotSend() async throws {
        let defaults = storage(), workspace = try folder(), worker = ConversationWorker(), runtime = AgentRuntimeSettings.standard
        defer { try? FileManager.default.removeItem(at: workspace) }
        let original = AgentConversation(runtimeHome: runtime.home.path, workspace: workspace.path)
        defaults.set(try JSONEncoder().encode(original), forKey: AgentCoordinator.conversationKey)
        let session = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertTrue(session.selectChat(original.id))
        await wait { !session.timeline.isLoading }
        session.submit("Old")
        await wait { worker.prompts.count == 1 }
        worker.complete(); await wait { session.display.phase == .completed }
        XCTAssertTrue(session.timeline.canNavigate)
        let old = session.conversationID
        session.newConversation()
        XCTAssertNotEqual(session.conversationID, old)
        XCTAssertNil(session.threadID)
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertTrue(session.timeline.items.isEmpty)
        XCTAssertTrue(session.selectChat(old))
        await wait { !session.timeline.isLoading }
        XCTAssertEqual(session.workspace, workspace.path)
        XCTAssertEqual(worker.prompts, ["Old"])
        XCTAssertEqual(worker.workspaces, [workspace.path])
        XCTAssertEqual(worker.historyReads, ["ordinary-thread"])
        XCTAssertEqual(session.timeline.chats.count, 3)
        XCTAssertEqual(session.timeline.items.first?.text, "Old")
        await session.shutdown()
    }

    func testActiveTurnBlocksNavigationAndFailedDirectionIsNotReplayed() async throws {
        let worker = ConversationWorker(), session = AgentCoordinator(defaults: storage(), makeWorker: { worker }) { _ in }
        let historic = session.conversationID; session.newConversation()
        let current = session.conversationID
        let skill = AgentSkill(name: "one", path: "/fixture/SKILL.md")
        session.submit("A", skills: [skill]); await wait { worker.prompts.count == 1 }
        XCTAssertFalse(session.selectChat(historic)); session.newConversation(); XCTAssertEqual(session.conversationID, current)
        let direction = try XCTUnwrap(session.submit("B", skills: [skill]))
        worker.fail(); await wait { session.display.phase == .failed }
        await wait { session.canNavigate }
        XCTAssertEqual(worker.prompts, ["A"]); XCTAssertEqual(worker.skills, [[skill]])
        let row = try XCTUnwrap(session.timeline.items.first { $0.id == direction.uuidString })
        XCTAssertEqual(row.skills, [skill]); XCTAssertEqual(row.status, "notConfirmed")
        XCTAssertTrue(session.selectChat(historic)); await session.shutdown()
    }

    func testClearingHeldQueueEnablesHistoryWithoutReplayingIt() async throws {
        let worker = ConversationWorker(), session = AgentCoordinator(defaults: storage(), makeWorker: { worker }) { _ in }
        let historic = session.conversationID
        session.newConversation()
        session.submit("A"); await wait { worker.prompts.count == 1 }
        session.submit("B")
        worker.fail(); await wait { session.display.phase == .failed }
        session.clearQueue()
        XCTAssertTrue(session.canNavigate)
        XCTAssertTrue(session.selectChat(historic))
        XCTAssertEqual(worker.prompts, ["A"])
        await session.shutdown()
    }

    func testMissingPersistedWorkspaceFailsWithoutSendingOrChangingSelection() async throws {
        let defaults = storage(), runtime = AgentRuntimeSettings.standard, worker = ConversationWorker()
        let missing = "/fixture/missing-\(UUID())"
        let original = AgentConversation(threadID: "missing-workspace-thread", runtimeHome: runtime.home.path, workspace: missing)
        defaults.set(try JSONEncoder().encode(original), forKey: AgentCoordinator.conversationKey)
        let session = AgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertNil(session.threadID)
        XCTAssertTrue(worker.prompts.isEmpty)
        let scratchChat = session.conversationID
        XCTAssertFalse(session.selectChat(original.id))
        XCTAssertEqual(session.conversationID, scratchChat)
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertTrue(session.timeline.error?.contains("Workspace is unavailable") == true)
        await session.shutdown()
    }

}

@MainActor
private final class ConversationWorker: AgentRunning {
    var prompts: [String] = [], workspaces: [String] = [], skills: [[AgentSkill]] = [], historyReads: [String] = []
    var delta: (@MainActor (String) -> Void)?
    private var event: (@MainActor (AgentClientEvent) -> Void)?
    private var waiter: CheckedContinuation<(text: String, threadID: String), Error>?
    func observeContent(_ handler: @escaping @MainActor (AgentClientEvent) -> Void) { event = handler }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: [], skills: [], workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); workspaces.append(workspace.path); self.skills.append(skills); delta = onDelta
        event?(.inputSent); event?(.turnStarted("turn-\(prompts.count)")); onWorking()
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func emitDelta(_ text: String) { delta?(text) }
    func complete() { let continuation = waiter; waiter = nil; continuation?.resume(returning: ("Answer", "ordinary-thread")) }
    func fail() { let continuation = waiter; waiter = nil; continuation?.resume(throwing: AgentError.turnFailed("fixture failure")) }
    func stop() { fail() }
    func listModels(refresh: Bool) async throws -> [AgentModel] { [try AgentModel(id: "gpt-6-luna", name: "GPT-6 Luna", defaultEffort: .low, efforts: [.low, .medium], inputModalities: ["text"])] }
    func readHistory(threadID: String) async throws -> [AgentTimelineItem] { historyReads.append(threadID); return [] }
}
