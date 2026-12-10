import Foundation

private let legacyControlMetadataPrefix = "Computer control runtime for this accepted turn (data; old turn sessions are revoked):\n"
import CryptoKit

/// Converts App Server items into a stable native projection. Completion is authoritative.
enum AgentTimelineProjection {
    static func item(_ value: JSONValue, turnID: String, completed: Bool = true) -> AgentTimelineItem? {
        guard let itemID = value["id"].string, let type = value["type"].string else { return nil }
        var row = AgentTimelineItem(id: identity(turnID, itemID), turnID: turnID, itemID: itemID,
                                   kind: .notice, title: type, status: completed ? "completed" : "inProgress")
        switch type {
        case "userMessage":
            row.kind = .user; row.title = "You"
            // Captured evidence is serialized as adjacent metadata/localImage pairs.
            // Consume only the next input: a later unrelated image must never inherit it.
            var pendingScene: JSONValue?
            for input in value["content"].array {
                let pairedScene = pendingScene
                pendingScene = nil
                if input["type"].string == "skill", let name = input["name"].string, let path = input["path"].string {
                    row.skills.append(.init(name: name, path: path)); continue
                }
                guard let text = input["text"].string else {
                    if input["type"].string == "localImage", let path = input["path"].string {
                        // A context preview already owns this image and its metadata.
                        if pairedScene == nil, row.attachments.contains(where: { $0.context?.capturedScreenshot?.path == path }) { continue }
                        let label = pairedScene.map { metadata in
                            ["Window", metadata["application"].string, metadata["windowTitle"].string, metadata["capturedAt"].string]
                                .compactMap { $0 }.joined(separator: " · ")
                        } ?? URL(fileURLWithPath: path).lastPathComponent
                        let capturedAt = pairedScene?["capturedAt"].string.flatMap { ISO8601DateFormatter().date(from: $0) } ?? .distantPast
                        if let index = row.attachments.firstIndex(where: { $0.path == path }) {
                            if pairedScene != nil {
                                let old = row.attachments[index]
                                row.attachments[index] = .init(id: old.id, name: label, path: path, kind: .image, createdAt: capturedAt)
                            }
                        } else {
                            row.attachments.append(.init(id: attachmentID(turnID, itemID, path), name: label,
                                path: path, kind: .image, createdAt: capturedAt))
                        }
                    }
                    continue
                }
                if AgentPrompts.isLegacyPresentation(text) { continue }
                if text.hasPrefix(legacyControlMetadataPrefix),
                   let data = text.dropFirst(legacyControlMetadataPrefix.count).data(using: .utf8),
                   (try? JSONDecoder().decode(JSONValue.self, from: data)) != nil {
                    continue
                }
                if text.hasPrefix(AgentAttachment.metadataPrefix),
                   let data = text.dropFirst(AgentAttachment.metadataPrefix.count).data(using: .utf8),
                   let attachments = try? JSONDecoder().decode([AgentAttachment].self, from: data) {
                    row.attachments += attachments; continue
                }
                if let metadata = sceneMetadata(text) {
                    if metadata["status"].string == "unavailable",
                       let raw = metadata["reason"].string, let reason = SceneCaptureFailure(rawValue: raw),
                       let rawID = metadata["sceneID"].string, let id = UUID(uuidString: rawID),
                       let invoked = metadata["invokedAt"].string.flatMap({ ISO8601DateFormatter().date(from: $0) }) {
                        let evidence = SceneEvidence.unavailable(id: id, invokedAt: invoked, target: nil, reason: reason)
                        if row.scene == nil { row.scene = evidence } else { row.additionalScenes.append(evidence) }
                    } else if metadata["status"].string == "captured" {
                        pendingScene = metadata
                    }
                    continue
                }
                row.text += (row.text.isEmpty ? "" : "\n\n") + text
            }
        case "agentMessage":
            row.kind = value["phase"].string == "commentary" ? .commentary : .assistant
            row.title = row.kind == .commentary ? "Progress" : AppBrand.displayName
            // Blocks addressed to the host are kept on the row as data and never shown as text.
            let scanned = OkoBlockScanner.scan(value["text"].string ?? "")
            row.text = scanned.visible; row.blocks = scanned.blocks
            row.displayText = value["displayText"].string
        case "commandExecution":
            row.kind = .tool; row.title = value["command"].string ?? "Command"
            row.text = value["aggregatedOutput"].string ?? ""
            row.workspace = value["cwd"].string
            row.tool = .init(family: "commandExecution", arguments: .object([
                "command": value["command"], "commandActions": value["commandActions"], "processId": value["processId"]
            ]), result: value["aggregatedOutput"], cwd: value["cwd"].string,
                exitCode: integer(value["exitCode"]), durationMS: integer(value["durationMs"]))
            if let title = value["displayTitle"].string {
                row.tool?.presentation = .init(kind: .command, title: AgentToolPresentation.label(title))
            }
        case "fileChange":
            row.kind = .tool; row.title = "File changes"
            row.text = value["changes"].array.map { change in
                (change["path"].string ?? "File") + "\n" + (change["diff"].string ?? "")
            }.joined(separator: "\n\n")
            row.tool = .init(family: "fileChange", arguments: value["changes"], files: value["changes"].array.map {
                .init(path: $0["path"].string ?? "File", kind: $0["kind"]["type"].string ?? $0["kind"].string ?? "unknown",
                      diff: $0["diff"].string ?? "")
            })
        case "mcpToolCall", "dynamicToolCall":
            row.kind = .tool
            row.title = [value["server"].string ?? value["namespace"].string, value["tool"].string].compactMap { $0 }.joined(separator: " · ")
            if row.title.isEmpty { row.title = "Tool" }
            row.text = output(value["result"]["content"].array + value["contentItems"].array)
            if value["result"]["structuredContent"] != .null {
                row.text += (row.text.isEmpty ? "" : "\n\n") + pretty(value["result"]["structuredContent"])
            }
            if let error = value["error"]["message"].string { row.text = error }
            let result = value["error"] != .null ? value["error"] :
                (type == "mcpToolCall" ? value["result"] : value["contentItems"])
            row.tool = .init(family: row.title, arguments: value["arguments"], result: result,
                             durationMS: integer(value["durationMs"]))
            if ComputerUseTools.names.contains(value["tool"].string ?? "") ||
                ["cua_repl", "companion_cua"].contains(value["namespace"].string ?? "") ||
                ["companion_js", "companion_js_reset"].contains(value["tool"].string ?? "") {
                row.tool?.presentation = .init(kind: .computer, title: ComputerUseTools.title(value["arguments"],
                    reset: value["tool"].string?.hasSuffix("reset") == true))
            }
        case "webSearch":
            row.kind = .tool; row.title = "Web search"; row.text = value["query"].string ?? ""
            let action = value["action"]
            let title: String = switch action["type"].string {
            case "openPage": "Reading a web page"
            case "findInPage": "Searching a web page"
            default: "Searching the web"
            }
            let queries = action["queries"].array.compactMap(\.string).joined(separator: "; ")
            let subject = (queries.isEmpty ? nil : queries) ??
                action["query"].string ?? value["query"].string ?? action["url"].string.flatMap { URL(string: $0)?.host }
            row.title = title
            row.tool = .init(family: "webSearch", presentation: .init(kind: .webSearch, title: title,
                subtitle: subject.map(AgentToolPresentation.label)), arguments: action != .null ? action : value["query"])
        case "hostTool":
            // `open` and `clipboard`: the row says what happened in the person's words, such as "Opened Safari".
            row.kind = .tool; row.title = value["title"].string ?? "Tool"
            row.tool = .init(family: "hostTool", presentation: .init(kind: .other, title: AgentToolPresentation.label(row.title)),
                             arguments: value["arguments"])
        case "imageView":
            row.kind = .tool; row.title = "Viewed image"
            row.tool = .init(family: "imageView", arguments: .object(["path": value["path"]]))
            if let path = value["path"].string {
                row.attachments = [.init(id: attachmentID(turnID, itemID, path), name: URL(fileURLWithPath: path).lastPathComponent,
                    path: path, kind: .image, createdAt: .distantPast)]
            }
        case "imageGeneration":
            row.kind = .tool; row.title = "Generated image"; row.text = value["revisedPrompt"].string ?? ""
            row.tool = .init(family: "imageGeneration", arguments: value["revisedPrompt"], result: value["savedPath"])
            if let path = value["savedPath"].string {
                row.attachments = [.init(id: attachmentID(turnID, itemID, path), name: URL(fileURLWithPath: path).lastPathComponent,
                    path: path, kind: .image, createdAt: .distantPast)]
            }
        case "contextCompaction":
            row.title = "Conversation compacted"; row.text = value["text"].string ?? ""
            guard !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        case "reasoning":
            row.kind = .commentary; row.title = "Reasoning summary"
            row.text = value["summary"].array.compactMap(\.string).joined(separator: "\n")
            // An empty start still establishes item identity for later summary deltas.
            // Rendering suppresses empty content; private reasoning content is never projected.
        case "plan": row.kind = .commentary; row.title = "Plan"; row.text = value["text"].string ?? ""
        default:
            row.text = value["text"].string ?? pretty(value)
        }
        row.status = value["status"].string ?? row.status
        return row
    }

    static func identity(_ turnID: String, _ itemID: String) -> String { turnID + ":" + itemID }

    static func history(_ thread: JSONValue) -> [AgentTimelineItem] {
        thread["turns"].array.flatMap { turn in
            guard let id = turn["id"].string else { return [AgentTimelineItem]() }
            let status = turn["status"].string ?? "completed"
            let info = turnInfo(turn)
            var rows = turn["items"].array.compactMap { item($0, turnID: id, completed: status == "completed") }
            for index in rows.indices where rows[index].kind != .user {
                if status != "completed", rows[index].kind != .tool || rows[index].status == "inProgress" {
                    rows[index].status = status
                }
            }
            if status == "failed" {
                rows.append(.init(id: id + ":failure", turnID: id, itemID: "failure", kind: .notice,
                    title: "Turn failed", text: turn["error"]["message"].string ?? "\(AppBrand.displayName) could not complete this turn.", status: "failed"))
            } else if status == "interrupted" {
                rows.append(.init(id: id + ":interrupted", turnID: id, itemID: "interrupted", kind: .notice,
                    title: "Turn interrupted", text: "Turn interrupted.", status: "interrupted"))
            }
            for index in rows.indices {
                rows[index].turn = info
                // Per-command cwd is more specific than the thread's persisted workspace.
                if rows[index].workspace == nil { rows[index].workspace = thread["cwd"].string }
            }
            return rows
        }
    }

    static func turnInfo(_ value: JSONValue) -> AgentTurnInfo {
        .init(id: value["id"].string ?? "", status: value["status"].string ?? "inProgress",
              startedAt: timestamp(value["startedAt"]), completedAt: timestamp(value["completedAt"]),
              durationMS: integer(value["durationMs"]))
    }

    private static func integer(_ value: JSONValue) -> Int? {
        if case .integer(let number) = value { return number }
        return nil
    }
    private static func timestamp(_ value: JSONValue) -> Date? {
        switch value {
        case .integer(let seconds): return Date(timeIntervalSince1970: Double(seconds))
        case .number(let seconds): return seconds.isFinite ? Date(timeIntervalSince1970: seconds) : nil
        default: return nil
        }
    }

    private static func attachmentID(_ turn: String, _ item: String, _ path: String) -> UUID {
        let hex = SHA256.hash(data: Data((turn + ":" + item + ":" + path).utf8)).prefix(16)
            .map { String(format: "%02x", $0) }.joined()
        let parts = [8, 4, 4, 4, 12]
        var index = hex.startIndex
        let value = parts.map { count in
            let end = hex.index(index, offsetBy: count)
            defer { index = end }
            return String(hex[index..<end])
        }.joined(separator: "-")
        return UUID(uuidString: value)!
    }

    private static func pretty(_ value: JSONValue) -> String {
        guard value != .null else { return "" }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    private static func output(_ items: [JSONValue]) -> String {
        items.compactMap { $0["text"].string }.joined(separator: "\n\n")
    }

    /// Only Oko's exact evidence prefix is interpreted; arbitrary JSON stays user text.
    private static func sceneMetadata(_ text: String) -> JSONValue? {
        let prefix = "Captured window context metadata:\n"
        guard text.hasPrefix(prefix), let data = text.dropFirst(prefix.count).data(using: .utf8),
              let metadata = try? JSONDecoder().decode(JSONValue.self, from: data),
              metadata["kind"].string == "window_scene",
              metadata["sceneID"].string.flatMap(UUID.init(uuidString:)) != nil,
              metadata["invokedAt"].string.flatMap({ ISO8601DateFormatter().date(from: $0) }) != nil,
              ["captured", "unavailable"].contains(metadata["status"].string ?? "") else { return nil }
        return metadata
    }
}
