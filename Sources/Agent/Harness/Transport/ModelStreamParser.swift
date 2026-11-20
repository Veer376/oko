import Foundation

enum ModelEvent: Sendable, Equatable {
    case retrying(ModelRetry)
    case started(responseID: String)
    case textDelta(itemID: String, phase: ModelMessagePhase, text: String)
    case item(ModelOutputItem)
    case webSearchProgress(ModelWebSearch)
    case finished(ModelUsage)
}

enum ModelMessagePhase: Sendable, Equatable {
    case commentary, finalAnswer, unspecified, other(String)

    init(_ value: String?) {
        switch value {
        case "commentary": self = .commentary
        case "final_answer": self = .finalAnswer
        case nil: self = .unspecified
        case .some(let value): self = .other(value)
        }
    }
}

enum ModelOutputItem: Sendable, Equatable {
    case message(text: String, raw: JSONValue)
    case reasoning(raw: JSONValue)
    case functionCall(callID: String, name: String, arguments: String, raw: JSONValue)
    case webSearch(ModelWebSearch, raw: JSONValue)
    case other(raw: JSONValue)

    var raw: JSONValue {
        switch self {
        case .message(_, let raw), .reasoning(let raw), .functionCall(_, _, _, let raw), .webSearch(_, let raw), .other(let raw): raw
        }
    }
}

struct ModelUsage: Sendable, Equatable, Codable {
    let inputTokens: Int?
    let cachedInputTokens: Int?
    let reasoningTokens: Int?
    let outputTokens: Int?
    /// Nil when the route does not report cache writes; zero is a reported zero.
    var cacheWriteInputTokens: Int? = nil
}

enum ModelError: Error, Equatable {
    case authorizationNotConfigured
    case signInExpired
    case rateLimited(retryAt: Date?)
    case http(status: Int, message: String?)
    case failed(code: String?, message: String?)
    case incomplete(reason: String?)
    case streamEndedEarly
    case malformedEvent
    case invalidResponse
    case transport(code: Int)
}

/// SSE framing operates on bytes so a UTF-8 scalar can span any two chunks.
struct ModelStreamParser {
    private static let frameLimit = 8 * 1024 * 1024
    private let decoder = JSONDecoder()
    private var line = Data()
    private var payload = Data()
    private var eventName: String?
    private var hasData = false
    private var skipLF = false
    private var firstLine = true
    private var messagePhases: [String: ModelMessagePhase] = [:]
    private(set) var finished = false

    mutating func append(_ bytes: some Sequence<UInt8>) throws -> [ModelEvent] {
        var events: [ModelEvent] = []
        for byte in bytes {
            if let event = try append(byte) { events.append(event) }
        }
        return events
    }

    mutating func append(_ byte: UInt8, record: ((JSONValue) -> Void)? = nil) throws -> ModelEvent? {
        guard !finished else { return nil }
        if skipLF {
            skipLF = false
            if byte == 10 { return nil }
        }
        if byte != 10 && byte != 13 {
            guard line.count < Self.frameLimit - payload.count else { throw ModelError.malformedEvent }
            line.append(byte)
            return nil
        }
        skipLF = byte == 13
        defer { line.removeAll(keepingCapacity: true) }
        let content = firstLine && line.starts(with: [0xEF, 0xBB, 0xBF]) ? line.dropFirst(3) : line[...]
        firstLine = false
        if content.isEmpty { return try dispatch(record: record) }
        if content.first == 58 { return nil } // SSE comment / heartbeat.
        let colon = content.firstIndex(of: 58) ?? content.endIndex
        var value = content[colon...].dropFirst()
        if value.first == 32 { value = value.dropFirst() }
        switch String(decoding: content[..<colon], as: UTF8.self) {
        case "data":
            if hasData { payload.append(10) }
            payload.append(contentsOf: value)
            hasData = true
        case "event": eventName = String(decoding: value, as: UTF8.self)
        default: break
        }
        return nil
    }

    func end() throws {
        guard finished else { throw ModelError.streamEndedEarly }
    }

    private mutating func dispatch(record: ((JSONValue) -> Void)?) throws -> ModelEvent? {
        defer { payload.removeAll(keepingCapacity: true); eventName = nil; hasData = false }
        guard hasData, !payload.isEmpty, !payload.elementsEqual("[DONE]".utf8) else { return nil }
        let frame: JSONValue
        do { frame = try decoder.decode(JSONValue.self, from: payload) }
        catch {
            if let eventName, !Self.knownEvents.contains(eventName), eventName != "message" { return nil }
            throw ModelError.malformedEvent
        }
        return try event(frame, name: eventName, record: record)
    }

    /// Interprets one decoded event. SSE frames and socket messages share this.
    mutating func event(_ frame: JSONValue, name: String? = nil, record: ((JSONValue) -> Void)? = nil) throws -> ModelEvent? {
        guard !finished else { return nil }
        record?(frame)
        let kind = frame["type"].string ?? name ?? ""
        let response = frame["response"]
        switch kind {
        case "response.created":
            guard let id = response["id"].string else { throw ModelError.malformedEvent }
            return .started(responseID: id)
        case "response.output_item.added":
            let item = frame["item"]
            if item["type"].string == "web_search_call" { return .webSearchProgress(try ModelWebSearch(item)) }
            if item["type"].string == "message" {
                guard let id = item["id"].string else { throw ModelError.malformedEvent }
                messagePhases[id] = ModelMessagePhase(item["phase"].string)
            }
            return nil
        case "response.web_search_call.in_progress", "response.web_search_call.searching", "response.web_search_call.completed":
            guard let id = frame["item_id"].string, !id.isEmpty else { throw ModelError.malformedEvent }
            // Only output_item.done supplies an authoritative action/result.
            let status = kind.hasSuffix(".searching") ? "searching" : "in_progress"
            return .webSearchProgress(try ModelWebSearch(.object(["id": .string(id), "status": .string(status)])))
        case "response.output_text.delta":
            guard let delta = frame["delta"].string, let id = frame["item_id"].string else { throw ModelError.malformedEvent }
            // Missing metadata remains explicit; it must not be invented as final_answer.
            return .textDelta(itemID: id, phase: messagePhases[id] ?? .unspecified, text: delta)
        case "response.output_item.done":
            let item = frame["item"]
            guard let type = item["type"].string else { throw ModelError.malformedEvent }
            switch type {
            case "message":
                let text = item["content"].array.filter { $0["type"].string == "output_text" }
                    .compactMap { $0["text"].string }.joined()
                return .item(.message(text: text, raw: item))
            case "reasoning": return .item(.reasoning(raw: item))
            case "web_search_call": return .item(.webSearch(try ModelWebSearch(item), raw: item))
            case "function_call":
                guard let id = item["call_id"].string, let name = item["name"].string,
                      let arguments = item["arguments"].string else { throw ModelError.malformedEvent }
                return .item(.functionCall(callID: id, name: name, arguments: arguments, raw: item))
            default: return .item(.other(raw: item))
            }
        case "response.completed":
            guard case .object = response else { throw ModelError.malformedEvent }
            finished = true
            let usage = response["usage"]
            return .finished(.init(inputTokens: usage["input_tokens"].modelInteger,
                                   cachedInputTokens: usage["input_tokens_details"]["cached_tokens"].modelInteger,
                                   reasoningTokens: usage["output_tokens_details"]["reasoning_tokens"].modelInteger,
                                   outputTokens: usage["output_tokens"].modelInteger,
                                   cacheWriteInputTokens: usage["input_tokens_details"]["cache_write_tokens"].modelInteger))
        case "response.failed", "error":
            let error = kind == "response.failed" ? response["error"]
                : (frame["error"] == .null ? frame : frame["error"])
            throw ModelError.failed(code: error["code"].string, message: error["message"].string)
        case "response.incomplete":
            throw ModelError.incomplete(reason: response["incomplete_details"]["reason"].string)
        default: return nil
        }
    }

    private static let knownEvents: Set<String> = ["response.created", "response.output_text.delta", "response.output_item.added", "response.output_item.done",
                                                    "response.web_search_call.in_progress", "response.web_search_call.searching", "response.web_search_call.completed",
                                                    "response.completed", "response.failed", "response.incomplete", "error"]
}

extension JSONValue {
    var modelInteger: Int? {
        if case .integer(let value) = self { return value }
        return nil
    }
}
