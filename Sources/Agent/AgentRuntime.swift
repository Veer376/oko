import Foundation

/// Model catalogs advertise effort strings; do not discard future levels.
struct AgentReasoningEffort: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: any Encoder) throws { var value = encoder.singleValueContainer(); try value.encode(rawValue) }
    static let none = Self(rawValue: "none"), minimal = Self(rawValue: "minimal"), low = Self(rawValue: "low"), medium = Self(rawValue: "medium")
    static let high = Self(rawValue: "high"), xhigh = Self(rawValue: "xhigh"), max = Self(rawValue: "max"), ultra = Self(rawValue: "ultra")
    var title: String { ["none": "Off", "xhigh": "Extra High", "max": "Maximum"][rawValue] ?? rawValue.capitalized }
    var diagnosticValue: Self? { [Self.none, .minimal, .low, .medium, .high, .xhigh, .max, .ultra].contains(self) ? self : nil }
}

struct AgentModel: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let hidden: Bool
    let defaultEffort: AgentReasoningEffort?
    let efforts: [AgentReasoningEffort]
    let inputModalities: [String]
    init(_ value: JSONValue) throws {
        guard let id = value["model"].string ?? value["id"].string else { throw AgentError.invalidResponse }
        let efforts = try value["supportedReasoningEfforts"].array.map { item -> AgentReasoningEffort in
            guard let effort = item["reasoningEffort"].string else { throw AgentError.invalidResponse }
            return .init(rawValue: effort)
        }
        guard !efforts.isEmpty else { throw AgentError.invalidResponse }
        try self.init(id: id, name: value["displayName"].string ?? id, hidden: value["hidden"] == .bool(true),
            defaultEffort: value["defaultReasoningEffort"].string.map { .init(rawValue: $0) }, efforts: efforts,
            inputModalities: value["inputModalities"] == .null ? ["text", "image"] : value["inputModalities"].array.compactMap(\.string))
    }
    /// Catalogs may omit reasoning levels. An empty list means model default.
    init(id: String, name: String, hidden: Bool = false, defaultEffort: AgentReasoningEffort?,
         efforts: [AgentReasoningEffort], inputModalities: [String]) throws {
        guard !id.isEmpty, id.utf8.count <= 512,
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw AgentError.invalidResponse }
        self.id = id; self.name = name; self.hidden = hidden; self.defaultEffort = defaultEffort
        var seen = Set<String>()
        self.efforts = try efforts.filter { effort in
            guard !effort.rawValue.isEmpty, effort.rawValue.utf8.count <= 128,
                  !effort.rawValue.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw AgentError.invalidResponse }
            return seen.insert(effort.rawValue).inserted
        }
        self.inputModalities = inputModalities
    }
    func preferredEffort(_ saved: AgentReasoningEffort?) -> AgentReasoningEffort {
        if let saved, efforts.contains(saved) { return saved }
        if efforts.contains(.low) { return .low } // Preserve Oko's existing latency policy.
        if let defaultEffort, efforts.contains(defaultEffort) { return defaultEffort }
        return efforts.first ?? .none
    }
}

struct AgentRuntimeSettings: Sendable {
    static let model = "gpt-6-luna"
    var openAIModel = Self.model
    var effort: AgentReasoningEffort = .low
    var diagnosticModel: String { HarnessTurnDiagnostics.diagnosticModel(openAIModel) }
    var home: URL
    var scratch: URL

    static var standard: Self {
        let base = AppDirectories.root
        return .init(home: base.appendingPathComponent("Harness", isDirectory: true),
                     scratch: base.appendingPathComponent("Scratch", isDirectory: true))
    }

    /// Only app-owned paths are prepared.
    func prepare() throws {
        let manager = FileManager.default
        for directory in [home, scratch, scratch.appendingPathComponent("Temporary", isDirectory: true)] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        }
    }

    var environment: [String: String] {
        // Scratch is the default cwd, not a security boundary.
        // Do not inherit provider keys or unrelated tool roots.
        let original = ProcessInfo.processInfo.environment
        var env = original.filter { ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "SHELL"].contains($0.key) }
        let temporary = scratch.appendingPathComponent("Temporary", isDirectory: true)
        env["TMPDIR"] = temporary.path
        // zsh uses TMPPREFIX for here-documents even when TMPDIR is set.
        env["TMPPREFIX"] = temporary.appendingPathComponent("zsh").path
        env["PATH"] = [original["PATH"] ?? "", FileManager.default.homeDirectoryForCurrentUser.path + "/.npm-global/bin",
                       "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")
        return env
    }
}

struct AgentConversation: Codable, Sendable, Equatable {
    var id = UUID()
    var threadID: String?
    var runtimeHome: String
    var workspace: String
    var modelIdentity: String?
}
