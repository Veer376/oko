import Foundation

struct CodexNarrationMessage: Equatable {
    let turnID: String
    let itemID: String
    let phase: String?
    let delta: String
    let completed: Bool
}

/// Speech is projected from assistant items, independently of final-answer text.
/// Metadata must identify an agentMessage before buffered deltas can be narrated.
struct CodexNarrationAccumulator {
    private struct Message {
        var turn = ""
        var item = ""
        var phase: String?
        var classified = false
        var text = ""
        var delivered = ""
        var completed = false
        var closed = false
    }
    private var messages: [String: Message] = [:]
    private var order: [String] = []
    private var excluded: Set<String> = []
    private(set) var hasStructuredMessages = false
    private(set) var hasFinalMessage = false
    private(set) var allowsFinalFallback = true

    mutating func excludeExisting() {
        // Unidentified raw text cannot prove it was generated after the steer.
        hasStructuredMessages = true
        allowsFinalFallback = false
        excluded.formUnion(order)
        for key in order { messages[key]?.closed = true }
        hasFinalMessage = false
    }

    mutating func receive(_ event: CodexClientEvent) -> [CodexNarrationMessage] {
        let turn: String, item: String
        switch event {
        case .item(let t, let value, let completed) where value["type"].string == "agentMessage":
            turn = t; item = value["id"].string ?? "message"
            let key = turn + ":" + item
            if value["delivery"] == .string("async") { excluded.insert(key); return [] }
            hasStructuredMessages = true
            ensure(key, turn: turn, item: item)
            guard !excluded.contains(key), messages[key]?.closed != true else { return [] }
            messages[key]?.classified = true
            messages[key]?.phase = value["phase"].string
            if completed {
                // Deltas arrive without blocks, so the completed text is compared without them too.
                let final = AgentBlockScanner.scan(value["text"].string ?? "").visible
                let current = messages[key]?.text ?? ""
                // No rollback of text already delivered to a synthesizer.
                if final.hasPrefix(current) { messages[key]?.text = final }
                else if messages[key]?.delivered.isEmpty == true { messages[key]?.text = final }
                messages[key]?.completed = true
            }
            if value["phase"].string != "commentary" { hasFinalMessage = true }
        case .itemDelta(let t, let id, let kind, let delta) where kind == "agentMessage":
            turn = t; item = id
            let key = turn + ":" + item
            hasStructuredMessages = true
            ensure(key, turn: turn, item: item)
            guard !excluded.contains(key), messages[key]?.completed != true else { return [] }
            messages[key]?.text += delta
        default: return []
        }
        return drain()
    }

    mutating func finish() -> [CodexNarrationMessage] {
        for key in order where messages[key]?.classified == true { messages[key]?.completed = true }
        // Unknown metadata must not block subsequent classified messages forever.
        for key in order where messages[key]?.classified == false { messages[key]?.closed = true }
        return drain()
    }
    private mutating func ensure(_ key: String, turn: String, item: String) {
        if messages[key] == nil {
            order.append(key); messages[key] = Message(turn: turn, item: item)
        }
    }
    private mutating func drain() -> [CodexNarrationMessage] {
        var result: [CodexNarrationMessage] = []
        for key in order {
            guard var message = messages[key], !message.closed else { continue }
            guard message.classified else { break }
            let delta = message.text.hasPrefix(message.delivered) ? String(message.text.dropFirst(message.delivered.count)) : ""
            if !delta.isEmpty || message.completed {
                result.append(.init(turnID: message.turn, itemID: message.item, phase: message.phase,
                                    delta: delta, completed: message.completed))
                message.delivered = message.text
                message.closed = message.completed
                messages[key] = message
            }
            if !message.completed { break }
        }
        return result
    }
}
