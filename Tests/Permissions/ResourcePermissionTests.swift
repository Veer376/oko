import Foundation
import XCTest
@testable import Oko

@MainActor
final class ResourcePermissionTests: XCTestCase {
    func testDefaultStorageSharesOkoRootWithoutExposingPrivateStores() throws {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".oko", isDirectory: true)
        let settings = AgentRuntimeSettings.standard
        XCTAssertEqual(AppDirectories.root, root)
        XCTAssertEqual(settings.scratch, root.appendingPathComponent("scratch", isDirectory: true))
        XCTAssertEqual(settings.home, root.appendingPathComponent("harness", isDirectory: true))
        XCTAssertEqual(ChatGPTCredentialStore.directory, root.appendingPathComponent("harness", isDirectory: true))
        XCTAssertEqual(ResourcePermissionStore.defaultStorageURL, root.appendingPathComponent("permissions/grants.json"))
        XCTAssertEqual(VoiceModelPaths.bundled.models, root.appendingPathComponent("voice-models", isDirectory: true))
        XCTAssertEqual(DiagnosticStore.defaultDirectory, root.appendingPathComponent("diagnostics", isDirectory: true))
        XCTAssertEqual(InteractionTraceStore().directory, DiagnosticStore.defaultDirectory)

        let protected = ResourcePermissionStore.defaultProtectedPaths
        for name in ["harness", "permissions", "voice-models", "Codex", "Harness", "Permissions"] {
            XCTAssertTrue(protected.contains(root.appendingPathComponent(name)))
        }
        XCTAssertFalse(protected.contains(root.appendingPathComponent("skills")))
        let bundleID = try XCTUnwrap(Bundle.main.bundleIdentifier)
        XCTAssertTrue(protected.contains(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(bundleID).plist")))
    }

    func testHarnessCredentialsStayDeniedInDefaultAndLaunchProfiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OkoAuthProtection-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResourcePermissionStore(storageURL: root.appendingPathComponent("grants.json"))
        let path = ChatGPTCredentialStore.directory.standardizedFileURL.path
        XCTAssertTrue(contains(store.snapshot(conversationID: UUID()), path: path, access: "deny"))

    }

    private func fixture() throws -> (URL, URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("resource-permissions-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("invoice.txt")
        try Data("fixture".utf8).write(to: file)
        return (root, folder, file)
    }

    private func store(_ root: URL, timeout: TimeInterval = 300, protected: [URL] = []) -> ResourcePermissionStore {
        ResourcePermissionStore(storageURL: root.appendingPathComponent("Permissions/grants.json"),
            protectedPaths: protected, protectedReadablePaths: [], promptTimeout: timeout)
    }

    private func context(_ chat: UUID = UUID()) -> ResourcePermissionContext {
        .init(conversationID: chat, runID: UUID(), threadID: "thread", turnID: "turn", connectionID: UUID())
    }

    private func request(_ path: URL, access: ResourcePermissionAccess = .read,
                         context: ResourcePermissionContext) throws -> ResourcePermissionRequest {
        try ResourcePermissionRequest(resources: [.file(path, access: access)], reason: "Find the requested invoice", context: context)
    }

    private func awaitPending(_ store: ResourcePermissionStore, count: Int = 1) async {
        for _ in 0..<100 {
            if store.pending.count == count { return }
            await Task.yield()
        }
        XCTAssertEqual(store.pending.count, count)
    }

    private func contains(_ snapshot: ResourcePermissionSnapshot, path: String, access: String) -> Bool {
        if access == "deny" { return snapshot.protectedDenied.contains(path) }
        if access == "read" && snapshot.protectedReadOnly.contains(path) { return true }
        return snapshot.resources.contains { ($0.path == path || $0.resolvedPath == path) && $0.access.rawValue == access }
    }

    func testNewestPermissionCanResolveBeforeOlderRequest() async throws {
        let (root, _, file) = try fixture(), store = store(root)
        let older = try request(file, context: context())
        let newer = try request(file, context: context())
        let first = Task { await store.request(older) }
        await awaitPending(store)
        let second = Task { await store.request(newer) }
        await awaitPending(store, count: 2)
        XCTAssertEqual(store.interactions.latest?.id, newer.id)
        store.resolve(newer.id, decision: .notNow)
        let response = await second.value
        XCTAssertEqual(response, .denied(.userDeclined))
        XCTAssertEqual(store.interactions.latest?.id, older.id)
        store.cancel()
        _ = await first.value
    }

    func testChatGrantSurvivesSnapshotsButDoesNotPersistOrReachAnotherChat() async throws {
        let (root, _, file) = try fixture(), store = store(root), ctx = context()
        let req = try request(file, context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        store.resolve(req.id, decision: .thisChat)
        let response = await operation.value
        XCTAssertNil(response.denial)
        XCTAssertTrue(contains(store.snapshot(conversationID: ctx.conversationID), path: file.path, access: "read"))
        XCTAssertFalse(contains(store.snapshot(conversationID: UUID()), path: file.path, access: "read"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.storageURL.path))
        XCTAssertTrue(self.store(root).grants.isEmpty)
        XCTAssertEqual(store.interactions.currentReceipt?.title, "Allowed for this chat")
        XCTAssertEqual(store.interactions.currentReceipt?.context, ctx)
    }

    func testAlwaysGrantPersistsAndAppliesInEveryChat() throws {
        let (root, folder, _) = try fixture(), store = store(root)
        try store.addFile(folder, access: .write, conversationID: UUID(), decision: .always)
        let restored = self.store(root)
        XCTAssertEqual(restored.grants, store.grants)
        XCTAssertTrue(contains(restored.snapshot(conversationID: UUID()), path: folder.path, access: "write"))
        let permissions = try FileManager.default.attributesOfItem(atPath: store.storageURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    func testDenialFeedbackDistinguishesUserTimeoutCancellationStalePolicyAndStorage() async throws {
        let (root, _, file) = try fixture(), store = store(root), ctx = context()
        let req = try request(file, context: ctx)
        let pending = Task { await store.request(req) }
        await awaitPending(store)
        store.resolve(req.id, decision: .notNow)
        let refusal = await pending.value
        XCTAssertEqual(refusal.denial, .userDeclined)
        XCTAssertEqual(store.interactions.currentReceipt?.title, "Access declined")


        let expiring = self.store(root, timeout: 0.01)
        let expired = await expiring.request(try request(file, context: ctx))
        XCTAssertEqual(expired.denial, .timedOut)
        XCTAssertNil(expiring.interactions.currentReceipt)
        let cancelRequest = try request(file, context: ctx)
        let cancelled = Task { await store.request(cancelRequest) }
        await awaitPending(store); cancelled.cancel()
        let cancelledResult = await cancelled.value
        XCTAssertEqual(cancelledResult.denial, .cancelled)
        XCTAssertNil(store.interactions.currentReceipt)
        store.isContextCurrent = { _ in false }
        let stale = await store.request(try request(file, context: ctx))
        XCTAssertEqual(stale.denial, .staleRequest)

        let protected = self.store(root, protected: [file])
        let restricted = await protected.request(try request(file, context: ctx))
        XCTAssertEqual(restricted.denial, .restrictedResource)

        let brokenRoot = root.appendingPathComponent("Broken")
        try Data("not a directory".utf8).write(to: brokenRoot)
        let broken = self.store(brokenRoot)
        let saveRequest = try request(file, context: ctx)
        let save = Task { await broken.request(saveRequest) }
        await awaitPending(broken); broken.resolve(saveRequest.id, decision: .always)
        let failed = await save.value
        XCTAssertEqual(failed.denial, .storageFailure)
        XCTAssertTrue(broken.grants.isEmpty)
        XCTAssertNil(broken.interactions.currentReceipt, "A failed save must not confirm a grant")
        XCTAssertTrue(ResourcePermissionDenial.storageFailure.message.contains("not a user refusal"))
    }

    func testReadGrantDoesNotAuthorizeWriteAndFolderGrantCoversChildren() async throws {
        let (root, folder, file) = try fixture(), store = store(root), ctx = context()
        try store.addFile(folder, access: .read, conversationID: ctx.conversationID, decision: .thisChat)
        let read = await store.request(try request(file, context: ctx))
        XCTAssertNil(read.denial)
        XCTAssertTrue(store.pending.isEmpty)
        let writeRequest = try request(file, access: .write, context: ctx)
        let operation = Task { await store.request(writeRequest) }
        await awaitPending(store)
        store.resolve(writeRequest.id, decision: .notNow)
        let write = await operation.value
        XCTAssertNotNil(write.denial)
        XCTAssertEqual(store.grants.count, 1)
    }

    func testCancellationAndLateDecisionCannotCreateGrant() async throws {
        let (root, _, file) = try fixture(), store = store(root), ctx = context()
        let req = try request(file, context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        operation.cancel()
        let result = await operation.value
        store.resolve(req.id, decision: .always)
        XCTAssertNotNil(result.denial)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertTrue(store.grants.isEmpty)
    }

    func testSynchronousLeaseInvalidationPreventsConsentBeforeCleanupHop() async throws {
        let (root, _, file) = try fixture(), store = store(root), ctx = context()
        let req = try request(file, context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        req.lease.invalidate()
        // The card is deliberately still projected; native cancellation already fenced it.
        XCTAssertEqual(store.pending.first?.id, req.id)
        store.resolve(req.id, decision: .always)
        let response = await operation.value
        XCTAssertNotNil(response.denial)
        XCTAssertTrue(store.grants.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.storageURL.path))
    }

    func testStaleContextAndTimeoutDenyWithoutGrant() async throws {
        let (root, _, file) = try fixture(), store = store(root, timeout: 0.01), ctx = context()
        let expired = await store.request(try request(file, context: ctx))
        XCTAssertNotNil(expired.denial)
        let req = try request(file, context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        store.isContextCurrent = { _ in false }
        store.resolve(req.id, decision: .thisChat)
        let result = await operation.value
        XCTAssertNotNil(result.denial)
        XCTAssertTrue(store.grants.isEmpty)
    }

    func testNewestOnlyDisplayedRequestCanBeApproved() async throws {
        let (root, folder, file) = try fixture(), store = store(root), ctx = context()
        let first = try request(file, context: ctx), second = try request(folder, access: .write, context: ctx)
        let firstOperation = Task { await store.request(first) }
        await awaitPending(store)
        let secondOperation = Task { await store.request(second) }
        await awaitPending(store, count: 2)
        store.resolve(first.id, decision: .always)
        XCTAssertTrue(store.grants.isEmpty)
        store.resolve(second.id, decision: .notNow)
        _ = await secondOperation.value
        store.resolve(first.id, decision: .thisChat)
        let result = await firstOperation.value
        XCTAssertNil(result.denial)
        XCTAssertEqual(store.grants.count, 1)
    }

    func testPersistenceFailureDoesNotGrantAccess() async throws {
        let (root, _, file) = try fixture(), ctx = context()
        let blocked = root.appendingPathComponent("blocker")
        try Data("file".utf8).write(to: blocked)
        let store = ResourcePermissionStore(storageURL: blocked.appendingPathComponent("grants.json"), protectedPaths: [], protectedReadablePaths: [])
        let req = try request(file, context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        store.resolve(req.id, decision: .always)
        let result = await operation.value
        XCTAssertNotNil(result.denial)
        XCTAssertTrue(store.grants.isEmpty)
        XCTAssertNotNil(store.error)
    }

    func testParentGrantKeepsProtectedCarveoutAndDirectRequestIsDenied() async throws {
        let (root, _, _) = try fixture(), ctx = context()
        let authority = root.appendingPathComponent("Authority")
        try FileManager.default.createDirectory(at: authority, withIntermediateDirectories: true)
        let secret = authority.appendingPathComponent("grants.json")
        try Data("fixture".utf8).write(to: secret)
        let store = store(root, protected: [authority])
        try store.addFile(root, access: .write, conversationID: ctx.conversationID, decision: .thisChat)
        let snapshot = store.snapshot(conversationID: ctx.conversationID)
        XCTAssertTrue(contains(snapshot, path: root.path, access: "write"))
        XCTAssertTrue(contains(snapshot, path: authority.path, access: "deny"))
        let result = await store.request(try request(secret, context: ctx))
        XCTAssertNotNil(result.denial)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertThrowsError(try store.addFile(secret, access: .read, conversationID: ctx.conversationID, decision: .always))
    }

    func testRevocationRemovesOnlySelectedGrantAndRetainsOtherSource() async throws {
        let (root, _, file) = try fixture(), store = store(root), ctx = context()
        try store.addFile(file, access: .read, conversationID: ctx.conversationID, decision: .thisChat)
        try store.addFile(file, access: .read, conversationID: ctx.conversationID, decision: .always)
        let persistentID = try XCTUnwrap(store.grants.first { $0.scope == .always }?.id)
        var revoked = false
        store.onRevocation = { revoked = true }
        store.revoke(grantID: persistentID)
        XCTAssertTrue(revoked)
        XCTAssertEqual(store.grants.count, 1)
        let result = await store.request(try request(file, context: ctx))
        XCTAssertNil(result.denial)
        XCTAssertTrue(self.store(root).grants.isEmpty)
    }

    func testFailedPersistentRevocationKeepsGrantAndCancelsPendingConsent() async throws {
        let (root, _, file) = try fixture(), store = store(root), ctx = context()
        try store.addFile(file, access: .read, conversationID: ctx.conversationID, decision: .always)
        let grant = try XCTUnwrap(store.grants.first), revision = store.revision
        let req = try request(file, access: .write, context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        // The registry rejects an insecure directory before replacing saved access.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.storageURL.deletingLastPathComponent().path)
        var retirementRequested = false
        store.onRevocation = { retirementRequested = true }
        store.revoke(grantID: grant.id)
        let response = await operation.value
        XCTAssertEqual(store.grants, [grant])
        XCTAssertEqual(store.revision, revision)
        XCTAssertEqual(store.error, "Saved access could not be revoked. This grant remains active.")
        XCTAssertTrue(retirementRequested)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertNotNil(response.denial)
        store.resolve(req.id, decision: .always)
        XCTAssertEqual(store.grants, [grant])
        XCTAssertEqual(self.store(root).grants, [grant])
    }

    func testNetworkRequestUsesExplicitBroadNetworkResource() async throws {
        let (root, _, _) = try fixture(), store = store(root), ctx = context()
        let req = try ResourcePermissionRequest(resources: [.network], context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        XCTAssertEqual(store.pending.first?.title, "Network access")
        XCTAssertTrue(store.pending.first?.detail.contains("local network") == true)
        store.resolve(req.id, decision: .thisChat)
        let response = await operation.value
        XCTAssertNil(response.denial)
        XCTAssertTrue(store.snapshot(conversationID: ctx.conversationID).networkAllowed)
        XCTAssertFalse(store.snapshot(conversationID: UUID()).networkAllowed)
    }

    func testRetargetedSymlinkCannotWidenSnapshot() throws {
        let (root, folder, _) = try fixture(), store = store(root), ctx = context()
        let other = root.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        try store.addFile(alias, access: .read, conversationID: ctx.conversationID, decision: .thisChat)
        XCTAssertTrue(contains(store.snapshot(conversationID: ctx.conversationID), path: folder.path, access: "read"))
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other)
        XCTAssertFalse(contains(store.snapshot(conversationID: ctx.conversationID), path: alias.path, access: "read"))
        XCTAssertFalse(contains(store.snapshot(conversationID: ctx.conversationID), path: other.path, access: "read"))
    }

    func testSymlinkRetargetedWhilePromptPendingCannotCreatePersistentGrant() async throws {
        let (root, folder, _) = try fixture(), ctx = context()
        let authority = root.appendingPathComponent("Authority"), alias = root.appendingPathComponent("Alias")
        try FileManager.default.createDirectory(at: authority, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let store = store(root, protected: [authority])
        let req = try request(alias, context: ctx)
        let operation = Task { await store.request(req) }
        await awaitPending(store)
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: authority)
        store.resolve(req.id, decision: .always)
        let response = await operation.value
        XCTAssertNotNil(response.denial)
        XCTAssertTrue(store.grants.isEmpty)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.storageURL.path))
    }

    func testMissingFileRemainsGrantableWithoutCreatingIt() async throws {
        let (root, folder, _) = try fixture(), store = store(root), ctx = context()
        let missing = folder.appendingPathComponent("future.txt")
        try store.addFile(missing, access: .write, conversationID: ctx.conversationID, decision: .thisChat)
        let response = await store.request(try request(missing, access: .write, context: ctx))
        XCTAssertNil(response.denial)
        XCTAssertTrue(contains(store.snapshot(conversationID: ctx.conversationID), path: missing.path, access: "write"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testRetargetedPendingRequestCannotBeAutomaticallyCoveredByAnotherGrant() async throws {
        let (root, folder, _) = try fixture(), ctx = context()
        let authority = root.appendingPathComponent("Authority"), alias = root.appendingPathComponent("Alias")
        try FileManager.default.createDirectory(at: authority, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let store = store(root, protected: [authority])
        let first = try request(folder, context: ctx), stale = try request(alias, context: ctx)
        // The valid folder request is newest; its grant must still revalidate
        // the older covered request after its symlink changes.
        let staleOperation = Task { await store.request(stale) }
        await awaitPending(store)
        let firstOperation = Task { await store.request(first) }
        await awaitPending(store, count: 2)
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: authority)
        store.resolve(first.id, decision: .thisChat)
        _ = await firstOperation.value
        let response = await staleOperation.value
        XCTAssertNotNil(response.denial)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(store.grants.map(\.resource.path), [folder.path])
    }

    func testCombinedRequestOnlyShowsAndPersistsMissingAccess() async throws {
        let (root, _, file) = try fixture(), store = store(root), ctx = context()
        try store.addFile(file, access: .read, conversationID: ctx.conversationID, decision: .thisChat)
        let req = try ResourcePermissionRequest(resources: [.file(file, access: .read), .network], context: ctx)
        let task = Task { await store.request(req) }
        await awaitPending(store)
        XCTAssertEqual(store.pending.first?.title, "Network access")
        XCTAssertFalse(store.pending.first?.resourcesSummary.contains(file.path) == true)
        store.resolve(req.id, decision: .always)
        let result = await task.value
        XCTAssertNil(result.denial)
        XCTAssertEqual(store.grants.first { $0.resource.kind == .file }?.scope, .chat(ctx.conversationID))
        XCTAssertEqual(self.store(root).grants.map(\.resource), [.network])
    }

    func testCorruptRegistryFailsClosed() throws {
        let (root, _, _) = try fixture(), store = store(root)
        try FileManager.default.createDirectory(at: store.storageURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data("not-json".utf8).write(to: store.storageURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.storageURL.path)
        let restored = self.store(root)
        XCTAssertTrue(restored.grants.isEmpty)
        XCTAssertNotNil(restored.error)
    }
}
