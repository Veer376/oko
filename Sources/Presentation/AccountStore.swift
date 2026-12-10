import AppKit
import Combine

/// Account presentation state belongs to the settings feature, never to a model turn.
/// Operations are injected by the runtime's ChatGPT authorization session. This store sees no credentials.
@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var snapshot: AccountSnapshot?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isChangingAccount = false
    /// True from opening the browser sign-in until it completes, fails or is cancelled.
    @Published private(set) var isAwaitingLogin = false {
        didSet { if oldValue != isAwaitingLogin { onLoginWaitChange?() } }
    }
    enum IdentityState: Equatable { case unchecked, checking, signedOut, connected, failed(String) }
    @Published private(set) var identityState = IdentityState.unchecked {
        didSet { if oldValue != identityState { onIdentityChange?() } }
    }
    var requiresSignIn: Bool { identityState == .signedOut }
    var onIdentityChange: (() -> Void)?
    var onLoginComplete: (() -> Void)?
    var onLoginWaitChange: (() -> Void)?
    @Published private(set) var error: String?
    @Published private(set) var message: String?

    private let read: @MainActor () async throws -> AccountSnapshot
    private let readIdentity: (@MainActor () async throws -> AccountSnapshot)?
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

    init(readIdentity: (@MainActor () async throws -> AccountSnapshot)? = nil,
         read: @escaping @MainActor () async throws -> AccountSnapshot,
         login: @escaping @MainActor () async throws -> URL,
         logout: @escaping @MainActor () async throws -> Void,
         loginRegistration: (@MainActor (String?, Bool) async throws -> URL)? = nil,
         cancelLogin: (@MainActor () async -> Void)? = nil,
         identityDeadline: Duration = .seconds(50),
         openLoginURL: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.readIdentity = readIdentity; self.read = read; self.login = login; self.logout = logout
        self.openLoginURL = openLoginURL; self.identityDeadline = identityDeadline
        self.loginRegistration = loginRegistration; self.cancelLogin = cancelLogin
    }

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
                snapshot = identity
                error = nil
                let completedLogin = isAwaitingLogin && !identity.summary.signingIn
                if completedLogin {
                    isAwaitingLogin = false; authWatch?.cancel(); authWatch = nil
                }
                if let issue = identity.summary.issue {
                    error = issue; identityState = .failed(issue)
                } else {
                    identityState = identity.summary.permitsInference && !identity.summary.signingIn ? .connected : .signedOut
                }
                message = identity.summary.message
                if completedLogin { onLoginComplete?() }
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                let text = (error as? AgentError)?.userMessage ?? error.localizedDescription
                self.error = text
                isAwaitingLogin = false; authWatch?.cancel(); authWatch = nil
                identityState = (error as? AgentError) == .signInRequired ? .signedOut : .failed(text)
            }
            guard token == revision else { return }
            detailsRequested = false; isRefreshing = false; refreshTask = nil
        }
    }

    private func boundedIdentity() async throws -> AccountSnapshot {
        let reader = readIdentity ?? read, deadline = identityDeadline
        return try await withThrowingTaskGroup(of: AccountSnapshot.self) { group in
            group.addTask { try await reader() }
            group.addTask {
                try await Task.sleep(for: deadline)
                throw AgentError.timedOut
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
        revision = UUID()
        refreshTask?.cancel(); refreshTask = nil; isRefreshing = false
        identityState = .checking
        message = nil; error = nil
        let token = revision
        accountTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url: URL
                if let loginRegistration { url = try await loginRegistration(registrationID, adding || switching) }
                else { url = try await login() }
                guard token == revision, !Task.isCancelled else { return }
                guard openLoginURL(url) else {
                    await cancelLogin?()
                    throw AgentError.localRequestFailed("Could not open the ChatGPT sign-in URL.")
                }
                isAwaitingLogin = true
                message = "Finish sign-in in your browser. Account details will update here."
                watchLogin()
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                self.error = (error as? AgentError)?.userMessage ?? error.localizedDescription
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
                message = "Signed out of \(AppBrand.displayName)'s ChatGPT integration."
                let updated = try await read()
                guard token == revision, !Task.isCancelled else { return }
                snapshot = updated; message = updated.summary.message
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                self.error = (error as? AgentError)?.userMessage ?? error.localizedDescription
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
        guard !isChangingAccount else { return }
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
        authWatch = Task { [weak self] in
            for _ in 0..<80 {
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
