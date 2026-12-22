import Foundation

enum ChatGPTAuthError: Error, LocalizedError, Equatable {
    case storage, inUse, callback, timedOut, identity, declined, signInRequired, planDisabled, noModels, network
    case server(Int, String?)
    var errorDescription: String? {
        switch self {
        case .storage: "Oko could not safely read or save its ChatGPT account. Check access to Oko's Harness folder."
        case .inUse: "Another Oko process is using this ChatGPT session. Quit it and try again."
        case .callback: "Oko could not receive the browser callback. Try signing in again."
        case .timedOut: "ChatGPT sign-in timed out. Try again."
        case .identity: "ChatGPT identity verification failed. No account was replaced. Try signing in again."
        case .declined: "ChatGPT sign-in was declined. Continue with ChatGPT when you are ready."
        case .signInRequired: "Continue with ChatGPT in Account settings to connect Oko."
        case .planDisabled: "Signed in, but ChatGPT plan usage is disabled. Enable it in Account settings to send requests."
        case .noModels: "OpenAI returned no available models for this ChatGPT account. Check access and retry."
        case .network: "Could not reach OpenAI. Check your connection and retry."
        case .server(let status, let code): "OpenAI account request failed (HTTP \(status)\(code.map { ", " + $0 } ?? ""))."
        }
    }
}

struct ChatGPTModelSelection: Sendable, Equatable {
    let slug: String
    let name: String
    let effort: String?
    var providerID: String? = nil
}

/// Display-only values. Credentials are never included in account snapshots.
struct ChatGPTAccountSummary: Sendable, Equatable {
    struct Registration: Sendable, Equatable, Identifiable {
        let id: String
        let label: String
    }
    let accounts: [Registration]
    let activeID: String?
    let email: String?
    let signedIn: Bool
    let permitsInference: Bool
    let signingIn: Bool
    let model: ChatGPTModelSelection?
    let message: String?
    var issue: String? = nil
}

/// Owns Oko's independent SIWC registration, callback, token rotation and catalog.
/// It never launches Codex or reads either Codex credential home.
actor ChatGPTAuthorization: ModelAuthorizing {
    private let directory: URL
    private let http: ChatGPTOAuthHTTP
    private let now: @Sendable () -> Date
    private let preferredModel: String
    private let preferredEffort: String
    private var store: ChatGPTCredentialStore?
    private var credentials: ChatGPTCredentials?
    private var metadata: ChatGPTOAuthHTTP.Discovery?
    private var generation = UUID()
    private var pending: (id: UUID, listener: ChatGPTCallback, task: Task<Void, Never>?)?
    private var refresh: (id: UUID, task: Task<Void, Error>)?
    private var loginFailure: ChatGPTAuthError?
    private var message: String?
    private var catalog: (id: String, models: [AgentModel])?
    private var signingOut = false
    private var signOutTask: Task<Void, Error>?
    private var loginRevision = UUID()
    private var closed = false

    init(directory: URL = ChatGPTCredentialStore.directory,
         configuration: URLSessionConfiguration = .ephemeral,
         preferredModel: String = AgentRuntimeSettings.model, preferredEffort: String = "low",
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory; http = .init(configuration: configuration)
        self.preferredModel = preferredModel; self.preferredEffort = preferredEffort; self.now = now
    }

    private func load() throws {
        guard !closed else { throw CancellationError() }
        guard credentials == nil else { return }
        let store = try ChatGPTCredentialStore(directory: directory)
        let value = try store.load() ?? ChatGPTCredentials()
        try store.save(value) // Persist host identity before opening a browser.
        self.store = store; credentials = value
    }
    private var active: ChatGPTCredentials.Account? {
        credentials?.accounts.first { $0.clientID == credentials?.activeID }
    }
    private func save(_ value: ChatGPTCredentials) throws {
        guard let store else { throw ChatGPTAuthError.storage }
        try store.save(value)
        credentials = value
    }

    func summary() async throws -> ChatGPTAccountSummary {
        try load()
        if let loginFailure { throw loginFailure }
        var selected: ChatGPTModelSelection?
        var issue: String?
        if active?.tokens?.permitsInference == true, pending == nil, !signingOut {
            do { selected = try await modelSelection() }
            catch let error as ChatGPTAuthError { issue = error.localizedDescription }
        }
        let account = active
        return .init(accounts: credentials!.accounts.enumerated().map { index, account in
            .init(id: account.clientID, label: "\(account.email ?? "ChatGPT") · Account \(index + 1)")
        }, activeID: account?.clientID, email: account?.email, signedIn: account?.tokens != nil,
           permitsInference: account?.tokens?.permitsInference == true, signingIn: pending != nil,
           model: selected, message: message, issue: issue)
    }

    func beginLogin(registrationID: String? = nil, adding: Bool = false) async throws -> URL {
        try load()
        guard !signingOut else { throw ChatGPTAuthError.signInRequired }
        cancelLogin()
        let revision = loginRevision
        // Never interrupt a rotating token response and then reuse its predecessor.
        if let refresh { _ = await refresh.task.result }
        try Task.checkCancellation()
        guard revision == loginRevision, !signingOut else { throw CancellationError() }
        let selectedID = adding ? nil : (registrationID ?? credentials?.activeID)
        let account = credentials!.accounts.first { $0.clientID == selectedID }
        guard selectedID == nil || account != nil else { throw ChatGPTAuthError.identity }
        let state = try ChatGPTIdentity.random(), nonce = try ChatGPTIdentity.random(), verifier = try ChatGPTIdentity.random()
        let listener = try ChatGPTCallback(state: state), id = UUID()
        pending = (id, listener, nil); loginFailure = nil; message = nil
        do {
            let redirect = try await listener.start()
            try Task.checkCancellation()
            guard pending?.id == id else { throw CancellationError() }
            let attempt = Attempt(clientID: account?.clientID, subject: account?.subject,
                state: state, nonce: nonce, verifier: verifier, redirect: redirect)
            let url = Self.authorizeURL(attempt: attempt, hostID: credentials!.hostID, account: account)
            pending?.task = Task { [weak self] in
                do {
                    for try await fields in listener.callbacks {
                        try await self?.completeLogin(fields, attempt: attempt, id: id)
                        return
                    }
                } catch {
                    await self?.failLogin(error, id: id)
                }
            }
            return url
        } catch { if pending?.id == id { cancelLogin() }; throw error }
    }

    func cancelLogin() {
        loginRevision = UUID()
        pending?.listener.cancel(); pending?.task?.cancel(); pending = nil
        loginFailure = nil
    }
    private func failLogin(_ error: Error, id: UUID) {
        guard pending?.id == id else { return }
        pending?.listener.cancel(); pending = nil
        if !(error is CancellationError) { loginFailure = (error as? ChatGPTAuthError) ?? .network }
    }

    struct Attempt: Sendable {
        let clientID: String?
        let subject: String?
        let state: String
        let nonce: String
        let verifier: String
        let redirect: URL
    }
    static func authorizeURL(attempt: Attempt, hostID: String, account: ChatGPTCredentials.Account?) -> URL {
        var fields = ["client_id": attempt.clientID ?? "dynamic_agent_client", "ext_agent_host_id": hostID,
            "response_type": "code", "redirect_uri": attempt.redirect.absoluteString,
            "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "resource": "https://api.openai.com/v1", "state": attempt.state, "nonce": attempt.nonce,
            "code_challenge_method": "S256", "code_challenge": ChatGPTIdentity.challenge(attempt.verifier)]
        if let account {
            fields["id_token_hint"] = account.tokens?.id; fields["login_hint"] = account.email
            if account.tokens?.permitsInference == false { fields["prompt"] = "consent" }
        } else { fields["agent_name_hint"] = "Oko" }
        var url = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
        url.queryItems = fields.sorted { $0.key < $1.key }.map { .init(name: $0.key, value: $0.value) }
        return url.url!
    }
    static func callbackClientID(_ fields: [String: String], attempt: Attempt) throws -> String {
        guard fields["state"] == attempt.state else { throw ChatGPTAuthError.callback }
        if fields["error"] != nil { throw ChatGPTAuthError.declined }
        guard let code = fields["code"], !code.isEmpty else { throw ChatGPTAuthError.callback }
        let id = fields["client_id"] ?? attempt.clientID
        guard let id, !id.isEmpty, id != "dynamic_agent_client",
              attempt.clientID == nil || attempt.clientID == id else { throw ChatGPTAuthError.identity }
        return id
    }
    private func completeLogin(_ fields: [String: String], attempt: Attempt, id: UUID) async throws {
        guard pending?.id == id, !Task.isCancelled else { throw CancellationError() }
        let clientID = try Self.callbackClientID(fields, attempt: attempt)
        let discovery = try await discovery()
        guard pending?.id == id, !Task.isCancelled else { throw CancellationError() }
        let response: ChatGPTOAuthHTTP.Token = try await http.json(discovery.token_endpoint, form: [
            "grant_type": "authorization_code", "client_id": clientID, "code": fields["code"]!,
            "code_verifier": attempt.verifier, "redirect_uri": attempt.redirect.absoluteString,
            "resource": "https://api.openai.com/v1"])
        guard pending?.id == id, !Task.isCancelled else { throw CancellationError() }
        let keys: ChatGPTIdentity.KeySet = try await http.json(discovery.jwks_uri)
        guard let jwt = response.id_token else { throw ChatGPTAuthError.identity }
        let identity = try ChatGPTIdentity.verify(jwt, keys: keys, clientID: clientID, nonce: attempt.nonce, now: now())
        guard attempt.subject == nil || attempt.subject == identity.sub else { throw ChatGPTAuthError.identity }
        let tokens = try response.tokens(previousID: nil, now: now())
        guard pending?.id == id, !Task.isCancelled else { throw CancellationError() }
        var next = credentials!
        if let previous = next.accounts.first(where: { $0.clientID == clientID }), previous.subject != identity.sub { throw ChatGPTAuthError.identity }
        let account = ChatGPTCredentials.Account(clientID: clientID, subject: identity.sub,
            email: identity.email_verified == false ? nil : identity.email, tokens: tokens)
        if let index = next.accounts.firstIndex(where: { $0.clientID == clientID }) { next.accounts[index] = account }
        else { next.accounts.append(account) }
        next.activeID = clientID
        try save(next)
        generation = UUID(); catalog = nil; pending = nil
        message = tokens.permitsInference ? "ChatGPT is connected to Oko." : ChatGPTAuthError.planDisabled.localizedDescription
    }

    /// Whether a signed-in account may use its plan, by what is saved here. Asks nobody.
    var isConnected: Bool {
        guard (try? load()) != nil else { return false }
        return active?.tokens?.permitsInference == true
    }

    func authorization() async throws -> ModelAuthorization {
        do {
            let grant = try await accessToken()
            guard generation == grant.epoch, !signingOut, pending == nil else { throw CancellationError() }
            return .init(endpoint: URL(string: "https://api.openai.com/v1/responses")!, headers: ["Authorization": "Bearer " + grant.token])
        } catch let error as ChatGPTAuthError {
            if error == .signInRequired { throw ModelError.signInExpired }
            throw ModelError.failed(code: "oko_authorization", message: error.localizedDescription)
        }
    }
    private func accessToken() async throws -> (token: String, clientID: String, epoch: UUID) {
        try load()
        guard !signingOut, pending == nil, let account = active, let tokens = account.tokens else { throw ChatGPTAuthError.signInRequired }
        guard tokens.permitsInference else { throw ChatGPTAuthError.planDisabled }
        if tokens.expiresAt <= now().addingTimeInterval(60), (tokens.earliestRefreshAt ?? .distantPast) <= now() {
            try await refreshTokens()
        }
        try Task.checkCancellation()
        guard !signingOut, pending == nil, let current = active, current.clientID == account.clientID,
              let tokens = current.tokens else { throw ChatGPTAuthError.signInRequired }
        guard tokens.permitsInference else { throw ChatGPTAuthError.planDisabled }
        guard tokens.expiresAt > now() else { throw ChatGPTAuthError.signInRequired }
        return (tokens.access, current.clientID, generation)
    }
    private func refreshTokens() async throws {
        if let refresh { try await refresh.task.value; return }
        let id = UUID(), epoch = generation
        let task = Task { try await performRefresh(epoch: epoch) }
        refresh = (id, task)
        defer { if refresh?.id == id { refresh = nil } }
        try await task.value
    }
    private func performRefresh(epoch: UUID) async throws {
        guard let account = active, let tokens = account.tokens else { throw ChatGPTAuthError.signInRequired }
        do {
            let discovery = try await discovery()
            // Fetch verification material before consuming the rotating token.
            let keys: ChatGPTIdentity.KeySet = try await http.json(discovery.jwks_uri)
            let response: ChatGPTOAuthHTTP.Token = try await http.json(discovery.token_endpoint, form: [
                "grant_type": "refresh_token", "client_id": account.clientID, "refresh_token": tokens.refresh,
                "resource": "https://api.openai.com/v1"])
            if let jwt = response.id_token {
                let identity = try ChatGPTIdentity.verify(jwt, keys: keys, clientID: account.clientID, nonce: nil, now: now())
                guard identity.sub == account.subject else { throw ChatGPTAuthError.identity }
            }
            let replacement = try response.tokens(previousID: tokens.id, now: now())
            guard generation == epoch, let index = credentials?.accounts.firstIndex(where: { $0.clientID == account.clientID }) else { throw CancellationError() }
            var next = credentials!; next.accounts[index].tokens = replacement
            try save(next)
        } catch ChatGPTAuthError.server(_, let code) where Self.terminalRefreshCodes.contains(code ?? "") {
            guard generation == epoch else { throw CancellationError() }
            try clearTokens(clientID: account.clientID)
            throw ChatGPTAuthError.signInRequired
        }
    }
    private static let terminalRefreshCodes: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired",
        "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]

    func models(refresh: Bool = false) async throws -> [AgentModel] {
        let grant = try await accessToken()
        let id = grant.clientID, epoch = grant.epoch
        guard generation == epoch, !signingOut, pending == nil else { throw CancellationError() }
        if !refresh, let catalog, catalog.id == id { return catalog.models }
        let response: ChatGPTOAuthHTTP.Models = try await http.json(URL(string: "https://api.openai.com/v1/models")!, bearer: grant.token)
        var seen = Set<String>()
        let models = try response.models.filter { $0.visibility == "list" && !$0.slug.isEmpty && seen.insert($0.slug).inserted }.map { model in
            try AgentModel(id: model.slug, name: model.display_name,
                defaultEffort: model.default_reasoning_level.map { .init(rawValue: $0) },
                efforts: (model.supported_reasoning_levels ?? []).map { .init(rawValue: $0.effort) },
                inputModalities: model.input_modalities ?? ["text", "image"])
        }
        guard generation == epoch, pending == nil, active?.clientID == id else { throw CancellationError() }
        guard !models.isEmpty else { throw ChatGPTAuthError.noModels }
        catalog = (id, models)
        return models
    }

    func modelSelection(model: String? = nil, effort: String? = nil) async throws -> ChatGPTModelSelection {
        let models = try await self.models()
        guard let selected = models.first(where: { $0.id == (model ?? preferredModel) }) ?? models.first else { throw ChatGPTAuthError.noModels }
        let level = selected.efforts.isEmpty ? nil : selected.preferredEffort(.init(rawValue: effort ?? preferredEffort)).rawValue
        return .init(slug: selected.id, name: selected.name, effort: level)
    }

    /// Caller stops turns before entering here. Rotation finishes before revocation
    /// so sign-out cannot discard the newly issued refresh token mid-flight.
    func signOut() async throws {
        if let signOutTask { try await signOutTask.value; return }
        try load(); cancelLogin(); message = nil
        signingOut = true
        let task = Task { try await performSignOut() }
        signOutTask = task
        defer { signingOut = false; signOutTask = nil }
        try await task.value
    }
    private func performSignOut() async throws {
        if let refresh { _ = await refresh.task.result }
        guard let account = active else { return }
        generation = UUID(); catalog = nil
        var revoked = account.tokens == nil
        if let token = account.tokens?.refresh {
            for attempt in 0..<2 {
                do {
                    let discovery = try await discovery()
                    try await http.revoke(discovery.revocation_endpoint, form: ["token": token,
                        "token_type_hint": "refresh_token", "client_id": account.clientID])
                    revoked = true; break
                } catch {
                    let retryable: Bool
                    if case ChatGPTAuthError.server(let status, _) = error { retryable = status >= 500 }
                    else { retryable = (error as? ChatGPTAuthError) == .network }
                    if attempt == 0 && retryable { try? await Task.sleep(for: .seconds(1)) }
                    else { break }
                }
            }
        }
        try clearTokens(clientID: account.clientID)
        message = revoked ? "Signed out of Oko's ChatGPT connection." : "Signed out locally. Remote revocation was not confirmed; disconnect Oko in ChatGPT Settings."
    }
    private func clearTokens(clientID: String) throws {
        guard let index = credentials?.accounts.firstIndex(where: { $0.clientID == clientID }) else { return }
        var next = credentials!; next.accounts[index].tokens = nil
        try save(next); catalog = nil
    }
    func shutdown() async {
        closed = true; cancelLogin()
        if let signOutTask { _ = await signOutTask.result }
        if let refresh { _ = await refresh.task.result }
    }
    private func discovery() async throws -> ChatGPTOAuthHTTP.Discovery {
        if let metadata { return metadata }
        let value: ChatGPTOAuthHTTP.Discovery = try await http.json(URL(string: "https://auth.openai.com/.well-known/openid-configuration")!)
        guard value.issuer == "https://auth.openai.com",
              value.token_endpoint.absoluteString == "https://auth.openai.com/api/accounts/oauth/token",
              value.revocation_endpoint.absoluteString == "https://auth.openai.com/api/accounts/oauth/revoke",
              value.jwks_uri.absoluteString == "https://auth.openai.com/.well-known/jwks.json" else { throw ChatGPTAuthError.identity }
        metadata = value; return value
    }
}

private final class ChatGPTOAuthHTTP: NSObject, URLSessionTaskDelegate, Sendable {
    private let session: URLSession
    init(configuration: URLSessionConfiguration) {
        let config = configuration.copy() as! URLSessionConfiguration
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false; config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 45
        session = URLSession(configuration: config)
    }
    deinit { session.invalidateAndCancel() }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
    struct Discovery: Decodable {
        let issuer: String
        let token_endpoint: URL
        let revocation_endpoint: URL
        let jwks_uri: URL
    }
    struct Token: Decodable {
        let access_token: String
        let refresh_token: String
        let id_token: String?
        let token_type: String
        let expires_in: Double
        let scope: String
        let earliest_refresh_at: Double?
        func tokens(previousID: String?, now: Date) throws -> ChatGPTCredentials.Tokens {
            guard token_type.lowercased() == "bearer", !access_token.isEmpty, !refresh_token.isEmpty,
                  expires_in > 0, expires_in.isFinite, let id = id_token ?? previousID, !id.isEmpty else { throw ChatGPTAuthError.identity }
            return .init(access: access_token, refresh: refresh_token, id: id,
                scopes: scope.split(separator: " ").map(String.init), expiresAt: now.addingTimeInterval(expires_in),
                earliestRefreshAt: earliest_refresh_at.map(Date.init(timeIntervalSince1970:)))
        }
    }
    struct Models: Decodable {
        let models: [Model]
        struct Model: Decodable {
            let slug: String
            let display_name: String
            let visibility: String
            let supported_reasoning_levels: [Effort]?
            let default_reasoning_level: String?
            let input_modalities: [String]?
        }
        struct Effort: Decodable { let effort: String }
    }
    func json<Value: Decodable>(_ url: URL, form: [String: String]? = nil, bearer: String? = nil) async throws -> Value {
        let data = try await request(url, form: form, bearer: bearer)
        guard let value = try? JSONDecoder().decode(Value.self, from: data) else { throw ChatGPTAuthError.identity }
        return value
    }
    func revoke(_ url: URL, form: [String: String]) async throws { _ = try await request(url, form: form) }
    private func request(_ url: URL, form: [String: String]? = nil, bearer: String? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        if let form {
            request.httpMethod = "POST"
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            request.httpBody = Data(form.sorted { $0.key < $1.key }.map {
                $0.key.addingPercentEncoding(withAllowedCharacters: allowed)! + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: allowed)!
            }.joined(separator: "&").utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await session.data(for: request, delegate: self)
            try Task.checkCancellation()
            guard let response = response as? HTTPURLResponse else { throw ChatGPTAuthError.network }
            guard response.statusCode == 200 else {
                // Only known protocol error codes are safe to surface. Never include an
                // arbitrary OAuth response body, description or request URL in errors.
                let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let code = object?["error"] as? String ?? (object?["error"] as? [String: Any])?["code"] as? String
                let known: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                    "refresh_token_invalidated", "refresh_token_reused", "invalid_client", "access_denied", "invalid_scope",
                    "subscription_sharing_user_not_eligible", "subscription_sharing_route_not_supported"]
                throw ChatGPTAuthError.server(response.statusCode, code.flatMap { known.contains($0) ? $0 : nil })
            }
            guard data.count <= 1_048_576 else { throw ChatGPTAuthError.identity }
            return data
        } catch let error as ChatGPTAuthError { throw error }
        catch { if Task.isCancelled { throw CancellationError() }; throw ChatGPTAuthError.network }
    }
}
