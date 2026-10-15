import Foundation

struct CodexChatRecord: Codable, Equatable, Sendable {
    var conversation: CodexConversation
    var preview = ""
    var updatedAt = Date()
    var summary: CodexChatSummary {
        .init(id: conversation.id, workspace: conversation.workspace, preview: preview, updatedAt: updatedAt)
    }
}

/// Only Companion-created chats are indexed. Codex continues owning transcript history.
struct CodexConversationIndex: Codable, Sendable {
    var version = 2
    var selected: UUID
    var chats: [CodexChatRecord]
}
