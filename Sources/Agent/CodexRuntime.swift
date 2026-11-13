import Foundation

/// The app-server advertises effort strings; do not discard future levels.
struct CodexReasoningEffort: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: any Encoder) throws { var value = encoder.singleValueContainer(); try value.encode(rawValue) }
    static let none = Self(rawValue: "none"), minimal = Self(rawValue: "minimal"), low = Self(rawValue: "low"), medium = Self(rawValue: "medium")
    static let high = Self(rawValue: "high"), xhigh = Self(rawValue: "xhigh"), max = Self(rawValue: "max"), ultra = Self(rawValue: "ultra")
    var title: String { ["none": "Off", "xhigh": "Extra High", "max": "Maximum"][rawValue] ?? rawValue.capitalized }
    var diagnosticValue: Self? { [Self.none, .minimal, .low, .medium, .high, .xhigh, .max, .ultra].contains(self) ? self : nil }
}

struct CodexModel: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let hidden: Bool
    let defaultEffort: CodexReasoningEffort?
    let efforts: [CodexReasoningEffort]
    let inputModalities: [String]
    init(_ value: CodexJSON, allowsEmptyReasoning: Bool = false) throws {
        guard let id = value["model"].string ?? value["id"].string, !id.isEmpty, id.utf8.count <= 512,
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw CodexAgentError.invalidResponse }
        self.id = id; name = value["displayName"].string ?? id; hidden = value["hidden"] == .bool(true)
        defaultEffort = value["defaultReasoningEffort"].string.map { .init(rawValue: $0) }
        var seen = Set<String>()
        efforts = try value["supportedReasoningEfforts"].array.compactMap { item in
            guard let effort = item["reasoningEffort"].string, !effort.isEmpty, effort.utf8.count <= 128,
                  !effort.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw CodexAgentError.invalidResponse }
            return seen.insert(effort).inserted ? CodexReasoningEffort(rawValue: effort) : nil
        }
        guard !efforts.isEmpty || allowsEmptyReasoning else { throw CodexAgentError.invalidResponse }
        inputModalities = value["inputModalities"] == .null ? ["text", "image"] : value["inputModalities"].array.compactMap(\.string)
    }
    func preferredEffort(_ saved: CodexReasoningEffort?) -> CodexReasoningEffort {
        if let saved, efforts.contains(saved) { return saved }
        if efforts.contains(.low) { return .low } // Preserve Oko's existing latency policy.
        if let defaultEffort, efforts.contains(defaultEffort) { return defaultEffort }
        return efforts.first ?? .none
    }
}

enum CodexModelSelection: Hashable, Sendable { case openAI(String), external(String) }

enum CodexExecutionSandbox: Sendable {
    case resources, fullAccess, readOnly
    var threadValue: String { self == .fullAccess ? "danger-full-access" : "read-only" }
    var turnPolicy: CodexJSON { .object(["type": .string(self == .fullAccess ? "dangerFullAccess" : "readOnly")]) }
}

struct CodexRuntimeSettings: Sendable {
    // Codex is the execution harness for every provider here. Choosing Ollama or
    // a configured API changes its model endpoint, not the Swift RPC/tool pipeline.
    static let model = "gpt-6-luna"
    var localModel: String?
    var openAIModel = Self.model
    var apiSelection: String?
    var apiSnapshot: APIConnectionSnapshot?
    var apiThinking: CodexThinkingSelection?
    var apiToolAliases: [CodexDynamicTool.DirectAlias: String] = [:]
    // Full native metadata, changed only for Oko's tool-exposure policy.
    // Captured before worker launch; never rewrite Codex's discovery cache.
    var nativeToolCatalog: [CodexJSON]?
    var enforceNativeToolPolicy = true
    var needsNativeToolCatalog: Bool { enforceNativeToolPolicy && isOpenAI && arguments.first == "app-server" }
    var localModels: [OllamaLocalModel] = []
    var selectedModel: String { apiSnapshot?.model.id ?? apiSelection ?? localModel ?? openAIModel }
    var selection: String? { apiSelection ?? localModel }
    var providerID: String { apiSelection != nil ? (apiSnapshot?.connection.providerID ?? "companion-api-unavailable") : (localModel == nil ? "openai" : "ollama") }
    var diagnosticModel: String { apiSelection != nil ? "custom-api" : (localModel == nil ? (openAIModel == Self.model ? Self.model : "openai-native") : "ollama-local") }
    var diagnosticEffort: CodexReasoningEffort? { localModel == nil ? effort.diagnosticValue : nil }
    var isOpenAI: Bool { localModel == nil && apiSelection == nil }
    mutating func select(_ selection: String?) {
        apiSelection = selection.flatMap { APIConnection.parseSelection($0) != nil || $0.hasPrefix("cliproxyapi:") ? $0 : nil }
        localModel = apiSelection == nil ? selection : nil
        apiSnapshot = nil; apiThinking = nil
        effort = localModel != nil ? .none : .low
    }
    var apiReasoningEffort: CodexReasoningEffort? {
        if let apiThinking { return apiThinking.effort }
        return apiSnapshot?.model.defaultReasoning.map { .init(rawValue: $0) }
    }
    var omitsReasoning: Bool { apiSelection != nil && apiReasoningEffort == nil }
    var launchArguments: [String] {
        if let snapshot = apiSnapshot {
            let provider = snapshot.connection.providerID
            var values = arguments + ["-c", "model_provider=" + tomlString(provider), "-c", "model=" + tomlString(snapshot.model.id),
                "-c", "model_providers.\(provider).name=" + tomlString(snapshot.connection.name),
                "-c", "model_providers.\(provider).base_url=" + tomlString(snapshot.connection.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))),
                "-c", "model_providers.\(provider).wire_api=\"responses\"",
                "-c", "model_providers.\(provider).requires_openai_auth=false",
                "-c", "model_catalog_json=" + tomlString(home.appendingPathComponent("api-models.json").path),
                "-c", "web_search=\"disabled\"", "-c", "model_reasoning_summary=\"none\""]
            if snapshot.connection.authentication == .bearer { values += ["-c", "model_providers.\(provider).env_key=\"COMPANION_API_KEY\""] }
            if !snapshot.connection.headerNames.isEmpty {
                let headers = snapshot.connection.headerNames.enumerated().map { index, name in
                    tomlString(name) + "=" + tomlString("COMPANION_API_HEADER_\(index)")
                }.joined(separator: ",")
                values += ["-c", "model_providers.\(provider).env_http_headers={" + headers + "}"]
            }
            if let reasoning = apiReasoningEffort { values += ["-c", "model_reasoning_effort=" + tomlString(reasoning.rawValue)] }
            return values
        }
        guard localModel != nil else {
            var values = arguments + ["-c", "model_provider=\"openai\"", "-c", "model=" + tomlString(openAIModel),
                                "-c", "model_reasoning_effort=" + tomlString(effort.rawValue)]
            if nativeToolCatalog != nil { values += ["-c", "model_catalog_json=" + tomlString(home.appendingPathComponent("companion-native-models.json").path)] }
            return values
        }
        let catalog = home.appendingPathComponent("ollama-models.json").path
        return arguments + ["-c", "model_provider=\"ollama\"", "-c", "model=" + tomlString(selectedModel),
                            "-c", "model_reasoning_effort=\"none\"",
                            "-c", "model_catalog_json=" + tomlString(catalog), "-c", "web_search=\"disabled\""]
    }
    private func tomlString(_ value: String) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try! encoder.encode(value), as: UTF8.self)
    }
    // Preserve the native Codex Low default; API models use their declared default.
    var effort: CodexReasoningEffort = .low
    var executionSandbox: CodexExecutionSandbox = .resources
    var permissionSnapshot: ResourcePermissionSnapshot?
    var home: URL
    var scratch: URL
    var executable: URL?
    var arguments: [String] = ["app-server", "--listen", "stdio://", "-c", "features.default_mode_request_user_input=true", "-c", "features.send_message_to_user_async=false", "-c", "features.apps=false", "-c", "agents.enabled=false", "-c", "features.multi_agent=false", "-c", "features.multi_agent_v2=false", "-c", "features.goals=false", "-c", "features.current_time_reminder=false", "-c", "features.sleep_tool=false", "-c", "features.code_mode.enabled=false", "-c", "features.code_mode_only=false"]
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
            throw CodexAgentError.turnFailed("\(AppBrand.displayName) needs its own Codex home.")
        }
        for directory in [home, scratch, scratch.appendingPathComponent("Temporary", isDirectory: true)] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        }
        if let nativeToolCatalog {
            try JSONEncoder().encode(CodexJSON.object(["models": .array(nativeToolCatalog)]))
                .write(to: home.appendingPathComponent("companion-native-models.json"), options: .atomic)
        }
        if apiSelection != nil {
            guard let snapshot = apiSnapshot else { throw APIConnectionError.unavailable }
            try snapshot.validate()
            if let effort = apiReasoningEffort, !snapshot.model.reasoningLevels.contains(effort.rawValue) {
                throw CodexAgentError.turnFailed("Selected API model does not support that thinking level. Choose another level with /thinking.")
            }
            try JSONEncoder().encode(CodexJSON.object(["models": .array(snapshot.connection.models.filter(\.enabled).map { model in
                var entry = model.catalogEntry
                if model.id == snapshot.model.id { entry["default_reasoning_level"] = apiReasoningEffort.map { .string($0.rawValue) } ?? .null }
                return .object(entry)
            })]))
                .write(to: home.appendingPathComponent("api-models.json"), options: .atomic)
        }
        if localModel != nil {
            let catalog = CodexJSON.object(["models": .array(localModels.filter(\.supportsTools).map { .object($0.catalogEntry) })])
            try JSONEncoder().encode(catalog).write(to: home.appendingPathComponent("ollama-models.json"), options: .atomic)
        }
        let config = home.appendingPathComponent("config.toml")
        if !manager.fileExists(atPath: config.path) {
            let contents = "model = \"gpt-6-luna\"\n"
            try Data(contents.utf8).write(to: config, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
        }
    }

    static func directToolModel(_ model: CodexJSON) throws -> CodexJSON {
        guard case .object(var fields) = model, let slug = fields["slug"]?.string, !slug.isEmpty else {
            throw CodexAgentError.invalidResponse
        }
        fields["tool_mode"] = .string("direct")
        if case .array(let tools) = fields["experimental_supported_tools"] {
            let disabled = Set(["clock", "request_user_input_async", "send_user_message_async", "send_message_to_user_async"])
            fields["experimental_supported_tools"] = .array(tools.filter { $0.string.map { !disabled.contains($0) } ?? true })
        }
        return .object(fields)
    }

    mutating func captureNativeToolCatalog() throws {
        guard needsNativeToolCatalog else { return }
        let cache = home.appendingPathComponent("models_cache.json")
        guard FileManager.default.fileExists(atPath: cache.path) else { nativeToolCatalog = nil; return }
        let value = try JSONDecoder().decode(CodexJSON.self, from: Data(contentsOf: cache))
        guard value["client_version"].string == expectedVersion,
              case .array(let models) = value["models"], !models.isEmpty else {
            throw CodexAgentError.turnFailed("Native model metadata is unavailable for this Codex version. Refresh models before submitting.")
        }
        nativeToolCatalog = try models.map(Self.directToolModel)
    }

    static let resourceProfileName = "companion-resources"
    static var resourceApprovalPolicy: CodexJSON {
        .object(["granular": .object(["sandbox_approval": .bool(false), "rules": .bool(false),
            "skill_approval": .bool(false), "request_permissions": .bool(true), "mcp_elicitations": .bool(false)])])
    }
    static var commandEnvironmentPolicy: CodexJSON {
        .object(["inherit": .string("all"), "include_only": .array(
            ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "LC_ALL"].map(CodexJSON.string))])
    }

    /// Native profiles constrain actual paths reached by a process, not its cwd.
    func resourceProfile(extraReadRoots: [URL] = [], includeSnapshot: Bool = true) -> CodexJSON {
        var filesystem: [String: CodexJSON] = [":minimal": .string("read"),
            ":workspace_roots": .object([".": .string("write"), ".git": .string("read"),
                ".agents": .string("read"), ".codex": .string("read"), ".aws": .string("read")]),
            scratch.path: .string("write")]
        let user = FileManager.default.homeDirectoryForCurrentUser
        for root in extraReadRoots + [user.appendingPathComponent(".agents/skills")] {
            filesystem[root.standardizedFileURL.path] = .string("read")
        }
        for entry in includeSnapshot ? permissionSnapshot?.profileEntries ?? [] : [] {
            if entry["path"]["type"].string == "path", let path = entry["path"]["path"].string,
               let access = entry["access"].string, access == "write" || access == "read" {
                // Multiple scopes contribute access. A later read grant cannot
                // downgrade an existing write grant for the same resource.
                if access == "write" || filesystem[path] != .string("write") { filesystem[path] = .string(access) }
            }
        }
        for entry in includeSnapshot ? permissionSnapshot?.protectedEntries ?? [] : [] {
            if entry["path"]["type"].string == "path", let path = entry["path"]["path"].string,
               let access = entry["access"].string, access == "read" || access == "deny" {
                filesystem[path] = .string(access)
            }
        }
        let protected = [home, home.deletingLastPathComponent().appendingPathComponent("Permissions"),
            home.deletingLastPathComponent().appendingPathComponent("APIConnections"),
            home.deletingLastPathComponent().appendingPathComponent("CLIProxyAPI"),
            user.appendingPathComponent(".codex"), user.appendingPathComponent("Library/Application Support/CompanionComputerUse")]
        for root in protected {
            filesystem[root.standardizedFileURL.path] = .string("deny")
            filesystem[root.resolvingSymlinksInPath().standardizedFileURL.path] = .string("deny")
        }
        return .object(["filesystem": .object(filesystem),
            "network": .object(["enabled": .bool(includeSnapshot && (permissionSnapshot?.networkAllowed ?? false))])])
    }

    var environment: [String: String] {
        // An app-owned CODEX_HOME isolates config/auth/history from the desktop
        // app and user's CLI. Scratch is the default cwd, not a security boundary.
        // Do not inherit provider keys, Desktop transport switches or alternate DB roots.
        let original = ProcessInfo.processInfo.environment
        var env = original.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL"].contains($0.key) }
        env["CODEX_HOME"] = home.path
        env["TMPDIR"] = scratch.appendingPathComponent("Temporary", isDirectory: true).path
        if let snapshot = apiSnapshot { env.merge(snapshot.environment) { _, new in new } }
        env["PATH"] = [original["PATH"] ?? "", FileManager.default.homeDirectoryForCurrentUser.path + "/.npm-global/bin",
                       "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")
        return env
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
         "tool_mode": .string("direct"),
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
