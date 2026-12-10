import Foundation

/// Versioned append-only JSONL record envelope (`schema_version = 1`).
struct ConversationEnvelope: Codable, Sendable {
    static let currentVersion = 1

    let v: Int
    let ordinal: Int
    let ts: Date
    let type: String
    let payload: JSONValue
}

enum ConversationRecordType {
    static let threadMeta = "thread_meta"
    static let turnStarted = "turn_started"
    static let userMessage = "user_message"
    static let modelItem = "model_item"
    static let toolOutput = "tool_output"
    static let turnEnded = "turn_ended"
    static let threadSettings = "thread_settings"
    static let compaction = "compaction"
}

struct ThreadMetaPayload: Codable, Equatable, Sendable {
    var id: UUID
    var threadID: String
    var createdAt: Date
    var workspace: String
    var model: String
    var effort: String?
    var accountID: String?
    var appVersion: String?
}

struct TurnStartedPayload: Codable, Equatable, Sendable {
    var turnID: String
    var model: String
    var effort: String?
    var workspace: String
    var startedAt: Date
}

struct UserMessagePayload: Codable, Equatable, Sendable {
    var turnID: String
    var itemID: String
    var text: String
    var steered: Bool
    var skills: [AgentSkill]
    var attachments: [AgentAttachment]
    var modelInput: JSONValue
    var capturedPartIndices: [Int]
    var timelineItem: PersistedTimelineItem
}

struct ModelItemPayload: Codable, Equatable, Sendable {
    var turnID: String
    var rawItems: [JSONValue]
    var timelineItems: [PersistedTimelineItem]
}

struct ToolOutputPayload: Codable, Equatable, Sendable {
    var turnID: String
    var callID: String
    var toolName: String
    var rawOutput: JSONValue
    var truncated: Bool
    var timelineItem: PersistedTimelineItem?
}

struct TurnEndedPayload: Codable, Equatable, Sendable {
    var turnID: String
    var status: String
    var finalText: String?
    var error: String?
    var completedAt: Date
    var durationMS: Int?
}

struct ThreadSettingsPayload: Codable, Equatable, Sendable {
    var model: String?
    var effort: String?
    var title: String?
}

struct CompactionPayload: Codable, Equatable, Sendable {
    var compactedUpToOrdinal: Int
    var summaryText: String
    var replacementItems: [JSONValue]
}

/// Content-addressed external media reference stored in JSONL instead of inline base64.
struct MediaRef: Codable, Equatable, Sendable {
    static let typeTag = "oko_media_ref"

    enum Role: String, Codable, Sendable {
        case capturedScreenshot = "captured_screenshot"
        case userAttachment = "user_attachment"
        case toolOutputImage = "tool_output_image"
    }

    var type: String = Self.typeTag
    var sha256: String
    var ext: String
    var mimeType: String
    var role: Role
    var detail: String?
    var bytes: Int
    var label: String?

    var jsonValue: JSONValue {
        var obj: [String: JSONValue] = [
            "type": .string(type),
            "sha256": .string(sha256),
            "ext": .string(ext),
            "mime_type": .string(mimeType),
            "role": .string(role.rawValue),
            "bytes": .integer(bytes)
        ]
        if let detail { obj["detail"] = .string(detail) }
        if let label { obj["label"] = .string(label) }
        return .object(obj)
    }

    static func decode(from value: JSONValue) -> MediaRef? {
        guard value["type"].string == Self.typeTag,
              let sha256 = value["sha256"].string,
              let ext = value["ext"].string,
              let mimeType = value["mime_type"].string,
              let roleRaw = value["role"].string,
              let role = Role(rawValue: roleRaw) else { return nil }
        let bytes: Int
        if case .integer(let b) = value["bytes"] { bytes = b } else { bytes = 0 }
        return MediaRef(
            sha256: sha256,
            ext: ext,
            mimeType: mimeType,
            role: role,
            detail: value["detail"].string,
            bytes: bytes,
            label: value["label"].string
        )
    }
}

/// Compact atomic index stored at `History/index.json` so `/history` never scans JSONL files.
struct ConversationIndex: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var v: Int = Self.currentVersion
    var selectedID: UUID?
    var threads: [ConversationIndexEntry] = []
}

struct ConversationIndexEntry: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var threadID: String
    var file: String
    var workspace: String
    var title: String
    var preview: String
    var model: String
    var effort: String?
    var createdAt: Date
    var updatedAt: Date
    var turnCount: Int
    var lastStatus: String
    var byteSize: Int

    var summary: AgentChatSummary {
        AgentChatSummary(
            id: id,
            workspace: workspace,
            preview: title.isEmpty ? preview : title,
            updatedAt: updatedAt,
            title: title,
            turnCount: turnCount
        )
    }

    var chatRecord: AgentChatRecord {
        AgentChatRecord(
            conversation: AgentConversation(
                id: id,
                threadID: threadID,
                runtimeHome: AgentRuntimeSettings.standard.home.path,
                workspace: workspace
            ),
            preview: title.isEmpty ? preview : title,
            updatedAt: updatedAt
        )
    }
}

// MARK: - Persisted Timeline Projections

struct PersistedTurnInfo: Codable, Equatable, Sendable {
    var id: String
    var status: String
    var startedAt: Date?
    var completedAt: Date?
    var durationMS: Int?

    init(_ info: AgentTurnInfo) {
        self.id = info.id
        self.status = info.status
        self.startedAt = info.startedAt
        self.completedAt = info.completedAt
        self.durationMS = info.durationMS
    }

    var timelineTurnInfo: AgentTurnInfo {
        AgentTurnInfo(id: id, status: status, startedAt: startedAt, completedAt: completedAt, durationMS: durationMS)
    }
}

struct PersistedFileChange: Codable, Equatable, Sendable {
    var path: String
    var kind: String
    var diff: String

    init(_ file: AgentFileChange) {
        self.path = file.path
        self.kind = file.kind
        self.diff = file.diff
    }

    var fileChange: AgentFileChange {
        AgentFileChange(path: path, kind: kind, diff: diff)
    }
}

struct PersistedToolPresentation: Codable, Equatable, Sendable {
    var kind: String
    var title: String
    var subtitle: String?

    init(_ presentation: AgentToolPresentation) {
        self.kind = switch presentation.kind {
        case .command: "command"
        case .webSearch: "webSearch"
        case .file: "file"
        case .image: "image"
        case .computer: "computer"
        case .other: "other"
        }
        self.title = presentation.title
        self.subtitle = presentation.subtitle
    }

    var presentation: AgentToolPresentation {
        let resolvedKind: AgentToolPresentation.Kind = switch kind {
        case "command": .command
        case "webSearch": .webSearch
        case "file": .file
        case "image": .image
        case "computer": .computer
        default: .other
        }
        return AgentToolPresentation(kind: resolvedKind, title: title, subtitle: subtitle)
    }
}

struct PersistedToolDetails: Codable, Equatable, Sendable {
    var family: String
    var presentation: PersistedToolPresentation?
    var arguments: JSONValue
    var result: JSONValue
    var cwd: String?
    var exitCode: Int?
    var durationMS: Int?
    var files: [PersistedFileChange]

    init(_ details: AgentToolDetails) {
        self.family = details.family
        self.presentation = details.presentation.map(PersistedToolPresentation.init)
        self.arguments = details.arguments
        self.result = details.result
        self.cwd = details.cwd
        self.exitCode = details.exitCode
        self.durationMS = details.durationMS
        self.files = details.files.map(PersistedFileChange.init)
    }

    var toolDetails: AgentToolDetails {
        AgentToolDetails(
            family: family,
            presentation: presentation?.presentation,
            arguments: arguments,
            result: result,
            cwd: cwd,
            exitCode: exitCode,
            durationMS: durationMS,
            files: files.map(\.fileChange)
        )
    }
}

struct PersistedAgentBlock: Codable, Equatable, Sendable {
    var kind: String = "oko"
    var options: [String: String] = [:]
    var body: String
    var closed: Bool

    init(_ block: OkoBlock) {
        self.kind = "oko"
        self.options = [:]
        self.body = block.body
        self.closed = block.closed
    }

    var block: OkoBlock {
        OkoBlock(body: body, closed: closed)
    }
}

struct PersistedHostActionApplication: Codable, Equatable, Sendable {
    var name: String
    var bundleID: String
    var processID: Int32
    var launchedAt: String

    init(_ app: HostActionApplication) {
        self.name = app.name
        self.bundleID = app.bundleID
        self.processID = app.processID
        self.launchedAt = app.launchedAt
    }

    var application: HostActionApplication {
        HostActionApplication(name: name, bundleID: bundleID, processID: processID, launchedAt: launchedAt)
    }
}

struct PersistedHostActionOutcome: Codable, Equatable, Sendable {
    var kind: String
    var state: String
    var message: String
    var application: PersistedHostActionApplication?

    init(_ outcome: HostActionOutcome) {
        self.kind = outcome.kind.rawValue
        self.state = outcome.state.rawValue
        self.message = outcome.message
        self.application = outcome.application.map(PersistedHostActionApplication.init)
    }

    var outcome: HostActionOutcome? {
        guard let resolvedKind = HostActionKind(rawValue: kind),
              let resolvedState = HostActionOutcome.State(rawValue: state) else { return nil }
        return HostActionOutcome(
            kind: resolvedKind,
            state: resolvedState,
            message: message,
            application: application?.application
        )
    }
}

struct PersistedTimelineItem: Codable, Equatable, Sendable {
    var id: String
    var turnID: String?
    var itemID: String
    var kind: String
    var title: String
    var text: String
    var displayText: String?
    var status: String
    var attachments: [AgentAttachment]
    var workspace: String?
    var skills: [AgentSkill]
    var tool: PersistedToolDetails?
    var blocks: [PersistedAgentBlock]
    var actions: [PersistedHostActionOutcome]

    init(_ item: AgentTimelineItem) {
        self.id = item.id
        self.turnID = item.turnID
        self.itemID = item.itemID
        self.kind = item.kind.rawValue
        self.title = item.title
        self.text = ConversationTextSanitizer.sanitize(item.text)
        self.displayText = item.displayText.map(ConversationTextSanitizer.sanitize)
        self.status = item.status
        self.attachments = item.attachments
        self.workspace = item.workspace
        self.skills = item.skills
        self.tool = item.tool.map(PersistedToolDetails.init)
        self.blocks = item.blocks.map(PersistedAgentBlock.init)
        self.actions = item.actions.map(PersistedHostActionOutcome.init)
    }

    func timelineItem(turn: AgentTurnInfo? = nil, defaultWorkspace: String? = nil) -> AgentTimelineItem {
        AgentTimelineItem(
            id: id,
            turnID: turnID,
            itemID: itemID,
            kind: AgentTimelineItem.Kind(rawValue: kind) ?? .notice,
            title: title,
            text: text,
            displayText: displayText,
            status: status,
            delivery: nil,
            attachments: attachments,
            scene: nil,
            additionalScenes: [],
            origin: .composer,
            workspace: workspace ?? defaultWorkspace,
            skills: skills,
            tool: tool?.toolDetails,
            turn: turn,
            blocks: blocks.map(\.block),
            actions: actions.compactMap(\.outcome)
        )
    }
}

// MARK: - Sanitization & Truncation

enum ConversationTextSanitizer {
    static let maxToolOutputBytes = 64 * 1024

    /// Replaces NUL bytes (`\0`) with U+FFFD and strips illegal C0/C1 control characters
    /// while preserving `\t` (0x09), `\n` (0x0A), and `\r` (0x0D).
    static func sanitize(_ text: String) -> String {
        var needsChange = false
        for scalar in text.unicodeScalars {
            if isIllegal(scalar) { needsChange = true; break }
        }
        guard needsChange else { return text }
        var output = String.UnicodeScalarView()
        output.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if scalar.value == 0 {
                output.append("\u{FFFD}")
            } else if isIllegal(scalar) {
                continue
            } else {
                output.append(scalar)
            }
        }
        return String(output)
    }

    static func sanitize(_ value: JSONValue) -> JSONValue {
        switch value {
        case .string(let s): return .string(sanitize(s))
        case .array(let items): return .array(items.map(sanitize))
        case .object(let dict): return .object(dict.mapValues(sanitize))
        case .integer, .number, .bool, .null: return value
        }
    }

    /// Truncates a UTF-8 string cleanly on scalar boundaries to `maxBytes`.
    static func truncate(_ text: String, maxBytes: Int = maxToolOutputBytes) -> (text: String, truncated: Bool) {
        let clean = sanitize(text)
        guard clean.utf8.count > maxBytes else { return (clean, false) }
        var bytes = 0
        var end = clean.startIndex
        for index in clean.indices {
            let charBytes = clean[index].utf8.count
            if bytes + charBytes > maxBytes { break }
            bytes += charBytes
            end = clean.index(after: index)
        }
        return (String(clean[..<end]) + "\n[Truncated]", true)
    }

    private static func isIllegal(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v == 0x09 || v == 0x0A || v == 0x0D { return false }
        return v < 0x20 || v == 0x7F || (v >= 0x80 && v <= 0x9F)
    }
}

/// Shared ISO-8601 JSON encoder/decoder for rollout JSONL and `index.json`.
enum ConversationCodec {
    static func makeEncoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func encodePayload<T: Encodable>(_ value: T) throws -> JSONValue {
        let data = try makeEncoder().encode(value)
        return try makeDecoder().decode(JSONValue.self, from: data)
    }

    static func decodePayload<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        let data = try makeEncoder().encode(value)
        return try makeDecoder().decode(type, from: data)
    }
}
