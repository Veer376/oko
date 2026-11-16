import AppKit
import Combine

/// Account presentation state belongs to the settings feature, never to a model turn.
/// Operations are injected by the selected runtime. This store sees no credentials.
@MainActor
final class CodexAccountStore: ObservableObject {
    @Published private(set) var snapshot: CodexAccountSnapshot?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isChangingAccount = false
    @Published private(set) var isAwaitingLogin = false
    enum IdentityState: Equatable { case unchecked, checking, signedOut, connected, failed(String) }
    @Published private(set) var identityState = IdentityState.unchecked {
        didSet { if oldValue != identityState { onIdentityChange?() } }
    }
    var requiresSignIn: Bool { identityState == .signedOut }
    var onIdentityChange: (() -> Void)?
    var onLoginComplete: (() -> Void)?
    @Published private(set) var error: String?
    @Published private(set) var message: String?
    let isHarness: Bool

    private let read: @MainActor () async throws -> CodexAccountSnapshot
    private let readIdentity: (@MainActor () async throws -> CodexAccountSnapshot)?
    private let login: @MainActor () async throws -> URL
    private let logout: @MainActor () async throws -> Void
    private let openLoginURL: @MainActor (URL) -> Bool
    private let loginRegistration: (@MainActor (String?, Bool) async throws -> URL)?
    private let cancelLogin: (@MainActor () async -> Void)?
    private var authWatch: Task<Void, Never>?
    private var revision = UUID()
    private var detailsRequested = false
    private var refreshTask: Task<Void, Never>?
    private var accountTask: Task<Void, Never>?
    private let identityDeadline: Duration

    init(readIdentity: (@MainActor () async throws -> CodexAccountSnapshot)? = nil,
         read: @escaping @MainActor () async throws -> CodexAccountSnapshot,
         login: @escaping @MainActor () async throws -> URL,
         logout: @escaping @MainActor () async throws -> Void,
         isHarness: Bool = false,
         loginRegistration: (@MainActor (String?, Bool) async throws -> URL)? = nil,
         cancelLogin: (@MainActor () async -> Void)? = nil,
         identityDeadline: Duration = .seconds(20),
         openLoginURL: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.readIdentity = readIdentity; self.read = read; self.login = login; self.logout = logout
        self.openLoginURL = openLoginURL; self.identityDeadline = identityDeadline
        self.isHarness = isHarness; self.loginRegistration = loginRegistration; self.cancelLogin = cancelLogin
    }

    /// Setup only needs identity; usage loads independently for Account settings.
    /// Concurrent callers share one read instead of enqueueing another refresh.
    func refresh(includeDetails: Bool = true) {
        detailsRequested = detailsRequested || includeDetails
        guard !isRefreshing && !isChangingAccount else { return }
        isRefreshing = true
        if identityState != .connected { identityState = .checking }
        let token = revision
        refreshTask = Task { [weak self] in
            guard let self else { return }
            do {
                let identity = try await boundedIdentity()
                guard token == revision, !Task.isCancelled else { return }
                if isHarness || snapshot?.email != identity.email || snapshot?.authType != identity.authType || snapshot?.connected != identity.connected {
                    snapshot = identity
                }
                error = nil
                if let harness = identity.harness {
                    if let issue = harness.issue { error = issue; identityState = .failed(issue) }
                    else { identityState = harness.permitsInference && !harness.signingIn ? .connected : .signedOut }
                } else { identityState = identity.authType == "chatgpt" ? .connected : .signedOut }
                if isHarness { message = identity.harness?.message }
                if isAwaitingLogin && (isHarness ? identity.harness?.signingIn == false : identityState == .connected) {
                    isAwaitingLogin = false; authWatch?.cancel(); authWatch = nil
                    if !isHarness { message = "Codex account connected." }
                    onLoginComplete?()
                }
                if detailsRequested && identityState == .connected && !isHarness {
                    detailsRequested = false
                    // A details failure does not erase a verified identity.
                    do {
                        let updated = readIdentity == nil ? identity : try await read()
                        guard token == revision, !Task.isCancelled else { return }
                        snapshot = updated
                        if updated.authType != "chatgpt" { identityState = .signedOut }
                    } catch {
                        guard token == revision, !Task.isCancelled else { return }
                        self.error = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
                        if (error as? CodexAgentError) == .signInRequired { identityState = .signedOut }
                    }
                }
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                let text = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
                self.error = text
                identityState = (error as? CodexAgentError) == .signInRequired ? .signedOut : .failed(text)
                if isHarness { isAwaitingLogin = false; authWatch?.cancel(); authWatch = nil }
            }
            guard token == revision else { return }
            detailsRequested = false; isRefreshing = false; refreshTask = nil
        }
    }

    private func boundedIdentity() async throws -> CodexAccountSnapshot {
        let reader = readIdentity ?? read, deadline = identityDeadline
        return try await withThrowingTaskGroup(of: CodexAccountSnapshot.self) { group in
            group.addTask { try await reader() }
            group.addTask {
                try await Task.sleep(for: deadline)
                throw CodexAgentError.timedOut
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    func shutdown() {
        revision = UUID(); refreshTask?.cancel(); refreshTask = nil
        accountTask?.cancel(); accountTask = nil
        authWatch?.cancel(); authWatch = nil
        isRefreshing = false; isChangingAccount = false; isAwaitingLogin = false; detailsRequested = false
    }

    func signIn(switching: Bool = false, registrationID: String? = nil, adding: Bool = false) {
        guard !isChangingAccount else { return }
        isChangingAccount = true
        authWatch?.cancel(); authWatch = nil
        isAwaitingLogin = false
        revision = UUID() // invalidate an in-flight account read
        refreshTask?.cancel(); refreshTask = nil; isRefreshing = false
        identityState = .checking
        message = nil; error = nil
        let token = revision
        accountTask = Task { [weak self] in
            guard let self else { return }
            do {
                if switching && !isHarness {
                    try await logout()
                    guard token == revision, !Task.isCancelled else { return }
                    snapshot = nil
                }
                let url: URL
                if let loginRegistration { url = try await loginRegistration(registrationID, adding || switching) }
                else { url = try await login() }
                guard token == revision, !Task.isCancelled else { return }
                guard openLoginURL(url) else {
                    await cancelLogin?()
                    throw CodexAgentError.localRequestFailed("Could not open the ChatGPT sign-in URL.")
                }
                isAwaitingLogin = true
                message = "Finish sign-in in your browser. Account details will update here."
                watchLogin()
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                self.error = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
                identityState = .failed(self.error ?? "Could not sign in.")
            }
            guard token == revision, !Task.isCancelled else { return }
            isChangingAccount = false; accountTask = nil
            if detailsRequested { refresh(includeDetails: false) }
        }
    }

    func signOut() {
        guard !isChangingAccount else { return }
        isChangingAccount = true
        authWatch?.cancel(); authWatch = nil; isAwaitingLogin = false
        revision = UUID()
        refreshTask?.cancel(); refreshTask = nil; isRefreshing = false
        identityState = .checking
        message = nil; error = nil
        let token = revision
        accountTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await logout()
                guard token == revision, !Task.isCancelled else { return }
                snapshot = nil
                identityState = .signedOut
                message = "Signed out of \(AppBrand.displayName)'s \(isHarness ? "ChatGPT" : "Codex") integration."
                if isHarness {
                    let updated = try await read()
                    guard token == revision, !Task.isCancelled else { return }
                    snapshot = updated; message = updated.harness?.message
                }
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                self.error = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
                identityState = .failed(self.error ?? "Could not sign out.")
            }
            guard token == revision, !Task.isCancelled else { return }
            isChangingAccount = false; accountTask = nil
            if detailsRequested { refresh(includeDetails: false) }
        }
    }

    func stopWatchingLogin() {
        authWatch?.cancel()
        authWatch = nil
    }

    func cancelSignIn() {
        guard isHarness, !isChangingAccount else { return }
        revision = UUID(); authWatch?.cancel(); authWatch = nil
        refreshTask?.cancel(); refreshTask = nil; isRefreshing = false
        isAwaitingLogin = false; isChangingAccount = true
        accountTask = Task { [weak self] in
            guard let self else { return }
            await cancelLogin?()
            guard !Task.isCancelled else { return }
            isChangingAccount = false; accountTask = nil
            message = "Sign-in cancelled."; refresh(includeDetails: false)
        }
    }

    private func watchLogin() {
        authWatch?.cancel()
        let attempts = isHarness ? 80 : 30
        authWatch = Task { [weak self] in
            // Bounded polling also catches a browser callback completed while
            // Oko was inactive. Account notifications trigger faster reads.
            for _ in 0..<attempts {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                guard let self, isAwaitingLogin, !Task.isCancelled else { return }
                refresh(includeDetails: false)
            }
            guard let self, isAwaitingLogin else { return }
            isAwaitingLogin = false
            message = "Sign-in not confirmed. You can refresh or try connecting again."
            identityState = .failed(message!)
        }
    }
}
