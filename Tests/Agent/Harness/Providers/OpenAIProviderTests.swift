import Foundation
import XCTest
@testable import Oko

final class OpenAIProviderTests: XCTestCase {
    private static let key = "sk-fixture-0123456789-abcdef"
    private var root = URL(fileURLWithPath: "/")

    override func setUp() { root = FileManager.default.temporaryDirectory.appendingPathComponent("OpenAIProvider-" + UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private var accounts: URL { root.appendingPathComponent("accounts") }
    private var keys: ProviderKeyStore { ProviderKeyStore(.openAI, directory: root.appendingPathComponent("providers")) }

    /// A signed-in account on disk, whose plan may or may not answer Oko's requests.
    private func signIn(plan: Bool) throws {
        let store = try ChatGPTCredentialStore(directory: accounts)
        var value = ChatGPTCredentials()
        value.accounts = [.init(clientID: "oaiapp_fixture", subject: "fixture", email: "person@example.invalid",
            tokens: .init(access: "fixture-access", refresh: "fixture-refresh", id: "fixture-id",
                          scopes: plan ? ["chatgpt.tokens.use.direct"] : [], expiresAt: .distantFuture, earliestRefreshAt: nil))]
        value.activeID = "oaiapp_fixture"
        try store.save(value)
    }

    func testAKeyAnswersWhileNobodyIsSignedIn() async throws {
        let provider = OpenAIProvider(plan: ChatGPTAuthorization(directory: accounts), keys: keys)
        do { _ = try await provider.models(refresh: false); XCTFail("Nothing can answer yet") }
        catch { XCTAssertEqual(error as? ChatGPTAuthError, .signInRequired) }

        try keys.save(Self.key)
        let models = try await provider.models(refresh: false)
        XCTAssertEqual(models.map(\.id), OpenAIAPI.catalog.map(\.id))
        XCTAssertEqual(models.first?.id, KeyedProvider.openAI.starterModel)
        for model in models { XCTAssertTrue(provider.owns(modelID: model.id)) }
        let selection = try await provider.modelSelection(model: "gpt-6.2-sol", effort: "medium")
        XCTAssertEqual(selection, .init(slug: "gpt-6.2-sol", name: "GPT-6.2 Sol", effort: "medium", providerID: "openai"))
        let authorization = try await provider.authorizer.authorization()
        XCTAssertEqual(authorization.headers["Authorization"], "Bearer " + Self.key)
        XCTAssertEqual(authorization.rejection, .http(status: 401, message: "OpenAI did not accept the API key."))
        XCTAssertTrue(authorization.supportsSocket)
        XCTAssertEqual(authorization.redact("bad " + Self.key), "bad [redacted]")
    }

    func testAConnectedPlanAlwaysComesBeforeTheKey() async throws {
        try signIn(plan: true)
        try keys.save(Self.key)
        let provider = OpenAIProvider(plan: ChatGPTAuthorization(directory: accounts), keys: keys)
        let authorization = try await provider.authorizer.authorization()
        XCTAssertEqual(authorization.headers["Authorization"], "Bearer fixture-access", "A saved key must not bill a connected plan")
        XCTAssertEqual(authorization.rejection, .signInExpired)
    }

    func testTheKeyAnswersWhenTheAccountMayNotUseItsPlan() async throws {
        try signIn(plan: false)
        try keys.save(Self.key)
        let provider = OpenAIProvider(plan: ChatGPTAuthorization(directory: accounts), keys: keys)
        let authorization = try await provider.authorizer.authorization()
        XCTAssertEqual(authorization.headers["Authorization"], "Bearer " + Self.key)
    }

    func testEachCompanyKeepsItsKeyInItsOwnFile() throws {
        let directory = root.appendingPathComponent("providers")
        XCTAssertEqual(Set(KeyedProvider.all.map(\.keyFile)).count, KeyedProvider.all.count)
        XCTAssertEqual(KeyedProvider.all.filter(\.isFastest).map(\.id), ["claude"])
        try keys.save(Self.key)
        XCTAssertNil(ProviderKeyStore(.claude, directory: directory).load())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["openai-api-key"])
    }
}
