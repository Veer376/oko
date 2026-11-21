import Foundation

enum ConversationContentFocus: Equatable {
    case none
    case voice(UUID)
    case submission(UUID)
}

/// An interaction never borrows an older answer while its turn is queued.
enum ConversationPreviewSelection {
    static func items(in timeline: AgentTimelineSnapshot, focus: ConversationContentFocus) -> [AgentTimelineItem] {
        guard case .submission(let id) = focus,
            let user = timeline.items.first(where: { $0.kind == .user && $0.id == id.uuidString }) else { return [] }
        guard let turn = user.turnID else { return [user] }
        return timeline.items.filter { $0.id == user.id || ($0.turnID == turn && $0.kind != .user) }
    }
}
