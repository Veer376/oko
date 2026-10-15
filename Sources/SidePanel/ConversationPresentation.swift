import Foundation

/// Pure presentation state; AppCoordinator alone applies its window effects.
struct ConversationPresentationState: Equatable {
    enum Mode: String { case hidden, compact, expanded }
    var mode: Mode = .hidden
    private(set) var preferredLocation: Mode

    init(preferredLocation: Mode = .compact) {
        self.preferredLocation = preferredLocation == .expanded ? .expanded : .compact
    }

    mutating func toggle() { mode = mode == .hidden ? preferredLocation : .hidden }
    mutating func expand() { preferredLocation = .expanded; mode = .expanded }
    mutating func collapse() { preferredLocation = .compact; mode = .compact }
    mutating func close() { mode = .hidden }
    mutating func voiceInvoked() { if mode == .hidden { mode = .compact } }
}

enum ConversationContentFocus: Equatable {
    case none
    case voice(UUID)
    case submission(UUID)
}

/// An interaction never borrows an older answer while its turn is queued.
enum CompactConversationSelection {
    static func items(in timeline: CodexTimelineSnapshot, focus: ConversationContentFocus) -> [CodexTimelineItem] {
        guard case .submission(let id) = focus,
            let user = timeline.items.first(where: { $0.kind == .user && $0.id == id.uuidString }) else { return [] }
        guard let turn = user.turnID else { return [user] }
        return timeline.items.filter { $0.id == user.id || ($0.turnID == turn && $0.kind != .user) }
    }
}
