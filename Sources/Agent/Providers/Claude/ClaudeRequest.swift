import Foundation

/// Translates the harness's OpenAI Responses request into a Claude Messages request.
///
/// Request fields:
///   model, reasoning.effort        -> model, output_config.effort, adaptive thinking
///   developer message               -> system (cache breakpoint)
///   instructions (this turn's facts) -> Sonnet: a system message after each user message of
///                                       this turn; Haiku: the end of `system`;
///                                       with no developer message they are the prompt: system
///   function tools                  -> tools: name, description, input_schema
///   hosted web_search               -> web_search server tool
///
/// History, grouped into alternating turns:
///   user message                     -> user: text and image blocks
///   function_call_output (+ steers)  -> user: tool_result blocks first, then text
///   Claude's own answer              -> assistant: its original content blocks, replayed verbatim
///                                       from the reasoning item that carries them
///   another provider's answer        -> assistant: text and tool_use blocks; its reasoning and
///                                       hosted web searches have no Claude form and are dropped
///
///   [developer, user A, rs_claude{blocks}, msg, user B, rs_claude{blocks}, fc, output] + facts
///     -> system [developer], messages [user A, assistant {blocks},
///                                      user B, facts, assistant {blocks}, user [tool_result], facts]
///     Haiku: the same without the facts, and system [developer, facts]
enum ClaudeRequest {
    /// Output budget for one response, thinking included. Voice answers use a small part of it.
    static let maxTokens = 32_000
    /// The basic search tool. The dynamic-filtering version measured about 6 s to the first
    /// word against about 3.3 s for this one, so voice turns use this.
    static let webSearch: JSONValue = .object(["type": .string("web_search_20250305"), "name": .string("web_search"),
                                               "max_uses": .integer(5)])
    /// Claude signs its thinking together with everything sent before it, and refuses the request
    /// (HTTP 400) when that thinking comes back after a change. Oko's requests do change between
    /// turns: the facts are those of the newest turn only, and earlier screenshots become notes.
    /// Such thinking is left out instead; within one turn nothing before it changes, so it stays.
    static let thinking: JSONValue = .object([
        "type": .string("adaptive"),
        "block_binding": .object(["prefix_mismatch_behavior": .string("drop_block")]),
    ])
    /// Models that accept server-side refusal fallback (`fallbacks: "default"`).
    static let fallbackModels: Set<String> = ["claude-sonnet-5-5", "claude-sonnet-5-6", "claude-opus-5-5", "claude-opus-5-6",
                                              "claude-fable-5-2"]
    /// Models that answer a plain question just as directly when the turn's facts stand next to it.
    /// Haiku 5.5 is not one: it stops to think first (31 of 36 plain questions, against 1 of 36 with
    /// the facts in `system`), and its first word comes about 0.3 s later. Its chat is read again
    /// each new minute instead, which costs it no time and very little money. A model joins this list
    /// only when it has been measured; every other one keeps the facts in `system`.
    static let factsInMessagesModels: Set<String> = ["claude-sonnet-5-5"]

    static func messagesBody(fromResponses body: Data) throws -> Data {
        let request: JSONValue
        do { request = try JSONDecoder().decode(JSONValue.self, from: body) }
        catch { throw ModelError.failed(code: "request_translation", message: "The request could not be read.") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(messages(fromResponses: request))
    }

    static func messages(fromResponses request: JSONValue) -> JSONValue {
        guard let model = request["model"].string else { return .null }
        var building = Conversation()
        for item in request["input"].array { building.add(item) }
        let conversation = building.finished
        var system = conversation.system
        var messages = conversation.messages
        if let instructions = request["instructions"].string, !instructions.isEmpty {
            if system.isEmpty || !factsInMessagesModels.contains(model) { system.append(textBlock(instructions)) }
            else { messages = placing(facts: instructions, in: messages) }
        }
        var body: [String: JSONValue] = [
            "model": .string(model),
            "max_tokens": .integer(maxTokens),
            "stream": .bool(true),
            "messages": .array(messages),
            "thinking": thinking,
            // Caches the whole prefix up to the newest user message, which the next turn reads
            // back. The system breakpoint below keeps the shared rules cached for other chats.
            "cache_control": ephemeral,
            "tool_choice": .object(["type": .string("auto"), "disable_parallel_tool_use": .bool(true)]),
        ]
        if !system.isEmpty {
            if case .object(var first) = system[0] { first["cache_control"] = ephemeral; system[0] = .object(first) }
            body["system"] = .array(system)
        }
        let tools = request["tools"].array.compactMap(tool)
        if !tools.isEmpty { body["tools"] = .array(tools) } else { body["tool_choice"] = nil }
        if let effort = request["reasoning"]["effort"].string {
            body["output_config"] = .object(["effort": .string(claudeEffort(effort))])
        }
        if fallbackModels.contains(model) { body["fallbacks"] = .string("default") }
        return .object(body)
    }

    /// Puts this turn's facts (folder, allowed actions, clock) where a change of the clock leaves
    /// everything before them cached. In `system` they come before the chat, and each new minute
    /// makes Claude read all of it again.
    ///
    ///   earlier turn        [user A, assistant]                        no facts
    ///   this turn           [user B, FACTS, assistant {tool_use}, user [tool_result], FACTS]
    ///
    /// Claude forgets a `clear_at` message once a newer user message follows, tool results included,
    /// and never makes it part of a cache key. So every user message of this turn needs its own copy,
    /// and an earlier turn can go without. A copy that vanished within the turn would cost the turn
    /// its thinking (see `thinking`), so the forgotten ones stay in place too.
    ///
    /// This turn starts at the last user message that answers no tool call: words added while a
    /// tool runs share a message with its result, and belong to the turn already under way.
    static func placing(facts: String, in messages: [JSONValue]) -> [JSONValue] {
        let start = messages.lastIndex { message in
            message["role"].string == "user" && !message["content"].array.contains { $0["type"].string == "tool_result" }
        } ?? 0
        let note = JSONValue.object(["role": .string("system"), "clear_at": .string("next_user_message"),
                                     "content": .string(facts)])
        return messages.enumerated().flatMap { index, message in
            index >= start && message["role"].string == "user" ? [message, note] : [message]
        }
    }

    private static let ephemeral: JSONValue = .object(["type": .string("ephemeral")])

    /// Claude's lowest effort is `low`; Oko's `none` and `minimal` map to it.
    static func claudeEffort(_ effort: String) -> String {
        ["none": "low", "minimal": "low", "ultra": "max"][effort] ?? effort
    }

    private static func tool(_ definition: JSONValue) -> JSONValue? {
        switch definition["type"].string {
        case "function":
            guard let name = definition["name"].string else { return nil }
            var tool: [String: JSONValue] = ["name": .string(name)]
            if let description = definition["description"].string { tool["description"] = .string(description) }
            let schema = definition["parameters"]
            tool["input_schema"] = schema == .null
                ? .object(["type": .string("object"), "properties": .object([:])]) : schema
            return .object(tool)
        case "web_search": return webSearch
        default: return nil
        }
    }

    static func textBlock(_ text: String) -> JSONValue {
        .object(["type": .string("text"), "text": .string(text)])
    }
}

/// Builds alternating user and assistant turns from Responses items, one item at a time.
private struct Conversation {
    private(set) var system: [JSONValue] = []
    private(set) var messages: [JSONValue] = []
    /// Consecutive assistant-side items collect here until a user-side item closes the turn.
    private var assistantRun: [JSONValue] = []

    mutating func add(_ item: JSONValue) {
        switch item["type"].string ?? (item["role"] == .null ? nil : "message") {
        case "message":
            switch item["role"].string {
            case "assistant": assistantRun.append(item)
            case "developer", "system": system.append(contentsOf: Self.textParts(item["content"]).map(ClaudeRequest.textBlock))
            default: closeAssistant(); push("user", Self.userBlocks(item["content"]))
            }
        case "reasoning", "function_call", "web_search_call": assistantRun.append(item)
        case "function_call_output":
            closeAssistant()
            guard let callID = item["call_id"].string else { return }
            var result: [String: JSONValue] = ["type": .string("tool_result"), "tool_use_id": .string(callID)]
            let content = Self.outputBlocks(item["output"])
            if !content.isEmpty { result["content"] = .array(content) }
            push("user", [.object(result)])
        default: break
        }
    }

    /// Finishes the conversation: a trailing assistant run still becomes a turn.
    var finished: Conversation {
        var copy = self
        copy.closeAssistant()
        if copy.messages.first?["role"].string == "assistant" {
            copy.messages.insert(.object(["role": .string("user"), "content": .array([ClaudeRequest.textBlock("(Earlier conversation.)")])]), at: 0)
        }
        return copy
    }

    private mutating func closeAssistant() {
        guard !assistantRun.isEmpty else { return }
        defer { assistantRun.removeAll() }
        // Claude's own turn: replay the blocks exactly as Claude sent them, so thinking
        // signatures, search results and citations stay valid and the prompt cache matches.
        let carried = assistantRun.flatMap { item -> [JSONValue] in
            item["type"].string == "reasoning" ? ClaudeStreamParser.carriedBlocks(item) : []
        }
        if !carried.isEmpty { push("assistant", carried); return }
        var blocks: [JSONValue] = []
        for item in assistantRun {
            switch item["type"].string {
            case "message":
                let text = Self.textParts(item["content"]).joined()
                if !text.isEmpty { blocks.append(ClaudeRequest.textBlock(text)) }
            case "function_call":
                guard let callID = item["call_id"].string, let name = item["name"].string else { continue }
                let input = item["arguments"].string.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
                blocks.append(.object(["type": .string("tool_use"), "id": .string(callID), "name": .string(name),
                                       "input": input.flatMap { if case .object = $0 { $0 } else { nil } } ?? .object([:])]))
            default: continue
            }
        }
        if !blocks.isEmpty { push("assistant", blocks) }
    }

    /// Adds blocks to the last turn when it has the same role, otherwise starts a turn.
    /// Within a user turn, tool results stay ahead of any text, as the API requires.
    private mutating func push(_ role: String, _ blocks: [JSONValue]) {
        guard !blocks.isEmpty else { return }
        if case .object(var last) = messages.last, last["role"]?.string == role {
            var content = (last["content"]?.array ?? []) + blocks
            if role == "user" {
                let results = content.filter { $0["type"].string == "tool_result" }
                content = results + content.filter { $0["type"].string != "tool_result" }
            }
            last["content"] = .array(content)
            messages[messages.count - 1] = .object(last)
        } else {
            messages.append(.object(["role": .string(role), "content": .array(blocks)]))
        }
    }

    private static func textParts(_ content: JSONValue) -> [String] {
        if let text = content.string { return text.isEmpty ? [] : [text] }
        return content.array.compactMap { part in
            guard ["input_text", "output_text", "text"].contains(part["type"].string ?? "") else { return nil }
            return part["text"].string.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    private static func userBlocks(_ content: JSONValue) -> [JSONValue] {
        if let text = content.string { return text.isEmpty ? [] : [ClaudeRequest.textBlock(text)] }
        return content.array.compactMap(part)
    }

    private static func outputBlocks(_ output: JSONValue) -> [JSONValue] {
        if let text = output.string { return text.isEmpty ? [] : [ClaudeRequest.textBlock(text)] }
        return output.array.compactMap(part)
    }

    /// One Responses content part as a Claude block: text, or an image from a data or web URL.
    private static func part(_ part: JSONValue) -> JSONValue? {
        switch part["type"].string {
        case "input_text", "output_text", "text":
            guard let text = part["text"].string, !text.isEmpty else { return nil }
            return ClaudeRequest.textBlock(text)
        case "input_image":
            guard let address = part["image_url"].string else { return nil }
            return image(address)
        default: return nil
        }
    }

    ///   "data:image/jpeg;base64,AAA" -> {type: image, source: {type: base64, media_type: image/jpeg, data: AAA}}
    ///   "https://…/a.png"            -> {type: image, source: {type: url, url: …}}
    private static func image(_ address: String) -> JSONValue? {
        if address.hasPrefix("data:"), let comma = address.firstIndex(of: ",") {
            let header = address[address.index(address.startIndex, offsetBy: 5)..<comma]
            guard header.hasSuffix(";base64") else { return nil }
            let mediaType = String(header.dropLast(";base64".count))
            return .object(["type": .string("image"), "source": .object([
                "type": .string("base64"), "media_type": .string(mediaType),
                "data": .string(String(address[address.index(after: comma)...]))])])
        }
        guard let url = URL(string: address), url.scheme == "https" else { return nil }
        return .object(["type": .string("image"), "source": .object(["type": .string("url"), "url": .string(url.absoluteString)])])
    }
}
