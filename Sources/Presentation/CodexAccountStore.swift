import AppKit
import Combine

/// Account presentation state belongs to the settings feature, never to a model turn.
/// All operations use the existing Codex worker; no credentials are read or copied.
@MainActor
final class CodexAccountStore: ObservableObject {
    @Published private(set) var snapshot: CodexAccountSnapshot?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isChangingAccount = false
    @Published private(set) var isAwaitingLogin = false
    @Published private(set) var requiresSignIn = false
    @Published private(set) var error: String?
    @Published private(set) var message: String?

    private let read: @MainActor () async throws -> CodexAccountSnapshot
    private let readIdentity: (@MainActor () async throws -> CodexAccountSnapshot)?
    private let login: @MainActor () async throws -> URL
    private let logout: @MainActor () async throws -> Void
    private let openLoginURL: @MainActor (URL) -> Bool
    private var authWatch: Task<Void, Never>?
    private var revision = UUID()
    private var refreshQueued = false

    init(readIdentity: (@MainActor () async throws -> CodexAccountSnapshot)? = nil,
         read: @escaping @MainActor () async throws -> CodexAccountSnapshot,
         login: @escaping @MainActor () async throws -> URL,
         logout: @escaping @MainActor () async throws -> Void,
         openLoginURL: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.readIdentity = readIdentity; self.read = read; self.login = login; self.logout = logout
        self.openLoginURL = openLoginURL
    }

    func refresh() {
        guard !isRefreshing && !isChangingAccount else {
            refreshQueued = true
            return
        }
        isRefreshing = true
        let token = revision
        Task { [weak self] in
            guard let self else { return }
            do {
                var shouldLoadDetails = true
                // Show the authenticated identity as soon as account/read
                // succeeds; quota/usage RPCs must not delay 'Connected'.
                if let readIdentity {
                    let identity = try await readIdentity()
                    guard token == revision else { return }
                    // Preserve the last fully loaded quota/activity when an
                    // ordinary refresh confirms the same authenticated user.
                    // Publishing identity-only data on every read causes the
                    // allowance and activity rows to repeatedly disappear.
                    if snapshot?.email != identity.email ||
                        snapshot?.authType != identity.authType ||
                        snapshot?.connected != identity.connected {
                        snapshot = identity
                    }
                    requiresSignIn = false; error = nil
                    shouldLoadDetails = identity.connected
                    if isAwaitingLogin && identity.connected {
                        isAwaitingLogin = false
                        authWatch?.cancel(); authWatch = nil
                        message = "Codex account connected."
                    }
                }
                if shouldLoadDetails {
                    let updated = try await read()
                    guard token == revision else { return }
                    snapshot = updated
                    requiresSignIn = false; error = nil
                    if isAwaitingLogin && updated.connected {
                        isAwaitingLogin = false
                        authWatch?.cancel(); authWatch = nil
                        message = "Codex account connected."
                    }
                }
            } catch {
                guard token == revision else { return }
                // Preserve the snapshot for transient errors. A rejected sign-in
                // remains actionable even if a subsequent request fails for another reason.
                if (error as? CodexAgentError) == .signInRequired { requiresSignIn = true }
                self.error = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
            }
            if token == revision {
                isRefreshing = false
                if refreshQueued {
                    refreshQueued = false
                    refresh()
                }
            }
        }
    }

    func signIn(switching: Bool = false) {
        guard !isChangingAccount else { return }
        isChangingAccount = true
        authWatch?.cancel(); authWatch = nil
        isAwaitingLogin = false
        revision = UUID() // invalidate an in-flight account read
        isRefreshing = false
        message = nil; error = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                if switching {
                    try await logout()
                    snapshot = nil
                }
                let url = try await login()
                guard openLoginURL(url) else {
                    throw CodexAgentError.turnFailed("Could not open the Codex sign-in URL.")
                }
                isAwaitingLogin = true
                message = "Finish sign-in in your browser. Account details will update here."
                watchLogin()
            } catch {
                self.error = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
                refreshQueued = true
            }
            isChangingAccount = false
            if refreshQueued {
                refreshQueued = false
                refresh()
            }
        }
    }

    func signOut() {
        guard !isChangingAccount else { return }
        isChangingAccount = true
        authWatch?.cancel(); authWatch = nil; isAwaitingLogin = false
        revision = UUID()
        isRefreshing = false
        message = nil; error = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                try await logout()
                snapshot = nil
                requiresSignIn = false
                message = "Signed out of \(AppBrand.displayName)'s Codex integration."
            } catch {
                self.error = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
            }
            isChangingAccount = false
            if refreshQueued {
                refreshQueued = false
                refresh()
            }
        }
    }

    func stopWatchingLogin() {
        authWatch?.cancel()
        authWatch = nil
    }

    private func watchLogin() {
        authWatch?.cancel()
        authWatch = Task { [weak self] in
            // Bounded polling also catches a browser callback completed while
            // Oko was inactive. Account notifications trigger faster reads.
            for _ in 0..<30 {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                guard let self, isAwaitingLogin, !Task.isCancelled else { return }
                refresh()
            }
            guard let self, isAwaitingLogin else { return }
            isAwaitingLogin = false
            message = "Sign-in not confirmed. You can refresh or try connecting again."
        }
    }
}
