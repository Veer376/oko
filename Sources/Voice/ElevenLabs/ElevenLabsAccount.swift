import Foundation
import Security

struct ElevenLabsVoice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

enum ElevenLabsAccountError: LocalizedError {
    case keychain
    case invalidKey
    case unauthorized
    case network
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .keychain: "Could not access the API key in macOS Keychain."
        case .invalidKey: "Enter a valid ElevenLabs API key."
        case .unauthorized: "ElevenLabs rejected the API key. Check its permissions and try again."
        case .network: "Could not reach ElevenLabs. Your saved key has not been changed."
        case .invalidResponse: "ElevenLabs returned an unexpected voices response."
        }
    }
}

protocol ElevenLabsSecretStorage {
    func readKey() throws -> String?
    func saveKey(_ key: String) throws
    func deleteKey() throws
}

struct ElevenLabsKeychain: ElevenLabsSecretStorage {
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.macvoicecompanion.tts.elevenlabs",
            kSecAttrAccount as String: "api-key"
        ]
    }

    func readKey() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let result = SecItemCopyMatching(request as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = value as? Data,
              let key = String(data: data, encoding: .utf8) else {
            throw ElevenLabsAccountError.keychain
        }
        return key
    }

    func saveKey(_ key: String) throws {
        guard let data = key.data(using: .utf8) else { throw ElevenLabsAccountError.invalidKey }
        let result = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if result == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                throw ElevenLabsAccountError.keychain
            }
        } else if result != errSecSuccess {
            throw ElevenLabsAccountError.keychain
        }
    }

    func deleteKey() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw ElevenLabsAccountError.keychain
        }
    }
}

@MainActor
final class ElevenLabsAccount: ObservableObject {
    @Published private(set) var hasKey = false
    @Published private(set) var voices: [ElevenLabsVoice] = []
    @Published private(set) var loadingVoices = false
    @Published private(set) var message: String?
    @Published private(set) var selectedVoiceID: String

    private let storage: any ElevenLabsSecretStorage
    private let preferences: UserDefaults
    private let session: URLSession
    private let voicePreference = "elevenLabsSelectedVoiceID"
    private let migrationFlag = "elevenLabsKeyMigrationAttempted"
    private var credentialRevision = 0
    // Keychain access may show a macOS authorization dialog. Read once per
    // Companion session, not on every speech request or voice-list refresh.
    // This value is memory-only; Keychain remains the durable secret store.
    private var sessionKey: String?

    init(storage: any ElevenLabsSecretStorage = ElevenLabsKeychain(),
         preferences: UserDefaults = .standard, session: URLSession = .shared,
         developmentKey: () -> String? = { DevelopmentCredentials.elevenLabsKey() }) {
        self.storage = storage
        self.preferences = preferences
        self.session = session
        selectedVoiceID = preferences.string(forKey: voicePreference) ??
            DevelopmentCredentials.elevenLabsVoiceID()

        // One-time migration of the existing local development key. Once
        // migrated (or explicitly removed), Keychain is authoritative: deleting
        // the key must not silently re-enable the old environment variable.
        do {
            var key = try storage.readKey()
            if !preferences.bool(forKey: migrationFlag) {
                if key == nil,
                   let previous = developmentKey(),
                   !previous.isEmpty {
                    try storage.saveKey(previous)
                    key = previous
                }
                preferences.set(true, forKey: migrationFlag)
            }
            sessionKey = key
            hasKey = key != nil
        } catch {
            message = ElevenLabsAccountError.keychain.localizedDescription
        }
    }

    func configuration() -> ElevenLabsSpeechConfiguration? {
        guard let key = sessionKey, !key.isEmpty else { return nil }
        return ElevenLabsSpeechConfiguration(apiKey: key, voiceID: selectedVoiceID,
                                             modelID: "eleven_flash_v2_5")
    }

    func saveKey(_ candidate: String) throws {
        let key = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 10, key.utf8.count <= 512,
              !key.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains) else {
            throw ElevenLabsAccountError.invalidKey
        }
        try storage.saveKey(key)
        sessionKey = key
        preferences.set(true, forKey: migrationFlag)
        credentialRevision += 1
        loadingVoices = false
        hasKey = true
        voices = []
        message = nil
    }

    func removeKey() throws {
        try storage.deleteKey()
        sessionKey = nil
        preferences.set(true, forKey: migrationFlag)
        credentialRevision += 1
        loadingVoices = false
        hasKey = false
        voices = []
        message = nil
    }

    func selectVoice(_ voiceID: String) {
        guard Self.validVoiceID(voiceID) else { return }
        selectedVoiceID = voiceID
        preferences.set(voiceID, forKey: voicePreference)
    }

    static func validVoiceID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 &&
        id.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-").contains($0)
        }
    }

    struct VoicePage: Decodable {
        let voices: [VoiceRecord]
        let has_more: Bool
        let next_page_token: String?

        struct VoiceRecord: Decodable {
            let voice_id: String
            let name: String?
        }
    }

    func refreshVoices() async {
        guard !loadingVoices else { return }
        guard let key = sessionKey, !key.isEmpty else {
            message = "Add an ElevenLabs API key to load your voices."
            return
        }
        let revision = credentialRevision
        loadingVoices = true
        message = nil
        defer {
            // Old requests must not clear the loading state of a new key's
            // refresh after a concurrent replacement or deletion.
            if revision == credentialRevision { loadingVoices = false }
        }
        do {
            var result: [ElevenLabsVoice] = []
            var seen = Set<String>()
            var token: String?
            for _ in 0..<10 {
                var url = URLComponents(string: "https://api.elevenlabs.io/v2/voices")!
                url.queryItems = [URLQueryItem(name: "page_size", value: "100")]
                if let token {
                    url.queryItems?.append(URLQueryItem(name: "next_page_token", value: token))
                }
                var request = URLRequest(url: url.url!)
                request.setValue(key, forHTTPHeaderField: "xi-api-key")
                request.timeoutInterval = 12
                let (data, response) = try await session.data(for: request)
                guard revision == credentialRevision else { return }
                guard let http = response as? HTTPURLResponse else {
                    throw ElevenLabsAccountError.network
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw ElevenLabsAccountError.unauthorized
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw ElevenLabsAccountError.network
                }
                guard data.count < 5_000_000,
                      let page = try? JSONDecoder().decode(VoicePage.self, from: data) else {
                    throw ElevenLabsAccountError.invalidResponse
                }
                for voice in page.voices where Self.validVoiceID(voice.voice_id) && seen.insert(voice.voice_id).inserted {
                    result.append(.init(id: voice.voice_id, name: voice.name ?? "Unnamed voice"))
                }
                guard page.has_more, let next = page.next_page_token, !next.isEmpty else { break }
                token = next
            }
            guard revision == credentialRevision else { return }
            voices = result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if let first = voices.first,
               !voices.contains(where: { $0.id == selectedVoiceID }) {
                // A replaced credential may belong to a different workspace.
                selectVoice(first.id)
            }
            if voices.isEmpty { message = "No accessible voices found for this API key." }
        } catch {
            guard revision == credentialRevision else { return }
            message = (error as? ElevenLabsAccountError)?.localizedDescription ??
                ElevenLabsAccountError.network.localizedDescription
        }
    }
}
