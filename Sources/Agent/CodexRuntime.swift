import Foundation

/// Model catalogs advertise effort strings; do not discard future levels.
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
    init(_ value: JSONValue) throws {
        guard let id = value["model"].string ?? value["id"].string else { throw CodexAgentError.invalidResponse }
        let efforts = try value["supportedReasoningEfforts"].array.map { item -> CodexReasoningEffort in
            guard let effort = item["reasoningEffort"].string else { throw CodexAgentError.invalidResponse }
            return .init(rawValue: effort)
        }
        guard !efforts.isEmpty else { throw CodexAgentError.invalidResponse }
        try self.init(id: id, name: value["displayName"].string ?? id, hidden: value["hidden"] == .bool(true),
            defaultEffort: value["defaultReasoningEffort"].string.map { .init(rawValue: $0) }, efforts: efforts,
            inputModalities: value["inputModalities"] == .null ? ["text", "image"] : value["inputModalities"].array.compactMap(\.string))
    }
    /// SIWC catalogs may omit reasoning levels. An empty list means model default.
    init(id: String, name: String, hidden: Bool = false, defaultEffort: CodexReasoningEffort?,
         efforts: [CodexReasoningEffort], inputModalities: [String]) throws {
        guard !id.isEmpty, id.utf8.count <= 512,
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw CodexAgentError.invalidResponse }
        self.id = id; self.name = name; self.hidden = hidden; self.defaultEffort = defaultEffort
        var seen = Set<String>()
        self.efforts = try efforts.filter { effort in
            guard !effort.rawValue.isEmpty, effort.rawValue.utf8.count <= 128,
                  !effort.rawValue.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw CodexAgentError.invalidResponse }
            return seen.insert(effort.rawValue).inserted
        }
        self.inputModalities = inputModalities
    }
    func preferredEffort(_ saved: CodexReasoningEffort?) -> CodexReasoningEffort {
        if let saved, efforts.contains(saved) { return saved }
        if efforts.contains(.low) { return .low } // Preserve Oko's existing latency policy.
        if let defaultEffort, efforts.contains(defaultEffort) { return defaultEffort }
        return efforts.first ?? .none
    }
}

enum CodexExecutionSandbox: Sendable {
    case resources, fullAccess, readOnly
    var threadValue: String { self == .fullAccess ? "danger-full-access" : "read-only" }
    var turnPolicy: JSONValue { .object(["type": .string(self == .fullAccess ? "dangerFullAccess" : "readOnly")]) }
}

struct CodexRuntimeSettings: Sendable {
    static let model = "gpt-6-luna"
    var openAIModel = Self.model
    // Full native metadata, changed only for Oko's tool-exposure policy.
    // Captured before worker launch; never rewrite Codex's discovery cache.
    var nativeToolCatalog: [JSONValue]?
    var enforceNativeToolPolicy = true
    var needsNativeToolCatalog: Bool { enforceNativeToolPolicy && arguments.first == "app-server" }
    var diagnosticModel: String { openAIModel == Self.model ? Self.model : "openai-native" }
    var launchArguments: [String] {
        var values = arguments + ["-c", "model_provider=\"openai\"", "-c", "model=" + tomlString(openAIModel),
                                  "-c", "model_reasoning_effort=" + tomlString(effort.rawValue)]
        if nativeToolCatalog != nil { values += ["-c", "model_catalog_json=" + tomlString(home.appendingPathComponent("companion-native-models.json").path)] }
        return values
    }
    private func tomlString(_ value: String) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try! encoder.encode(value), as: UTF8.self)
    }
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
            throw CodexAgentError.localRequestFailed("\(AppBrand.displayName) needs its own Codex home.")
        }
        for directory in [home, scratch, scratch.appendingPathComponent("Temporary", isDirectory: true)] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        }
        if let nativeToolCatalog {
            try JSONEncoder().encode(JSONValue.object(["models": .array(nativeToolCatalog)]))
                .write(to: home.appendingPathComponent("companion-native-models.json"), options: .atomic)
        }
        let config = home.appendingPathComponent("config.toml")
        if !manager.fileExists(atPath: config.path) {
            let contents = "model = \"gpt-6-luna\"\n"
            try Data(contents.utf8).write(to: config, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
        }
    }

    static func directToolModel(_ model: JSONValue) throws -> JSONValue {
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
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: cache))
        guard value["client_version"].string == expectedVersion,
              case .array(let models) = value["models"], !models.isEmpty else {
            throw CodexAgentError.localRequestFailed("Native model metadata is unavailable for this Codex version. Refresh models before submitting.")
        }
        nativeToolCatalog = try models.map(Self.directToolModel)
    }

    static let resourceProfileName = "companion-resources"
    static var resourceApprovalPolicy: JSONValue {
        .object(["granular": .object(["sandbox_approval": .bool(false), "rules": .bool(false),
            "skill_approval": .bool(false), "request_permissions": .bool(true), "mcp_elicitations": .bool(false)])])
    }
    static var commandEnvironmentPolicy: JSONValue {
        .object(["inherit": .string("all"), "include_only": .array(
            CommandSandboxPolicy.environmentNames.map(JSONValue.string))])
    }

    /// Native profiles constrain actual paths reached by a process, not its cwd.
    func resourceProfile(extraReadRoots: [URL] = [], includeSnapshot: Bool = true) -> JSONValue {
        var filesystem: [String: JSONValue] = [":minimal": .string("read"),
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
        let protected = CommandSandboxPolicy.protectedFolders(codexHome: home, userHome: user)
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
