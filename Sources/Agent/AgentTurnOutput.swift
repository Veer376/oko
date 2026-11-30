// File: AgentTurnOutput.swift
// Projects streamed Responses API events into timeline rows, spoken text deltas, and
// ```oko block events. Emits every complete action call immediately as it streams.

import Foundation

/// Projects one Responses turn onto the timeline, narration, and ```oko action contract.
/// Only the transcript retains raw model output (including encrypted reasoning).
struct AgentTurnOutput {
    private struct Message {
        var phase: ModelMessagePhase
        var scanner = OkoBlockScanner()
        var citations = CitationMarkerFilter()
        var delivered = ""
        var openedBlocks = 0
        var finishedBlocks = 0
        /// Monotonically numbers streamed calls inside each open ```oko block for dedupe.
        var callCountsByBlock: [Int: Int] = [:]
    }
    let turnID: String
    private var open: [String: Message] = [:]
    private var closed: Set<String> = []
    private var order: [String] = []
    private var answers: [String: String] = [:]
    private(set) var hasAnswerBlock = false
    private(set) var raw: [JSONValue] = []
    private(set) var rows: [AgentTimelineItem] = []
    private(set) var calls: [HarnessFunctionCall] = []
    private var searches: [String: ModelWebSearch] = [:]
    private var completedSearches: Set<String> = []

    /// Opt-in flag to emit `.partialCall` block events while statements are still streaming.
    var emitPartialCalls = false

    init(turnID: String, emitPartialCalls: Bool = false) {
        self.turnID = turnID
        self.emitPartialCalls = emitPartialCalls
    }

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
            throw AgentError.localRequestFailed("The model finished without an answer.")
        }
        return answer
    }

    mutating func receive(_ event: ModelEvent) throws -> [AgentClientEvent] {
        var events: [AgentClientEvent] = []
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
                case .opened:
                    events.append(blockEvent(.init(closed: false), id: id,
                        phase: phase, position: open[id]!.openedBlocks, stage: .opened))
                    open[id]!.openedBlocks += 1
                // Emit every complete action statement immediately as soon as its call closes.
                case .blockCall(let rawCall):
                    let blockPosition = max(0, open[id]!.openedBlocks - 1)
                    let callIndex = open[id]!.callCountsByBlock[blockPosition, default: 0]
                    open[id]!.callCountsByBlock[blockPosition] = callIndex + 1
                    events.append(blockEvent(.init(body: rawCall, closed: false), id: id,
                        phase: phase, position: blockPosition, stage: .call(index: callIndex)))
                case .partialCall(let rawCall):
                    guard emitPartialCalls else { break }
                    let blockPosition = max(0, open[id]!.openedBlocks - 1)
                    let callIndex = open[id]!.callCountsByBlock[blockPosition, default: 0]
                    events.append(blockEvent(.init(body: rawCall, closed: false), id: id,
                        phase: phase, position: blockPosition, stage: .partialCall(index: callIndex)))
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
                // Keep the fences on the item so the timeline retains drafts as data.
                let scanned = OkoBlockScanner.scan(whole)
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
                throw AgentError.localRequestFailed("The model requested an unsupported output item.")
            }
            raw.append(item.raw)
        }
        return events
    }

    private func blockEvent(_ block: OkoBlock, id: String, phase: ModelMessagePhase,
                            position: Int, stage: OkoBlockEvent.Stage) -> AgentClientEvent {
        .block(.init(turnID: turnID, itemID: id, position: position, stage: stage,
                     source: phase == .commentary ? .commentary : .answer, block: block))
    }

    private mutating func begin(_ id: String, phase: ModelMessagePhase, events: inout [AgentClientEvent]) throws {
        guard !closed.contains(id) else { throw ModelError.malformedEvent }
        if let message = open[id] {
            guard message.phase == phase else { throw ModelError.malformedEvent }
        } else {
            var msg = Message(phase: phase)
            msg.scanner.emitPartialCalls = emitPartialCalls
            open[id] = msg; order.append(id)
            events.append(.item(turnID: turnID, value: messageItem(id, phase: phase, text: ""), completed: false))
        }
    }

    /// Emits interrupted terminal items for any still-open messages or web searches when a
    /// streaming request is cancelled by a steer, so partial output never looks finished.
    func abandonEvents() -> [AgentClientEvent] {
        var events: [AgentClientEvent] = []
        for id in order {
            guard let msg = open[id] else { continue }
            events.append(.item(
                turnID: turnID,
                value: messageItem(id, phase: msg.phase, text: msg.delivered, status: "interrupted"),
                completed: true
            ))
        }
        for (id, search) in searches where !completedSearches.contains(id) {
            var item = search.timelineItem
            if case .object(var fields) = item {
                fields["status"] = .string("interrupted")
                item = .object(fields)
            }
            events.append(.item(turnID: turnID, value: item, completed: true))
        }
        return events
    }

    private func messageItem(_ id: String, phase: ModelMessagePhase, text: String, display: String? = nil, status: String? = nil) -> JSONValue {
        var item: [String: JSONValue] = ["id": .string(id), "type": .string("agentMessage"), "text": .string(text)]
        if let display { item["displayText"] = .string(display) }
        if let status { item["status"] = .string(status) }
        if phase == .commentary { item["phase"] = .string("commentary") }
        if phase == .finalAnswer { item["phase"] = .string("final_answer") }
        return .object(item)
    }

    private mutating func finish(_ item: JSONValue, events: inout [AgentClientEvent]) {
        if let row = AgentTimelineProjection.item(item, turnID: turnID) { rows.append(row) }
        events.append(.item(turnID: turnID, value: item, completed: true))
    }
}
