import Foundation
import XCTest
@testable import Oko

@MainActor
final class ComputerUseAppPermissionTests: XCTestCase {
    @MainActor private final class Window {
        var current = true
        var target = ComputerUseScriptFixture.editor
    }
    private func pending(_ fixture: ComputerUseScriptFixture) async throws -> PendingResourcePermission {
        for _ in 0..<300 {
            if let card = fixture.store.pending.last { return card }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("No permission card"); throw ComputerUseProcessFailure.timedOut
    }
    private func allowLook(_ f: ComputerUseScriptFixture, _ decision: ResourcePermissionDecision = .thisChat) async throws {
        let task = Task { await f.session.evaluate("return (await cua.screenshot()).width;") }
        f.store.resolve(try await pending(f).id, decision: decision)
        let result = await task.value
        XCTAssertNil(result.failure); XCTAssertEqual(result.value, .number(32))
    }

    func testFirstLookHoldsBeforeDriverStartupAndApprovalRunsQueuedInputOnce() async throws {
        let f = try ComputerUseScriptFixture(self)
        let invalid = await f.session.evaluate("return await cua.screenshot('com.fake.owner');")
        XCTAssertEqual(invalid.value["effect"], .string("refused")); XCTAssertTrue(f.store.pending.isEmpty)
        let task = Task { await f.session.evaluate("const [img, action] = await Promise.all([cua.screenshot(), cua.click([1, 2])]); return [img.width, action.dispatch];") }
        let card = try await pending(f)
        XCTAssertTrue(card.detail.contains("background")); XCTAssertTrue(card.detail.contains(ComputerUseScriptFixture.editor.bundleID))
        XCTAssertFalse(card.detail.contains(ComputerUseScriptFixture.editor.title))
        XCTAssertEqual(f.store.interactions.latest?.id, card.id)
        XCTAssertTrue(f.calls.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: f.root.appendingPathComponent("pids").path))
        f.store.resolve(card.id, decision: .thisChat)
        let result = await task.value
        XCTAssertNil(result.failure); XCTAssertEqual(result.value, .array([.number(32), .string("completed")]))
        XCTAssertEqual(f.calls.filter { ["get_window_state", "click"].contains($0) }, ["get_window_state", "click"])
        XCTAssertEqual(f.store.grants.map(\.scope), [.chat(f.context.conversationID)])
    }

    func testDeclineIsFinalAcrossCellsAndResetForThisTurnOnly() async throws {
        let f = try ComputerUseScriptFixture(self)
        let task = Task { await f.session.evaluate("const a = await cua.screenshot(), b = await cua.screenshot(); return [a.code,b.code,(await cua.click([1,2])).dispatch];") }
        f.store.resolve(try await pending(f).id, decision: .notNow)
        let result = await task.value
        XCTAssertEqual(result.value, .array([.string("userDeclined"), .string("userDeclined"), .string("notDispatched")]))
        try await f.session.reset()
        let again = await f.session.evaluate("return await cua.screenshot();")
        XCTAssertEqual(again.value["code"], .string("userDeclined"))
        XCTAssertTrue(f.store.grants.isEmpty); XCTAssertTrue(f.calls.isEmpty)
        let next = try ComputerUseScriptFixture(self, store: f.store, chat: f.context.conversationID)
        try await allowLook(next)
    }

    func testStaleTurnOrReplacedNativeWindowCannotAcquireEvenAlways() async throws {
        for staleTurn in [true, false] {
            let window = Window()
            let f = try ComputerUseScriptFixture(self, validate: { _ in window.current })
            let task = Task { await f.session.evaluate("return await cua.screenshot();") }
            let card = try await pending(f)
            if staleTurn { f.store.isContextCurrent = { _ in false } } else { window.current = false }
            f.store.resolve(card.id, decision: .always)
            let result = await task.value
            XCTAssertEqual(result.value["code"], .string(staleTurn ? "staleRequest" : "invalidRequest"))
            XCTAssertEqual(result.value["dispatch"], .string("notDispatched"))
            XCTAssertTrue(f.calls.isEmpty); XCTAssertTrue(f.store.grants.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: f.store.storageURL.path))
        }
    }

    func testStopAndCallerCancellationInvalidateVisibleCardBeforeLateApproval() async throws {
        for stop in [true, false] {
            let f = try ComputerUseScriptFixture(self)
            let task = Task { await f.session.evaluate("return await Promise.all([cua.screenshot(), cua.click([1,2])]);") }
            let card = try await pending(f)
            if stop { f.session.stop() } else { task.cancel() }
            f.store.resolve(card.id, decision: .always)
            let result = await task.value
            XCTAssertEqual(result.failure?.reason, .stopped)
            XCTAssertFalse(result.actions.contains(where: { $0.dispatch != .notDispatched }))
            XCTAssertTrue(f.calls.isEmpty); XCTAssertTrue(f.store.grants.isEmpty); XCTAssertTrue(f.store.pending.isEmpty)
        }
    }

    func testRegrantBeforeHeldCallResumesCannotReplaceItsRevokedApproval() async throws {
        let other = try ComputerUseScriptFixture(self)
        let first = Task { await other.session.evaluate("return (await cua.screenshot()).width;") }
        let older = try await pending(other)
        let held = try ComputerUseScriptFixture(self, store: other.store)
        let second = Task { await held.session.evaluate("return await cua.screenshot();") }
        for _ in 0..<300 {
            if other.store.pending.count == 2 { break }; try await Task.sleep(for: .milliseconds(10))
        }
        let newer = try XCTUnwrap(other.store.pending.last)
        XCTAssertNotEqual(older.id, newer.id)
        // All three decisions happen in one MainActor turn, before either
        // script can resume. The new Always grant covers both conversations.
        other.store.resolve(newer.id, decision: .thisChat)
        other.store.revoke(grantID: try XCTUnwrap(other.store.grants.first?.id))
        other.store.resolve(older.id, decision: .always)
        let allowed = await first.value, refused = await second.value
        XCTAssertEqual(allowed.value, .number(32)); XCTAssertEqual(refused.value["code"], .string("revoked"))
        XCTAssertTrue(held.calls.isEmpty); XCTAssertEqual(other.store.grants.map(\.scope), [.always])
    }

    func testCellDeadlineWhileCardIsVisibleDoesNotBecomeUserRefusalOrGrant() async throws {
        let f = try ComputerUseScriptFixture(self, timeout: .milliseconds(700))
        let task = Task { await f.session.evaluate("return await cua.screenshot();") }
        let card = try await pending(f), result = await task.value
        XCTAssertEqual(result.failure?.reason, .timedOut)
        f.store.resolve(card.id, decision: .always)
        XCTAssertNil(f.store.interactions.currentReceipt); XCTAssertTrue(f.store.grants.isEmpty); XCTAssertTrue(f.calls.isEmpty)
    }

    func testRevokingOneAppFencesItsCaptureWithoutStoppingOtherAppsOrCommands() async throws {
        let window = Window()
        let f = try ComputerUseScriptFixture(self, select: { window.target })
        let commandLease = f.store.executionLease
        try await allowLook(f)
        let original = window.target
        let grant = try XCTUnwrap(f.store.grants.first)
        f.store.revoke(grantID: grant.id)
        let click = await f.session.evaluate("return await cua.click([1, 2]);")
        XCTAssertEqual(click.value["code"], .string("revoked")); XCTAssertEqual(click.value["dispatch"], .string("notDispatched"))
        let again = await f.session.evaluate("return await cua.screenshot();")
        XCTAssertEqual(again.value["code"], .string("revoked"))
        XCTAssertTrue(commandLease.isValid); XCTAssertFalse(f.calls.contains("click"))
        // Same display name, distinct native owner. Only the second app may get a new card.
        window.target = .init(processID: 23456, processLaunchedAt: original.processLaunchedAt, bundleID: "com.fixture.second",
            application: original.application, windowID: 7890, title: original.title, bounds: original.bounds)
        try await allowLook(f)
        XCTAssertEqual(f.store.grants.first?.resource.bundleID, "com.fixture.second")
        XCTAssertEqual(f.calls.filter { $0 == "get_window_state" }.count, 2)
    }

    func testRevocationCancelsInflightReadAndPreservesUnknownDispatchedClickWithoutRetry() async throws {
        for click in [false, true] {
            let f = try ComputerUseScriptFixture(self, mode: click ? "script-click-blocked" : "script-blocked")
            let task = Task { await f.session.evaluate(click
                ? "await cua.screenshot(); return await cua.click([1,2]);" : "return await cua.screenshot();") }
            f.store.resolve(try await pending(f).id, decision: .thisChat)
            let dispatched = click ? "click" : "get_window_state"
            for _ in 0..<300 {
                if f.calls.contains(dispatched) { break }; try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(f.calls.contains(dispatched))
            f.store.revoke(grantID: try XCTUnwrap(f.store.grants.first?.id))
            let result = await task.value
            XCTAssertNil(result.failure); XCTAssertEqual(result.value["code"], .string("revoked"))
            XCTAssertEqual(result.value["effect"], .string("unknown")); XCTAssertEqual(result.value["dispatch"], .string("unknown"))
            XCTAssertEqual(result.value["data"], .null); XCTAssertTrue(result.outputs.isEmpty)
            let retry = await f.session.evaluate("return await cua.screenshot();")
            XCTAssertEqual(retry.value["code"], .string("revoked"))
            XCTAssertEqual(f.calls.filter { $0 == dispatched }.count, 1)
        }
    }

    func testExactAppScopePersistsOnlyAlwaysAndNeverConfersExecutionAccess() async throws {
        let f = try ComputerUseScriptFixture(self)
        try await allowLook(f)
        let resource = try XCTUnwrap(f.store.grants.first?.resource)
        let anotherChat = try ComputerUseScriptFixture(self, store: f.store)
        XCTAssertTrue(ResourcePermissionStore(storageURL: f.store.storageURL).grants.isEmpty)
        try await allowLook(anotherChat, .always)
        let restored = ResourcePermissionStore(storageURL: f.store.storageURL)
        XCTAssertEqual(restored.grants.count, 1)
        let persistent = try XCTUnwrap(restored.grants.first)
        XCTAssertEqual(persistent.resource, resource); XCTAssertEqual(persistent.scope, .always)
        let snapshot = restored.snapshot(conversationID: UUID())
        XCTAssertTrue(snapshot.resources.isEmpty); XCTAssertTrue(snapshot.profileEntries.isEmpty)
        XCTAssertFalse(snapshot.networkAllowed)
        XCTAssertEqual(ResourcePermissionResult.granted([resource]).nativeResponse["permissions"], .object([:]))
        XCTAssertThrowsError(try SeatbeltProfile.grantPath(resource))
        XCTAssertThrowsError(try ResourcePermissionRequest(resources: [resource, .network], context: f.context))
        for invalid in ["", "com.bad/../path", ".com.bad", "com..bad", "com.bad\n", String(repeating: "a", count: 256)] {
            XCTAssertThrowsError(try ResourcePermissionResource.application(bundleID: invalid))
        }
        restored.revoke(grantID: persistent.id)
        XCTAssertTrue(ResourcePermissionStore(storageURL: f.store.storageURL).grants.isEmpty)
    }
}
