import Foundation

struct AgentChatRecord: Codable, Equatable, Sendable {
    var conversation: AgentConversation
    var preview = ""
    var updatedAt = Date()
    var summary: AgentChatSummary {
        .init(id: conversation.id, workspace: conversation.workspace, preview: preview, updatedAt: updatedAt)
    }
}

/// Only Oko-created chats are indexed. Codex continues owning transcript history.
struct AgentConversationIndex: Codable, Sendable {
    var version = 2
    var selected: UUID
    var chats: [AgentChatRecord]
}
