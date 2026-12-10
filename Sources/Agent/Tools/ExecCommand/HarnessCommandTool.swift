import Foundation

/// Model-facing shell schema and argument validation. CommandProcess owns the PID.
struct HarnessCommandTool: Sendable {
    static let defaultTimeoutMS = 10_000 // Pinned Codex one-shot default.
    static let maximumTimeoutMS = 120_000 // Foreground commands must remain bounded even with model-supplied arguments.
    static let backgroundTimeoutMS = 1_800_000
    static let maximumBackgroundTimeoutMS = 14_400_000
    static let defaultOutputTokens = 10_000 // Pinned Codex unified-exec default.
    static let captureBytes = 1_048_576 // Pinned Codex unified-exec collection ceiling, per capture.
    static let maximumCalls = 32 // Bounds repeated tool errors and model loops within a single user turn.

    let workspace: URL
    let environment: [String: String]

    init(settings: AgentRuntimeSettings) {
        self.init(workspace: settings.scratch, environment: settings.environment)
    }

    init(workspace: URL, environment: [String: String]) {
        self.workspace = workspace; self.environment = environment
    }

    @concurrent func prepareWorkspace() async throws {
        try Task.checkCancellation()
        let manager = FileManager.default
        if !manager.fileExists(atPath: workspace.path) {
            try manager.createDirectory(at: workspace, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let temporary = workspace.appendingPathComponent("Temporary", isDirectory: true)
        if !manager.fileExists(atPath: temporary.path) {
            try manager.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
    }

    // openai/codex rust-v0.157.0: shell_spec.rs + one_shot_exec_command_spec.
    // Apache-2.0. Login/environment selection are disabled; Oko adds one description shown on the command's row.
    static let name = "exec_command"
    static let definition: JSONValue = {
        func field(_ type: String, _ description: String) -> JSONValue {
            .object(["type": .string(type), "description": .string(description)])
        }
        return .object(["type": .string("function"), "name": .string(Self.name), "strict": .bool(false),
            "description": .string("Runs a shell command and returns its output, or starts a background job."),
            "parameters": .object(["type": .string("object"), "required": .array([.string("cmd")]),
                "additionalProperties": .bool(false), "properties": .object([
                    "cmd": field("string", "Shell command. For generated files, chain the write and checks for the expected artifact with &&."),
                    "description": .object(["type": .string("string"), "maxLength": .integer(180),
                        "description": .string("What this does, in a few plain words. Shown to the user. Required for background jobs.")]),
                    "workdir": field("string", "Working directory. Defaults to the workspace."),
                    "background": field("boolean", "Return the job number after launch. Oko reports when the job ends. Default false."),
                    "timeout_ms": field("integer", "Foreground: default 10000, max 120000. Background lifetime: default 1800000, max 14400000."),
                    "max_output_tokens": field("integer", "Foreground output budget. Default 10000.")])])])
    }()

    struct Prepared: Sendable {
        let command: String
        let description: String?
        let request: CommandRequest
        let outputTokens: Int
        let timeoutMS: Int
        let background: Bool
    }
    struct Invalid: Error { let message: String }

    enum Action {
        case execute(Prepared)
        case job(HarnessCommandJobTool)
    }

    func action(_ call: HarnessFunctionCall) throws -> Action {
        if call.name == HarnessCommandJobTool.name { return .job(try HarnessCommandJobTool(call)) }
        return .execute(try prepare(call))
    }

    static func fields(_ call: HarnessFunctionCall, allowing keys: Set<String>) throws -> [String: JSONValue] {
        guard let data = call.arguments.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data), case .object(let fields) = value else {
            throw Invalid(message: "\(call.name) arguments must be a JSON object.")
        }
        guard Set(fields.keys).isSubset(of: keys) else { throw Invalid(message: "Unsupported \(call.name) argument.") }
        return fields
    }

    static func flag(_ fields: [String: JSONValue], _ key: String) throws -> Bool {
        guard let value = fields[key] else { return false }
        guard case .bool(let flag) = value else { throw Invalid(message: "\(key) must be a boolean.") }
        return flag
    }

    static func number(_ fields: [String: JSONValue], _ key: String, fallback: Int? = nil) throws -> Int {
        guard let value = fields[key] else {
            if let fallback { return fallback }
            throw Invalid(message: "Missing required argument: \(key).")
        }
        switch value {
        case .integer(let n) where n >= 0: return n
        case .number(let n) where n >= 0 && n < Double(Int.max) && n.rounded(.towardZero) == n: return Int(n)
        default: throw Invalid(message: "\(key) must be a nonnegative integer.")
        }
    }

    func prepare(_ call: HarnessFunctionCall) throws -> Prepared {
        guard call.name == Self.name else { throw Invalid(message: "Unsupported tool: \(call.name).") }
        let fields = try Self.fields(call, allowing: ["cmd", "description", "workdir", "background", "timeout_ms", "max_output_tokens"])
        func string(_ key: String, fallback: String? = nil) throws -> String {
            guard let value = fields[key] else {
                if let fallback { return fallback }
                throw Invalid(message: "Missing required argument: \(key).")
            }
            guard let text = value.string, !text.isEmpty, !text.contains("\0") else { throw Invalid(message: "\(key) must be a nonempty string without NUL bytes.") }
            return text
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
        let background = try Self.flag(fields, "background")
        guard !background || description != nil else { throw Invalid(message: "A background job requires a description.") }
        let maximum = background ? Self.maximumBackgroundTimeoutMS : Self.maximumTimeoutMS
        let timeout = try Self.number(fields, "timeout_ms", fallback: background ? Self.backgroundTimeoutMS : Self.defaultTimeoutMS)
        guard (1...maximum).contains(timeout) else { throw Invalid(message: "timeout_ms must be between 1 and \(maximum).") }
        let tokens = min(try Self.number(fields, "max_output_tokens", fallback: Self.defaultOutputTokens), Self.captureBytes / 4)
        return .init(command: command, description: description, request: .init(arguments: [shell] + shellFlags + [command], workingDirectory: cwd,
            environment: environment, timeout: .milliseconds(timeout), outputByteLimit: Self.captureBytes),
            outputTokens: tokens, timeoutMS: timeout, background: background)
    }

    func item(call: HarnessFunctionCall, prepared: Prepared?, jobTitle: String? = nil, outcome: HarnessCommandOutput?) -> JSONValue {
        var fields: [String: JSONValue] = ["id": .string(call.id), "type": .string("commandExecution"),
            "displayTitle": .string(jobTitle ?? prepared?.description ?? ""),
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
