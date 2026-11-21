import Foundation

struct SidePanelModelChoice: Equatable, Identifiable, Sendable {
    let selection: String
    let name: String
    var available = true
    var selected = false
    var id: String { "model:" + selection }
}

struct SidePanelThinkingChoice: Equatable, Identifiable, Sendable {
    let selection: AgentReasoningEffort
    var selected = false
    var id: String { selection.rawValue }
    var title: String { selection.title }
}
