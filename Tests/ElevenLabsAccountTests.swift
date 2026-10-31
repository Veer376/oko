import XCTest
@testable import MacVoiceCompanion

private final class MockElevenLabsSecrets: ElevenLabsSecretStorage {
    var key: String?
    var readCount = 0
    func readKey() throws -> String? {
        readCount += 1
        return key
    }
    func saveKey(_ value: String) throws { key = value }
    func deleteKey() throws { key = nil }
}

private final class MockElevenLabsVoicesURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("""
        {"voices":[{"voice_id":"voice_A","name":"Example Voice"}],
         "has_more":false,"next_page_token":null}
        """.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class ElevenLabsAccountTests: XCTestCase {
    func testMigrationVoiceSelectionAndDeletionCannotReimportOldKey() throws {
        let secrets = MockElevenLabsSecrets()
        let suite = "test.elevenlabs.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let importedKey = "development-key-12345"
        let account = ElevenLabsAccount(storage: secrets, preferences: defaults,
                                        developmentKey: { importedKey })
        XCTAssertEqual(secrets.key, importedKey)
        XCTAssertTrue(account.hasKey)
        XCTAssertEqual(secrets.readCount, 1, "Startup must not read Keychain twice")
        account.selectVoice("voice-ABC_123")
        XCTAssertEqual(account.configuration()?.voiceID, "voice-ABC_123")
        XCTAssertEqual(defaults.string(forKey: "elevenLabsSelectedVoiceID"), "voice-ABC_123")

        try account.saveKey("replacement-key-67890")
        XCTAssertEqual(secrets.key, "replacement-key-67890")
        try account.removeKey()
        XCTAssertNil(secrets.key)
        XCTAssertFalse(account.hasKey)
        XCTAssertNil(account.configuration())
        let reopened = ElevenLabsAccount(storage: secrets, preferences: defaults,
                                         developmentKey: { importedKey })
        XCTAssertFalse(reopened.hasKey)
        XCTAssertEqual(reopened.selectedVoiceID, "voice-ABC_123")
        XCTAssertEqual(secrets.readCount, 2, "A new account may read Keychain once")
    }

    func testSpeechAndVoiceRefreshNeverReopenKeychainWithinSession() async throws {
        let secrets = MockElevenLabsSecrets()
        secrets.key = "secure-test-credential-1234"
        let suite = "test.elevenlabs.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "elevenLabsKeyMigrationAttempted")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockElevenLabsVoicesURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let account = ElevenLabsAccount(storage: secrets, preferences: defaults,
                                        session: session, developmentKey: { nil })
        XCTAssertEqual(secrets.readCount, 1)
        for _ in 0..<30 {
            XCTAssertEqual(account.configuration()?.apiKey, "secure-test-credential-1234")
        }
        await account.refreshVoices()
        XCTAssertEqual(account.voices.map(\.name), ["Example Voice"])
        XCTAssertEqual(secrets.readCount, 1, "Synthesis and voice discovery must reuse session secret")

        try account.saveKey("replacement-test-credential-1234")
        XCTAssertEqual(account.configuration()?.apiKey, "replacement-test-credential-1234")
        await account.refreshVoices()
        XCTAssertEqual(secrets.readCount, 1, "Replacing a key must update the cache, not read it")

        try account.removeKey()
        XCTAssertNil(account.configuration())
        await account.refreshVoices()
        XCTAssertEqual(secrets.readCount, 1, "Removing a key must evict the in-memory credential")
    }

    func testBadKeyDoesNotOverwriteSavedCredential() throws {
        let secrets = MockElevenLabsSecrets()
        let suite = "test.elevenlabs.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = ElevenLabsAccount(storage: secrets, preferences: defaults,
                                        developmentKey: { nil })
        try account.saveKey("genuine-key-123456")
        XCTAssertThrowsError(try account.saveKey(" short key "))
        XCTAssertEqual(secrets.key, "genuine-key-123456")
        XCTAssertFalse(ElevenLabsAccount.validVoiceID("bad/voice"))
        XCTAssertTrue(ElevenLabsAccount.validVoiceID("some_voice-A123"))
    }

    func testVoicePageDecodesElevenLabsResponse() throws {
        let input = """
        {"voices":[{"voice_id":"voice_123","name":"Sample Voice"},
                   {"voice_id":"voice_456","name":"Another"}],
         "has_more":false,"next_page_token":null}
        """
        let page = try JSONDecoder().decode(ElevenLabsAccount.VoicePage.self,
                                             from: Data(input.utf8))
        XCTAssertEqual(page.voices.count, 2)
        XCTAssertEqual(page.voices[0].name, "Sample Voice")
        XCTAssertFalse(page.has_more)
    }

    func testElevenLabsVoiceBrowserFiltersMetadataWithoutSynthesis() {
        let voices = [
            ElevenLabsVoice(id: "voice_A", name: "Rachel"),
            ElevenLabsVoice(id: "voice_B", name: "Josh"),
            ElevenLabsVoice(id: "voice_C", name: "Rachel Warm")
        ]
        XCTAssertEqual(ElevenLabsVoiceSelectionView.matching(voices, query: "rachel").map(\.id),
                       ["voice_A", "voice_C"])
        XCTAssertEqual(ElevenLabsVoiceSelectionView.matching(voices, query: " JOSH ").map(\.id),
                       ["voice_B"])
        XCTAssertEqual(ElevenLabsVoiceSelectionView.matching(voices, query: "").count, 3)
        XCTAssertTrue(ElevenLabsVoiceSelectionView.matching(voices, query: "nonexistent").isEmpty)
    }

    func testPhononVoiceSelectionUsesAssistantShortlist() {
        XCTAssertEqual(PhononVoice.available.first, .standard)
        if PhononSpeechSession.modelIsPresent {
            XCTAssertEqual(PhononVoice.available.count, 10)
            XCTAssertTrue(PhononVoice.available.contains(.zoey))
            XCTAssertFalse(PhononVoice.available.contains { $0.rawValue.hasPrefix("characters_") })
        }
    }
}
