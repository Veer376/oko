import Foundation
import cmark_gfm

/// Frontmatter uses the JSON subset of YAML, so bundled prompts need no YAML dependency.
struct PromptDocuments: Sendable {
    private struct AgentHeader: Decodable {
        struct Presentation: Decodable { let voice: String }
        let schema: Int
        let presentation: Presentation
    }

    private struct VoiceHeader: Decodable {
        enum ResponseOperation: String, Decodable { case replace, append }
        let schema: Int
        let response: ResponseOperation
    }

    struct Invalid: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    let developer: String
    let written: String
    let voice: String

    init(agent: String, voice: String, appName: String = AppBrand.displayName) throws {
        let (agentHeader, agentBody) = try Self.parse(agent, as: AgentHeader.self)
        let (voiceHeader, voiceBody) = try Self.parse(voice, as: VoiceHeader.self)
        guard agentHeader.schema == 1, voiceHeader.schema == 1, agentHeader.presentation.voice == "voice.md" else {
            throw Invalid("Invalid prompt schema or voice reference")
        }
        let core = try Self.splitResponse(in: agentBody, file: "agent.md")
        let spoken = try Self.splitResponse(in: voiceBody, file: "voice.md")
        let voiceResponse = switch voiceHeader.response {
        case .replace: spoken.response
        case .append: core.response + "\n\n" + spoken.response
        }
        self.developer = Self.renderIdentity(core.body, appName: appName)
        self.written = Self.renderResponse(core.response)
        self.voice = Self.renderIdentity(spoken.body, appName: appName) + "\n\n" + Self.renderResponse(voiceResponse)
    }

    private static func renderIdentity(_ body: String, appName: String) -> String {
        let prefix = "You are {{app_name}}"
        guard body.hasPrefix(prefix) else { return body }
        return "You are " + appName + body.dropFirst(prefix.count)
    }

    private static func renderResponse(_ text: String) -> String { "## Response\n\n" + text }

    /// The final level-two Response section is selected per input, not sent with shared rules.
    private static func splitResponse(in markdown: String, file: String) throws -> (body: String, response: String) {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let root = normalized.withCString({
            cmark_parse_document($0, normalized.utf8.count, CMARK_OPT_DEFAULT)
        }) else { throw Invalid("Could not parse " + file) }
        defer { cmark_node_free(root) }

        // Identify document-level headings with the existing Markdown parser.
        // Use their source positions to preserve original prose and formatting.
        var headings: [Int] = []
        var block = cmark_node_first_child(root)
        while let current = block {
            if cmark_node_get_type(current) == CMARK_NODE_HEADING,
               cmark_node_get_heading_level(current) <= 2 {
                headings.append(Int(cmark_node_get_start_line(current)) - 1)
            }
            block = cmark_node_next(current)
        }
        let responseHeadings = headings.filter { lines.indices.contains($0) && lines[$0] == "## Response" }
        guard responseHeadings.count == 1, let heading = responseHeadings.first,
              heading == headings.last else {
            throw Invalid(file + " must have exactly one final ## Response section")
        }
        let body = lines[..<heading].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let response = lines[(heading + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !response.isEmpty else { throw Invalid(file + " has an empty prompt or Response") }
        return (body, response)
    }

    private static func parse<Header: Decodable>(_ document: String, as: Header.Type) throws -> (Header, String) {
        let normalized = document.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n"), let end = normalized.dropFirst(4).range(of: "\n---\n") else {
            throw Invalid("Missing prompt frontmatter")
        }
        let header = normalized.dropFirst(4)[..<end.lowerBound]
        return (try JSONDecoder().decode(Header.self, from: Data(header.utf8)), String(normalized[end.upperBound...]))
    }
}
