import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class ResourcePermissionCoordinatorTests: XCTestCase {
    private func fixture(workers: [PermissionCoordinatorWorker]) throws -> (CodexAgentCoordinator, ResourcePermissionStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("permission-coordinator-" + UUID().uuidString)
        let resource = root.appendingPathComponent("Files/invoice.txt")
        try FileManager.default.createDirectory(at: resource.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: resource)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = ResourcePermissionStore(storageURL: root.appendingPathComponent("Permissions/grants.json"),
            protectedPaths: [], protectedReadablePaths: [])
        var remaining = workers
        let defaults = UserDefaults(suiteName: "PermissionCoordinator." + UUID().uuidString)!
        let coordinator = CodexAgentCoordinator(defaults: defaults, makeWorker: { remaining.removeFirst() }, permissionStore: store) { _ in }
        store.isContextCurrent = { [weak coordinator] in coordinator?.isCurrentPermissionContext($0) == true }
        store.onChange = { [weak coordinator] in coordinator?.permissionStateDidChange() }
        store.onRevocation = { [weak coordinator] in coordinator?.revokeExecutionAccess() }
        return (coordinator, store, resource)
    }

    private func permission(_ resource: URL, coordinator: CodexAgentCoordinator) throws -> ResourcePermissionRequest {
        let context = ResourcePermissionContext(conversationID: coordinator.conversationID, runID: UUID(),
            threadID: "permission-thread", turnID: "permission-turn", connectionID: UUID())
        return try ResourcePermissionRequest(params: .object([
            "threadId": .string(context.threadID), "turnId": .string(context.turnID),
            "permissions": .object(["fileSystem": .object(["read": .array([.string(resource.path)])])])
        ]), context: context)
    }

    private func wait(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Permission coordinator did not settle", file: file, line: line)
    }

    func testPendingPermissionKeepsStreamingAndDeclineReturnsToWorking() async throws {
        let worker = PermissionCoordinatorWorker()
        let (coordinator, store, resource) = try fixture(workers: [worker])
        coordinator.submit("Find invoice")
        await wait { worker.prompts.count == 1 }
        let request = try permission(resource, coordinator: coordinator)
        let result = Task { await store.request(request).nativeResponse }
        await wait { coordinator.display.phase == .awaitingInput }
        worker.delta?("Checking remaining files")
        await wait { coordinator.display.answer == "Checking remaining files" }
        XCTAssertTrue(coordinator.display.phase.isRunning)
        store.resolve(request.id, decision: .notNow)
        let response = await result.value
        XCTAssertEqual(response, ResourcePermissionRequest.deniedResponse)
        XCTAssertEqual(coordinator.display.phase, .working)
        XCTAssertTrue(store.grants.isEmpty)
        worker.complete()
        await wait { coordinator.display.phase == .completed }
        await coordinator.shutdown()
    }

    func testStopInvalidatesPendingPermissionAndLateAlwaysDoesNotGrant() async throws {
        let worker = PermissionCoordinatorWorker()
        let (coordinator, store, resource) = try fixture(workers: [worker])
        coordinator.submit("Find invoice")
        await wait { worker.prompts.count == 1 }
        let request = try permission(resource, coordinator: coordinator)
        let result = Task { await store.request(request).nativeResponse }
        await wait { store.pending.count == 1 }
        coordinator.interrupt()
        let response = await result.value
        await wait { coordinator.display.phase == .interrupted }
        store.resolve(request.id, decision: .always)
        XCTAssertEqual(response, ResourcePermissionRequest.deniedResponse)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertTrue(store.grants.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.storageURL.path))
        await coordinator.shutdown()
    }

    func testRevocationWaitsForRetirementBeforeAnotherRun() async throws {
        let first = PermissionCoordinatorWorker(), second = PermissionCoordinatorWorker()
        first.holdRetirement = true
        let (coordinator, store, resource) = try fixture(workers: [first, second])
        try store.addFile(resource, access: .read, conversationID: coordinator.conversationID, decision: .thisChat)
        let grant = try XCTUnwrap(store.grants.first)
        coordinator.submit("First")
        await wait { first.prompts.count == 1 }
        store.revoke(grantID: grant.id)
        await wait { first.retirementStarted }
        XCTAssertFalse(first.cancelledBeforeRetirement)
        XCTAssertEqual(coordinator.display.phase, .stopping)
        coordinator.submit("During retirement")
        for _ in 0..<5 { await Task.yield() }
        XCTAssertTrue(second.prompts.isEmpty)
        XCTAssertTrue(second.preparations == 0)
        first.finishRetirement()
        await wait { coordinator.display.phase == .interrupted }
        coordinator.submit("After retirement")
        await wait { second.prompts == ["After retirement"] }
        XCTAssertTrue(first.retirementCompleted)
        XCTAssertFalse(first.cancelledBeforeRetirement)
        XCTAssertTrue(store.grants.isEmpty)
        second.complete()
        await wait { coordinator.display.phase == .completed }
        await coordinator.shutdown()
    }

    func testConnectionChangeWaitsForCleanupAndPreservesChat() async throws {
        let first = PermissionCoordinatorWorker(), second = PermissionCoordinatorWorker()
        first.holdRetirement = true
        let (coordinator, _, _) = try fixture(workers: [first, second])
        coordinator.submit("Original input")
        await wait { first.prompts.count == 1 }
        first.complete(); await wait { coordinator.canNavigate }
        let id = coordinator.conversationID, thread = coordinator.threadID
        let f = apiFixture()
        XCTAssertTrue(coordinator.selectModel(APIConnection.selection(f.connection.id, model: f.model.id), apiSnapshot: f))
        coordinator.submit("After connection change")
        await wait { first.retirementStarted }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(second.prompts.isEmpty); XCTAssertEqual(second.preparations, 0)
        first.finishRetirement()
        await wait { second.prompts.count == 1 }
        XCTAssertTrue(first.retirementCompleted)
        XCTAssertEqual(coordinator.conversationID, id); XCTAssertEqual(coordinator.threadID, thread)
        second.complete(); await wait { coordinator.canNavigate }
        XCTAssertTrue(coordinator.selectModel(APIConnection.selection(f.connection.id, model: f.model.id)))
        let count = coordinator.timeline.items.count
        XCTAssertNil(coordinator.submit("Unavailable endpoint must not consume input"))
        XCTAssertEqual(coordinator.timeline.items.count, count)
        XCTAssertTrue(coordinator.display.error?.contains("Developer") == true)
        await coordinator.shutdown()
    }

    func testUnconfirmedRetirementBlocksNextRun() async throws {
        let first = PermissionCoordinatorWorker(), second = PermissionCoordinatorWorker()
        first.failRetirement = true
        let (coordinator, store, resource) = try fixture(workers: [first, second])
        try store.addFile(resource, access: .read, conversationID: coordinator.conversationID, decision: .thisChat)
        let grant = try XCTUnwrap(store.grants.first)
        coordinator.submit("First")
        await wait { first.prompts.count == 1 }
        store.revoke(grantID: grant.id)
        await wait { coordinator.display.phase == .failed }
        XCTAssertTrue(coordinator.display.error?.contains("cleanup could not be confirmed") == true)
        coordinator.submit("Cannot run yet")
        await wait { coordinator.display.phase == .failed }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertTrue(second.prompts.isEmpty)
        XCTAssertEqual(second.preparations, 0)
        await coordinator.shutdown()
    }
}

@MainActor
private final class PermissionCoordinatorWorker: CodexRunning {
    private var content: (@MainActor (CodexClientEvent) -> Void)?
    private var thread: (@MainActor (String) -> Void)?
    private var pending: CheckedContinuation<(text: String, threadID: String), Error>?
    private var retirement: CheckedContinuation<Void, Never>?
    private let cancellation = PermissionRetirementCancellation()
    var cancelledBeforeRetirement: Bool { cancellation.cancelledBeforeCompletion }
    var delta: (@MainActor (String) -> Void)?
    var prompts: [String] = []
    var preparations = 0
    var holdRetirement = false
    var failRetirement = false
    var retirementStarted = false
    var retirementCompleted = false
    func prepare(conversation: CodexConversation) async throws -> String? { preparations += 1; return "permission-thread" }
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { content = handler }
    func observeThread(_ handler: @escaping @MainActor (String) -> Void) { thread = handler }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); delta = onDelta
        content?(.inputSent); content?(.turnStarted("permission-turn")); thread?("permission-thread"); onWorking()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { pending = $0 }
        } onCancel: { cancellation.cancel() }
    }
    func complete() {
        let waiter = pending; pending = nil
        waiter?.resume(returning: ("Done", "permission-thread"))
    }
    func stop() {
        let waiter = pending; pending = nil
        waiter?.resume(throwing: CodexAgentError.interrupted)
    }
    func retirePermissions() async throws {
        retirementStarted = true; stop()
        if holdRetirement { await withCheckedContinuation { retirement = $0 } }
        if failRetirement { throw CodexAgentError.serverClosed }
        cancellation.complete()
        retirementCompleted = true
    }
    func finishRetirement() { let waiter = retirement; retirement = nil; waiter?.resume() }
    func shutdown() async { stop(); finishRetirement() }
}

private final class PermissionRetirementCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false
    private var cancelledEarly = false
    var cancelledBeforeCompletion: Bool { lock.lock(); defer { lock.unlock() }; return cancelledEarly }
    func cancel() { lock.lock(); defer { lock.unlock() }; if !completed { cancelledEarly = true } }
    func complete() { lock.lock(); completed = true; lock.unlock() }
}
