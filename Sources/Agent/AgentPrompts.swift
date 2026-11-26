// File: AgentPrompts.swift
// Loads Oko's bundled Markdown system prompts and builds the per-turn runtime context JSON
// (workspace path, granted permissions, and advertised `host_actions`).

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

    /// Supported `oko` actions from the single `OkoActionKind` source of truth.
    /// The runtime filters insertion availability per turn.
    static let hostActions = OkoActionKind.allCases.map(\.rawValue)

    /// `granted` lists what commands may already use beyond the workspace. Nil omits the key: Codex mode
    /// fixes its instructions when a thread starts, so a later grant would make a listing there untrue.
    static func instructions(workspace: URL, hostActions: [String], granted: [ResourcePermissionResource]? = nil) throws -> String {
        try shared + "\n\n" + runtimeContext(workspace: workspace, hostActions: hostActions, granted: granted)
    }

    /// What each runtime fact means to the model, in the order explained. A key is explained only in a
    /// turn that sends it, so the meaning travels with the data rather than in the cached behavior text.
    private static let contextKeyMeanings: [(key: String, meaning: String)] = [
        ("workspace", "the folder commands run in"),
        ("host_actions", "the `oko` calls available this turn"),
        ("granted_resources", "what commands can already use beyond the workspace: paths to read, paths to read and edit, and the network"),
        ("open_canvases", "canvases still on screen, with their place and size"),
    ]

    /// Facts frozen for one harness turn, separate from the reusable behavior rules.
    static func runtimeContext(workspace: URL, hostActions: [String], granted: [ResourcePermissionResource]? = nil,
                               openCanvases: [OpenCanvasSummary] = []) throws -> String {
        var context: [String: JSONValue] = ["workspace": .string(workspace.path),
            "host_actions": .array(hostActions.map(JSONValue.string))]
        if let granted {
            func paths(_ access: ResourcePermissionAccess) -> JSONValue {
                .array(granted.filter { $0.kind != .network && $0.access == access }.map { .string($0.path) })
            }
            context["granted_resources"] = .object(["read": paths(.read), "write": paths(.write),
                                                    "network": .bool(granted.contains(.network))])
        }
        if !openCanvases.isEmpty {
            context["open_canvases"] = .array(openCanvases.map { c in
                var obj: [String: JSONValue] = [
                    "id": .string(c.id),
                    "title": .string(c.title),
                    "x": .integer(c.x),
                    "y": .integer(c.y),
                    "w": .integer(c.w),
                    "h": .integer(c.h),
                ]
                if c.collapsed { obj["collapsed"] = .bool(true) }
                return .object(obj)
            })
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let meanings = contextKeyMeanings.filter { context[$0.key] != nil }.map { "- `\($0.key)`: \($0.meaning)\n" }.joined()
        return try "Runtime context (data): facts about this turn.\n" + meanings
            + String(decoding: encoder.encode(JSONValue.object(context)), as: UTF8.self)
    }

    // Instruction text map. If you are an AI agent must update this.
    //
    //   shared = Agent/prompts.md + Agent/Skills/prompts.md
    //            "You are Oko, ..." + skill-use rules
    //
    //   Turn request (assembled in Agent/OkoAgentRuntime.swift):
    //     input[0], role=developer: shared + skill catalog (names/descriptions, not all bodies)
    //     instructions: Runtime context (data): facts about this turn.
    //       - `workspace`: the folder commands run in
    //       - `host_actions`: the `oko` calls available this turn
    //       - `granted_resources`: what commands can already use beyond the workspace: ...
    //       {"granted_resources":{"network":false,"read":[],"write":["/work"]},
    //        "host_actions":["open","copy_to_clipboard",...],"workspace":"/work"}
    //
    // One meaning line per key the turn sends, then the JSON alone on the last line.
    // The runtime adds insert_here to host_actions only with a current unprotected focused field.
    // Runtime facts are frozen through one turn's tool loop and refreshed on the next turn.
    // User words, selected skill bodies, and captured evidence remain user input, outside this text.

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
