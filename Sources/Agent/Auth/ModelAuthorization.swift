import Foundation

struct ModelAuthorization: Sendable {
    let endpoint: URL
    let headers: [String: String]
    /// Providers backed by a WebSocket-capable Responses endpoint prefer one persistent socket;
    /// local HTTP-only proxies skip upgrade attempts and connect directly over HTTP.
    let supportsSocket: Bool
    /// The request and stream format the endpoint speaks.
    let wire: ModelWire
    /// What an HTTP 401 means for these credentials: an expired sign-in, or a refused key.
    let rejection: ModelError

    init(endpoint: URL, headers: [String: String], supportsSocket: Bool = true, wire: ModelWire = .responses,
         rejection: ModelError = .signInExpired) {
        self.endpoint = endpoint
        self.headers = headers
        self.supportsSocket = supportsSocket
        self.wire = wire
        self.rejection = rejection
    }

    func redact(_ value: String?) -> String? {
        guard var value else { return nil }
        let secrets = headers.flatMap { field, value -> [String] in
            switch field.lowercased() {
            case "authorization": [value, String(value.split(separator: " ").last ?? "")]
            case "chatgpt-account-id", "x-api-key": [value]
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
