import Foundation

enum DevelopmentCredentials {
    /// Development-only env lookup; never copy a key into the app resources.
    /// A distributed build should use Keychain or a user-authenticated backend.
    static func groqKey() -> String? {
        key(named: "GROQ_API_KEY")
    }

    static func geminiKey() -> String? {
        key(named: "GEMINI_API_KEY")
            ?? key(named: "GOOGLE_API_KEY")
    }

    static func elevenLabsKey() -> String? {
        key(named: "ELEVENLABS_API_KEY")
    }

    static func elevenLabsVoiceID() -> String {
        // Public example voice (George); overridable without recompilation.
        key(named: "ELEVENLABS_VOICE_ID") ?? "JBFqnCBsd6RMkjVDRZzb"
    }

    private static func key(named name: String) -> String? {
        if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty {
            return value
        }
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".config/projects/.env")
        guard let contents = try? String(contentsOf: path, encoding: .utf8) else { return nil }
        return parseKey(named: name, contents: contents)
    }

    static func parseKey(named name: String, contents: String) -> String? {
        for line in contents.split(whereSeparator: \.isNewline) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            guard !clean.hasPrefix("#") else { continue }
            let normalized = clean.hasPrefix("export ") ? String(clean.dropFirst(7)) : clean
            let pieces = normalized.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pieces.count == 2,
                  pieces[0].trimmingCharacters(in: .whitespaces) == name else { continue }
            var value = String(pieces[1]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\""))
                || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value.removeFirst()
                value.removeLast()
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }
}
