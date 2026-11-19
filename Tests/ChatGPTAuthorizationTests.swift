import Foundation
import Security
import Synchronization
import XCTest
@testable import Oko

@MainActor
final class ChatGPTAuthorizationTests: XCTestCase {
    func testCredentialStoreIsAtomicPrivateAndExclusivelyOwned() throws {
        let root = Self.directory()
        defer { try? FileManager.default.removeItem(at: root) }
        var value = ChatGPTCredentials()
        value.accounts = [Self.savedAccount()]; value.activeID = "oaiapp_fixture"
        do {
            let store = try ChatGPTCredentialStore(directory: root)
            try store.save(value)
            XCTAssertEqual(try store.load()?.hostID, value.hostID)
            XCTAssertThrowsError(try ChatGPTCredentialStore(directory: root)) { XCTAssertEqual($0 as? ChatGPTAuthError, .inUse) }
            value.accounts[0].tokens = nil
            try store.save(value)
            XCTAssertNil(try store.load()?.accounts[0].tokens)
            let attributes = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("accounts.json").path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
        let store = try ChatGPTCredentialStore(directory: root)
        XCTAssertEqual(try store.load()?.activeID, value.activeID)
        let file = root.appendingPathComponent("accounts.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("session.lock"))
        XCTAssertThrowsError(try store.load())
    }

    func testIDTokenRequiresSignatureIssuerAudienceNonceAndExpiry() throws {
        let fixture = try OAuthFixture()
        let keys = try JSONDecoder().decode(ChatGPTIdentity.KeySet.self, from: fixture.keys)
        let token = try fixture.jwt()
        XCTAssertEqual(try ChatGPTIdentity.verify(token, keys: keys, clientID: "oaiapp_fixture", nonce: "fixture-nonce", now: Self.now).sub, "fixture-subject")
        for claims: [String: Any] in [["iss": "https://untrusted.invalid"], ["aud": "another-client"], ["nonce": "another-nonce"], ["exp": Self.now.timeIntervalSince1970 - 1], ["azp": "another-client"]] {
            XCTAssertThrowsError(try ChatGPTIdentity.verify(fixture.jwt(overrides: claims), keys: keys, clientID: "oaiapp_fixture", nonce: "fixture-nonce", now: Self.now))
        }
        let other = try OAuthFixture()
        XCTAssertThrowsError(try ChatGPTIdentity.verify(other.jwt(), keys: keys, clientID: "oaiapp_fixture", nonce: "fixture-nonce", now: Self.now))
        var parts = token.split(separator: ".").map(String.init)
        parts[1] = ChatGPTIdentity.encode(Data(#"{"sub":"forged"}"#.utf8))
        XCTAssertThrowsError(try ChatGPTIdentity.verify(parts.joined(separator: "."), keys: keys, clientID: "oaiapp_fixture", nonce: "fixture-nonce", now: Self.now))
        XCTAssertEqual(ChatGPTIdentity.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testCallbackRejectsWrongStateDuplicateFieldsHostAndClientMixups() throws {
        let attempt = ChatGPTAuthorization.Attempt(clientID: nil, subject: nil, state: "state", nonce: "nonce", verifier: "verifier",
            redirect: URL(string: "http://127.0.0.1:12345/auth/callback")!)
        let valid = "GET /auth/callback?state=state&code=code&client_id=oaiapp_fixture HTTP/1.1\r\nHost: 127.0.0.1:12345\r\n\r\n"
        XCTAssertNotNil(ChatGPTCallback.parse(Data(valid.utf8), port: 12345, state: "state"))
        for request in [valid.replacingOccurrences(of: "state=state", with: "state=wrong"),
                        valid.replacingOccurrences(of: "code=code", with: "code=code&code=other"),
                        valid.replacingOccurrences(of: "Host: 127.0.0.1", with: "Host: evil.invalid"),
                        valid.replacingOccurrences(of: "/auth/callback?", with: "/callback?")] {
            XCTAssertNil(ChatGPTCallback.parse(Data(request.utf8), port: 12345, state: "state"))
        }
        XCTAssertThrowsError(try ChatGPTAuthorization.callbackClientID(["state": "wrong", "error": "access_denied"], attempt: attempt)) {
            XCTAssertEqual($0 as? ChatGPTAuthError, .callback)
        }
        for id in ["", "dynamic_agent_client"] {
            XCTAssertThrowsError(try ChatGPTAuthorization.callbackClientID(["state": "state", "code": "code", "client_id": id], attempt: attempt))
        }
        let returning = ChatGPTAuthorization.Attempt(clientID: "oaiapp_fixture", subject: "fixture-subject", state: "state", nonce: "nonce", verifier: "verifier", redirect: attempt.redirect)
        XCTAssertEqual(try ChatGPTAuthorization.callbackClientID(["state": "state", "code": "code"], attempt: returning), "oaiapp_fixture")
        XCTAssertThrowsError(try ChatGPTAuthorization.callbackClientID(["state": "state", "code": "code", "client_id": "oaiapp_other"], attempt: returning))
    }

    func testBrowserLoginValidatesIdentityCatalogAndUsesPublicResponsesAPI() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        let session = Self.session(fixture, directory: directory)
        let url = try await session.beginLogin()
        let query = Self.fields(url)
        XCTAssertEqual(query["client_id"], "dynamic_agent_client")
        XCTAssertEqual(query["agent_name_hint"], "Oko")
        XCTAssertEqual(query["resource"], "https://api.openai.com/v1")
        XCTAssertTrue(query["ext_agent_host_id"]!.hasPrefix("urn:uuid:"))
        let dataBeforeLogin = try Data(contentsOf: directory.appendingPathComponent("accounts.json"))
        XCTAssertEqual(try JSONDecoder().decode(ChatGPTCredentials.self, from: dataBeforeLogin).hostID, query["ext_agent_host_id"])
        try await Self.complete(url, fixture: fixture)
        let summary = try await Self.settled(session)
        XCTAssertTrue(summary.permitsInference)
        XCTAssertEqual(summary.model, .init(slug: "fixture-available", name: "Fixture available", effort: "low"))
        XCTAssertEqual(summary.accounts.count, 1)
        let client = ModelClient(authorizer: session, configuration: fixture.configuration)
        var events = [ModelEvent]()
        for try await event in client.stream(body: Data(#"{"store":false,"stream":true}"#.utf8)) { events.append(event) }
        XCTAssertEqual(events.last, .finished(.init(inputTokens: 24, cachedInputTokens: 8, reasoningTokens: 2, outputTokens: 6)))
        let requests = fixture.requests
        let token = try XCTUnwrap(requests.first { $0.url?.path.hasSuffix("/token") == true })
        let form = Self.form(token)
        XCTAssertEqual(form["redirect_uri"], query["redirect_uri"])
        XCTAssertEqual(form["client_id"], "oaiapp_fixture")
        XCTAssertEqual(form["grant_type"], "authorization_code")
        XCTAssertEqual(ChatGPTIdentity.challenge(form["code_verifier"]!), query["code_challenge"])
        let responseRequest = try XCTUnwrap(requests.first { $0.url?.path == "/v1/responses" })
        XCTAssertEqual(responseRequest.url?.host, "api.openai.com")
        XCTAssertEqual(responseRequest.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-access")
        let returning = try await session.beginLogin()
        let second = Self.fields(returning)
        XCTAssertEqual(second["client_id"], "oaiapp_fixture")
        XCTAssertNil(second["agent_name_hint"])
        XCTAssertNotNil(second["id_token_hint"])
        XCTAssertEqual(second["ext_agent_host_id"], query["ext_agent_host_id"])
        XCTAssertNotEqual(second["state"], query["state"])
        await session.cancelLogin()
        let restored = try await session.summary()
        XCTAssertTrue(restored.permitsInference)
    }

    func testDeclinedOrCancelledLoginCannotInstallCredentials() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        let session = Self.session(fixture, directory: directory)
        let url = try await session.beginLogin()
        try await Self.complete(url, fixture: fixture, error: "access_denied")
        do { _ = try await Self.settled(session); XCTFail("Decline succeeded") }
        catch { XCTAssertEqual(error as? ChatGPTAuthError, .declined) }
        XCTAssertFalse(fixture.requests.contains { $0.url?.path.hasSuffix("/token") == true })
        let next = try await session.beginLogin()
        XCTAssertNotEqual(Self.fields(url)["state"], Self.fields(next)["state"])
        await session.cancelLogin()
        let summary = try await session.summary()
        XCTAssertFalse(summary.signedIn); XCTAssertFalse(summary.signingIn)
        XCTAssertEqual(summary.accounts.count, 0)
    }

    func testMissingPlanScopeRetainsIdentityButBlocksInference() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        fixture.state.withLock { $0.scope = "openid email profile offline_access" }
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        let session = Self.session(fixture, directory: directory)
        try await Self.complete(session.beginLogin(), fixture: fixture)
        let summary = try await Self.settled(session)
        XCTAssertTrue(summary.signedIn); XCTAssertFalse(summary.permitsInference)
        do { _ = try await session.authorization(); XCTFail("Plan-less token used for inference") }
        catch { XCTAssertEqual(error as? ModelError, .failed(code: "oko_authorization", message: ChatGPTAuthError.planDisabled.localizedDescription)) }
        XCTAssertFalse(fixture.requests.contains { $0.url?.path == "/v1/models" })
        let reconsent = try await session.beginLogin()
        XCTAssertEqual(Self.fields(reconsent)["client_id"], "oaiapp_fixture")
        XCTAssertEqual(Self.fields(reconsent)["prompt"], "consent")
        await session.cancelLogin()
    }

    func testCancelDuringCodeExchangeDiscardsLateCredentialsAndAllowsRetry() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        fixture.state.withLock { $0.delay = 0.2 }
        let session = Self.session(fixture, directory: directory)
        try await Self.complete(session.beginLogin(), fixture: fixture)
        for _ in 0..<100 {
            if fixture.requests.contains(where: { $0.url?.path.hasSuffix("/token") == true }) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        await session.cancelLogin()
        try await Task.sleep(for: .milliseconds(250))
        let cancelled = try await session.summary()
        XCTAssertFalse(cancelled.signedIn); XCTAssertTrue(cancelled.accounts.isEmpty)
        fixture.state.withLock { $0.delay = 0 }
        try await Self.complete(session.beginLogin(), fixture: fixture)
        let connected = try await Self.settled(session)
        XCTAssertTrue(connected.permitsInference)
    }

    func testSameEmailRegistrationsRemainSeparateAndSwitchOnlyAfterValidation() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        let session = Self.session(fixture, directory: directory)
        try await Self.complete(session.beginLogin(), fixture: fixture)
        let first = try await Self.settled(session)
        fixture.state.withLock { $0.clientID = "oaiapp_second" }
        let secondLogin = try await session.beginLogin(adding: true)
        XCTAssertEqual(Self.fields(secondLogin)["client_id"], "dynamic_agent_client")
        let pending = try await session.summary()
        XCTAssertEqual(pending.activeID, first.activeID)
        XCTAssertTrue(pending.signingIn)
        XCTAssertFalse(CodexAccountSnapshot(harness: pending).connected)
        try await Self.complete(secondLogin, fixture: fixture)
        let second = try await Self.settled(session)
        XCTAssertEqual(second.activeID, "oaiapp_second")
        XCTAssertEqual(Set(second.accounts.map(\.label)).count, 2)
        XCTAssertEqual(second.email, first.email)
        try await session.signOut()
        let saved = try JSONDecoder().decode(ChatGPTCredentials.self, from: Data(contentsOf: directory.appendingPathComponent("accounts.json")))
        XCTAssertNotNil(saved.accounts.first { $0.clientID == "oaiapp_fixture" }?.tokens)
        XCTAssertNil(saved.accounts.first { $0.clientID == "oaiapp_second" }?.tokens)
        fixture.state.withLock { $0.clientID = "oaiapp_fixture" }
        let returning = try await session.beginLogin(registrationID: "oaiapp_fixture")
        XCTAssertEqual(Self.fields(returning)["client_id"], "oaiapp_fixture")
        try await Self.complete(returning, fixture: fixture)
        let restored = try await Self.settled(session)
        XCTAssertEqual(restored.activeID, "oaiapp_fixture")
        XCTAssertEqual(restored.accounts, second.accounts)
    }

    func testCatalogFailureKeepsVerifiedAccountAvailableForRetry() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        fixture.state.withLock { $0.modelsStatus = 503 }
        let session = Self.session(fixture, directory: directory)
        try await Self.complete(session.beginLogin(), fixture: fixture)
        let unavailable = try await Self.settled(session)
        XCTAssertTrue(unavailable.signedIn); XCTAssertTrue(unavailable.permitsInference)
        XCTAssertEqual(unavailable.issue, ChatGPTAuthError.server(503, nil).localizedDescription)
        XCTAssertNil(unavailable.model)
        fixture.state.withLock { $0.modelsStatus = 200 }
        let available = try await session.summary()
        XCTAssertNil(available.issue); XCTAssertNotNil(available.model)
        XCTAssertEqual(fixture.requests.filter { $0.url?.path.hasSuffix("/token") == true }.count, 1)
    }

    func testCatalogPreservesServerOrderReasoningAndExplicitRefresh() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        let session = Self.session(fixture, directory: directory)
        try await Self.complete(session.beginLogin(), fixture: fixture)
        _ = try await Self.settled(session)
        let initialRequests = fixture.requests.filter { $0.url?.path == "/v1/models" }.count
        fixture.state.withLock {
            $0.modelsBody = Data(#"{"models":[{"slug":"hidden","display_name":"Hidden","visibility":"hide"},{"slug":"second","display_name":"Second model","visibility":"list","supported_reasoning_levels":[{"effort":"low"},{"effort":"future-level"},{"effort":"low"}],"default_reasoning_level":"future-level","input_modalities":["text"]},{"slug":"first","display_name":"First model","visibility":"list"},{"slug":"second","display_name":"Duplicate","visibility":"list"}]}"#.utf8)
        }
        let cached = try await session.models()
        XCTAssertEqual(cached.map(\.id), ["fixture-available"])
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/v1/models" }.count, initialRequests)
        let refreshed = try await session.models(refresh: true)
        XCTAssertEqual(refreshed.map(\.id), ["second", "first"])
        XCTAssertEqual(refreshed.map(\.name), ["Second model", "First model"])
        XCTAssertEqual(refreshed[0].efforts.map(\.rawValue), ["low", "future-level"])
        XCTAssertEqual(refreshed[0].inputModalities, ["text"])
        XCTAssertTrue(refreshed[1].efforts.isEmpty)
        let selected = try await session.modelSelection(model: "second", effort: "future-level")
        XCTAssertEqual(selected, .init(slug: "second", name: "Second model", effort: "future-level"))
        let modelDefault = try await session.modelSelection(model: "first", effort: "high")
        XCTAssertEqual(modelDefault, .init(slug: "first", name: "First model", effort: nil))
        let fallback = try await session.modelSelection(model: "removed", effort: "unsupported")
        XCTAssertEqual(fallback.slug, "second"); XCTAssertEqual(fallback.effort, "low")
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/v1/models" }.count, initialRequests + 1)
    }

    func testLateCatalogCannotRestoreModelsAfterSignOut() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        let session = Self.session(fixture, directory: directory)
        try await Self.complete(session.beginLogin(), fixture: fixture)
        _ = try await Self.settled(session)
        let before = fixture.requests.filter { $0.url?.path == "/v1/models" }.count
        fixture.state.withLock { $0.modelsDelay = 0.2 }
        let fetching = Task { try await session.models(refresh: true) }
        for _ in 0..<100 {
            if fixture.requests.filter({ $0.url?.path == "/v1/models" }).count > before { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertGreaterThan(fixture.requests.filter { $0.url?.path == "/v1/models" }.count, before)
        try await session.signOut()
        do { _ = try await fetching.value; XCTFail("Late catalog survived sign-out") }
        catch { XCTAssertTrue(error is CancellationError) }
        do { _ = try await session.models(); XCTFail("Signed-out catalog remained available") }
        catch { XCTAssertEqual(error as? ChatGPTAuthError, .signInRequired) }
    }

    func testReturningIdentityMismatchDoesNotOverwriteSelectedRegistration() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        let session = Self.session(fixture, directory: directory)
        try await Self.complete(session.beginLogin(), fixture: fixture)
        _ = try await Self.settled(session)
        fixture.state.withLock { $0.subject = "other-subject" }
        try await Self.complete(session.beginLogin(), fixture: fixture)
        do { _ = try await Self.settled(session); XCTFail("Different identity replaced registration") }
        catch { XCTAssertEqual(error as? ChatGPTAuthError, .identity) }
        let saved = try JSONDecoder().decode(ChatGPTCredentials.self, from: Data(contentsOf: directory.appendingPathComponent("accounts.json")))
        XCTAssertEqual(saved.accounts.count, 1)
        XCTAssertEqual(saved.accounts[0].subject, "fixture-subject")
        await session.cancelLogin()
    }

    func testRefreshIsSingleFlightAndReplacesRotatingCredentialsTogether() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        try Self.seed(directory)
        fixture.state.withLock { $0.delay = 0.1 }
        let session = Self.session(fixture, directory: directory)
        let tokens = try await withThrowingTaskGroup(of: String?.self) { group in
            for _ in 0..<12 { group.addTask { try await session.authorization().headers["Authorization"] } }
            var results = [String?]()
            for try await result in group { results.append(result) }
            return results
        }
        XCTAssertEqual(Set(tokens.compactMap { $0 }), ["Bearer fixture-access"])
        let refreshes = fixture.requests.filter { $0.url?.path.hasSuffix("/token") == true }
        XCTAssertEqual(refreshes.count, 1)
        let form = Self.form(try XCTUnwrap(refreshes.first))
        XCTAssertEqual(form["refresh_token"], "fixture-old-refresh"); XCTAssertNil(form["scope"])
        XCTAssertEqual(form["client_id"], "oaiapp_fixture")
        let saved = try JSONDecoder().decode(ChatGPTCredentials.self, from: Data(contentsOf: directory.appendingPathComponent("accounts.json")))
        XCTAssertEqual(saved.accounts[0].tokens?.refresh, "fixture-refresh")
        XCTAssertEqual(saved.accounts[0].tokens?.access, "fixture-access")
    }

    func testTerminalRefreshClearsOnlyTokensWhileTemporaryFailurePreservesThem() async throws {
        for terminal in [false, true] {
            let fixture = try OAuthFixture(), directory = Self.directory()
            defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
            try Self.seed(directory)
            fixture.state.withLock { $0.tokenError = terminal ? "invalid_grant" : "fixture-sensitive-error"; $0.tokenStatus = terminal ? 400 : 503 }
            let session = Self.session(fixture, directory: directory)
            do { _ = try await session.authorization(); XCTFail("Expected refresh failure") }
            catch {
                if terminal { XCTAssertEqual(error as? ModelError, .signInExpired) }
                else { XCTAssertFalse(String(describing: error).contains("fixture-sensitive-error")) }
            }
            let saved = try JSONDecoder().decode(ChatGPTCredentials.self, from: Data(contentsOf: directory.appendingPathComponent("accounts.json")))
            XCTAssertEqual(saved.accounts[0].clientID, "oaiapp_fixture")
            XCTAssertEqual(saved.accounts[0].tokens == nil, terminal)
        }
    }

    func testSignOutWaitsForRotationRevokesReplacementAndKeepsRegistration() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        try Self.seed(directory)
        fixture.state.withLock { $0.delay = 0.15 }
        let session = Self.session(fixture, directory: directory)
        let authorization = Task { try await session.authorization() }
        for _ in 0..<100 {
            if fixture.requests.contains(where: { $0.url?.path.hasSuffix("/token") == true }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await session.signOut()
        _ = await authorization.result
        let revoke = try XCTUnwrap(fixture.requests.first { $0.url?.path.hasSuffix("/revoke") == true })
        XCTAssertEqual(Self.form(revoke)["token"], "fixture-refresh")
        let summary = try await session.summary()
        XCTAssertFalse(summary.signedIn); XCTAssertEqual(summary.accounts.count, 1)
        let next = try await session.beginLogin()
        XCTAssertEqual(Self.fields(next)["client_id"], "oaiapp_fixture")
        XCTAssertNil(Self.fields(next)["id_token_hint"])
        await session.cancelLogin()
    }

    func testFailedRevocationReportsLocalOnlySignOut() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        try Self.seed(directory, expiresAt: Self.now.addingTimeInterval(3600))
        fixture.state.withLock { $0.revokeStatus = 503 }
        let session = Self.session(fixture, directory: directory)
        try await session.signOut()
        let summary = try await session.summary()
        XCTAssertFalse(summary.signedIn)
        XCTAssertTrue(summary.message?.contains("Remote revocation was not confirmed") == true)
        XCTAssertEqual(fixture.requests.filter { $0.url?.path.hasSuffix("/revoke") == true }.count, 2)
    }

    func testShutdownCompletesSignOutAfterItsCallerIsCancelled() async throws {
        let fixture = try OAuthFixture(), directory = Self.directory()
        defer { fixture.remove(); try? FileManager.default.removeItem(at: directory) }
        try Self.seed(directory, expiresAt: Self.now.addingTimeInterval(3600))
        fixture.state.withLock { $0.delay = 0.1 }
        let session = Self.session(fixture, directory: directory)
        let signOut = Task { try await session.signOut() }
        for _ in 0..<100 {
            if fixture.requests.contains(where: { $0.url?.path.hasSuffix("/revoke") == true }) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        signOut.cancel()
        await session.shutdown()
        _ = await signOut.result
        let saved = try JSONDecoder().decode(ChatGPTCredentials.self, from: Data(contentsOf: directory.appendingPathComponent("accounts.json")))
        XCTAssertNil(saved.accounts[0].tokens)
        do { _ = try await session.beginLogin(); XCTFail("Closed session started login") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    nonisolated static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("OkoAuthFixture-" + UUID().uuidString) }
    private static func savedAccount(expiresAt: Date = now.addingTimeInterval(-1)) -> ChatGPTCredentials.Account {
        .init(clientID: "oaiapp_fixture", subject: "fixture-subject", email: "fixture@example.invalid", tokens:
            .init(access: "fixture-old-access", refresh: "fixture-old-refresh", id: "fixture-old-id",
                  scopes: ["chatgpt.tokens.use.direct"], expiresAt: expiresAt, earliestRefreshAt: nil))
    }
    private static func seed(_ directory: URL, expiresAt: Date = now.addingTimeInterval(-1)) throws {
        let store = try ChatGPTCredentialStore(directory: directory)
        var value = ChatGPTCredentials(); value.activeID = "oaiapp_fixture"; value.accounts = [savedAccount(expiresAt: expiresAt)]
        try store.save(value)
    }
    private static func session(_ fixture: OAuthFixture, directory: URL) -> ChatGPTAuthorization {
        .init(directory: directory, configuration: fixture.configuration, preferredModel: "unavailable-model", now: { now })
    }
    nonisolated fileprivate static func fields(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }
    nonisolated fileprivate static func form(_ request: URLRequest) -> [String: String] {
        fields(URL(string: "https://fixture.invalid/?" + String(decoding: StubModelProtocol.postedBody(request) ?? Data(), as: UTF8.self))!)
    }
    private static func complete(_ url: URL, fixture: OAuthFixture, error: String? = nil) async throws {
        let fields = fields(url)
        fixture.state.withLock { $0.nonce = fields["nonce"]! }
        var callback = URLComponents(string: fields["redirect_uri"]!)!
        callback.queryItems = [.init(name: "state", value: fields["state"])]
        if let error { callback.queryItems!.append(.init(name: "error", value: error)) }
        else { callback.queryItems! += [.init(name: "code", value: "fixture-code"), .init(name: "client_id", value: fixture.state.withLock { $0.clientID })] }
        var request = URLRequest(url: callback.url!); request.timeoutInterval = 3
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }
    private static func settled(_ session: ChatGPTAuthorization) async throws -> ChatGPTAccountSummary {
        for _ in 0..<300 {
            let summary = try await session.summary()
            if !summary.signingIn { return summary }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw ChatGPTAuthError.timedOut
    }
}

/// Generated RSA fixtures exercise actual JWT verification. All HTTP bodies and
/// credentials here are synthetic; no user sign-in or external network is used.
private final class OAuthFixture: @unchecked Sendable {
    struct State {
        var requests: [URLRequest] = []
        var nonce = "fixture-nonce"
        var subject = "fixture-subject"
        var clientID = "oaiapp_fixture"
        var scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
        var delay = 0.0
        var tokenError: String?
        var tokenStatus = 200
        var revokeStatus = 200
        var modelsStatus = 200
        var modelsBody: Data?
        var modelsDelay = 0.0
    }
    let state = Mutex(State())
    let key: SecKey
    let keys: Data
    private let id = UUID().uuidString
    var requests: [URLRequest] { state.withLock { $0.requests } }
    var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OAuthProtocol.self]; config.httpAdditionalHeaders = ["X-Oko-Fixture": id]
        return config
    }
    init() throws {
        key = try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        var index = 0
        func bytes(_ data: Data, _ index: inout Int) -> Data {
            index += 1
            let first = Int(data[index]); index += 1
            var count = first
            if first & 128 != 0 {
                count = 0
                for _ in 0..<(first & 127) { count = (count << 8) | Int(data[index]); index += 1 }
            }
            defer { index += count }
            return Data(data[index..<(index + count)])
        }
        let sequence = bytes(der, &index); index = 0
        let modulus = bytes(sequence, &index).drop(while: { $0 == 0 }), exponent = bytes(sequence, &index)
        keys = try JSONSerialization.data(withJSONObject: ["keys": [["kty": "RSA", "kid": "fixture", "use": "sig", "alg": "RS256", "n": ChatGPTIdentity.encode(Data(modulus)), "e": ChatGPTIdentity.encode(exponent)]]])
        OAuthProtocol.handlers.withLock { $0[id] = { [self] in try reply($0) } }
    }
    func remove() { OAuthProtocol.handlers.withLock { $0.removeValue(forKey: id) } }
    func jwt(overrides: [String: Any] = [:]) throws -> String {
        var claims: [String: Any] = ["iss": "https://auth.openai.com", "aud": "oaiapp_fixture", "sub": "fixture-subject",
            "iat": ChatGPTAuthorizationTests.now.timeIntervalSince1970 - 10, "exp": ChatGPTAuthorizationTests.now.timeIntervalSince1970 + 3600,
            "nonce": "fixture-nonce", "email": "fixture@example.invalid", "email_verified": true]
        claims.merge(overrides) { _, new in new }
        let header = Data(#"{"alg":"RS256","kid":"fixture"}"#.utf8)
        let unsigned = ChatGPTIdentity.encode(header) + "." + ChatGPTIdentity.encode(try JSONSerialization.data(withJSONObject: claims))
        let signature = try XCTUnwrap(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(unsigned.utf8) as CFData, nil))
        return unsigned + "." + ChatGPTIdentity.encode(signature as Data)
    }
    private func reply(_ request: URLRequest) throws -> OAuthProtocol.Reply {
        let state = state.withLock { $0.requests.append(request); return $0 }
        var status = 200, delay = 0.0, data: Data
        switch request.url!.path {
        case "/.well-known/openid-configuration":
            data = Data(#"{"issuer":"https://auth.openai.com","token_endpoint":"https://auth.openai.com/api/accounts/oauth/token","revocation_endpoint":"https://auth.openai.com/api/accounts/oauth/revoke","jwks_uri":"https://auth.openai.com/.well-known/jwks.json"}"#.utf8)
        case "/.well-known/jwks.json": data = keys
        case "/api/accounts/oauth/token":
            status = state.tokenStatus; delay = state.delay
            if let error = state.tokenError { data = try JSONSerialization.data(withJSONObject: ["error": error]) }
            else {
                let refresh = ChatGPTAuthorizationTests.form(request)["grant_type"] == "refresh_token"
                var value: [String: Any] = ["access_token": "fixture-access", "refresh_token": "fixture-refresh", "token_type": "Bearer", "expires_in": 3600,
                    "scope": state.scope, "earliest_refresh_at": ChatGPTAuthorizationTests.now.timeIntervalSince1970 + 3000]
                if !refresh { value["id_token"] = try jwt(overrides: ["nonce": state.nonce, "sub": state.subject, "aud": state.clientID]) }
                data = try JSONSerialization.data(withJSONObject: value)
            }
        case "/v1/models":
            status = state.modelsStatus; delay = state.modelsDelay
            data = state.modelsBody ?? Data(#"{"models":[{"slug":"hidden","display_name":"Hidden","visibility":"hide"},{"slug":"fixture-available","display_name":"Fixture available","visibility":"list","supported_reasoning_levels":[{"effort":"low"}],"default_reasoning_level":"low"}]}"#.utf8)
        case "/api/accounts/oauth/revoke": status = state.revokeStatus; data = Data(); delay = state.delay
        case "/v1/responses": data = ModelStreamParserTests.sse(ModelStreamParserTests.completed)
        default: throw URLError(.unsupportedURL)
        }
        return .init(status: status, body: data, delay: delay)
    }
}

private final class OAuthProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable { let status: Int; let body: Data; let delay: Double }
    static let handlers = Mutex([String: @Sendable (URLRequest) throws -> Reply]())
    private let stopped = Mutex(false)
    override class func canInit(with request: URLRequest) -> Bool { request.value(forHTTPHeaderField: "X-Oko-Fixture") != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handlers.withLock({ $0[request.value(forHTTPHeaderField: "X-Oko-Fixture") ?? ""] }) else { throw URLError(.unsupportedURL) }
            let reply = try handler(request)
            DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay) { [self] in
                guard !stopped.withLock({ $0 }) else { return }
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": request.url?.path == "/v1/responses" ? "text/event-stream" : "application/json"])!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: reply.body)
                client?.urlProtocolDidFinishLoading(self)
            }
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { stopped.withLock { $0 = true } }
}
