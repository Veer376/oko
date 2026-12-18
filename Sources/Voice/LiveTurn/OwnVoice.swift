import Foundation

/// Tells words heard over Oko's answer from Oko's own voice getting past echo cancellation.
/// Leaked speech comes back as a stretch of what Oko is saying, give or take a misheard sound;
/// a person's words do not run along Oko's text.
///
///   heard "Hey then"          Oko "Hey there! What can I help you with?"      ownVoice
///   heard "I can explain"     Oko "I can explain what's on your screen, …"    ownVoice
///   heard "What you can do?"  Oko "… tell me what you'd like to do, or …"     person
///   heard "stop"              Oko "… step by step."                           unclear
///
/// Every pair of neighbouring heard words must be found in Oko's words, with at most a third
/// of its letters different, for the talking to be Oko's own. One word alone is too little
/// to tell a misheard echo from a person, so it waits for the next.
enum OwnVoice {
    enum Verdict: Equatable { case unclear, ownVoice, person }

    /// The share of a heard pair's letters that may differ from the closest stretch of Oko's words.
    static let tolerance = 0.35

    static func verdict(heard: String, saying: String) -> Verdict {
        let heard = words(heard)
        guard heard.count >= 2 else { return .unclear }
        let text = Array((" " + words(saying).joined(separator: " ") + " ").unicodeScalars)
        let own = zip(heard, heard.dropFirst()).allSatisfy { first, second in
            let pair = Array("\(first) \(second)".unicodeScalars)
            return Double(fewestEdits(pair, toAStretchOf: text)) <= tolerance * Double(pair.count)
        }
        return own ? .ownVoice : .person
    }

    /// Lowercase words, punctuation dropped: "What's on your screen?" -> ["what's", "on", "your", "screen"]
    static func words(_ text: String) -> [String] {
        let kept = text.lowercased().replacingOccurrences(of: "’", with: "'").unicodeScalars.map { scalar -> Character in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) || scalar == "'" ? Character(scalar) : " "
        }
        return String(kept).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The fewest single-letter edits that turn `pattern` into some stretch of `text`.
    private static func fewestEdits(_ pattern: [Unicode.Scalar], toAStretchOf text: [Unicode.Scalar]) -> Int {
        var previous = [Int](repeating: 0, count: text.count + 1) // a stretch may start anywhere
        for (i, letter) in pattern.enumerated() {
            var current = [Int](repeating: i + 1, count: text.count + 1)
            for (j, other) in text.enumerated() {
                current[j + 1] = min(previous[j] + (letter == other ? 0 : 1), previous[j + 1] + 1, current[j] + 1)
            }
            previous = current
        }
        return previous.min() ?? pattern.count
    }
}
