import Foundation

/// Model-facing adapter only; CommandRunner remains the sole process/sandbox owner.
struct HarnessCommandTool: Sendable {
    static let defaultTimeoutMS = 10_000 // Pinned Codex one-shot default.
    static let maximumTimeoutMS = 120_000 // Foreground commands must remain bounded even with model-supplied arguments.
    static let defaultOutputTokens = 10_000 // Pinned Codex unified-exec default.
    static let captureBytes = 1_048_576 // Pinned Codex unified-exec collection ceiling, per capture.
    static let maximumCalls = 32 // Bounds repeated tool errors and model loops within a single user turn.

    let workspace: URL
    let policy: CommandSandboxPolicy
    let environment: [String: String]

    init(settings: AgentRuntimeSettings) {
        self.init(workspace: settings.scratch, policy: .standard(settings: settings),
                  environment: CommandSandboxPolicy.environment(settings: settings))
    }

    init(workspace: URL, policy: CommandSandboxPolicy, environment: [String: String]) {
        self.workspace = workspace; self.policy = policy; self.environment = environment
    }

    @concurrent func prepareWorkspace() async throws {
        try Task.checkCancellation()
        let manager = FileManager.default
        if !manager.fileExists(atPath: workspace.path) {
            try manager.createDirectory(at: workspace, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        _ = try SeatbeltProfile.directory(workspace, writable: true)
        let temporary = workspace.appendingPathComponent("Temporary", isDirectory: true)
        if !manager.fileExists(atPath: temporary.path) {
            try manager.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        _ = try SeatbeltProfile.directory(temporary, writable: true)
    }

    // openai/codex rust-v0.157.0: shell_spec.rs + one_shot_exec_command_spec.
    // Apache-2.0, see HarnessSandboxLicenses. Login/environment selection are disabled;
    // Oko adds resource consent and one description shown on the row and the access card; the runner is always sandboxed.
    static let name = "exec_command"
    static let definition: JSONValue = {
        func field(_ type: String, _ description: String) -> JSONValue {
            .object(["type": .string(type), "description": .string(description)])
        }
        func paths(_ description: String) -> JSONValue {
            .object(["type": .string("array"), "description": .string(description), "maxItems": .integer(32),
                     "items": .object(["type": .string("string")])])
        }
        return .object(["type": .string("function"), "name": .string(Self.name), "strict": .bool(false),
            "description": .string("Runs a shell command and returns its output. Sandboxed to the workspace and granted_resources; request anything else in resources."),
            "parameters": .object(["type": .string("object"), "required": .array([.string("cmd")]),
                "additionalProperties": .bool(false), "properties": .object([
                    "cmd": field("string", "Shell command. For generated files, chain the write and checks for the expected artifact with &&."),
                    "description": .object(["type": .string("string"), "maxLength": .integer(180),
                        "description": .string("What this does, in a few plain words. Shown to the user")]),
                    "workdir": field("string", "Working directory. Defaults to the workspace; grants no access."),
                    "resources": .object(["type": .string("object"), "additionalProperties": .bool(false),
                        "description": .string("Extra access; Oko asks the user."),
                        "properties": .object(["read": paths("Absolute paths to read."),
                            "write": paths("Absolute paths to read and edit."),
                            "network": field("boolean", "Internet or local network access.")])]),
                    "timeout_ms": field("integer", "Default 10000, max 120000."),
                    "max_output_tokens": field("integer", "Default 10000.")])])])
    }()

    struct Prepared: Sendable {
        let command: String
        let description: String?
        let request: CommandRequest
        let outputTokens: Int
        let timeoutMS: Int
        let resources: [ResourcePermissionResource]
    }
    struct Invalid: Error { let message: String }

    func prepare(_ call: HarnessFunctionCall) throws -> Prepared {
        guard call.name == Self.name else { throw Invalid(message: "Unsupported tool. Available tool: exec_command.") }
        guard let data = call.arguments.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data), case .object(let fields) = value else {
            throw Invalid(message: "exec_command arguments must be a JSON object.")
        }
        let allowed: Set<String> = ["cmd", "description", "workdir", "timeout_ms", "max_output_tokens", "resources"]
        guard Set(fields.keys).isSubset(of: allowed) else { throw Invalid(message: "Unsupported exec_command argument.") }
        func string(_ key: String, fallback: String? = nil) throws -> String {
            guard let value = fields[key] else {
                if let fallback { return fallback }
                throw Invalid(message: "Missing required argument: \(key).")
            }
            guard let text = value.string, !text.isEmpty, !text.contains("\0") else { throw Invalid(message: "\(key) must be a nonempty string without NUL bytes.") }
            return text
        }
        func number(_ key: String, fallback: Int) throws -> Int {
            guard let value = fields[key] else { return fallback }
            switch value {
            case .integer(let n) where n >= 0: return n
            case .number(let n) where n.isFinite && n >= 0 && n.rounded(.towardZero) == n && n < Double(Int.max): return Int(n)
            default: throw Invalid(message: "\(key) must be a nonnegative integer.")
            }
        }
        let command = try string("cmd")
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Invalid(message: "cmd must contain a command.") }
        var description: String?
        if let value = fields["description"] {
            guard let text = value.string, text.count <= 180,
                  !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw Invalid(message: "description must be a single-line string of at most 180 characters.")
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            description = trimmed.isEmpty ? nil : trimmed
        }
        // The user's login shell, never a model choice.
        let shell = environment["SHELL"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "/bin/zsh"
        // Non-interactive zsh still evaluates ~/.zshenv. Use Oko's command environment.
        let shellFlags = shell.hasSuffix("/zsh") ? ["-f", "-c"] : ["-c"]
        let path = try string("workdir", fallback: workspace.path)
        let cwd = URL(fileURLWithPath: path.hasPrefix("/") ? path : workspace.appendingPathComponent(path).path).standardizedFileURL
        let timeout = try number("timeout_ms", fallback: Self.defaultTimeoutMS)
        guard (1...Self.maximumTimeoutMS).contains(timeout) else { throw Invalid(message: "timeout_ms must be between 1 and 120000.") }
        let tokens = min(try number("max_output_tokens", fallback: Self.defaultOutputTokens), Self.captureBytes / 4)
        let resources = try Self.resources(fields["resources"])
        return .init(command: command, description: description, request: .init(arguments: [shell] + shellFlags + [command], workingDirectory: cwd,
            environment: environment, timeout: .milliseconds(timeout), outputByteLimit: Self.captureBytes, policy: policy),
            outputTokens: tokens, timeoutMS: timeout, resources: resources)
    }

    private static func resources(_ value: JSONValue?) throws -> [ResourcePermissionResource] {
        guard let value else { return [] }
        guard case .object(let fields) = value, Set(fields.keys).isSubset(of: ["read", "write", "network"]) else {
            throw Invalid(message: "resources accepts read, write and network only.")
        }
        var result: [ResourcePermissionResource] = []
        for access in [ResourcePermissionAccess.write, .read] {
            guard let field = fields[access.rawValue] else { continue }
            guard case .array(let paths) = field, paths.count + result.count <= 32 else { throw Invalid(message: "Expected at most 32 resource paths.") }
            for path in paths {
                guard let path = path.string, path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
                      !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                      let resource = try? ResourcePermissionResource.file(URL(fileURLWithPath: path), access: access) else {
                    throw Invalid(message: "Resource paths must name a file, an existing folder, or one new file under an existing folder, using an absolute path.")
                }
                if !result.contains(where: { $0.path == resource.path }) { result.append(resource) }
            }
        }
        if let network = fields["network"] {
            guard case .bool(let enabled) = network else { throw Invalid(message: "resources.network must be a boolean.") }
            if enabled { result.append(.network) }
        }
        guard result.count <= 32 else { throw Invalid(message: "Request at most 32 resources.") }
        return result
    }

    func item(call: HarnessFunctionCall, prepared: Prepared?, outcome: HarnessCommandOutput?) -> JSONValue {
        var fields: [String: JSONValue] = ["id": .string(call.id), "type": .string("commandExecution"),
            "displayTitle": .string(prepared?.description ?? ""),
            "command": .string(prepared?.command ?? call.name), "cwd": .string(prepared?.request.workingDirectory.path ?? workspace.path),
            "commandActions": .array([]), "status": .string(outcome?.status ?? "inProgress")]
        if let outcome {
            fields["aggregatedOutput"] = .string(outcome.text)
            fields["durationMs"] = .integer(outcome.durationMS)
            if let code = outcome.exitCode { fields["exitCode"] = .integer(code) }
            if let pid = outcome.processID { fields["processId"] = .integer(Int(pid)) }
        }
        return .object(fields)
    }
}
