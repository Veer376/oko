/// How the agent writes one item in a block's body, shared by the actions that take paths.
enum HostActionItem {
    /// One pair of quotes, backticks or angle brackets around the item is not part of it.
    static func unwrapped(_ text: String) -> String {
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("`", "`"), ("<", ">"), ("“", "”"), ("‘", "’")]
        guard text.count > 1, let first = text.first, let last = text.last,
              pairs.contains(where: { $0.0 == first && $0.1 == last }) else { return text }
        return String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    }
}
