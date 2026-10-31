import Foundation
import Security
import XCTest
@testable import MacVoiceCompanion

private final class MemoryCredentialKeychain: CredentialKeychainBackend, @unchecked Sendable {
    struct Key: Hashable {
        let service: String
        let account: String
        let protected: Bool
    }
    private var items: [Key: Data] = [:]
    private(set) var modernReads = 0
    private(set) var legacyReads = 0
    var failModernWrite = false
    var verifyMismatch = false

    func read(service: String, account: String, protected: Bool) throws -> Data? {
        if protected { modernReads += 1 } else { legacyReads += 1 }
        let item = items[Key(service: service, account: account, protected: protected)]
        if verifyMismatch && protected { return Data([9]) }
        return item
    }

    func upsert(_ data: Data, service: String, account: String, protected: Bool) throws {
        if protected && failModernWrite { throw CredentialManagerError.keychain(errSecAuthFailed) }
        items[Key(service: service, account: account, protected: protected)] = data
    }

    func item(_ id: ManagedCredentialID, protected: Bool) -> Data? {
        items[Key(service: protected ? CredentialManager.service : id.legacyService,
                  account: protected ? id.account : id.legacyAccount,
                  protected: protected)]
    }

    func legacy(_ value: String, for id: ManagedCredentialID) throws {
        try upsert(Data(value.utf8), service: id.legacyService,
                   account: id.legacyAccount, protected: false)
    }
}

final class CredentialManagerTests: XCTestCase {
    func testMigrationIsVerifiedAndLegacyIsNeverReadAgain() throws {
        let backend = MemoryCredentialKeychain()
        try backend.legacy("existing-secret", for: .elevenLabs)
        let manager = CredentialManager(backend: backend)

        XCTAssertEqual(try manager.read(.elevenLabs), Data("existing-secret".utf8))
        XCTAssertEqual(backend.item(.elevenLabs, protected: true),
                       Data("existing-secret".utf8))
        XCTAssertEqual(backend.legacyReads, 1)
        for _ in 0..<30 {
            XCTAssertEqual(try manager.read(.elevenLabs), Data("existing-secret".utf8))
        }
        XCTAssertEqual(backend.legacyReads, 1)
        XCTAssertEqual(backend.modernReads, 2, "Read and verify protected item exactly once")

        let afterRestart = CredentialManager(backend: backend)
        XCTAssertEqual(try afterRestart.read(.elevenLabs), Data("existing-secret".utf8))
        XCTAssertEqual(backend.legacyReads, 1, "A successful migration survives restart")
    }

    func testDeletionNeverResurrectsLegacySecretAcrossRestart() throws {
        let backend = MemoryCredentialKeychain()
        let id = ManagedCredentialID.apiConnection(UUID())
        try backend.legacy("secret-from-old-keychain", for: id)
        let manager = CredentialManager(backend: backend)
        XCTAssertNotNil(try manager.read(id))
        try manager.remove(id)
        XCTAssertNil(try manager.read(id))
        XCTAssertNotNil(backend.item(id, protected: false),
                        "Retain the original item during reversible migration")

        let afterRestart = CredentialManager(backend: backend)
        XCTAssertNil(try afterRestart.read(id))
        XCTAssertEqual(backend.legacyReads, 1)

        try afterRestart.save(Data("new-key".utf8), for: id)
        XCTAssertEqual(try CredentialManager(backend: backend).read(id), Data("new-key".utf8))
        XCTAssertEqual(backend.legacyReads, 1)
    }

    func testFailedMigrationLeavesLegacyIntactAndDoesNotCacheIt() throws {
        let backend = MemoryCredentialKeychain()
        try backend.legacy("preserve-this", for: .elevenLabs)
        backend.failModernWrite = true
        let manager = CredentialManager(backend: backend)
        XCTAssertThrowsError(try manager.read(.elevenLabs))
        XCTAssertEqual(backend.item(.elevenLabs, protected: false),
                       Data("preserve-this".utf8))
        XCTAssertNil(backend.item(.elevenLabs, protected: true))
        backend.failModernWrite = false
        XCTAssertEqual(try manager.read(.elevenLabs), Data("preserve-this".utf8))
    }

    func testFailedSaveCannotChangeExistingCachedSecret() throws {
        let backend = MemoryCredentialKeychain()
        let manager = CredentialManager(backend: backend)
        try manager.save(Data("initial".utf8), for: .elevenLabs)
        backend.failModernWrite = true
        XCTAssertThrowsError(try manager.save(Data("replacement".utf8), for: .elevenLabs))
        XCTAssertThrowsError(try manager.remove(.elevenLabs))
        XCTAssertEqual(try manager.read(.elevenLabs), Data("initial".utf8))
    }

    func testElevenLabsAndModelAPIsShareManagerWithoutSharingCredentials() throws {
        let backend = MemoryCredentialKeychain()
        let manager = CredentialManager(backend: backend)
        let voice = ElevenLabsKeychain(manager: manager)
        let api = APIKeychain(manager: manager)
        let id = UUID()

        try voice.saveKey("voice-account-key")
        try api.write(.init(apiKey: "model-api-key", headers: [:]), id: id)
        XCTAssertEqual(try voice.readKey(), "voice-account-key")
        XCTAssertEqual(try api.read(id).apiKey, "model-api-key")

        try voice.deleteKey()
        XCTAssertNil(try voice.readKey())
        XCTAssertEqual(try api.read(id).apiKey, "model-api-key")
    }
}
