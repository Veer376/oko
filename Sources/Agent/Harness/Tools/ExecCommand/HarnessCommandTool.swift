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

    init(settings: CodexRuntimeSettings) {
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
    // Oko adds resource consent and a display title; the runner is always sandboxed.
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
            "description": .string("Runs a command to completion and returns its output. The process is terminated on timeout or cancellation and cannot be resumed."),
            "parameters": .object(["type": .string("object"), "required": .array([.string("cmd")]),
                "additionalProperties": .bool(false), "properties": .object([
                    "cmd": field("string", "Shell command to execute."),
                    "title": .object(["type": .string("string"), "maxLength": .integer(180),
                        "description": .string("Short plain-language title describing the intended work. Display only; does not change execution or permissions.")]),
                    "workdir": field("string", "Working directory for the command. Defaults to the turn cwd."),
                    "resources": .object(["type": .string("object"), "additionalProperties": .bool(false),
                        "description": .string("Access this command needs beyond the work folder. Existing grants apply automatically; missing access is requested before execution."),
                        "properties": .object(["read": paths("Absolute paths to files or folders needed for reading."),
                            "write": paths("Absolute paths to files or folders needed for reading and editing."),
                            "network": field("boolean", "Set true if the command needs Internet or local network access.")])]),
                    "reason": field("string", "Briefly explain why the requested resource access is needed."),
                    "shell": field("string", "Shell binary to launch. Defaults to the user's default shell."),
                    "timeout_ms": field("number", "Maximum command runtime. Defaults to 10000 ms."),
                    "max_output_tokens": field("number", "Output token budget. Defaults to 10000 tokens; larger requests may be capped by policy.")])])])
    }()

    struct Prepared: Sendable {
        let command: String
        let title: String?
        let request: CommandRequest
        let outputTokens: Int
        let timeoutMS: Int
        let resources: [ResourcePermissionResource]
        let reason: String?
    }
    struct Invalid: Error { let message: String }

    func prepare(_ call: HarnessFunctionCall) throws -> Prepared {
        guard call.name == Self.name else { throw Invalid(message: "Unsupported tool. Available tool: exec_command.") }
        guard let data = call.arguments.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data), case .object(let fields) = value else {
            throw Invalid(message: "exec_command arguments must be a JSON object.")
        }
        let allowed: Set<String> = ["cmd", "title", "workdir", "shell", "timeout_ms", "max_output_tokens", "resources", "reason"]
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
        var title: String?
        if let value = fields["title"] {
            guard let text = value.string, text.count <= 180,
                  !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw Invalid(message: "title must be a single-line string of at most 180 characters.")
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            title = trimmed.isEmpty ? nil : trimmed
        }
        let shell = try string("shell", fallback: environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh")
        guard shell.hasPrefix("/") else { throw Invalid(message: "shell must be an absolute executable path.") }
        let path = try string("workdir", fallback: workspace.path)
        let cwd = URL(fileURLWithPath: path.hasPrefix("/") ? path : workspace.appendingPathComponent(path).path).standardizedFileURL
        let timeout = try number("timeout_ms", fallback: Self.defaultTimeoutMS)
        guard (1...Self.maximumTimeoutMS).contains(timeout) else { throw Invalid(message: "timeout_ms must be between 1 and 120000.") }
        let tokens = min(try number("max_output_tokens", fallback: Self.defaultOutputTokens), Self.captureBytes / 4)
        let resources = try Self.resources(fields["resources"])
        let reason = try fields["reason"].map { _ in try string("reason") }
        guard (reason?.count ?? 0) <= 1000 else { throw Invalid(message: "The resource reason is too long.") }
        return .init(command: command, title: title, request: .init(arguments: [shell, "-c", command], workingDirectory: cwd,
            environment: environment, timeout: .milliseconds(timeout), outputByteLimit: Self.captureBytes, policy: policy),
            outputTokens: tokens, timeoutMS: timeout, resources: resources, reason: reason)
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
            "displayTitle": .string(prepared?.title ?? ""),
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
