import Foundation
import Security

/// One owner for application credentials. New secrets use macOS's Data
/// Protection Keychain (code-signing access groups), rather than legacy
/// login-keychain item ACLs that can demand repeated password approval.
///
/// First read of a legacy credential migrates it without deleting the
/// original. A zero-length Data Protection record is a deliberate deletion
/// marker: a removed key must never be resurrected from the legacy item.
struct ManagedCredentialID: Hashable, Sendable {
    let account: String
    let legacyService: String
    let legacyAccount: String

    static let elevenLabs = Self(
        account: "elevenlabs:api-key",
        legacyService: "dev.macvoicecompanion.tts.elevenlabs",
        legacyAccount: "api-key"
    )

    static func apiConnection(_ id: UUID) -> Self {
        Self(
            account: "api-connection:" + id.uuidString,
            legacyService: "dev.macvoicecompanion.api-connections",
            legacyAccount: id.uuidString
        )
    }
}

enum CredentialManagerError: Error, LocalizedError {
    case keychain(OSStatus)
    case migrationVerification

    var errorDescription: String? {
        switch self {
        case .keychain:
            return "Could not access secure macOS credential storage."
        case .migrationVerification:
            return "The credential migration could not be verified. The previous key remains intact."
        }
    }
}

protocol CredentialKeychainBackend: Sendable {
    func read(service: String, account: String, protected: Bool) throws -> Data?
    func upsert(_ data: Data, service: String, account: String, protected: Bool) throws
}

struct SystemCredentialKeychain: CredentialKeychainBackend {
    func query(service: String, account: String, protected: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if protected { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    func read(service: String, account: String, protected: Bool) throws -> Data? {
        var request = query(service: service, account: account, protected: protected)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw CredentialManagerError.keychain(status)
        }
        return data
    }

    func upsert(_ data: Data, service: String, account: String, protected: Bool) throws {
        let request = query(service: service, account: account, protected: protected)
        let status = SecItemUpdate(
            request as CFDictionary, [kSecValueData as String: data] as CFDictionary
        )
        if status == errSecItemNotFound {
            var addition = request
            addition[kSecValueData as String] = data
            addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(addition as CFDictionary, nil)
            guard added == errSecSuccess else { throw CredentialManagerError.keychain(added) }
        } else if status != errSecSuccess {
            throw CredentialManagerError.keychain(status)
        }
    }
}

/// Serialized, process-local cache shared by ElevenLabs and model connections.
/// It never logs secret values and never writes them into UserDefaults.
final class CredentialManager: @unchecked Sendable {
    static let shared = CredentialManager()
    static let service = "dev.macvoicecompanion.credentials.v2"
    private static let deletedRecord = Data([0])

    private enum CacheValue {
        case secret(Data)
        case missing
    }

    private let backend: any CredentialKeychainBackend
    private let lock = NSLock()
    private var cache: [ManagedCredentialID: CacheValue] = [:]

    init(backend: any CredentialKeychainBackend = SystemCredentialKeychain()) {
        self.backend = backend
    }

    func read(_ id: ManagedCredentialID) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[id] {
            switch cached {
            case .secret(let data): return data
            case .missing: return nil
            }
        }
        // Important: the modern item is checked first. This path has no
        // legacy password prompt once the migration has succeeded.
        if let modern = try backend.read(
            service: Self.service, account: id.account, protected: true
        ) {
            cache[id] = modern == Self.deletedRecord ? .missing : .secret(modern)
            return modern == Self.deletedRecord ? nil : modern
        }

        guard let legacy = try backend.read(
            service: id.legacyService, account: id.legacyAccount, protected: false
        ) else {
            cache[id] = .missing
            return nil
        }

        // Copy and verify before switching to the new Keychain; retain the
        // legacy item as a recovery backup. An incomplete migration is an
        // error, not permission to claim a successful move.
        try backend.upsert(legacy, service: Self.service, account: id.account, protected: true)
        guard try backend.read(service: Self.service, account: id.account, protected: true) == legacy else {
            throw CredentialManagerError.migrationVerification
        }
        cache[id] = legacy.isEmpty ? .missing : .secret(legacy)
        return legacy.isEmpty ? nil : legacy
    }

    func save(_ data: Data, for id: ManagedCredentialID) throws {
        guard !data.isEmpty else {
            // No secret should be represented as a non-empty credential.
            return try remove(id)
        }
        lock.lock()
        defer { lock.unlock() }
        try backend.upsert(data, service: Self.service, account: id.account, protected: true)
        cache[id] = .secret(data)
    }

    func remove(_ id: ManagedCredentialID) throws {
        lock.lock()
        defer { lock.unlock() }
        // The null sentinel (not an empty password that some Keychains reject)
        // supersedes legacy data without prompting for its deletion.
        try backend.upsert(Self.deletedRecord, service: Self.service, account: id.account, protected: true)
        cache[id] = .missing
    }
}
