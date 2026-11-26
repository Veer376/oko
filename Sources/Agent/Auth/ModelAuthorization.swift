import Foundation

struct ModelAuthorization: Sendable {
    let endpoint: URL
    let headers: [String: String]
    /// Providers backed by a WebSocket-capable Responses endpoint prefer one persistent socket;
    /// local HTTP-only proxies skip upgrade attempts and connect directly over HTTP.
    let supportsSocket: Bool

    init(endpoint: URL, headers: [String: String], supportsSocket: Bool = true) {
        self.endpoint = endpoint
        self.headers = headers
        self.supportsSocket = supportsSocket
    }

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
