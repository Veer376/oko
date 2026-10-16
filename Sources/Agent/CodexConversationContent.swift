import Foundation

enum CodexSubmissionOrigin: Equatable, Sendable {
    case composer
    case voice(UUID)
}

struct CodexSubmissionIdentity: Equatable, Sendable {
    var id: UUID
    var origin: CodexSubmissionOrigin
}

enum CodexExecutionEvent {
    case started(CodexSubmissionIdentity, DiagnosticContext?)
    case delta(CodexSubmissionIdentity, String)
    case completed(CodexSubmissionIdentity, String)
    case failed(CodexSubmissionIdentity)
}

struct CodexSkill: Codable, Equatable, Sendable, Identifiable {
    var name: String
    var path: String
    var description: String = ""
    var scope: String = "user"
    var enabled = true
    var id: String { path }
    var input: CodexJSON { .object(["type": .string("skill"), "name": .string(name), "path": .string(path)]) }
}

struct CodexFileChange: Equatable, Sendable, Identifiable {
    var path: String
    var kind: String
    var diff: String
    var id: String { path }
}

struct CodexToolDetails: Equatable, Sendable {
    var family: String
    var arguments: CodexJSON = .null
    var result: CodexJSON = .null
    var cwd: String?
    var exitCode: Int?
    var durationMS: Int?
    var files: [CodexFileChange] = []
}

struct CodexTurnInfo: Equatable, Sendable, Identifiable {
    var id: String
    var status: String = "inProgress"
    var startedAt: Date?
    var completedAt: Date?
    var durationMS: Int?
}

struct CodexChatSummary: Equatable, Sendable, Identifiable {
    var id: UUID
    var workspace: String
    var preview: String
    var updatedAt: Date
}

/// Staged, immutable input. Generic files are path references, not model uploads.
struct CodexAttachment: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case image, file }
    let id: UUID
    let name: String
    let path: String
    let kind: Kind
    let createdAt: Date

    static let metadataPrefix = "Attached files metadata:\n"
    static func inputItems(_ attachments: [Self]) -> [CodexJSON] {
        guard !attachments.isEmpty else { return [] }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(attachments)) ?? Data()
        var items: [CodexJSON] = [.object(["type": .string("text"),
            "text": .string(metadataPrefix + String(decoding: data, as: UTF8.self))])]
        items += attachments.filter { $0.kind == .image }.map {
            .object(["type": .string("localImage"), "path": .string($0.path)])
        }
        return items
    }
}

/// The coordinator owns these values; native views only project them.
struct CodexTimelineItem: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable { case user, assistant, commentary, tool, notice }
    var id: String
    var turnID: String?
    var itemID: String
    var kind: Kind
    var title: String = ""
    var text: String = ""
    var status: String = "completed"
    var attachments: [CodexAttachment] = []
    var scene: SceneEvidence?
    var additionalScenes: [SceneEvidence] = []
    var scenes: [SceneEvidence] { [scene].compactMap { $0 } + additionalScenes }
    var origin: CodexSubmissionOrigin = .composer
    var workspace: String?
    var skills: [CodexSkill] = []
    var controlForegroundAllowed: Bool?
    var tool: CodexToolDetails?
    var turn: CodexTurnInfo?
}

struct CodexTimelineSnapshot: Equatable, Sendable {
    var items: [CodexTimelineItem] = []
    var isLoading = false
    var error: String?
    var threadID: String?
    var conversationID: UUID?
    var workspace: String = CodexRuntimeSettings.standard.scratch.path
    var chats: [CodexChatSummary] = []
    var canNavigate = true
    var turns: [CodexTurnInfo] = []
}
