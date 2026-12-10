// File: HostEventEnvelope.swift
// Canonical `<host_event>` wakeup envelope shared by guided `wait_for(...)` step watchers,
// background command completions, and scheduled triggers.

import Foundation

/// Source category for automated host-to-agent wakeup turns.
enum HostEventKind: String, Codable, Equatable, Sendable {
    case stepWatch = "step_watch"
    case commandFinished = "command_finished"
    case scheduleFired = "schedule_fired"
}

/// Immutable origin metadata attached to `.hostEvent` submissions so the UI renders a quiet
/// status chip instead of raw JSON and `ConversationSpeechPolicy` knows whether to narrate.
struct HostEventOrigin: Equatable, Sendable {
    var id: UUID
    var kind: HostEventKind
    var summary: String
    var speakResponse: Bool
}

/// Structured host-generated event submitted on `role: "user"` to preserve prompt caching
/// while keeping automated wakeups unmistakably distinct from human speech or typing.
struct HostEventEnvelope: Equatable, Sendable {
    var kind: HostEventKind
    var id: String
    var source: String
    var summary: String
    var speakResponse: Bool
    var payload: [String: JSONValue]

    /// Canonical wire format sent as the turn text:
    /// ```
    /// <host_event kind="step_watch" id="step_1" source="stage">
    /// {"app":"com.google.Chrome","at":[862,138],"event":"click","status":"matched"}
    /// </host_event>
    /// ```
    var renderedMessage: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? String(decoding: encoder.encode(JSONValue.object(payload)), as: UTF8.self)) ?? "{}"
        let safeID = id.replacingOccurrences(of: "\"", with: "'")
        let safeSource = source.replacingOccurrences(of: "\"", with: "'")
        let body = json.replacingOccurrences(of: "</", with: #"<\/"#)
        return "<host_event kind=\"\(kind.rawValue)\" id=\"\(safeID)\" source=\"\(safeSource)\">\n\(body)\n</host_event>"
    }

    static func commandFinished(_ jobs: [BackgroundCommandJob]) -> Self? {
        guard !jobs.isEmpty else { return nil }
        let summary = jobs.map(\.summary).joined(separator: " · ")
        return .init(kind: .commandFinished, id: jobs.map { "job_\($0.id)" }.joined(separator: ","),
                     source: "background", summary: summary, speakResponse: false,
                     payload: ["summary": .string(summary), "jobs": .array(jobs.map(\.eventPayload))])
    }

    static func isRenderedMessage(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("<host_event ") && trimmed.hasSuffix("</host_event>")
    }

    func makeOrigin(id: UUID = UUID()) -> HostEventOrigin {
        HostEventOrigin(id: id, kind: kind, summary: summary, speakResponse: speakResponse)
    }

    /// Extracts a compact human-readable label if a persisted timeline row contains a raw `<host_event>` block.
    static func displaySummary(for rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRenderedMessage(trimmed) else { return nil }
        guard let headerEnd = trimmed.firstIndex(of: ">") else { return "Host event" }
        let header = String(trimmed[trimmed.startIndex..<headerEnd])
        let bodyStart = trimmed.index(after: headerEnd)
        let bodyEnd = trimmed.range(of: "</host_event>", options: .backwards)?.lowerBound ?? trimmed.endIndex
        let body = trimmed[bodyStart..<bodyEnd].trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = body.data(using: .utf8),
           let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
            if let summary = json["summary"].string, !summary.isEmpty { return summary }
            if let event = json["event"].string, let status = json["status"].string {
                return "\(event.replacingOccurrences(of: "_", with: " ").capitalized) \(status)"
            }
        }
        if header.contains("kind=\"step_watch\"") { return "Guided step completed" }
        if header.contains("kind=\"command_finished\"") { return "Background command finished" }
        if header.contains("kind=\"schedule_fired\"") { return "Scheduled check-in" }
        return "Host event"
    }
}
