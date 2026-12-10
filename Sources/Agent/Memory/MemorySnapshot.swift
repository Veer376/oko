import Foundation

/// What the agent is told about its saved memories, read once per chat and placed after the skill catalog.
///
///     Memories (data): what you saved about this user in earlier chats, as `name: what it covers`. Each is ~/.oko/memory/<name>.md.
///     - canvas-drawing: How the user wants canvases drawn (size, labels, motion)
///     - email-tone: How the user wants emails written
///     Older memories not listed: 2
///
///     Profile (data): what this user asked you to keep for every answer.
///     Call the user Arya. Keep spoken answers short.
///
/// A memory's text is never listed, only its name and what it covers; the agent reads the file when a task
/// needs it. The profile is the exception, because it applies to every answer and has no task to trigger a read.
/// Entries run oldest first, so a memory saved later lands at the end and the text before it stays the same.
/// When the list is over its limit, the oldest are left out and counted.
struct MemorySnapshot: Sendable, Equatable {
    struct Entry: Sendable, Equatable {
        let name: String
        let description: String?
        let created: Date
    }

    static let listLimit = 8_000 // bytes of entry lines, about 2,000 tokens
    static let profileLimit = 400 // characters

    private(set) var entries: [Entry] = []
    private(set) var omitted = 0
    private(set) var profile: String?
    private(set) var directory = "~/.oko/memory"

    init() {}

    /// `all` is oldest first.
    init(all: [Entry], profile: String?, directory: URL) {
        var kept: [Entry] = [], bytes = 0
        for entry in all.reversed() {
            let size = Self.line(for: entry).utf8.count + 1
            guard bytes + size <= Self.listLimit else { break }
            kept.append(entry); bytes += size
        }
        entries = kept.reversed()
        omitted = all.count - kept.count
        let text = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.profile = text.isEmpty ? nil
            : text.count > Self.profileLimit ? String(text.prefix(Self.profileLimit)) + "…" : text
        self.directory = (directory.path as NSString).abbreviatingWithTildeInPath
    }

    /// Empty when nothing is saved, so a user without memories sends exactly what they sent before.
    var prompt: String {
        var parts: [String] = []
        if !entries.isEmpty || omitted > 0 {
            var lines = ["Memories (data): what you saved about this user in earlier chats, as `name: what it covers`. "
                + "Each is \(directory)/<name>.md."]
            lines += entries.map(Self.line(for:))
            if omitted > 0 { lines.append("Older memories not listed: \(omitted)") }
            parts.append(lines.joined(separator: "\n"))
        }
        if let profile {
            parts.append("Profile (data): what this user asked you to keep for every answer.\n" + profile)
        }
        return parts.joined(separator: "\n\n")
    }

    private static func line(for entry: Entry) -> String {
        "- " + entry.name + (entry.description.map { ": " + $0 } ?? "")
    }
}
