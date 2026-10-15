import Foundation

enum CodexReasoningEffort: String, Codable, Sendable { case low, medium }

enum CodexExecutionSandbox: Sendable {
    case fullAccess, readOnly
    var threadValue: String { self == .fullAccess ? "danger-full-access" : "read-only" }
    var turnPolicy: CodexJSON { .object(["type": .string(self == .fullAccess ? "dangerFullAccess" : "readOnly")]) }
}

struct CodexRuntimeSettings: Sendable {
    static let model = "gpt-6-luna"
    // Medium is available only to the opt-in benchmark; the app uses Low.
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
}
