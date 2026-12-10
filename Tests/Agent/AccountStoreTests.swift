import Synchronization
import XCTest
@testable import Oko

@MainActor
final class AccountStoreTests: XCTestCase {
    private func makeSummary(signedIn: Bool, permitsInference: Bool = true, signingIn: Bool = false, issue: String? = nil, email: String? = "user@example.com") -> ChatGPTAccountSummary {
        ChatGPTAccountSummary(accounts: [], activeID: nil, email: signedIn ? email : nil, signedIn: signedIn,
                              permitsInference: permitsInference, signingIn: signingIn, model: nil, message: nil, issue: issue)
    }

    func testRefreshTransitionsBetweenConnectedSignedOutAndFailed() async throws {
        var current = makeSummary(signedIn: true)
        let store = AccountStore(
            read: { .init(summary: current) },
            login: { URL(string: "https://chatgpt.com/auth")! },
            logout: { current = self.makeSummary(signedIn: false, permitsInference: false) }
        )
        store.refresh()
        for _ in 0..<100 where store.isRefreshing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.identityState, .connected)
        XCTAssertEqual(store.snapshot?.email, "user@example.com")

        store.signOut()
        for _ in 0..<100 where store.isChangingAccount { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.identityState, .signedOut)
        XCTAssertNil(store.snapshot?.email)
    }

    func testSignInOpensURLAndCancelStopsWaiting() async throws {
        var opened: URL?
        var cancelled = false
        let store = AccountStore(
            read: { .init(summary: self.makeSummary(signedIn: false, permitsInference: false)) },
            login: { URL(string: "https://chatgpt.com/auth/login")! },
            logout: {},
            cancelLogin: { cancelled = true },
            openLoginURL: { opened = $0; return true }
        )
        var waits: [Bool] = []
        store.onLoginWaitChange = { [unowned store] in waits.append(store.isAwaitingLogin) }
        store.signIn()
        for _ in 0..<100 where store.isChangingAccount { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(opened?.absoluteString, "https://chatgpt.com/auth/login")
        XCTAssertTrue(store.isAwaitingLogin)
        XCTAssertEqual(waits, [true], "Setup hears that the browser is open")

        store.cancelSignIn()
        for _ in 0..<100 where store.isChangingAccount || store.isRefreshing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(cancelled)
        XCTAssertFalse(store.isAwaitingLogin)
        XCTAssertEqual(waits, [true, false])
    }

    func testRefreshClearsAwaitingLoginBeforePublishingConnectedIdentity() async throws {
        let current = Mutex(makeSummary(signedIn: false, permitsInference: false, signingIn: true))
        let store = AccountStore(
            read: { .init(summary: current.withLock { $0 }) },
            login: { URL(string: "https://chatgpt.com/auth")! },
            logout: {},
            openLoginURL: { _ in true }
        )
        var observedStates: [(AccountStore.IdentityState, Bool)] = []
        store.onIdentityChange = { [unowned store] in
            observedStates.append((store.identityState, store.isAwaitingLogin))
        }
        store.signIn()
        for _ in 0..<100 where store.isChangingAccount { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(store.isAwaitingLogin)

        current.withLock { $0 = makeSummary(signedIn: true, permitsInference: true, signingIn: false) }
        var completed = false
        store.onLoginComplete = { completed = true }
        store.refresh()
        for _ in 0..<100 where store.isRefreshing { try await Task.sleep(for: .milliseconds(10)) }

        XCTAssertTrue(completed)
        XCTAssertEqual(observedStates.last?.0, .connected)
        XCTAssertEqual(observedStates.last?.1, false)
    }
}
