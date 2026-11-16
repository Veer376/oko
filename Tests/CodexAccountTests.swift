import XCTest
@testable import Oko

final class CodexAccountTests: XCTestCase {
    @MainActor
    func testHarnessLoginWaitsForVerifiedCompletionAndShowsCatalogFailureWithoutLosingAccount() async {
        let registrations: [ChatGPTAccountSummary.Registration] = [.init(id: "fixture-account", label: "Fixture · Account 1")]
        var summary = ChatGPTAccountSummary(accounts: registrations, activeID: "fixture-account", email: "fixture@example.invalid",
            signedIn: true, permitsInference: true, signingIn: false, model: nil, message: nil)
        var selected: String?, completed = 0, cancelled = 0
        let store = CodexAccountStore(read: { .init(harness: summary) },
            login: { XCTFail("Native login invoked"); throw CancellationError() },
            logout: { XCTFail("Switch must not erase the old registration") }, isHarness: true,
            loginRegistration: { id, adding in
                selected = id; XCTAssertFalse(adding)
                summary = .init(accounts: registrations, activeID: "fixture-account", email: "fixture@example.invalid",
                    signedIn: true, permitsInference: true, signingIn: true, model: nil, message: nil)
                return URL(string: "https://auth.openai.com/api/accounts/authorize")!
            }, cancelLogin: { cancelled += 1 }, openLoginURL: { _ in true })
        store.onLoginComplete = { completed += 1 }
        store.signIn(registrationID: "fixture-account")
        for _ in 0..<1000 where store.isChangingAccount { await Task.yield() }
        XCTAssertEqual(selected, "fixture-account")
        store.refresh()
        for _ in 0..<1000 where store.isRefreshing { await Task.yield() }
        XCTAssertTrue(store.isAwaitingLogin); XCTAssertNotEqual(store.identityState, .connected)
        XCTAssertEqual(completed, 0)
        summary = .init(accounts: registrations, activeID: "fixture-account", email: "fixture@example.invalid",
            signedIn: true, permitsInference: true, signingIn: false, model: nil, message: nil, issue: "Catalog temporarily unavailable")
        store.refresh()
        for _ in 0..<1000 where store.isRefreshing { await Task.yield() }
        XCTAssertFalse(store.isAwaitingLogin)
        XCTAssertEqual(store.identityState, .failed("Catalog temporarily unavailable"))
        XCTAssertEqual(store.snapshot?.harness?.accounts, registrations)
        XCTAssertEqual(completed, 1)
        store.signIn(registrationID: "fixture-account")
        for _ in 0..<1000 where store.isChangingAccount { await Task.yield() }
        store.cancelSignIn()
        for _ in 0..<1000 where store.isChangingAccount || store.isRefreshing { await Task.yield() }
        XCTAssertEqual(cancelled, 1); XCTAssertFalse(store.isAwaitingLogin)
        store.shutdown()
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
