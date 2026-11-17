import Foundation

/// The first line of an answer, as plain text for the one-line strip under the notch.
/// The agent is asked to make that line the answer itself; this only reads it.
public enum IslandAnswerLine {
    public static let maximumLength = 160

    /// `complete` is false while the answer can still extend its first line. A line
    /// that has not ended is not shown, so the strip never changes under the reader.
    public static func lead(from text: String, complete: Bool) -> String {
        let body = text.drop { $0.isWhitespace || $0.isNewline }
        guard !body.isEmpty else { return "" }
        let end = body.firstIndex(where: \.isNewline)
        guard complete || end != nil else { return "" }
        var line = String(body[..<(end ?? body.endIndex)])
        // A fence or a table row is structure, not a sentence to read at a glance.
        guard !line.hasPrefix("```"), !line.hasPrefix("~~~"), !line.hasPrefix("|") else { return "" }
        for (pattern, replacement) in [
            (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
            (#"^(#{1,6}\s+|>\s*|[-*+]\s+|\d+[.)]\s+)"#, ""),
            (#"\*\*|__|`"#, ""),
            (#"\*([^*\s][^*]*)\*"#, "$1"),
        ] {
            line = line.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        line = line.trimmingCharacters(in: .whitespaces)
        if line.count > maximumLength {
            line = line.prefix(maximumLength - 1).trimmingCharacters(in: .whitespaces) + "…"
        }
        return line
    }
}
