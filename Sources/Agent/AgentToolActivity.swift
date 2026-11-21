import Foundation

/// Native presentation data shared by hosted and locally executed tools.
/// Execution and permission decisions never use these labels.
struct AgentToolPresentation: Sendable, Equatable {
    enum Kind: Sendable { case command, webSearch, file, image, computer, other }
    let kind: Kind
    let title: String
    var subtitle: String? = nil

    static func label(_ text: String) -> String {
        String(DiagnosticRedactor().redact(text).components(separatedBy: .controlCharacters).joined(separator: " ").prefix(180))
    }
}

extension AgentTimelineItem {
    var toolPresentation: AgentToolPresentation {
        if let presentation = tool?.presentation {
            guard presentation.kind == .command, presentation.title.isEmpty else { return presentation }
            let folder = tool?.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "Work folder"
            let state: String = switch status {
            case "inProgress": "Running"
            case "completed": "Completed"
            case "failed": "Failed"
            case "interrupted": "Stopped"
            default: "Status unavailable"
            }
            return .init(kind: .command, title: AgentToolPresentation.label(folder) + " · " + state)
        }
        let kind: AgentToolPresentation.Kind = switch tool?.family {
        case "commandExecution": .command
        case "webSearch": .webSearch
        case "fileChange", "read": .file
        case "imageGeneration", "imageView": .image
        case let name? where name.contains("cua_repl") || name.contains("companion_js"): .computer
        default: .other
        }
        return .init(kind: kind, title: title.isEmpty ? "Tool activity" : title)
    }

    /// Preserve the compact activity labels independently of the panel's full command title.
    var toolActivityTitle: String {
        if tool?.presentation != nil { return toolPresentation.title }
        switch tool?.family {
        case "commandExecution":
            let command = tool?.arguments["command"].string ?? title
            return command.isEmpty ? "Running command" : Self.safeCommand(command)
        case "imageGeneration": return "Generating image"
        case "imageView": return "Viewing image"
        case "fileChange": return "Editing files"
        default: return DiagnosticRedactor().redact(toolPresentation.title)
        }
    }

    static func safeCommand(_ command: String) -> String {
        let safe = DiagnosticRedactor().redact(command)
        let pattern = #"\b([A-Za-z_][A-Za-z0-9_]*=)(?:'[^']*'|"[^"]*"|[^\s]+)"#
        return String(safe.replacingOccurrences(of: pattern, with: "$1…", options: .regularExpression).prefix(240))
    }

    var toolJavaScript: String? {
        guard let code = tool?.arguments["code"].string, !code.isEmpty else { return nil }
        return String(code.prefix(48_000))
    }

    var toolDetailText: String {
        guard let tool else { return text.isEmpty ? "No output yet" : text }
        var sections: [String] = []
        if let cwd = tool.cwd { sections.append("Directory\n" + cwd) }
        if tool.arguments != .null && toolJavaScript == nil { sections.append("Arguments\n" + tool.arguments.formattedToolJSON) }
        for file in tool.files { sections.append(file.kind + " · " + file.path + "\n" + (file.diff.isEmpty ? "Diff unavailable" : file.diff)) }
        let output = !text.isEmpty ? text : tool.result != .null ? tool.result.formattedToolJSON : status == "inProgress" ? "No output yet" : "No output"
        sections.append("Result\n" + output)
        if let code = tool.exitCode { sections.append("Exit \(code)") }
        if let duration = tool.durationMS { sections.append("\(duration) ms") }
        return sections.joined(separator: "\n\n")
    }
}

private extension JSONValue {
    var formattedToolJSON: String {
        if case .string(let value) = self { return value }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
