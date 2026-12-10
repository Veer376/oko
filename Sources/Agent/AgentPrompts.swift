// File: AgentPrompts.swift
// Loads Oko's bundled Markdown system prompts and builds the per-turn instructions: guidance for the
// field the user is typing in, when there is one, and the runtime context JSON (workspace, `host_actions`).

import Foundation

/// Markdown owns behavior. Swift loads it and appends facts about the current runtime.
enum AgentPrompts {
    struct Invalid: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let mainDocument = Result { try load(subdirectory: "Agent") }
    private static let skillsDocument = Result { try load(subdirectory: "Agent/Skills") }
    // prompts.insert_here.md is the earlier text, kept for comparison: it does not cover dictation.
    private static let focusedFieldDocument = Result { try load("prompts.dictation", subdirectory: "Agent") }

    static var main: String { get throws { try mainDocument.get() } }
    static var skills: String { get throws { try skillsDocument.get() } }
    static var shared: String { get throws { try main + "\n\n" + skills } }
    /// How to answer in the field the user called Oko on. Sent only in a turn that can write there,
    /// so the rule arrives with the field instead of sitting in every turn's shared text.
    static var focusedField: String { get throws { try focusedFieldDocument.get() } }

    /// The `oko` actions offered to the model, from the single `OkoActionKind` source of truth:
    /// every kind but the retired ones. The runtime filters insertion availability per turn.
    static let hostActions = OkoActionKind.allCases.filter { !OkoActionKind.retired.contains($0) }.map(\.rawValue)

    static func instructions(workspace: URL, hostActions: [String]) throws -> String {
        try shared + "\n\n" + runtimeContext(workspace: workspace, hostActions: hostActions)
    }

    /// What each runtime fact means to the model, in the order explained. A key is explained only in a
    /// turn that sends it, so the meaning travels with the data rather than in the cached behavior text.
    private static let contextKeyMeanings: [(key: String, meaning: String)] = [
        ("workspace", "the folder commands run in"),
        ("host_actions", "the `oko` calls available this turn"),
        ("open_canvases", "canvases still on screen, with their place and size"),
        ("now", "the local date and time"),
    ]

    /// Facts frozen for one harness turn, separate from the reusable behavior rules.
    static func runtimeContext(workspace: URL, hostActions: [String], openCanvases: [OpenCanvasSummary] = [],
                               now: Date = Date(), timeZone: TimeZone = .current) throws -> String {
        var context: [String: JSONValue] = ["workspace": .string(workspace.path),
            "host_actions": .array(hostActions.map(JSONValue.string)), "now": .string(localTime(now, in: timeZone))]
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
        let guidance = hostActions.contains(OkoActionKind.insertHere.rawValue) ? try focusedField + "\n\n" : ""
        return try guidance + "Runtime context (data): facts about this turn.\n" + meanings
            + String(decoding: encoder.encode(JSONValue.object(context)), as: UTF8.self)
    }

    /// To the minute, with its offset and weekday, e.g. "2026-12-10T21:05+05:30 (Wednesday)".
    static func localTime(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mmxxxxx' ('EEEE')'"
        return formatter.string(from: date)
    }

    // Instruction text map. If you are an AI agent must update this.
    //
    //   shared = Agent/prompts.md + Agent/Skills/prompts.md
    //            "You are Oko, ..." + skill-use rules
    //
    //   Turn request (assembled in Agent/OkoAgentRuntime.swift):
    //     input[0], role=developer: shared + skill catalog (names/descriptions, not all bodies)
    //                               + memory list (names/descriptions, the profile's text; read once per chat)
    //     instructions: [Agent/prompts.dictation.md: "## The user is typing in a field ..."]
    //                   only when host_actions has insert_here, then a blank line
    //       Runtime context (data): facts about this turn.
    //       - `workspace`: the folder commands run in
    //       - `host_actions`: the `oko` calls available this turn
    //       - `now`: the local date and time
    //       {"host_actions":["click","type_text",...],"now":"2026-12-10T21:05+05:30 (Wednesday)","workspace":"/work"}
    //
    // One meaning line per key the turn sends, then the JSON alone on the last line.
    // The runtime adds insert_here to host_actions only with a current unprotected focused field,
    // and the guidance for that field travels with it. The shared text never mentions either.
    // Runtime facts are frozen through one turn's tool loop and refreshed on the next turn.
    // User words, selected skill bodies, and captured evidence remain user input, outside this text.

    static func load(_ name: String = "prompts", subdirectory: String, bundle: Bundle = .main) throws -> String {
        guard let url = bundle.url(forResource: name, withExtension: "md", subdirectory: subdirectory) else {
            throw Invalid("Missing prompt resource: " + subdirectory + "/" + name + ".md")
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
