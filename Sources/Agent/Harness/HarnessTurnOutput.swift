import Foundation

/// Project one Responses turn onto the existing timeline/narration contract.
/// Only the transcript retains raw model output (including encrypted reasoning).
struct HarnessTurnOutput {
    private struct Message {
        var phase: ModelMessagePhase
        var scanner = AgentBlockScanner()
        var citations = CitationMarkerFilter()
        var delivered = ""
        var openedBlocks = 0
        var finishedBlocks = 0
    }
    let turnID: String
    private var open: [String: Message] = [:]
    private var closed: Set<String> = []
    private var order: [String] = []
    private var answers: [String: String] = [:]
    private(set) var hasAnswerBlock = false
    private(set) var raw: [JSONValue] = []
    private(set) var rows: [CodexTimelineItem] = []
    private(set) var calls: [HarnessFunctionCall] = []
    private var searches: [String: ModelWebSearch] = [:]
    private var completedSearches: Set<String> = []

    init(turnID: String) { self.turnID = turnID }

    func validateCompletion(previousCalls: Set<String>) throws {
        guard open.isEmpty, searches.keys.allSatisfy({ completedSearches.contains($0) }) else { throw ModelError.streamEndedEarly }
        var seen = previousCalls
        for call in calls {
            guard !call.id.isEmpty, seen.insert(call.id).inserted else { throw ModelError.malformedEvent }
        }
    }

    func finalAnswer() throws -> String {
        guard open.isEmpty else { throw ModelError.streamEndedEarly }
        let answer = order.compactMap { answers[$0] }.joined(separator: "\n\n")
        guard hasAnswerBlock || !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CodexAgentError.localRequestFailed("The model finished without an answer.")
        }
        return answer
    }

    mutating func receive(_ event: ModelEvent) throws -> [CodexClientEvent] {
        var events: [CodexClientEvent] = []
        switch event {
        case .started, .finished, .retrying: break
        case .webSearchProgress(let search):
            guard !completedSearches.contains(search.id) else { return [] }
            if search.action != .null || searches[search.id] == nil { searches[search.id] = search }
            let current = searches[search.id]!
            events.append(.activity("webSearch"))
            events.append(.item(turnID: turnID, value: current.timelineItem, completed: false))
        case .textDelta(let id, let phase, let delta):
            if case .other = phase { break } // An unknown channel is not user-facing speech.
            try begin(id, phase: phase, events: &events)
            let scanned = open[id]!.scanner.feed(delta)
            let withoutBlocks = scanned.reduce(into: "") { if case .text(let text) = $1 { $0 += text } }
            let visible = open[id]!.citations.feed(withoutBlocks)
            if !visible.isEmpty {
                open[id]!.delivered += visible
                events.append(.itemDelta(turnID: turnID, itemID: id, kind: "agentMessage", delta: visible))
                if phase != .commentary { events.append(.text(visible)) }
            }
            for output in scanned {
                switch output {
                case .text: break
                case .opened(let kind, let options):
                    events.append(blockEvent(.init(kind: kind, options: options, closed: false), id: id,
                        phase: phase, position: open[id]!.openedBlocks, stage: .opened))
                    open[id]!.openedBlocks += 1
                case .block(let block):
                    events.append(blockEvent(block, id: id, phase: phase,
                        position: open[id]!.finishedBlocks, stage: .finished))
                    open[id]!.finishedBlocks += 1
                }
            }
        case .item(let item):
            switch item {
            case .message(let whole, let value):
                guard let id = value["id"].string, value["role"].string == "assistant" else { throw ModelError.malformedEvent }
                let phase = value["phase"].string.map { ModelMessagePhase($0) } ?? open[id]?.phase ?? .unspecified
                if case .other = phase { break }
                try begin(id, phase: phase, events: &events)
                let message = open.removeValue(forKey: id)!
                let previous = message.delivered
                closed.insert(id)
                // The completed item is authoritative, also for providers that send no deltas.
                // Keep the fences on the item so the timeline retains drafts as data, like Codex.
                let scanned = AgentBlockScanner.scan(whole)
                let visible = CitationMarkerFilter.visible(scanned.visible)
                let completed = messageItem(id, phase: phase, text: CitationMarkerFilter.visible(whole), display: ResponseCitations.display(value))
                finish(completed, events: &events)
                // A streamed block has already acted. Completion may add missing blocks, including
                // an unterminated one, but must never dispatch a streamed position a second time.
                for (position, block) in scanned.blocks.enumerated() where position >= message.finishedBlocks {
                    events.append(blockEvent(block, id: id, phase: phase, position: position, stage: .finished))
                }
                if phase != .commentary {
                    answers[id] = visible
                    hasAnswerBlock = hasAnswerBlock || !scanned.blocks.isEmpty
                    if visible.hasPrefix(previous), visible != previous {
                        events.append(.text(String(visible.dropFirst(previous.count))))
                    }
                }
            case .reasoning(let value):
                let summary = value["summary"].array.compactMap { entry in
                    entry["type"].string == "summary_text" ? entry["text"].string : nil
                }
                if let id = value["id"].string, !summary.isEmpty {
                    finish(.object(["id": .string(id), "type": .string("reasoning"),
                                    "summary": .array(summary.map(JSONValue.string))]), events: &events)
                }
            case .functionCall(let id, let name, let arguments, let value):
                guard value["id"].string?.isEmpty == false,
                      value["status"] == .null || value["status"].string == "completed" else { throw ModelError.malformedEvent }
                calls.append(.init(id: id, name: name, arguments: arguments))
            case .webSearch(let search, _):
                guard search.terminal, completedSearches.insert(search.id).inserted else { throw ModelError.malformedEvent }
                searches[search.id] = search
                finish(search.timelineItem, events: &events)
            case .other:
                throw CodexAgentError.localRequestFailed("The model requested an unsupported output item.")
            }
            raw.append(item.raw)
        }
        return events
    }

    private func blockEvent(_ block: AgentBlock, id: String, phase: ModelMessagePhase,
                            position: Int, stage: AgentBlockEvent.Stage) -> CodexClientEvent {
        .block(.init(turnID: turnID, itemID: id, position: position, stage: stage,
                     source: phase == .commentary ? .commentary : .answer, block: block))
    }

    private mutating func begin(_ id: String, phase: ModelMessagePhase, events: inout [CodexClientEvent]) throws {
        guard !closed.contains(id) else { throw ModelError.malformedEvent }
        if let message = open[id] {
            guard message.phase == phase else { throw ModelError.malformedEvent }
        } else {
            open[id] = .init(phase: phase); order.append(id)
            events.append(.item(turnID: turnID, value: messageItem(id, phase: phase, text: ""), completed: false))
        }
    }

    private func messageItem(_ id: String, phase: ModelMessagePhase, text: String, display: String? = nil) -> JSONValue {
        var item: [String: JSONValue] = ["id": .string(id), "type": .string("agentMessage"), "text": .string(text)]
        if let display { item["displayText"] = .string(display) }
        if phase == .commentary { item["phase"] = .string("commentary") }
        if phase == .finalAnswer { item["phase"] = .string("final_answer") }
        return .object(item)
    }

    private mutating func finish(_ item: JSONValue, events: inout [CodexClientEvent]) {
        if let row = CodexTimelineProjection.item(item, turnID: turnID) { rows.append(row) }
        events.append(.item(turnID: turnID, value: item, completed: true))
    }
}
