import Foundation

struct SidePanelModelChoice: Equatable, Identifiable, Sendable {
    let selection: CodexModelSelection
    let name: String
    let source: String
    var available = true
    var selected = false
    var id: String {
        switch selection { case .openAI(let id): "codex:" + id; case .external(let id): "external:" + id }
    }
}

struct SidePanelThinkingChoice: Equatable, Identifiable, Sendable {
    let selection: CodexThinkingSelection
    var selected = false
    var id: String { selection.rawValue }
    var title: String { selection.title }
}

enum CodexThinkingSelection: Equatable, Hashable, Sendable {
    case providerDefault, effort(CodexReasoningEffort)
    var rawValue: String { switch self { case .providerDefault: "provider-default"; case .effort(let value): value.rawValue } }
    var title: String { switch self { case .providerDefault: "Provider default"; case .effort(let value): value.title } }
    var effort: CodexReasoningEffort? { if case .effort(let value) = self { value } else { nil } }
    init(rawValue: String) { self = rawValue == "provider-default" ? .providerDefault : .effort(.init(rawValue: rawValue)) }
}
