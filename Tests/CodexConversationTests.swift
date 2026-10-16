import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CodexConversationTests: XCTestCase {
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
    func testModelSwitchKeepsSeparateChatsAndRestoresCloudSelection() async throws {
        let worker = ConversationWorker(), defaults = storage()
        let session = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        let cloud = session.conversationID
        XCTAssertTrue(session.selectModel("qwen:4b"))
        let local = session.conversationID
        XCTAssertNotEqual(local, cloud)
        XCTAssertEqual(session.timeline.chats.map(\.id), [local])
        XCTAssertFalse(session.selectChat(cloud))
        XCTAssertTrue(session.selectModel(CodexRuntimeSettings.proxySelection))
        let proxy = session.conversationID
        XCTAssertNotEqual(proxy, local)
        XCTAssertNotEqual(proxy, cloud)
        XCTAssertEqual(session.timeline.chats.map(\.id), [proxy])
        XCTAssertFalse(session.selectChat(local))
        XCTAssertTrue(session.selectModel(nil))
        XCTAssertEqual(session.conversationID, cloud)
        XCTAssertTrue(session.selectModel("qwen:4b"))
        XCTAssertEqual(session.conversationID, local)
        XCTAssertTrue(session.selectModel(CodexRuntimeSettings.proxySelection))
        XCTAssertEqual(session.conversationID, proxy)
        XCTAssertTrue(session.selectModel("qwen:4b"))
        session.submit("one"); await wait { worker.prompts.count == 1 }
        XCTAssertFalse(session.selectModel(nil))
        worker.complete(); await wait { session.display.phase == .completed }
        await session.shutdown()
    }

    func testLegacyMigrationStartsInScratchAndPreservesOriginalChat() async throws {
        let defaults = storage(), workspace = try folder(), runtime = CodexRuntimeSettings.standard
        defer { try? FileManager.default.removeItem(at: workspace) }
        let original = CodexConversation(threadID: "legacy", runtimeHome: runtime.home.path, workspace: workspace.path)
        defaults.set(try JSONEncoder().encode(original), forKey: CodexAgentCoordinator.conversationKey)
        let session = CodexAgentCoordinator(defaults: defaults) { _ in }
        XCTAssertNotEqual(session.conversationID, original.id)
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertNil(session.threadID)
        let index = try JSONDecoder().decode(CodexConversationIndex.self, from: XCTUnwrap(defaults.data(forKey: CodexAgentCoordinator.indexKey)))
        XCTAssertEqual(index.selected, session.conversationID)
        XCTAssertEqual(index.chats.count, 2)
        XCTAssertEqual(index.chats.first { $0.conversation.id == original.id }?.conversation, original)
        await session.shutdown()
        let restored = CodexAgentCoordinator(defaults: defaults) { _ in }
        XCTAssertEqual(restored.conversationID, index.selected)
        XCTAssertEqual(restored.timeline.chats.count, 2)
        await restored.shutdown()
    }

    func testStartupChoosesMostRecentScratchWithoutStartingWork() async throws {
        let defaults = storage(), runtime = CodexRuntimeSettings.standard, worker = ConversationWorker()
        let project = CodexConversation(threadID: "project", runtimeHome: runtime.home.path, workspace: "/project")
        let older = CodexConversation(threadID: "older", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)
        let recent = CodexConversation(threadID: "recent", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)
        let index = CodexConversationIndex(selected: project.id, chats: [
            .init(conversation: project, updatedAt: Date(timeIntervalSince1970: 30)),
            .init(conversation: older, updatedAt: Date(timeIntervalSince1970: 10)),
            .init(conversation: recent, updatedAt: Date(timeIntervalSince1970: 20))])
        defaults.set(try JSONEncoder().encode(index), forKey: CodexAgentCoordinator.indexKey)
        let session = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(session.conversationID, recent.id)
        XCTAssertEqual(session.threadID, "recent")
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertTrue(worker.prompts.isEmpty)
        XCTAssertTrue(worker.historyReads.isEmpty)
        await session.shutdown()
    }

    func testExistingIndexUnknownFieldsKeepEveryChatAsOrdinaryHistory() async throws {
        let defaults = storage(), workspace = try folder(), runtime = CodexRuntimeSettings.standard
        defer { try? FileManager.default.removeItem(at: workspace) }
        let first = CodexConversation(threadID: "first", runtimeHome: runtime.home.path, workspace: workspace.path)
        let second = CodexConversation(threadID: "second", runtimeHome: runtime.home.path, workspace: runtime.scratch.path)
        let index = CodexConversationIndex(selected: first.id, chats: [.init(conversation: first), .init(conversation: second)])
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(index)) as? [String: Any])
        legacy["groups"] = [["id": UUID().uuidString, "versions": [
            ["conversationID": first.id.uuidString, "turnID": "old-turn", "localItemID": "old-item"],
            ["conversationID": second.id.uuidString, "turnID": "another-turn", "localItemID": "another-item"]]]]
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: CodexAgentCoordinator.indexKey)
        let worker = ConversationWorker(), session = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(session.conversationID, second.id)
        XCTAssertEqual(session.workspace, runtime.scratch.path)
        XCTAssertEqual(Set(session.timeline.chats.map(\.id)), [first.id, second.id])
        XCTAssertTrue(worker.historyReads.isEmpty)
        XCTAssertTrue(session.selectChat(first.id))
        await wait { !session.timeline.isLoading }
        XCTAssertEqual(session.threadID, "first")
        XCTAssertEqual(worker.historyReads, ["first"])
        XCTAssertTrue(worker.prompts.isEmpty)
        let rewritten = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: CodexAgentCoordinator.indexKey))) as? [String: Any])
        XCTAssertNil(rewritten["groups"])
        await session.shutdown()
        let restored = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        XCTAssertEqual(restored.conversationID, second.id)
        XCTAssertEqual(restored.timeline.chats.count, 2)
        await restored.shutdown()
    }

    func testNewConversationUsesScratchAndHistorySelectionDoesNotSend() async throws {
        let defaults = storage(), workspace = try folder(), worker = ConversationWorker(), runtime = CodexRuntimeSettings.standard
        defer { try? FileManager.default.removeItem(at: workspace) }
        let original = CodexConversation(runtimeHome: runtime.home.path, workspace: workspace.path)
        defaults.set(try JSONEncoder().encode(original), forKey: CodexAgentCoordinator.conversationKey)
        let session = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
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

    func testActiveAndHeldQueueBlockNavigationAndKeepFrozenSkills() async throws {
        let worker = ConversationWorker(), session = CodexAgentCoordinator(defaults: storage(), makeWorker: { worker }) { _ in }
        let historic = session.conversationID
        session.newConversation()
        let current = session.conversationID, originalWorkspace = session.workspace
        let skill = CodexSkill(name: "one", path: "/fixture/SKILL.md")
        session.submit("A", skills: [skill]); await wait { worker.prompts.count == 1 }
        XCTAssertFalse(session.selectChat(historic))
        session.newConversation()
        XCTAssertEqual(session.conversationID, current)
        session.submit("B", skills: [skill])
        worker.fail(); await wait { session.display.phase == .failed }
        XCTAssertFalse(session.canNavigate)
        XCTAssertFalse(session.selectChat(historic))
        session.newConversation()
        XCTAssertEqual(session.conversationID, current)
        session.resumeQueue(); await wait { worker.prompts.count == 2 }
        XCTAssertEqual(worker.workspaces, [originalWorkspace, originalWorkspace])
        XCTAssertEqual(worker.skills, [[skill], [skill]])
        worker.complete(); await wait { session.display.phase == .completed }
        XCTAssertTrue(session.canNavigate)
        XCTAssertTrue(session.selectChat(historic))
        await session.shutdown()
    }

    func testClearingHeldQueueEnablesHistoryWithoutReplayingIt() async throws {
        let worker = ConversationWorker(), session = CodexAgentCoordinator(defaults: storage(), makeWorker: { worker }) { _ in }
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
        let defaults = storage(), runtime = CodexRuntimeSettings.standard, worker = ConversationWorker()
        let missing = "/fixture/missing-\(UUID())"
        let original = CodexConversation(threadID: "missing-workspace-thread", runtimeHome: runtime.home.path, workspace: missing)
        defaults.set(try JSONEncoder().encode(original), forKey: CodexAgentCoordinator.conversationKey)
        let session = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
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

    func testExecutionEventsKeepSubmissionOriginAcrossQueueAndRejectOldDeltas() async throws {
        let worker = ConversationWorker(), session = CodexAgentCoordinator(defaults: storage(), makeWorker: { worker }) { _ in }
        var started: [CodexSubmissionIdentity] = [], completed: [CodexSubmissionIdentity] = [], deltas: [CodexSubmissionIdentity] = []
        session.observeExecution { event in
            switch event {
            case .started(let identity, _): started.append(identity)
            case .completed(let identity, _): completed.append(identity)
            case .delta(let identity, _): deltas.append(identity)
            case .failed: break
            }
        }
        let recording = UUID()
        let voice = try XCTUnwrap(session.submit("Voice", origin: .voice(recording)))
        await wait { worker.prompts.count == 1 }
        let staleDelta = worker.delta
        let typed = try XCTUnwrap(session.submit("Typed"))
        XCTAssertEqual(started, [.init(id: voice, origin: .voice(recording))])
        worker.emitDelta("Voice reply")
        worker.complete(); await wait { worker.prompts.count == 2 }
        staleDelta?("Late previous reply")
        worker.emitDelta("Typed reply")
        worker.complete(); await wait { session.display.phase == .completed }
        let identities: [CodexSubmissionIdentity] = [.init(id: voice, origin: .voice(recording)), .init(id: typed, origin: .composer)]
        XCTAssertEqual(started, identities)
        XCTAssertEqual(completed, identities)
        XCTAssertEqual(deltas, identities)
        XCTAssertEqual(session.timeline.items.filter { $0.kind == .user }.map(\.origin), [.voice(recording), .composer])
        await session.shutdown()
    }
}

@MainActor
private final class ConversationWorker: CodexRunning {
    var prompts: [String] = [], workspaces: [String] = [], skills: [[CodexSkill]] = [], historyReads: [String] = []
    var delta: (@MainActor (String) -> Void)?
    private var event: (@MainActor (CodexClientEvent) -> Void)?
    private var waiter: CheckedContinuation<(text: String, threadID: String), Error>?
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { event = handler }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        try await run(prompt: prompt, threadID: threadID, scene: scene, attachments: [], skills: [], workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); workspaces.append(workspace.path); self.skills.append(skills); delta = onDelta
        event?(.inputSent); event?(.turnStarted("turn-\(prompts.count)")); onWorking()
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func emitDelta(_ text: String) { delta?(text) }
    func complete() { let continuation = waiter; waiter = nil; continuation?.resume(returning: ("Answer", "ordinary-thread")) }
    func fail() { let continuation = waiter; waiter = nil; continuation?.resume(throwing: CodexAgentError.turnFailed("fixture failure")) }
    func stop() { fail() }
    func readHistory(threadID: String) async throws -> [CodexTimelineItem] { historyReads.append(threadID); return [] }
}
