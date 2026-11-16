import Foundation

struct ModelAuthorization: Sendable {
    let endpoint: URL
    let headers: [String: String]

    func redact(_ value: String?) -> String? {
        guard var value else { return nil }
        let secrets = headers.flatMap { field, value -> [String] in
            switch field.lowercased() {
            case "authorization": [value, String(value.split(separator: " ").last ?? "")]
            case "chatgpt-account-id": [value]
            default: []
            }
        }
        for secret in secrets where !secret.isEmpty {
            value = value.replacingOccurrences(of: secret, with: "[redacted]")
        }
        return value
    }
}

protocol ModelAuthorizing: Sendable {
    /// The sign-in route supplies both the endpoint and its required headers.
    func authorization() async throws -> ModelAuthorization
}
