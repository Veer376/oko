import Foundation

/// Tells words heard over Oko's answer from Oko's own voice getting past echo cancellation.
/// Leaked speech comes back as a stretch of what Oko is saying, give or take a misheard sound;
/// a person's words do not run along Oko's text.
///
///   heard "Hey then"          Oko "Hey there! What can I help you with?"      ownVoice
///   heard "I can explain"     Oko "I can explain what's on your screen, …"    ownVoice
///   heard "What you can do?"  Oko "… tell me what you'd like to do, or …"     person
///   heard "stop"              Oko "… step by step."                           person
///   heard "step"              Oko "… step by step."                           ownVoice, unless it is loud
///
/// Every pair of neighbouring heard words must be found in Oko's words, with at most a third
/// of its letters different, for the talking to be Oko's own. A word alone must be one of
/// Oko's exactly, or a misheard long one; said loudly, it is a person's.
enum OwnVoice {
    enum Verdict: Equatable { case noWords, ownVoice, person }

    /// The share of the heard letters that may differ from the closest stretch of Oko's words.
    static let tolerance = 0.35
    /// A word this short differs from another by too few letters to allow for mishearing.
    static let shortWord = 5

    static func verdict(heard: [String], saying: String, loud: Bool = false) -> Verdict {
        guard let first = heard.first else { return .noWords }
        let okos = words(saying)
        let text = Array((" " + okos.joined(separator: " ") + " ").unicodeScalars)
        func isOkos(_ stretch: String) -> Bool {
            let letters = Array(stretch.unicodeScalars)
            return Double(fewestEdits(letters, toAStretchOf: text)) <= tolerance * Double(letters.count)
        }
        if heard.count == 1 {
            let own = first.count <= shortWord ? okos.contains(first) : isOkos(first)
            return own && !loud ? .ownVoice : .person
        }
        return zip(heard, heard.dropFirst()).allSatisfy { isOkos("\($0) \($1)") } ? .ownVoice : .person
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
