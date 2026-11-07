import Foundation
import Security

/// Only the user's explicit Playwright extension token is retained.
/// Chrome profile selection stays fixed to the user's verified Default profile.
enum BrowserConnectionSettingsError: LocalizedError {
    case invalidToken
    case keychain

    var errorDescription: String? {
        switch self {
        case .invalidToken:
            "Paste the token from the Playwright extension. It must not contain spaces or line breaks."
        case .keychain:
            "Unable to access the Playwright token in macOS Keychain."
        }
    }
}

struct BrowserConnectionSecretStore {
    // An extension token authenticates a client; it does not select or approve
    // a specific tab. Require the extension's interactive tab picker by default.
    static let requireTabApprovalKey = "Browser.requireTabApproval"

    static func requiresTabApproval(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: requireTabApprovalKey) as? Bool) ?? true
    }

    static func setRequiresTabApproval(_ required: Bool, defaults: UserDefaults = .standard) {
        defaults.set(required, forKey: requireTabApprovalKey)
    }

    static func connectionEnvironment(runtimeReady: Bool, requiresApproval: Bool,
                                      token: String?) -> [String: String] {
        guard runtimeReady else { return [:] }
        var environment = [
            "COMPANION_OFFICIAL_PLAYWRIGHT_MODE": "extension",
            "COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME": "Default"
        ]
        // Never silently bypass the official "Allow & select" tab dialog.
        // Users can explicitly opt into authenticated automatic reconnects.
        if !requiresApproval, let token, valid(token) {
            environment["COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN"] = token
        }
        return environment
    }

    private let service = "dev.macvoicecompanion.browser.playwright"
    private let account = "extension-token"

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    static func valid(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.count <= 512 &&
        !token.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains) &&
        !token.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    /// The official extension offers a copied environment-variable line.
    /// Accept that or a bare token, storing only the actual secret value.
    static func canonicalToken(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "PLAYWRIGHT_MCP_EXTENSION_TOKEN="
        let candidate = value.hasPrefix(prefix)
            ? String(value.dropFirst(prefix.count)) : value
        return valid(candidate) ? candidate : nil
    }

    func readToken() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let token = String(data: data, encoding: .utf8), Self.valid(token) else {
            throw BrowserConnectionSettingsError.keychain
        }
        return token
    }

    func saveToken(_ token: String) throws {
        guard let canonical = Self.canonicalToken(token),
              let data = canonical.data(using: .utf8) else {
            throw BrowserConnectionSettingsError.invalidToken
        }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                throw BrowserConnectionSettingsError.keychain
            }
        } else if status != errSecSuccess {
            throw BrowserConnectionSettingsError.keychain
        }
    }

    func deleteToken() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrowserConnectionSettingsError.keychain
        }
    }

    static var runtimeReady: Bool {
        guard let profile = try? JSONSerialization.jsonObject(
            with: Data(contentsOf: ComputerUseInstallation.profile)
        ) as? [String: Any],
            let release = profile["runtime"] as? String else { return false }
        return FileManager.default.fileExists(
            atPath: URL(fileURLWithPath: release)
                .appendingPathComponent("node_modules/@playwright/mcp/cli.js").path
        )
    }

    /// Read at each accepted CUA turn, not once at app launch. This way a
    /// newly saved or removed key is respected by the next connection.
    func environmentForRun() -> [String: String] {
        // Native CUA remains available if the pinned browser runtime is absent.
        // Manual approval needs no token and does not depend on Keychain access.
        let required = Self.requiresTabApproval()
        let token = required ? nil : (try? readToken())
        return Self.connectionEnvironment(runtimeReady: Self.runtimeReady,
                                          requiresApproval: required, token: token)
    }
}
