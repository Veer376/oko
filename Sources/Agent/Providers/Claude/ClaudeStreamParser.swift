import Foundation

/// Interprets a Claude Messages stream as harness events, in the shapes the Responses parser emits.
///
///   message_start                         -> .started
///   text blocks (until another block)     -> .textDelta…, then one assistant message item
///                                            (citations become url_citation annotations)
///   tool_use                              -> function_call item (call_id = tool_use id)
///   server_tool_use web_search            -> .webSearchProgress, then a web_search_call item
///                                            when its web_search_tool_result arrives
///   message_stop                          -> reasoning item carrying every original block, then .finished
///
/// The carrying reasoning item is how Claude's turn returns to Claude unchanged. It is tagged
/// `provider: claude`, so history never sends it to another provider:
///   {type: reasoning, id: rs_<message id>, summary: [], provider: claude, claude_content: [blocks…]}
struct ClaudeStreamParser: ModelEventDecoding {
    static let provider = "claude"

    private struct Block {
        var raw: [String: JSONValue]
        var text = ""
        var json = ""
        var thinking = ""
        var signature = ""
        var citations: [JSONValue] = []
        /// Text blocks: where this block starts within its message item, in Unicode scalars.
        var offset = 0
    }

    private struct TextItem {
        let id: String
        var text = ""
        var scalars = 0
        var annotations: [JSONValue] = []
    }

    private let decoder = JSONDecoder()
    private var reader = ServerSentEventReader()
    private var messageID = ""
    private var open: [Int: Block] = [:]
    private var closed: [(index: Int, block: JSONValue)] = []
    private var text: TextItem?
    private var searchQueries: [String: JSONValue] = [:]
    private var usage = JSONValue.null
    private var stopReason: String?
    private var stopDetails = JSONValue.null
    private(set) var finished = false

    mutating func decode(_ byte: UInt8, record: ((JSONValue) -> Void)?) throws -> [ModelEvent] {
        guard !finished, let frame = try reader.append(byte) else { return [] }
        let value: JSONValue
        do { value = try decoder.decode(JSONValue.self, from: frame.data) } catch { throw ModelError.malformedEvent }
        record?(value)
        return try events(value)
    }

    func end() throws {
        guard finished else { throw ModelError.streamEndedEarly }
    }

    /// The original blocks a carrying reasoning item holds; empty for any other item.
    static func carriedBlocks(_ item: JSONValue) -> [JSONValue] {
        item["provider"].string == provider ? item["claude_content"].array : []
    }

    mutating func events(_ event: JSONValue) throws -> [ModelEvent] {
        switch event["type"].string ?? "" {
        case "message_start":
            guard let id = event["message"]["id"].string, !id.isEmpty else { throw ModelError.malformedEvent }
            messageID = id
            usage = event["message"]["usage"]
            return [.started(responseID: id)]
        case "content_block_start":
            return try start(event)
        case "content_block_delta":
            return try delta(event)
        case "content_block_stop":
            return try stop(event)
        case "message_delta":
            if let reason = event["delta"]["stop_reason"].string { stopReason = reason }
            stopDetails = event["delta"]["stop_details"]
            if event["usage"] != .null { usage = event["usage"] }
            return []
        case "message_stop":
            return try complete()
        case "error":
            let error = event["error"]
            throw ModelError.failed(code: error["type"].string, message: error["message"].string)
        default:
            return [] // ping, and events added later
        }
    }

    private mutating func start(_ event: JSONValue) throws -> [ModelEvent] {
        guard let index = event["index"].modelInteger, case .object(let raw) = event["content_block"],
              let type = raw["type"]?.string, open[index] == nil else { throw ModelError.malformedEvent }
        var block = Block(raw: raw)
        var events: [ModelEvent] = []
        if type == "text" {
            if text == nil { text = TextItem(id: "\(messageID)_\(index)") }
            block.offset = text!.scalars
        } else {
            events += closeText()
        }
        switch type {
        case "server_tool_use" where raw["name"]?.string == "web_search":
            guard let id = raw["id"]?.string else { throw ModelError.malformedEvent }
            events.append(.webSearchProgress(try ModelWebSearch(.object(["id": .string("ws_" + id), "status": .string("searching")]))))
        case "web_search_tool_result":
            guard let id = raw["tool_use_id"]?.string else { throw ModelError.malformedEvent }
            let failed = raw["content"]?["type"].string == "web_search_tool_result_error"
            var item: [String: JSONValue] = ["type": .string("web_search_call"), "id": .string("ws_" + id),
                                             "status": .string(failed ? "failed" : "completed")]
            if let query = searchQueries[id] {
                item["action"] = .object(["type": .string("search"), "query": query])
            }
            events.append(.item(.webSearch(try ModelWebSearch(.object(item)), raw: .object(item))))
        default: break
        }
        open[index] = block
        return events
    }

    private mutating func delta(_ event: JSONValue) throws -> [ModelEvent] {
        guard let index = event["index"].modelInteger, open[index] != nil else { throw ModelError.malformedEvent }
        let delta = event["delta"]
        switch delta["type"].string {
        case "text_delta":
            guard let piece = delta["text"].string, text != nil else { throw ModelError.malformedEvent }
            open[index]!.text += piece
            text!.text += piece
            text!.scalars += piece.unicodeScalars.count
            return piece.isEmpty ? [] : [.textDelta(itemID: text!.id, phase: .unspecified, text: piece)]
        case "citations_delta": open[index]!.citations.append(delta["citation"])
        case "input_json_delta": open[index]!.json += delta["partial_json"].string ?? ""
        case "thinking_delta": open[index]!.thinking += delta["thinking"].string ?? ""
        case "signature_delta": open[index]!.signature += delta["signature"].string ?? ""
        default: break
        }
        return []
    }

    private mutating func stop(_ event: JSONValue) throws -> [ModelEvent] {
        guard let index = event["index"].modelInteger, let block = open.removeValue(forKey: index) else {
            throw ModelError.malformedEvent
        }
        var raw = block.raw
        var events: [ModelEvent] = []
        switch raw["type"]?.string {
        case "text":
            raw["text"] = .string(block.text)
            raw["citations"] = block.citations.isEmpty ? nil : .array(block.citations)
            // A cited block links to its sources where the block ends.
            for citation in block.citations {
                guard let url = citation["url"].string else { continue }
                var annotation: [String: JSONValue] = ["type": .string("url_citation"), "url": .string(url),
                    "start_index": .integer(block.offset), "end_index": .integer(text?.scalars ?? block.offset)]
                if let title = citation["title"].string { annotation["title"] = .string(title) }
                text?.annotations.append(.object(annotation))
            }
        case "thinking":
            raw["thinking"] = .string(block.thinking)
            raw["signature"] = .string(block.signature)
        case "tool_use", "server_tool_use":
            let input = try Self.input(block.json)
            raw["input"] = input
            guard let id = raw["id"]?.string, let name = raw["name"]?.string else { throw ModelError.malformedEvent }
            if raw["type"]?.string == "server_tool_use" {
                if name == "web_search", input["query"] != .null {
                    searchQueries[id] = input["query"]
                    let action = JSONValue.object(["type": .string("search"), "query": input["query"]])
                    events.append(.webSearchProgress(try ModelWebSearch(.object(["id": .string("ws_" + id),
                        "status": .string("searching"), "action": action]))))
                }
            } else {
                let arguments = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
                let item = JSONValue.object(["type": .string("function_call"), "id": .string("fc_" + id), "call_id": .string(id),
                                             "name": .string(name), "arguments": .string(arguments), "status": .string("completed")])
                events.append(.item(.functionCall(callID: id, name: name, arguments: arguments, raw: item)))
            }
        default: break
        }
        closed.append((index, .object(raw)))
        return events
    }

    private mutating func complete() throws -> [ModelEvent] {
        guard open.isEmpty, !messageID.isEmpty else { throw ModelError.streamEndedEarly }
        switch stopReason {
        case "end_turn", "tool_use", "stop_sequence", nil: break
        case "refusal": throw ModelError.failed(code: "refusal", message: stopDetails["category"].string)
        case "max_tokens": throw ModelError.incomplete(reason: "max_output_tokens")
        case .some(let reason): throw ModelError.incomplete(reason: reason)
        }
        var events = closeText()
        let blocks = closed.sorted { $0.index < $1.index }.map(\.block)
        let carrier = JSONValue.object(["type": .string("reasoning"), "id": .string("rs_" + messageID),
                                        "summary": .array([]), "provider": .string(Self.provider),
                                        "claude_content": .array(blocks)])
        events.append(.item(.reasoning(raw: carrier)))
        finished = true
        events.append(.finished(Self.usage(usage)))
        return events
    }

    private mutating func closeText() -> [ModelEvent] {
        guard let item = text else { return [] }
        text = nil
        guard !item.text.isEmpty else { return [] }
        let raw = JSONValue.object(["type": .string("message"), "id": .string(item.id), "role": .string("assistant"),
            "status": .string("completed"), "content": .array([.object(["type": .string("output_text"),
                "text": .string(item.text), "annotations": .array(item.annotations)])])])
        return [.item(.message(text: item.text, raw: raw))]
    }

    private static func input(_ json: String) throws -> JSONValue {
        guard !json.isEmpty else { return .object([:]) }
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)), case .object = value else {
            throw ModelError.malformedEvent
        }
        return value
    }

    /// Claude counts cached input apart from `input_tokens`; the harness counts it inside.
    static func usage(_ usage: JSONValue) -> ModelUsage {
        let fresh = usage["input_tokens"].modelInteger
        let read = usage["cache_read_input_tokens"].modelInteger
        let written = usage["cache_creation_input_tokens"].modelInteger
        let input = fresh.map { $0 + (read ?? 0) + (written ?? 0) }
        return ModelUsage(inputTokens: input, cachedInputTokens: read,
                          reasoningTokens: usage["output_tokens_details"]["thinking_tokens"].modelInteger,
                          outputTokens: usage["output_tokens"].modelInteger, cacheWriteInputTokens: written)
    }
}
