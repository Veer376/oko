import Foundation

enum CodexReasoningEffort: String, Codable, Sendable { case none, minimal, low, medium }

enum CodexExecutionSandbox: Sendable {
    case fullAccess, readOnly
    var threadValue: String { self == .fullAccess ? "danger-full-access" : "read-only" }
    var turnPolicy: CodexJSON { .object(["type": .string(self == .fullAccess ? "dangerFullAccess" : "readOnly")]) }
}

struct CodexRuntimeSettings: Sendable {
    static let model = "gpt-6-luna"
    static let proxyModelName = "gemini-3.8-flash-high"
    static let proxySelection = "cliproxyapi:" + proxyModelName
    var localModel: String?
    var proxyModel: String?
    var proxyConfiguration: CodexProxyConfiguration?
    var localModels: [OllamaLocalModel] = []
    var selectedModel: String { proxyModel ?? localModel ?? Self.model }
    var modelIdentity: String? { proxyModel.map { "cliproxyapi:" + $0 } ?? localModel.map { "ollama:" + $0 } }
    var selection: String? { proxyModel == nil ? localModel : Self.proxySelection }
    var providerID: String { proxyModel != nil ? "companion-proxy" : (localModel == nil ? "openai" : "ollama") }
    var diagnosticModel: String { proxyModel != nil ? "cliproxyapi" : (localModel == nil ? Self.model : "ollama-local") }
    var diagnosticEffort: CodexReasoningEffort? { localModel == nil ? effort : nil }
    var isOpenAI: Bool { localModel == nil && proxyModel == nil }
    mutating func select(_ selection: String?) {
        proxyModel = selection == Self.proxySelection ? Self.proxyModelName : nil
        localModel = proxyModel == nil ? selection : nil
        effort = proxyModel == nil ? .low : .minimal
        proxyConfiguration = nil
    }
    var launchArguments: [String] {
        if proxyModel != nil, let proxyConfiguration {
            return arguments + ["-c", "model_provider=\"companion-proxy\"", "-c", "model=" + tomlString(selectedModel),
                "-c", "model_providers.companion-proxy.name=\"CLIProxyAPI\"",
                "-c", "model_providers.companion-proxy.base_url=" + tomlString(proxyConfiguration.baseURL),
                "-c", "model_providers.companion-proxy.env_key=\"COMPANION_PROXY_API_KEY\"",
                "-c", "model_providers.companion-proxy.wire_api=\"responses\"",
                "-c", "model_catalog_json=" + tomlString(home.appendingPathComponent("proxy-models.json").path),
                "-c", "model_reasoning_effort=\"minimal\"", "-c", "web_search=\"disabled\""]
        }
        guard localModel != nil else { return arguments + ["-c", "model_reasoning_effort=" + tomlString(effort.rawValue)] }
        let catalog = home.appendingPathComponent("ollama-models.json").path
        return arguments + ["-c", "model_provider=\"ollama\"", "-c", "model=" + tomlString(selectedModel),
                            "-c", "model_reasoning_effort=\"none\"",
                            "-c", "model_catalog_json=" + tomlString(catalog), "-c", "web_search=\"disabled\""]
    }
    private func tomlString(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    // The ChatGPT-auth Codex catalog advertises Low as Luna's minimum; Gemini supports Minimal.
    var effort: CodexReasoningEffort = .low
    var executionSandbox: CodexExecutionSandbox = .fullAccess
    var home: URL
    var scratch: URL
    var executable: URL?
    var arguments: [String] = ["app-server", "--listen", "stdio://"]
    var expectedVersion = "0.157.0"

    static var standard: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacVoiceCompanion", isDirectory: true)
        return .init(home: base.appendingPathComponent("Codex", isDirectory: true),
                     scratch: base.appendingPathComponent("Scratch", isDirectory: true),
                     executable: CodexAppServer.executable())
    }

    /// Only app-owned paths are prepared. Existing config and auth are preserved.
    func prepare() throws {
        let manager = FileManager.default
        let normalHome = manager.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
            .resolvingSymlinksInPath().standardizedFileURL
        let destination = home.resolvingSymlinksInPath().standardizedFileURL
        guard destination != normalHome, !destination.path.hasPrefix(normalHome.path + "/") else {
            throw CodexAgentError.turnFailed("Companion needs its own Codex home.")
        }
        for directory in [home, scratch] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        }
        if let proxyModel {
            guard proxyModel == Self.proxyModelName, let proxyConfiguration else {
                throw CodexAgentError.turnFailed("CLIProxyAPI is not configured. Choose another provider or configure its local connection.")
            }
            try proxyConfiguration.validate()
            var entry = OllamaLocalModel(name: proxyModel, capabilities: ["tools", "vision"], contextWindow: 65536).catalogEntry
            entry["description"] = .string("Gemini 3.8 Flash High via CLIProxyAPI / Antigravity")
            entry["default_reasoning_level"] = .string("minimal")
            entry["supported_reasoning_levels"] = .array([.object(["effort": .string("minimal"), "description": .string("Minimal (thinking cannot be disabled)")])])
            try JSONEncoder().encode(CodexJSON.object(["models": .array([.object(entry)])]))
                .write(to: home.appendingPathComponent("proxy-models.json"), options: .atomic)
        }
        if localModel != nil {
            let catalog = CodexJSON.object(["models": .array(localModels.filter(\.supportsTools).map { .object($0.catalogEntry) })])
            try JSONEncoder().encode(catalog).write(to: home.appendingPathComponent("ollama-models.json"), options: .atomic)
        }
        let config = home.appendingPathComponent("config.toml")
        if !manager.fileExists(atPath: config.path) {
            // These development defaults are explicitly requested by the user.
            let contents = "model = \"gpt-6-luna\"\napproval_policy = \"never\"\nsandbox_mode = \"danger-full-access\"\n"
            try Data(contents.utf8).write(to: config, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
        }
    }

    var environment: [String: String] {
        // Do not inherit provider keys, Desktop transport switches or alternate DB roots.
        let original = ProcessInfo.processInfo.environment
        var env = original.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL"].contains($0.key) }
        env["CODEX_HOME"] = home.path
        if proxyModel != nil, let proxyConfiguration { env["COMPANION_PROXY_API_KEY"] = proxyConfiguration.apiKey }
        env["PATH"] = [original["PATH"] ?? "", FileManager.default.homeDirectoryForCurrentUser.path + "/.npm-global/bin",
                       "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")
        return env
    }
}

/// Connection credentials stay in an app-owned private file, never in launch arguments or diagnostics.
/// The proxy is externally managed; Companion does not launch it or manage OAuth credentials.
struct CodexProxyConfiguration: Codable, Sendable {
    let baseURL: String
    let apiKey: String
    static func location(home: URL) -> URL { home.deletingLastPathComponent().appendingPathComponent("CLIProxyAPI/connection.json") }
    static func load(home: URL) throws -> Self {
        do {
            let configuration = try JSONDecoder().decode(Self.self, from: Data(contentsOf: location(home: home)))
            try configuration.validate()
            return configuration
        } catch {
            throw CodexAgentError.turnFailed("CLIProxyAPI connection is missing or invalid. Configure the local proxy before selecting it.")
        }
    }
    func validate() throws {
        guard let url = URL(string: baseURL), url.scheme == "http", ["127.0.0.1", "localhost"].contains(url.host ?? ""),
              url.path == "/v1", url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, !apiKey.isEmpty else {
            throw CodexAgentError.turnFailed("CLIProxyAPI requires a local HTTP /v1 endpoint and an API key.")
        }
    }
    func requireModel(_ model: String, session: URLSession = .shared) async throws {
        try validate()
        var request = URLRequest(url: URL(string: baseURL)!.appendingPathComponent("models"), timeoutInterval: 8)
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count < 8_000_000 else {
                throw CodexAgentError.invalidResponse
            }
            let catalog = try JSONDecoder().decode(CodexJSON.self, from: data)
            guard catalog["data"].array.contains(where: { $0["id"].string == model && $0["owned_by"].string == "antigravity" }) else {
                throw CodexAgentError.turnFailed("Selected Antigravity model is unavailable in CLIProxyAPI. Check its Google sign-in.")
            }
        } catch is CancellationError { throw CancellationError() }
        catch let error as CodexAgentError { throw error }
        catch { throw CodexAgentError.turnFailed("Cannot reach CLIProxyAPI. Start the configured local proxy and try again.") }
    }
}

struct CodexConversation: Codable, Sendable, Equatable {
    var id = UUID()
    var threadID: String?
    var runtimeHome: String
    var workspace: String
    var modelIdentity: String?
}

/// Ollama discovery is independent of Codex's OpenAI model catalog.
struct OllamaLocalModel: Codable, Sendable, Equatable, Identifiable {
    let name: String
    let capabilities: [String]
    let contextWindow: Int
    var id: String { name }
    var supportsTools: Bool { capabilities.contains("tools") }
    var supportsVision: Bool { capabilities.contains("vision") }

    var catalogEntry: [String: CodexJSON] {
        ["slug": .string(name), "display_name": .string(name), "description": .string("Installed locally in Ollama"),
         "default_reasoning_level": .string("none"),
         "supported_reasoning_levels": .array([.object(["effort": .string("none"), "description": .string("Thinking disabled")])]),
         "shell_type": .string("shell_command"), "visibility": .string("list"), "supported_in_api": .bool(true),
         "priority": .integer(0), "upgrade": .null,
         "base_instructions": .string("You are Codex, an AI assistant with access to tools. Follow the user's request and the supplied instructions. Use available tools when needed, verify their results, and report failures and uncertainty honestly."),
         "supports_reasoning_summaries": .bool(false), "support_verbosity": .bool(false),
         "default_verbosity": .null, "apply_patch_tool_type": .null,
         "truncation_policy": .object(["mode": .string("tokens"), "limit": .integer(10000)]),
         "supports_parallel_tool_calls": .bool(false), "context_window": .integer(contextWindow),
         "experimental_supported_tools": .array([]),
         "input_modalities": .array((supportsVision ? ["text", "image"] : ["text"]).map(CodexJSON.string))]
    }
}

enum OllamaLocalCatalog {
    static let endpoint = URL(string: "http://127.0.0.1:11434")!

    static func discover(session: URLSession = .shared) async throws -> [OllamaLocalModel] {
        func request(_ path: String, model: String? = nil) async throws -> CodexJSON {
            var request = URLRequest(url: endpoint.appendingPathComponent(path), timeoutInterval: 8)
            if let model {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["model": model])
            }
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count < 8_000_000 else {
                throw CodexAgentError.turnFailed("Ollama did not return a valid local model catalog.")
            }
            return try JSONDecoder().decode(CodexJSON.self, from: data)
        }
        let tags = try await request("api/tags")
        guard case .array = tags["models"] else { throw CodexAgentError.invalidResponse }
        var result: [OllamaLocalModel] = []
        for tag in tags["models"].array {
            try Task.checkCancellation()
            guard let name = tag["name"].string, isLocal(tag, name: name) else { continue }
            let details = try await request("api/show", model: name)
            guard isLocal(details, name: name) else { continue }
            let capabilities = details["capabilities"].array.compactMap(\.string)
            let info = details["model_info"]
            let architecture = info["general.architecture"].string ?? ""
            let context: Int
            if case .integer(let value) = info[architecture + ".context_length"] { context = value }
            else { context = 65536 }
            result.append(.init(name: name, capabilities: capabilities, contextWindow: max(2048, context)))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func isLocal(_ metadata: CodexJSON, name: String) -> Bool {
        let lower = name.lowercased()
        return !lower.hasSuffix(":cloud") && !lower.hasSuffix("-cloud") &&
            (metadata["remote_host"].string ?? "").isEmpty && (metadata["remote_model"].string ?? "").isEmpty
    }
}
