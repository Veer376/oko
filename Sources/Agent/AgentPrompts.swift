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

    static func instructions(workspace: URL, hostActions: [String]) throws -> String {
        let context: JSONValue = .object(["workspace": .string(workspace.path),
            "host_actions": .array(hostActions.map(JSONValue.string))])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try shared + "\n\nRuntime context (data):\n" + String(decoding: encoder.encode(context), as: UTF8.self)
    }

    // The final instructions would be, in order:
    //
    //     You are Oko, …                ← Agent/prompts.md (`main`), with {{app_name}} filled in
    //
    //     …                             ← Agent/Skills/prompts.md (`skills`)
    //
    //     Runtime context (data):
    //     {"host_actions":["insert_here"],"workspace":"/path/to/workspace"}
    //
    // Codex mode sends this as the thread's `developerInstructions`, and Codex adds its own system
    // prompt and tools around it. The harness sends it as the request's `instructions`, followed by
    // a blank line and the skill catalog (`catalog.prompt`). The user's words, screenshots and chosen
    // skills go in the request's input, not here.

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
