import Foundation

/// Read the small scalar metadata surface we use; leave the Markdown body untouched.
/// Unsupported YAML constructs make a skill unavailable instead of guessing at its meaning.
enum SkillMetadata {
    struct Invalid: Error {}

    static func header(_ document: String) throws -> (name: String, description: String) {
        let values = try fields(document, keys: ["name", "description"])
        guard let name = values["name"], !name.isEmpty, name.count <= 128,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let description = values["description"], !description.isEmpty, description.count <= 4096 else { throw Invalid() }
        return (name, description)
    }

    /// The scalar values of `keys` in a document's front matter. Other keys are skipped; a repeated key is invalid.
    static func fields(_ document: String, keys: Set<String>) throws -> [String: String] {
        let lines = document.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---"), end < 256 else { throw Invalid() }
        var values: [String: String] = [:]
        var index = 1
        while index < end {
            let line = lines[index]; index += 1
            guard !line.hasPrefix(" "), !line.hasPrefix("\t"), let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            guard keys.contains(key) else { continue }
            guard values[key] == nil else { throw Invalid() }
            let raw = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var continuations: [String] = []
            while index < end, lines[index].hasPrefix(" ") || lines[index].isEmpty {
                continuations.append(lines[index].trimmingCharacters(in: .whitespaces)); index += 1
            }
            if ["|", "|-", "|+", ">", ">-", ">+"].contains(raw) {
                values[key] = continuations.joined(separator: raw.hasPrefix(">") ? " " : "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                values[key] = try scalar(raw) + (continuations.filter { !$0.isEmpty }.isEmpty ? "" : " " + continuations.joined(separator: " "))
            }
        }
        return values
    }

    static func implicitInvocation(_ yaml: String) throws -> Bool {
        let lines = yaml.components(separatedBy: .newlines)
        var inPolicy = false, sawPolicy = false, found: Bool?, fieldIndent: Int?
        for line in lines {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            if !line.hasPrefix(" "), !line.hasPrefix("\t") {
                inPolicy = false
                if line.hasPrefix("policy:") {
                    let suffix = line.dropFirst("policy:".count).trimmingCharacters(in: .whitespaces)
                    guard (suffix.isEmpty || suffix.hasPrefix("#")), !sawPolicy else { throw Invalid() }
                    sawPolicy = true; inPolicy = true
                }
                continue
            }
            guard inPolicy else { continue }
            let indent = line.prefix(while: { $0 == " " }).count
            guard indent > 0, !line.prefix(while: { $0.isWhitespace }).contains("\t") else { throw Invalid() }
            if fieldIndent == nil { fieldIndent = indent }
            guard text.hasPrefix("allow_implicit_invocation:") else { continue }
            guard indent == fieldIndent, found == nil else { throw Invalid() }
            let value = text.dropFirst("allow_implicit_invocation:".count).split(separator: "#", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces)
            guard value == "true" || value == "false" else { throw Invalid() }
            found = value == "true"
        }
        return found ?? true
    }

    private static func scalar(_ text: String) throws -> String {
        if text.hasPrefix("\"") {
            guard let value = try? JSONDecoder().decode(String.self, from: Data(text.utf8)) else { throw Invalid() }
            return value
        }
        if text.hasPrefix("'") {
            guard text.count > 1, text.hasSuffix("'") else { throw Invalid() }
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        guard !text.isEmpty, !["&", "*", "!", "[", "{"].contains(String(text.prefix(1))) else { throw Invalid() }
        return text.components(separatedBy: " #").first!.trimmingCharacters(in: .whitespaces)
    }
}
