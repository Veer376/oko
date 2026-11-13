import Foundation
import Combine
import Security
import Darwin

struct APIModel: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name = ""
    var enabled = false
    var contextWindow = 65536
    var supportsImages = false
    var reasoningLevels: [String] = []
    var defaultReasoning: String?
    var title: String { name.isEmpty ? id : name }
    func validate() throws {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, id.utf8.count <= 512,
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (1...10_000_000).contains(contextWindow),
              reasoningLevels.allSatisfy({ CodexReasoningEffort.known.contains($0) }),
              defaultReasoning == nil || reasoningLevels.contains(defaultReasoning!) else { throw APIConnectionError.invalidModel }
    }
    var catalogEntry: [String: CodexJSON] {
        var entry = OllamaLocalModel(name: id, capabilities: supportsImages ? ["tools", "vision"] : ["tools"], contextWindow: contextWindow).catalogEntry
        entry["display_name"] = .string(title)
        entry["description"] = .string("Configured API model")
        entry["default_reasoning_level"] = defaultReasoning.map(CodexJSON.string) ?? .null
        entry["supported_reasoning_levels"] = .array(reasoningLevels.map { .object(["effort": .string($0), "description": .string($0)]) })
        entry["supports_reasoning_summaries"] = .bool(!reasoningLevels.isEmpty)
        return entry
    }
}
extension CodexReasoningEffort {
    static let known = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
}

enum APIProvider: String, Codable, CaseIterable, Sendable {
    case openAI, groq, custom
    var title: String { switch self { case .openAI: "OpenAI"; case .groq: "Groq"; case .custom: "Custom" } }
    var baseURL: String { switch self { case .openAI: "https://api.openai.com/v1"; case .groq: "https://api.groq.com/openai/v1"; case .custom: "" } }
}

struct APIConnection: Codable, Equatable, Sendable, Identifiable {
    enum Authentication: String, Codable, CaseIterable, Sendable { case none, bearer }
    var id = UUID()
    var revision = UUID()
    // Missing provider decodes as Custom for existing v1 connections.
    var provider: APIProvider?
    var providerKind: APIProvider { provider ?? .custom }
    var sourceLabel: String { providerKind == .custom || name == providerKind.title ? name : providerKind.title + " · " + name }
    var name = ""
    var baseURL = ""
    var authentication: Authentication = .bearer
    var enabled = true
    var allowInsecureHTTP = false
    var discoveryPath = "models"
    var headerNames: [String] = []
    var models: [APIModel] = []
    @discardableResult mutating func selectProvider(_ next: APIProvider) -> Bool {
        guard next != providerKind else { return false }
        let old = providerKind; provider = next
        if name.isEmpty || name == old.title { name = next.title }
        baseURL = next.baseURL; authentication = .bearer
        discoveryPath = "models"; allowInsecureHTTP = false; models = []; headerNames = []
        return true
    }
    func validate() throws {
        guard !baseURL.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              baseURL.removingPercentEncoding != nil,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = URL(string: baseURL), let host = url.host, !host.isEmpty,
              ["https", "http"].contains(url.scheme?.lowercased()), url.port.map { (1...65535).contains($0) } ?? true, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              url.scheme?.lowercased() == "https" || Self.isLoopback(host) || allowInsecureHTTP else { throw APIConnectionError.invalidURL }
        guard !discoveryPath.isEmpty, !discoveryPath.hasPrefix("/"),
              let path = URLComponents(string: discoveryPath), path.scheme == nil, path.host == nil,
              path.query == nil, path.fragment == nil,
              discoveryPath.removingPercentEncoding.map({ !$0.split(separator: "/").contains("..") && !$0.contains("\\") }) == true else { throw APIConnectionError.invalidPath }
        let allowed = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var names = Set<String>()
        for header in headerNames {
            guard !header.isEmpty, header.unicodeScalars.allSatisfy(allowed.contains),
                  !["authorization", "host", "content-length", "connection", "transfer-encoding", "content-type", "accept"].contains(header.lowercased()),
                  names.insert(header.lowercased()).inserted else { throw APIConnectionError.invalidHeaders }
        }
        guard Set(models.map(\.id)).count == models.count else { throw APIConnectionError.invalidModel }
        try models.forEach { try $0.validate() }
    }
    private static func isLoopback(_ host: String) -> Bool {
        if ["localhost", "[::1]", "::1"].contains(host.lowercased()) { return true }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        return octets.count == 4 && octets[0] == "127" && octets.allSatisfy { UInt8($0) != nil }
    }
    var discoveryURL: URL { URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + discoveryPath)! }
    var providerID: String { "companion-api-" + id.uuidString.lowercased() }
    static func selection(_ id: UUID, model: String) -> String { "api:" + id.uuidString + ":" + model }
    static func parseSelection(_ value: String) -> (UUID, String)? {
        let parts = value.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "api", let id = UUID(uuidString: String(parts[1])), !parts[2].isEmpty else { return nil }
        return (id, String(parts[2]))
    }
}

struct APIConnectionSecrets: Codable, Equatable, Sendable {
    var apiKey = ""
    var headers: [String: String] = [:]
    func validate(for connection: APIConnection) throws {
        guard connection.authentication != .bearer || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !apiKey.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              Set(headers.keys) == Set(connection.headerNames),
              headers.values.allSatisfy({ value in !value.unicodeScalars.contains { $0.value < 32 && $0.value != 9 || $0.value == 127 } }) else { throw APIConnectionError.invalidHeaders }
    }
}
struct APIConnectionSnapshot: Equatable, Sendable {
    let connection: APIConnection
    let secrets: APIConnectionSecrets
    let model: APIModel
    func validate() throws {
        guard connection.enabled, model.enabled, connection.models.contains(model) else { throw APIConnectionError.unavailable }
        try connection.validate(); try secrets.validate(for: connection)
    }
    var redactor: DiagnosticRedactor {
        .init(secrets: ([secrets.apiKey] + Array(secrets.headers.values)).filter { !$0.isEmpty }.sorted { $0.count > $1.count })
    }
    var environment: [String: String] {
        var values: [String: String] = [:]
        if connection.authentication == .bearer { values["COMPANION_API_KEY"] = secrets.apiKey }
        for (index, name) in connection.headerNames.enumerated() { values["COMPANION_API_HEADER_\(index)"] = secrets.headers[name] }
        return values
    }
}

enum APIConnectionError: LocalizedError, Equatable {
    case invalidURL, invalidPath, invalidHeaders, invalidModel, unavailable, storage, secretStore, authentication, invalidResponse, emptyModels, unreachable, recoveryRequired
    var errorDescription: String? {
        switch self {
        case .invalidURL: "Enter a name and valid HTTPS API base URL, or allow HTTP for this connection. URL credentials, queries and fragments are unsupported."
        case .invalidPath: "Enter a discovery path relative to the API base URL, such as models."
        case .invalidHeaders: "Check authentication and header fields. Header names must be unique; reserved headers and line breaks are unsupported."
        case .invalidModel: "Check model IDs, context limits and declared reasoning levels. Model IDs must be unique."
        case .unavailable: "Selected API connection or model is unavailable. Configure it in Developer settings or choose another model."
        case .storage: "API connection settings could not be saved. No settings change was accepted."
        case .recoveryRequired: "Settings could not be saved and credentials could not be restored. Restart \(AppBrand.displayName), then verify this connection’s credentials."
        case .secretStore: "Could not access API connection credentials in Keychain. No connection change was accepted."
        case .authentication: "The API rejected authentication. Check the API key and headers."
        case .invalidResponse: "Model discovery returned an invalid response; expected data containing model IDs."
        case .emptyModels: "The API returned no models. You can add an exact model ID manually."
        case .unreachable: "Could not reach the model-discovery endpoint. Check the URL and service."
        }
    }
}

protocol APISecretStoring: Sendable {
    func read(_ id: UUID) throws -> APIConnectionSecrets
    func write(_ value: APIConnectionSecrets, id: UUID) throws
    func remove(_ id: UUID) throws
}
struct APIKeychain: APISecretStoring {
    private func query(_ id: UUID) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.macvoicecompanion.api-connections", kSecAttrAccount as String: id.uuidString] }
    func read(_ id: UUID) throws -> APIConnectionSecrets {
        var q = query(id); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return .init() }
        guard status == errSecSuccess, let data = result as? Data, let value = try? JSONDecoder().decode(APIConnectionSecrets.self, from: data) else { throw APIConnectionError.secretStore }
        return value
    }
    func write(_ value: APIConnectionSecrets, id: UUID) throws {
        let data = try JSONEncoder().encode(value), q = query(id)
        let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var addition = q; addition[kSecValueData as String] = data; addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(addition as CFDictionary, nil) == errSecSuccess else { throw APIConnectionError.secretStore }
        } else if status != errSecSuccess { throw APIConnectionError.secretStore }
    }
    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIConnectionError.secretStore }
    }
}

@MainActor final class APIConnectionStore: ObservableObject {
    private struct Registry: Codable { var version = 1; var connections: [APIConnection] }
    @Published private(set) var connections: [APIConnection] = []
    @Published private(set) var status: [UUID: String] = [:]
    @Published private(set) var loading: Set<UUID> = []
    @Published private(set) var error: String?
    var onChange: (() -> Void)?
    let url: URL
    private let secrets: any APISecretStoring
    private var discovery: [UUID: UUID] = [:]
    init(url: URL? = nil, secrets: any APISecretStoring = APIKeychain()) {
        self.url = url ?? CodexRuntimeSettings.standard.home.deletingLastPathComponent().appendingPathComponent("APIConnections/connections.json")
        self.secrets = secrets
        guard FileManager.default.fileExists(atPath: self.url.path) else { return }
        do {
            let registry = try JSONDecoder().decode(Registry.self, from: Data(contentsOf: self.url))
            guard registry.version == 1, Set(registry.connections.map(\.id)).count == registry.connections.count else { throw APIConnectionError.storage }
            try registry.connections.forEach { try $0.validate() }; connections = registry.connections
        } catch { self.error = "API connection settings could not be read. The file has not been replaced." }
    }
    func credentials(_ id: UUID) throws -> APIConnectionSecrets { try secrets.read(id) }
    func snapshot(selection: String) throws -> APIConnectionSnapshot {
        guard error == nil, let (id, modelID) = APIConnection.parseSelection(selection), let c = connections.first(where: { $0.id == id }),
              let model = c.models.first(where: { $0.id == modelID }), c.enabled, model.enabled else { throw APIConnectionError.unavailable }
        let value = APIConnectionSnapshot(connection: c, secrets: try secrets.read(id), model: model)
        try value.validate(); return value
    }
    private func persist(_ values: [APIConnection]) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = directory.appendingPathComponent(".connections-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        try JSONEncoder().encode(Registry(connections: values)).write(to: staging, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
        guard Darwin.rename(staging.path, url.path) == 0 else { throw APIConnectionError.storage }
    }
    func save(_ value: APIConnection, credentials: APIConnectionSecrets) throws {
        guard error == nil else { throw APIConnectionError.storage }
        try value.validate(); try credentials.validate(for: value)
        var value = value; value.revision = UUID()
        let old = try secrets.read(value.id)
        try secrets.write(credentials, id: value.id)
        var next = connections; next.removeAll { $0.id == value.id }; next.append(value)
        do { try persist(next) }
        catch { try restoreCredentials(old, id: value.id); throw APIConnectionError.storage }
        connections = next; discovery[value.id] = nil; loading.remove(value.id); status[value.id] = nil; onChange?()
    }
    func delete(_ id: UUID) throws {
        guard error == nil else { throw APIConnectionError.storage }
        let old = try secrets.read(id)
        try secrets.remove(id)
        let next = connections.filter { $0.id != id }
        do { try persist(next) }
        catch { try restoreCredentials(old, id: id); throw APIConnectionError.storage }
        connections = next; discovery[id] = nil; loading.remove(id); status[id] = nil; onChange?()
    }
    private func restoreCredentials(_ previous: APIConnectionSecrets, id: UUID) throws {
        do { try secrets.write(previous, id: id) }
        catch { self.error = APIConnectionError.recoveryRequired.localizedDescription; throw APIConnectionError.recoveryRequired }
    }
    nonisolated static func discover(_ c: APIConnection, credentials: APIConnectionSecrets, session: URLSession = .shared) async throws -> [String] {
        try c.validate(); try credentials.validate(for: c)
        var request = URLRequest(url: c.discoveryURL, timeoutInterval: 8)
        if c.authentication == .bearer { request.setValue("Bearer " + credentials.apiKey, forHTTPHeaderField: "Authorization") }
        for (name, value) in credentials.headers { request.setValue(value, forHTTPHeaderField: name) }
        do {
            let (stream, response) = try await session.bytes(for: request, delegate: APIHTTPRedirectPolicy())
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw APIConnectionError.invalidResponse }
            if [401, 403].contains(http.statusCode) { throw APIConnectionError.authentication }
            guard http.statusCode == 200 else { throw APIConnectionError.invalidResponse }
            var bytes = Data()
            for try await byte in stream {
                guard bytes.count < 8_000_000 else { throw APIConnectionError.invalidResponse }
                bytes.append(byte)
            }
            guard let root = try? JSONDecoder().decode(CodexJSON.self, from: bytes),
                  case .array(let rows) = root["data"], rows.allSatisfy({ $0["id"].string?.isEmpty == false }) else { throw APIConnectionError.invalidResponse }
            var seen = Set<String>()
            let ids = rows.compactMap { $0["id"].string }.filter { seen.insert($0).inserted }
            try ids.forEach { try APIModel(id: $0).validate() }
            return ids
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIConnectionError { throw error }
        catch { throw APIConnectionError.unreachable }
    }
    func refresh(_ id: UUID, importModels: Bool, session: URLSession = .shared) async {
        guard let c = connections.first(where: { $0.id == id }) else { return }
        let token = UUID(); discovery[id] = token; loading.insert(id)
        defer { if discovery[id] == token { loading.remove(id); discovery[id] = nil } }
        do {
            let ids = try await Self.discover(c, credentials: secrets.read(id), session: session)
            guard !Task.isCancelled, discovery[id] == token, connections.first(where: { $0.id == id })?.revision == c.revision else { return }
            if importModels {
                var updated = c
                updated.models += ids.filter { key in !updated.models.contains { $0.id == key } }.map { APIModel(id: $0) }
                try save(updated, credentials: secrets.read(id))
            }
            status[id] = ids.isEmpty ? APIConnectionError.emptyModels.localizedDescription : "Connected · \(ids.count) models advertised. Inference not tested."
        } catch {
            guard !Task.isCancelled, discovery[id] == token else { return }
            status[id] = (error as? APIConnectionError)?.localizedDescription ?? "Discovery failed."
        }
    }
}

/// Never forward configured credentials to a different redirect destination.
final class APIHTTPRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
