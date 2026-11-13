import XCTest
import AppKit
import SwiftUI
@testable import Oko

final class CodexAccountTests: XCTestCase {
    @MainActor
    func testLiveCodexDetailsTimeSpacedScreenshots() async throws {
        // Xcode's macOS test runner does not reliably inherit xcodebuild's
        // environment. An explicit, temporary request file enables this only
        // during an interactive verification run.
        let request = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local-system/account-ui-live-capture-request.txt")
        guard let outputPath = try? String(contentsOf: request, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !outputPath.isEmpty else {
            throw XCTSkip("Real-account screenshot harness runs only when explicitly enabled")
        }
        guard NSScreen.main != nil else { throw XCTSkip("macOS window server unavailable") }
        let output = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let store = CodexAccountStore(
            readIdentity: { try await CodexAccountReader.identity() },
            read: { try await CodexAccountReader.snapshot() },
            login: { throw CodexAgentError.interrupted },
            logout: { throw CodexAgentError.interrupted })
        let size = CGSize(width: 600, height: 820)
        let host = NSHostingView(rootView: AccountSettingsView(account: store, showCodexDetails: true))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        // Real usage calls may take a few seconds and the first app activation
        // can queue one additional refresh. Start the stability clock only
        // after both the identity and usage request have settled.
        for _ in 0..<80 {
            if store.snapshot?.connected == true && !store.isRefreshing &&
                store.snapshot?.primary != nil { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertTrue(store.snapshot?.connected == true)
        XCTAssertNotNil(store.snapshot?.primary)
        XCTAssertFalse(store.isRefreshing, "Initial account loading did not settle")
        let stableDate = store.snapshot?.fetchedAt
        for index in 0..<3 {
            try await Task.sleep(for: .seconds(index == 0 ? 1 : 4))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let path = output.appendingPathComponent("account-live-details-\(index).png")
            try data.write(to: path)
            print("ACCOUNT_LIVE_SCREENSHOT=" + path.path)
            XCTAssertTrue(store.snapshot?.connected == true)
            XCTAssertFalse(store.isRefreshing, "Account refresh should settle, not recur")
            XCTAssertEqual(store.snapshot?.fetchedAt, stableDate,
                           "Account usage should not automatically restart loading")
        }
    }

    @MainActor
    func testDedicatedAccountReaderUsesAnIndependentMetadataProcess() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/codex_app_server.py")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-account-reader-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = CodexRuntimeSettings(
            home: root.appendingPathComponent("Codex"),
            scratch: root.appendingPathComponent("Scratch"),
            executable: URL(fileURLWithPath: "/usr/bin/python3"),
            arguments: [fixture.path, "notify-account-on-initialize"]
        )
        let recursiveNotification = expectation(description: "Metadata reads must not broadcast account changes")
        recursiveNotification.isInverted = true
        let observer = NotificationCenter.default.addObserver(
            forName: .codexAccountChanged, object: nil, queue: .main
        ) { _ in recursiveNotification.fulfill() }
        defer { NotificationCenter.default.removeObserver(observer) }
        let identity = try await CodexAccountReader.identity(settings: settings)
        XCTAssertTrue(identity.connected)
        XCTAssertEqual(identity.email, "fixture@example.test")
        XCTAssertNil(identity.primary)
        let details = try await CodexAccountReader.snapshot(settings: settings)
        XCTAssertTrue(details.connected)
        XCTAssertEqual(details.primary?.title, "5-hour window")
        XCTAssertEqual(details.secondary?.title, "7-day window")
        await fulfillment(of: [recursiveNotification], timeout: 0.2)
    }

    @MainActor
    func testNativeAuthenticationRejectionNotifiesAccountOwner() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SetupAuthNotification-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/codex_app_server.py")
        let settings = CodexRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: root.appendingPathComponent("Scratch"),
            executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [fixture.path, "revoked-account"])
        let changed = expectation(description: "Rejected native identity requests a shared account recheck")
        let observer = NotificationCenter.default.addObserver(forName: .codexAccountChanged, object: nil, queue: .main) { _ in changed.fulfill() }
        defer { NotificationCenter.default.removeObserver(observer) }
        let client = CodexClient(settings: settings)
        do { _ = try await client.accountIdentity(); XCTFail("Revoked identity must fail") }
        catch { XCTAssertEqual(error as? CodexAgentError, .signInRequired) }
        await fulfillment(of: [changed], timeout: 2)
        await client.close()
    }

    @MainActor
    func testRefreshDoesNotRemovePreviouslyLoadedQuotaOrActivity() async {
        let account: CodexJSON = .object([
            "account": .object(["type": .string("chatgpt"),
                                "email": .string("connected@example.test"), "planType": .string("plus")])
        ])
        let identity = CodexAccountSnapshot(account: account, limits: nil, usage: nil)
        let details = CodexAccountSnapshot(
            account: account,
            limits: .object(["rateLimits": .object(["primary": .object([
                "usedPercent": .integer(25), "windowDurationMins": .integer(300)])])]),
            usage: .object(["dailyUsageBuckets": .array([.object([:])])]))
        let pending = PendingAccountDetails()
        var reads = 0
        let store = CodexAccountStore(
            readIdentity: { identity },
            read: {
                reads += 1
                return reads == 1 ? details : await pending.read()
            },
            login: { URL(string: "https://example.test")! }, logout: {})
        store.refresh()
        for _ in 0..<500 where store.isRefreshing { await Task.yield() }
        XCTAssertEqual(store.snapshot?.primary?.title, "5-hour window")
        XCTAssertEqual(store.snapshot?.dailyBucketCount, 1)
        store.refresh()
        for _ in 0..<500 where !pending.waiting { await Task.yield() }
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.snapshot?.primary?.title, "5-hour window")
        XCTAssertEqual(store.snapshot?.dailyBucketCount, 1)
        pending.finish(details)
        for _ in 0..<500 where store.isRefreshing { await Task.yield() }
        XCTAssertFalse(store.isRefreshing)
    }

    @MainActor
    func testNativeAccountViewRendersConnectedIdentity() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Window server unavailable") }
        let identity = CodexAccountSnapshot(
            account: .object(["account": .object([
                "type": .string("chatgpt"), "email": .string("connected@example.test"),
                "planType": .string("plus")]), "requiresOpenaiAuth": .bool(true)]),
            limits: nil, usage: nil)
        let store = CodexAccountStore(readIdentity: { identity }, read: { identity },
                                      login: { URL(string: "https://example.test")! }, logout: {})
        store.refresh()
        for _ in 0..<500 where store.snapshot == nil { await Task.yield() }
        XCTAssertTrue(store.snapshot?.connected == true)
        let size = CGSize(width: 580, height: 650)
        let host = NSHostingView(rootView: AccountSettingsView(account: store))
        host.sizingOptions = []
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        let window = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        try await Task.sleep(for: .milliseconds(180))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(data.count, 1000)
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-account-native-visual-" + UUID().uuidString + ".png")
        try data.write(to: output)
        print("ACCOUNT_VISUAL_SCREENSHOT=" + output.path)
    }

    @MainActor
    func testAuthenticatedIdentityAppearsWhileQuotaRequestIsStillPending() async {
        let identity = CodexAccountSnapshot(
            account: .object(["account": .object([
                "type": .string("chatgpt"), "email": .string("connected@example.test"),
                "planType": .string("plus")]), "requiresOpenaiAuth": .bool(true)]),
            limits: nil, usage: nil)
        let pending = PendingAccountDetails()
        let store = CodexAccountStore(
            readIdentity: { identity },
            read: { await pending.read() },
            login: { URL(string: "https://example.test")! },
            logout: {})
        store.refresh()
        for _ in 0..<500 where store.snapshot == nil || !pending.waiting {
            await Task.yield()
        }
        XCTAssertTrue(store.snapshot?.connected == true)
        XCTAssertEqual(store.snapshot?.email, "connected@example.test")
        XCTAssertTrue(store.isRefreshing, "Details should still be loading")
        pending.finish(identity)
        for _ in 0..<500 where store.isRefreshing { await Task.yield() }
        XCTAssertFalse(store.isRefreshing)
    }

    @MainActor
    func testRevokedSignInOffersRecoveryUntilIdentityIsConfirmed() async {
        let identity = CodexAccountSnapshot(account: .object(["account": .object([
            "type": .string("chatgpt"), "email": .string("fixture@example.test")
        ])]), limits: nil, usage: nil)
        var failure: CodexAgentError? = .signInRequired
        var browserURL: URL?
        let url = URL(string: "https://example.test/reconnect")!
        let store = CodexAccountStore(readIdentity: {
            if let failure { throw failure }
            return identity
        }, read: { identity }, login: { url }, logout: {
            XCTFail("Reconnecting must not sign out first")
        }, openLoginURL: { browserURL = $0; return true })

        store.refresh()
        for _ in 0..<500 where store.isRefreshing { await Task.yield() }
        XCTAssertNil(store.snapshot)
        XCTAssertTrue(store.requiresSignIn)
        failure = .timedOut
        store.refresh()
        for _ in 0..<500 where store.isRefreshing { await Task.yield() }
        if case .failed = store.identityState {} else { XCTFail("A network error must remain distinct from signed out") }
        XCTAssertNotEqual(store.identityState, .connected)
        store.signIn()
        for _ in 0..<500 where store.isChangingAccount { await Task.yield() }
        XCTAssertEqual(browserURL, url)
        XCTAssertTrue(store.isAwaitingLogin)
        XCTAssertNotEqual(store.identityState, .connected, "Opening the browser is not proof of login")
        failure = nil
        store.refresh()
        for _ in 0..<500 where store.isRefreshing { await Task.yield() }
        XCTAssertEqual(store.snapshot, identity)
        XCTAssertFalse(store.isAwaitingLogin)
        XCTAssertFalse(store.requiresSignIn)

        failure = .signInRequired
        store.refresh()
        for _ in 0..<500 where store.isRefreshing { await Task.yield() }
        XCTAssertEqual(store.snapshot, identity, "Keep the last identity while the UI offers recovery")
        XCTAssertTrue(store.requiresSignIn)
    }

    @MainActor
    func testAccountStoreKeepsPreviousSnapshotVisibleOnTransientReadError() async {
        var shouldFail = false
        let store = CodexAccountStore(
            read: {
                if shouldFail { throw CodexAgentError.timedOut }
                return CodexAccountSnapshot(account: .object([
                    "account": .object(["type": .string("chatgpt"), "email": .string("fixture@example.test")]),
                    "requiresOpenaiAuth": .bool(true)
                ]), limits: nil, usage: nil)
            },
            login: { URL(string: "https://example.test")! },
            logout: {}
        )
        store.refresh()
        for _ in 0..<100 where store.isRefreshing { await Task.yield() }
        XCTAssertTrue(store.snapshot?.connected == true)
        shouldFail = true
        store.refresh()
        for _ in 0..<100 where store.isRefreshing { await Task.yield() }
        XCTAssertEqual(store.snapshot?.email, "fixture@example.test")
        XCTAssertNotNil(store.error)
        XCTAssertFalse(store.requiresSignIn)
    }

    @MainActor
    func testSetupIdentityCoalescesAndDoesNotWaitForUsageOrStartLogin() async {
        let pending = PendingAccountDetails()
        let identity = CodexAccountSnapshot(account: .object(["account": .object(["type": .string("chatgpt")])]), limits: nil, usage: nil)
        var reads = 0, details = 0, logins = 0
        let store = CodexAccountStore(readIdentity: { reads += 1; return await pending.read() },
            read: { details += 1; return identity }, login: { logins += 1; throw CancellationError() }, logout: {})
        XCTAssertEqual(store.identityState, .unchecked)
        store.refresh(includeDetails: false); store.refresh(includeDetails: false)
        for _ in 0..<1000 where !pending.waiting { await Task.yield() }
        XCTAssertEqual(store.identityState, .checking); XCTAssertFalse(store.requiresSignIn)
        XCTAssertEqual(reads, 1); XCTAssertEqual(details, 0); XCTAssertEqual(logins, 0)
        pending.finish(identity)
        for _ in 0..<1000 where store.isRefreshing { await Task.yield() }
        XCTAssertEqual(store.identityState, .connected)
        XCTAssertEqual(reads, 1); XCTAssertEqual(details, 0); XCTAssertEqual(logins, 0)
        store.shutdown()
    }

    @MainActor
    func testLateIdentityAfterShutdownCannotConnectOrOpenBrowser() async {
        let pending = PendingAccountDetails()
        let identity = CodexAccountSnapshot(account: .object(["account": .object(["type": .string("chatgpt")])]), limits: nil, usage: nil)
        let store = CodexAccountStore(readIdentity: { await pending.read() }, read: { identity },
            login: { XCTFail("No implicit login"); throw CancellationError() }, logout: {})
        store.refresh(includeDetails: false)
        for _ in 0..<1000 where !pending.waiting { await Task.yield() }
        store.shutdown(); pending.finish(identity)
        for _ in 0..<100 { await Task.yield() }
        XCTAssertNotEqual(store.identityState, .connected); XCTAssertNil(store.snapshot)
    }

    @MainActor
    func testQuitDuringBrowserLoginPreventsLateURLFromOpening() async {
        var continuation: CheckedContinuation<URL, Never>?
        var opened = false
        let store = CodexAccountStore(read: { throw CancellationError() },
            login: { await withCheckedContinuation { continuation = $0 } }, logout: {},
            openLoginURL: { _ in opened = true; return true })
        store.signIn()
        for _ in 0..<1000 where continuation == nil { await Task.yield() }
        XCTAssertNotNil(continuation)
        store.shutdown()
        continuation?.resume(returning: URL(string: "https://example.test/login")!)
        for _ in 0..<100 { await Task.yield() }
        XCTAssertFalse(opened); XCTAssertFalse(store.isAwaitingLogin)
    }

    @MainActor
    func testIdentityTimeoutIsFailureInsteadOfSignedOutAndCanRetry() async {
        var slow = true
        let identity = CodexAccountSnapshot(account: .object(["account": .object(["type": .string("chatgpt")])]), limits: nil, usage: nil)
        let store = CodexAccountStore(readIdentity: {
            if slow { try await Task.sleep(for: .seconds(10)) }
            return identity
        }, read: { identity }, login: { throw CancellationError() }, logout: {}, identityDeadline: .milliseconds(10))
        store.refresh(includeDetails: false)
        try? await Task.sleep(for: .milliseconds(60))
        if case .failed = store.identityState {} else { XCTFail("Timeout must produce an actionable failure") }
        XCTAssertFalse(store.requiresSignIn); XCTAssertFalse(store.isRefreshing)
        slow = false; store.refresh(includeDetails: false)
        for _ in 0..<1000 where store.isRefreshing { await Task.yield() }
        XCTAssertEqual(store.identityState, .connected)
        store.shutdown()
    }

    func testFreeAccountPreservesThirtyDayWindowWithoutInventingWeeklyLimit() {
        let account: CodexJSON = .object([
            "account": .object(["type": .string("chatgpt"), "email": .string("relay@example.com"),
                                "planType": .string("free")]),
            "requiresOpenaiAuth": .bool(true)
        ])
        let limits: CodexJSON = .object(["rateLimits": .object([
            "primary": .object(["usedPercent": .integer(0), "windowDurationMins": .integer(43_200),
                                "resetsAt": .integer(1_800_000_000)]),
            "secondary": .null
        ])])
        let snapshot = CodexAccountSnapshot(account: account, limits: limits, usage: nil)
        XCTAssertEqual(snapshot.email, "relay@example.com")
        XCTAssertEqual(snapshot.plan, "free")
        XCTAssertEqual(snapshot.primary?.title, "30-day window")
        XCTAssertNil(snapshot.secondary)
        XCTAssertNil(snapshot.dailyBucketCount)
        XCTAssertTrue(snapshot.connected)
    }

    func testPlusAccountSupportsBothQuotaWindowsUsageAndCredits() {
        let account: CodexJSON = .object([
            "account": .object(["type": .string("chatgpt"), "planType": .string("plus")]),
            "requiresOpenaiAuth": .bool(true)
        ])
        let limit: CodexJSON = .object([
            "primary": .object(["usedPercent": .number(15.3), "windowDurationMins": .integer(300)]),
            "secondary": .object(["usedPercent": .integer(53), "windowDurationMins": .integer(10_080)]),
            "credits": .object(["hasCredits": .bool(true), "unlimited": .bool(false), "balance": .string("12")])
        ])
        let usage: CodexJSON = .object([
            "summary": .object(["lifetimeTokens": .integer(123_456)]),
            "dailyUsageBuckets": .array([.object([:]), .object([:])])
        ])
        let snapshot = CodexAccountSnapshot(account: account,
                                            limits: .object(["rateLimits": .null,
                                                             "rateLimitsByLimitId": .object(["codex": limit])]),
                                            usage: usage)
        XCTAssertEqual(snapshot.primary?.title, "5-hour window")
        XCTAssertEqual(snapshot.primary?.usedPercent, 15.3)
        XCTAssertEqual(snapshot.secondary?.title, "7-day window")
        XCTAssertEqual(snapshot.lifetimeTokens, 123_456)
        XCTAssertEqual(snapshot.dailyBucketCount, 2)
        XCTAssertEqual(snapshot.credits, "12")
    }

    func testSignedOutAndMalformedQuotaRemainUnavailable() {
        let signedOut = CodexAccountSnapshot(account: .object(["account": .null, "requiresOpenaiAuth": .bool(true)]),
                                             limits: nil, usage: nil)
        XCTAssertFalse(signedOut.connected)
        XCTAssertNil(signedOut.primary)
        XCTAssertNil(signedOut.lifetimeTokens)
        let invalid = CodexAccountSnapshot.Window(.object(["usedPercent": .string("not a number")]))
        XCTAssertNil(invalid)
    }
}

@MainActor
private final class PendingAccountDetails {
    private var continuation: CheckedContinuation<CodexAccountSnapshot, Never>?
    var waiting: Bool { continuation != nil }
    func read() async -> CodexAccountSnapshot {
        await withCheckedContinuation { continuation = $0 }
    }
    func finish(_ result: CodexAccountSnapshot) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}
