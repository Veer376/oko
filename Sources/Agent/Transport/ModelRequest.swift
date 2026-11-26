import Foundation

/// A Responses request shared by HTTP and WebSocket. The caller owns input history and cache key.
struct ModelRequest: Encodable, Sendable, Equatable {
    // Abbreviated final payload (siblings shown for readability, not JSON key order):
    // {
    //   "tools": [exec_command definition, web_search definition],
    //   "input": [
    //     {"role":"developer", "content":[shared rules + skill catalog]},
    //     ...earlier user messages, raw model items and tool results...,
    //     {"role":"user", "content":[words, selected skill bodies, context/images]},
    //     ...this turn's model/tool items, if following up after tools...
    //   ],
    //   "instructions": "Runtime context (data): ...",
    //   "model": "...", "reasoning": {"effort":"low","summary":"auto"},
    //   "prompt_cache_key": "conversation key", "tool_choice": "auto",
    //   "parallel_tool_calls": false, "store": false, "stream": true,
    //   "include": ["reasoning.encrypted_content"]
    // }
    // Tools are definitions; calls/results are input items. Only input array order is set here;
    // JSON keys are sorted by encoded(). WebSocket wraps this as response.create and drops stream.
    struct Reasoning: Encodable, Sendable, Equatable {
        var effort: String
        var summary: String? = nil
    }

    var model: String
    var instructions: String
    var input: [JSONValue]
    var tools: [JSONValue]? = nil
    var reasoning: Reasoning?
    var promptCacheKey: String? = nil
    var parallelToolCalls = false
    var toolChoice = "auto"
    let store = false
    let stream = true
    let include = ["reasoning.encrypted_content"]

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
