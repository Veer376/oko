import XCTest
@testable import MacVoiceCompanion

private final class MockElevenLabsSecrets: ElevenLabsSecretStorage {
    var key: String?
    func readKey() throws -> String? { key }
    func saveKey(_ value: String) throws { key = value }
    func deleteKey() throws { key = nil }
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
