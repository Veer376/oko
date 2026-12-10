import Foundation

enum AgentSubmissionOrigin: Equatable, Sendable {
    case composer
    case voice(UUID)
    case hostEvent(HostEventOrigin)
}

struct AgentSubmissionIdentity: Equatable, Sendable {
    var id: UUID
    var origin: AgentSubmissionOrigin
}

enum AgentExecutionEvent {
    case started(AgentSubmissionIdentity, DiagnosticContext?)
    case steeringAccepted(AgentSubmissionIdentity)
    /// Exact user-item echo: subsequent narration excludes every preceding item.
    case steered(input: AgentSubmissionIdentity, turn: AgentSubmissionIdentity, context: DiagnosticContext?)
    case delta(AgentSubmissionIdentity, String)
    case message(AgentSubmissionIdentity, AgentNarrationMessage)
    /// A block in a live answer of the running turn. Nothing else is allowed to act.
    case block(AgentSubmissionIdentity, OkoBlockEvent)
    /// Trusted tool output text (`web_search`, `exec_command`) used to register allowed remote canvas media URLs.
    case mediaProvenance(AgentSubmissionIdentity, String)
    /// What `open` or `clipboard` did, for the notch to announce as it announces an `oko` action's outcome.
    case hostOutcome(AgentSubmissionIdentity, HostActionOutcome)
    case completed(AgentSubmissionIdentity, String)
    case failed(AgentSubmissionIdentity)
}

struct AgentSkill: Codable, Equatable, Sendable, Identifiable {
    var name: String
    var path: String
    var description: String = ""
    var scope: String = "user"
    var enabled = true
    var id: String { path }
    var input: JSONValue { .object(["type": .string("skill"), "name": .string(name), "path": .string(path)]) }
}

struct AgentFileChange: Equatable, Sendable, Identifiable {
    var path: String
    var kind: String
    var diff: String
    var id: String { path }
}

struct AgentToolDetails: Equatable, Sendable {
    var family: String
    var presentation: AgentToolPresentation? = nil
    var arguments: JSONValue = .null
    var result: JSONValue = .null
    var cwd: String?
    var exitCode: Int?
    var durationMS: Int?
    var files: [AgentFileChange] = []
}

struct AgentTurnInfo: Equatable, Sendable, Identifiable {
    var id: String
    var status: String = "inProgress"
    var startedAt: Date?
    var completedAt: Date?
    var durationMS: Int?
}

struct AgentChatSummary: Equatable, Sendable, Identifiable {
    var id: UUID
    var workspace: String
    var preview: String
    var updatedAt: Date
    var title: String = ""
    var turnCount: Int = 0

    var displayTitle: String {
        if !title.isEmpty { return title }
        return preview.isEmpty ? "New conversation" : preview
    }
}

/// Staged, immutable input. A context bundle can also include a captured image.
struct AgentAttachment: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case image, file }
    let id: UUID
    let name: String
    let path: String
    let kind: Kind
    let createdAt: Date

    var context: WindowContextPacket? = nil

    static let metadataPrefix = "Attached files metadata:\n"
    static func inputItems(_ attachments: [Self]) -> [JSONValue] {
        guard !attachments.isEmpty else { return [] }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let metadata = attachments.map { attachment -> JSONValue in
            var value: [String: JSONValue] = [
                "id": .string(attachment.id.uuidString), "name": .string(attachment.name),
                "path": .string(attachment.path), "kind": .string(attachment.kind.rawValue),
                "createdAt": .number(attachment.createdAt.timeIntervalSinceReferenceDate)
            ]
            if let context = attachment.context { value["context"] = context.json }
            return .object(value)
        }
        let data = (try? encoder.encode(metadata)) ?? Data()
        var items: [JSONValue] = [.object(["type": .string("text"),
            "text": .string(metadataPrefix + String(decoding: data, as: UTF8.self))])]
        items += attachments.compactMap { $0.kind == .image ? $0.path : $0.context?.capturedScreenshot?.path }.map {
            .object(["type": .string("localImage"), "path": .string($0)])
        }
        return items
    }
}

extension AgentAttachment {
    private enum CodingKeys: String, CodingKey { case id, name, path, kind, createdAt, context }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id); name = try values.decode(String.self, forKey: .name)
        path = try values.decode(String.self, forKey: .path); kind = try values.decode(Kind.self, forKey: .kind)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        if !values.contains(.context) { context = nil }
        else if try values.decodeNil(forKey: .context) { context = nil }
        else if let legacy = try? values.decode(WindowContextPacket.self, forKey: .context) { context = legacy }
        else if let legacy = try? values.decode(WindowContextEvidence.self, forKey: .context) { context = legacy.packet }
        else { context = try values.decode(ScreenContextModel.self, forKey: .context).displayPacket }
    }
}

/// The coordinator owns these values; native views only project them.
struct AgentTimelineItem: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable { case user, assistant, commentary, tool, notice }
    enum Delivery: String, Sendable {
        case sending = "Sending", delivered = "Delivered", ingested = "Ingested"
        var help: String {
            switch self {
            case .sending: "Waiting for \(AppBrand.displayName) to acknowledge this follow-up."
            case .delivered: "\(AppBrand.displayName) accepted this follow-up; waiting for its user-message echo."
            case .ingested: "\(AppBrand.displayName) recorded this exact follow-up in the active turn."
            }
        }
    }
    var id: String
    var turnID: String?
    var itemID: String
    var kind: Kind
    var title: String = ""
    var text: String = ""
    /// Annotated display text, independent of the text delivered to speech.
    var displayText: String? = nil
    var status: String = "completed"
    var delivery: Delivery?
    var attachments: [AgentAttachment] = []
    var scene: SceneEvidence?
    var additionalScenes: [SceneEvidence] = []
    var scenes: [SceneEvidence] { [scene].compactMap { $0 } + additionalScenes }
    var origin: AgentSubmissionOrigin = .composer
    var workspace: String?
    var skills: [AgentSkill] = []
    var tool: AgentToolDetails?
    var turn: AgentTurnInfo?
    /// Blocks the agent addressed to the host in this message. Data only: a row never acts.
    var blocks: [OkoBlock] = []
    /// What the host did with this message's blocks, in block order. Set by the app, never by the model.
    var actions: [HostActionOutcome] = []
}

struct AgentTimelineSnapshot: Equatable, Sendable {
    var items: [AgentTimelineItem] = []
    var isLoading = false
    var error: String?
    var threadID: String?
    var conversationID: UUID?
    var workspace: String = AgentRuntimeSettings.standard.scratch.path
    var chats: [AgentChatSummary] = []
    var canNavigate = true
    var turns: [AgentTurnInfo] = []
}
