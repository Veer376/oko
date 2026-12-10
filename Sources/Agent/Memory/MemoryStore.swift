import Foundation

/// Owns the agent's saved memories: one Markdown file per subject.
///
///     ~/.oko/memory/                          0700
///     ├── canvas-drawing.md                   0600
///     │     ---
///     │     name: canvas-drawing
///     │     description: "How the user wants canvases drawn (size, labels, motion)"
///     │     created: 2026-12-10T15:00:00Z
///     │     updated: 2026-12-10T15:00:00Z
///     │     ---
///     │     - The subject fills most of the canvas, drawn real, not as a dot or symbol.
///     ├── profile.md                          the one memory whose text applies to every answer
///     └── .previous/canvas-drawing.md         the version the last replace overwrote, one per name
///
///     replace(name, description?, text)  text becomes the whole memory; the old file goes to .previous/
///     add(name, description?, lines)     lines go after the existing text; a missing memory is created
///     forget(name)                       the memory and its previous version go to the Trash
///
/// The store decides nothing about what is worth keeping. It names, bounds and writes what it is given,
/// and never refuses a save it can repair: names are made into file names, descriptions are made one line.
/// The file name is the memory's identity, so a file the user adds or edits by hand is still listed.
actor MemoryStore {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// One memory as a save wrote it or a forget removed it. `text` is what this call changed.
    struct Change: Sendable, Equatable {
        let name: String
        let description: String
        let text: String
    }

    static let standard = MemoryStore(directory: AppDirectories.root.appendingPathComponent("memory", isDirectory: true))
    static let profileName = "profile"
    static let nameLimit = 32
    static let descriptionLimit = 80
    static let textLimit = 8_000
    private static let readLimit = 64 * 1024

    let directory: URL
    private let clock: @Sendable () -> Date
    private let discard: @Sendable (URL) throws -> Void

    init(directory: URL,
         clock: @escaping @Sendable () -> Date = { Date() },
         discard: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.directory = directory
        self.clock = clock
        self.discard = discard
    }

    func snapshot() -> MemorySnapshot {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        var entries: [MemorySnapshot.Entry] = [], profile: String?
        for file in files where file.pathExtension == "md" {
            guard let memory = read(file) else { continue }
            if memory.name == Self.profileName { profile = memory.text; continue }
            entries.append(.init(name: memory.name, description: memory.description, created: memory.created))
        }
        entries.sort { ($0.created, $0.name) < ($1.created, $1.name) }
        return MemorySnapshot(all: entries, profile: profile, directory: directory)
    }

    func replace(name: String, description: String?, text: String) throws -> Change {
        let name = try Self.fileName(name)
        let existing = read(url(for: name))
        if existing != nil { try keepPrevious(of: name) }
        return try write(name: name, description: description ?? existing?.description, text: text,
                         created: existing?.created, changed: text)
    }

    func add(name: String, description: String?, lines: String) throws -> Change {
        let name = try Self.fileName(name)
        let added = lines.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !added.isEmpty else { throw Failure("There was nothing to remember.") }
        let existing = read(url(for: name))
        let text = [existing?.text ?? "", added].filter { !$0.isEmpty }.joined(separator: "\n")
        return try write(name: name, description: description ?? existing?.description, text: text,
                         created: existing?.created, changed: added)
    }

    /// Nil when no memory has that name.
    func forget(name: String) throws -> Change? {
        let name = try Self.fileName(name)
        let file = url(for: name)
        guard let existing = read(file) else { return nil }
        try discard(file)
        let previous = previousURL(for: name)
        if FileManager.default.fileExists(atPath: previous.path) { try? discard(previous) }
        return Change(name: name, description: existing.description ?? Self.fallbackDescription(name), text: existing.text)
    }

    /// Lowercase ASCII letters and digits joined by single hyphens, at most `nameLimit` characters.
    /// Other scripts are written in Latin letters first, so a name in any language still makes a file name.
    static func fileName(_ raw: String) throws -> String {
        let latin = (raw.applyingTransform(.toLatin, reverse: false) ?? raw)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        var result = "", pendingHyphen = false
        for character in latin.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                if pendingHyphen, !result.isEmpty { result.append("-") }
                result.append(character); pendingHyphen = false
            } else {
                pendingHyphen = true
            }
        }
        result = String(result.prefix(nameLimit))
        while result.hasSuffix("-") { result.removeLast() }
        guard !result.isEmpty else { throw Failure("A memory needs a name made of letters or digits.") }
        return result
    }

    // MARK: Files

    private struct Stored {
        let name: String
        let description: String?
        let created: Date
        let text: String
    }

    private func url(for name: String) -> URL { directory.appendingPathComponent(name + ".md") }
    private func previousURL(for name: String) -> URL {
        directory.appendingPathComponent(".previous", isDirectory: true).appendingPathComponent(name + ".md")
    }

    private func read(_ file: URL) -> Stored? {
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey])
        guard values?.isRegularFile == true, (values?.fileSize ?? 0) <= Self.readLimit,
              let data = try? Data(contentsOf: file), let document = String(data: data, encoding: .utf8) else { return nil }
        let fields = (try? SkillMetadata.fields(document, keys: ["description", "created"])) ?? [:]
        let description = fields["description"].map(Self.oneLine).flatMap { $0.isEmpty ? nil : $0 }
        return Stored(name: file.deletingPathExtension().lastPathComponent, description: description,
                      created: fields["created"].flatMap { ISO8601DateFormatter().date(from: $0) }
                          ?? values?.creationDate ?? .distantPast,
                      text: Self.body(of: document))
    }

    private func write(name: String, description: String?, text: String, created: Date?, changed: String) throws -> Change {
        let now = clock()
        let summary = description.map(Self.oneLine).flatMap { $0.isEmpty ? nil : $0 } ?? Self.fallbackDescription(name)
        let body = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.textLimit))
        let dates = ISO8601DateFormatter()
        let document = "---\nname: \(name)\ndescription: \(try Self.quoted(summary))\n"
            + "created: \(dates.string(from: created ?? now))\nupdated: \(dates.string(from: now))\n---\n"
            + body + "\n"
        try ensureDirectory(directory)
        let file = url(for: name)
        try Data(document.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return Change(name: name, description: summary, text: changed.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func keepPrevious(of name: String) throws {
        let previous = previousURL(for: name)
        try ensureDirectory(previous.deletingLastPathComponent())
        try Data(contentsOf: url(for: name)).write(to: previous, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: previous.path)
    }

    private func ensureDirectory(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private static func body(of document: String) -> String {
        let lines = document.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            return document.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One line of plain text: control characters and runs of spaces become one space, at most `descriptionLimit`.
    private static func oneLine(_ text: String) -> String {
        let spaced = String(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
        let words = spaced.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(descriptionLimit)).trimmingCharacters(in: .whitespaces)
    }

    private static func fallbackDescription(_ name: String) -> String {
        name.replacingOccurrences(of: "-", with: " ")
    }

    /// A JSON string is a valid quoted YAML scalar, so any description survives a round trip.
    private static func quoted(_ text: String) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(text), as: UTF8.self)
    }
}
