import Foundation

struct SidePanelModelChoice: Equatable, Identifiable, Sendable {
    let selection: String
    let name: String
    var available = true
    var selected = false
    var id: String { "codex:" + selection }
}

struct SidePanelThinkingChoice: Equatable, Identifiable, Sendable {
    let selection: CodexReasoningEffort
    var selected = false
    var id: String { selection.rawValue }
    var title: String { selection.title }
}
