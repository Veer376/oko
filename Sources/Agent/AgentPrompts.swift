import Foundation

/// Markdown owns behavior. Swift loads it and appends facts about the current runtime.
enum AgentPrompts {
    struct Invalid: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let mainDocument = Result { try load(subdirectory: "Agent") }
    private static let skillsDocument = Result { try load(subdirectory: "Agent/Skills") }

    static var main: String { get throws { try mainDocument.get() } }
    static var skills: String { get throws { try skillsDocument.get() } }
    static var shared: String { get throws { try main + "\n\n" + skills } }

    /// Host actions the app carries out from an answer's `oko` blocks. Codex mode and the harness list the same ones.
    static let hostActions = HostActionKind.allCases.map(\.rawValue)

    /// `granted` lists what commands may already use beyond the workspace. Nil omits the key: Codex mode
    /// fixes its instructions when a thread starts, so a later grant would make a listing there untrue.
    static func instructions(workspace: URL, hostActions: [String], granted: [ResourcePermissionResource]? = nil) throws -> String {
        try shared + "\n\n" + runtimeContext(workspace: workspace, hostActions: hostActions, granted: granted)
    }

    /// Facts frozen for one harness turn, separate from the reusable behavior rules.
    static func runtimeContext(workspace: URL, hostActions: [String], granted: [ResourcePermissionResource]? = nil) throws -> String {
        var context: [String: JSONValue] = ["workspace": .string(workspace.path),
            "host_actions": .array(hostActions.map(JSONValue.string))]
        if let granted {
            func paths(_ access: ResourcePermissionAccess) -> JSONValue {
                .array(granted.filter { $0.kind != .network && $0.access == access }.map { .string($0.path) })
            }
            context["granted_resources"] = .object(["read": paths(.read), "write": paths(.write),
                                                    "network": .bool(granted.contains(.network))])
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try "Runtime context (data):\n" + String(decoding: encoder.encode(JSONValue.object(context)), as: UTF8.self)
    }

    // The final instructions would be, in order:
    //
    //     You are Oko, …                ← Agent/prompts.md (`main`), with {{app_name}} filled in
    //
    //     …                             ← Agent/Skills/prompts.md (`skills`)
    //
    //     Runtime context (data):
    //     {"granted_resources":{"network":false,"read":[],"write":["/Users/me/Projects"]},
    //      "host_actions":["insert_here"],"workspace":"/path/to/workspace"}      ← granted_resources: harness only
    //
    // Codex mode sends this as the thread's `developerInstructions`, and Codex adds its own system
    // prompt and tools around it. The harness puts `shared` and the skill catalog in the first
    // developer message, with runtimeContext in `instructions`. User words, screenshots and chosen
    // skill bodies remain user input. The insertion rule stays in the unchanged shared prompt.

    static func load(subdirectory: String, bundle: Bundle = .main) throws -> String {
        guard let url = bundle.url(forResource: "prompts", withExtension: "md", subdirectory: subdirectory) else {
            throw Invalid("Missing prompt resource: " + subdirectory + "/prompts.md")
        }
        return try render(String(contentsOf: url, encoding: .utf8))
    }

    static func render(_ source: String, appName: String = AppBrand.displayName) throws -> String {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Invalid("The prompt document is empty.") }
        let identity = "You are {{app_name}}"
        return text.hasPrefix(identity) ? "You are " + appName + text.dropFirst(identity.count) : text
    }

    /// Old Codex chats contain presentation packets. Hide only their recognized schema.
    static func isLegacyPresentation(_ text: String) -> Bool {
        guard let prefix = ["Oko response instructions:\n", "Companion response instructions:\n"].first(where: text.hasPrefix),
              let packet = try? JSONDecoder().decode(JSONValue.self, from: Data(text.dropFirst(prefix.count).utf8)) else { return false }
        return packet["version"] == .integer(1) && packet["sections"].array.first?["id"].string == "responseStyle"
    }
}
