import Foundation

/// Presentation grouping never deduplicates tool executions. IDs derive from the
/// first wire item, so streaming output and newly formed groups retain identity.
enum SidePanelActivity {
    struct Step: Identifiable, Equatable {
        var items: [CodexTimelineItem]
        var id: String { items[0].id }
        var family: String? { items[0].kind == .tool ? items[0].tool?.family : nil }
        var title: String {
            guard items.count > 1 else { return items[0].title.isEmpty ? "Tool activity" : items[0].title }
            switch family {
            case "commandExecution": return "Ran \(items.count) commands"
            case "fileChange":
                let count = Set(items.flatMap { $0.tool?.files.map(\.path) ?? [] }).count
                return count > 0 ? "Edited \(count) \(count == 1 ? "file" : "files")" : "\(items.count) file updates"
            default: return "\(items.count) tool calls"
            }
        }
    }
    struct Entry: Identifiable {
        var items: [CodexTimelineItem]
        var turn: CodexTurnInfo?
        var showsDuration = false
        var id: String { turn.map { "activity:\($0.id):\(items[0].id)" } ?? items[0].id }
        var isActivity: Bool { turn != nil || items[0].kind == .tool || items[0].kind == .commentary }
    }
    static func hasActivity(_ items: [CodexTimelineItem]) -> Bool {
        items.contains { $0.kind == .tool || ($0.kind == .commentary && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    }
    static func entries(_ items: [CodexTimelineItem], turns: [CodexTurnInfo]) -> [Entry] {
        let visible = items.filter { ($0.kind != .notice && $0.kind != .commentary) || !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var result: [Entry] = []
        // Only adjacent activity belongs together. A user/assistant row or a
        // different turn is a chronological boundary, including steering echoes.
        for item in visible {
            let activity = item.kind == .tool || item.kind == .commentary
            if activity, item.turnID != nil, let last = result.last,
               last.items.allSatisfy({ $0.kind == .tool || $0.kind == .commentary }),
               last.items.first?.turnID == item.turnID {
                result[result.count - 1].items.append(item)
            } else { result.append(.init(items: [item])) }
        }
        result = result.flatMap { entry in
            hasActivity(entry.items) ? [entry] : entry.items.map { Entry(items: [$0]) }
        }
        let finalAnswers = Set(visible.filter { $0.kind == .assistant }.compactMap(\.turnID))
        var latestActivity: [String: Int] = [:]
        for index in result.indices where hasActivity(result[index].items) {
            if let turn = result[index].items.first?.turnID { latestActivity[turn] = index }
        }
        for index in result.indices {
            let members = result[index].items
            guard hasActivity(members), let turnID = members.first?.turnID else { continue }
            let owner = turns.first { $0.id == turnID } ?? members.first?.turn
            let latest = latestActivity[turnID] == index
            let unfinished = members.contains { !["completed", "failed", "interrupted", "cancelled", "declined"].contains($0.status) }
            var info = owner ?? CodexTurnInfo(id: turnID)
            // Child outcomes never terminate the owning turn. Earlier segments
            // are complete; only the latest segment follows the turn lifecycle.
            if latest, let owner { info.status = owner.status }
            else { info.status = unfinished && (owner == nil || owner?.status == "inProgress") ? "inProgress" : "completed" }
            result[index].turn = info
            result[index].showsDuration = latest && !finalAnswers.contains(turnID)
        }
        return result
    }
    static func responseErrors(items: [CodexTimelineItem], candidates: [String?]) -> [String] {
        var seen = Set(items.filter { $0.kind == .notice && $0.status == "failed" }.map(\.text))
        return candidates.compactMap { $0 }.filter { seen.insert($0).inserted }
    }
    static func responseDuration(_ item: CodexTimelineItem, in timeline: CodexTimelineSnapshot) -> String? {
        guard item.kind == .assistant, ["completed", "failed", "interrupted"].contains(item.status),
              let turn = item.turnID,
              timeline.items.last(where: { $0.turnID == turn && $0.kind == .assistant })?.id == item.id,
              let info = timeline.turns.first(where: { $0.id == turn }) ?? item.turn,
              info.status != "inProgress" else { return nil }
        return duration(info, now: .now)
    }
    static func steps(_ items: [CodexTimelineItem]) -> [Step] {
        var result: [Step] = []
        for item in items {
            if item.kind == .tool, let family = item.tool?.family, let last = result.last, last.family == family {
                result[result.count - 1].items.append(item)
            } else { result.append(.init(items: [item])) }
        }
        return result
    }
    static func duration(_ info: CodexTurnInfo, now: Date) -> String? {
        let seconds: Int
        if let duration = info.durationMS { seconds = max(0, duration / 1000) }
        else if let start = info.startedAt, info.completedAt != nil || info.status == "inProgress" { seconds = max(0, Int((info.completedAt ?? now).timeIntervalSince(start))) }
        else { return nil }
        if seconds == 0 { return "<1s" }
        return seconds >= 60 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds)s"
    }
}

struct SidePanelDisclosureState: Equatable {
    var expanded: Bool
    private(set) var count: Int
    private(set) var status: String
    init(count: Int = 1, status: String = "completed", working: Bool = false) {
        self.count = count; self.status = status; expanded = working && status == "inProgress"
    }
    mutating func update(count: Int, status: String, working: Bool = false) {
        if self.count < 2 && count >= 2 && !working { expanded = false }
        if working && self.status != status { expanded = status == "inProgress" }
        self.count = count; self.status = status
    }
}

extension CodexJSON {
    var panelFormatted: String {
        if case .string(let value) = self { return value }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
