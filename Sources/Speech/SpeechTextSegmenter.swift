import Foundation

/// Converts arbitrary Codex deltas into ordered, speakable phrases without
/// waiting for the complete answer. Never treats a display refresh as a delta.
struct SpeechTextSegmenter {
    struct Phrase: Equatable {
        let text: String
        let naturalBoundary: Bool
    }

    private(set) var sourceText = ""
    private var pending = ""
    private var insideCodeFence = false
    private(set) var spokenCharacterCount = 0
    static let maximumInputCharacters = 6_000
    static let softPhraseLimit = 120
    static let minimumPartialPhrase = 45

    mutating func append(_ delta: String) -> [Phrase] {
        guard !delta.isEmpty, sourceText.count < Self.maximumInputCharacters else { return [] }
        let accepted = String(delta.prefix(Self.maximumInputCharacters - sourceText.count))
        sourceText += accepted
        pending += accepted
        return extractReady()
    }

    /// Codex can provide a final answer even when it emitted no deltas.
    /// Only append a missing suffix when the streamed prefix actually matches.
    mutating func complete(finalText: String) -> [Phrase] {
        var result = [Phrase]()
        if finalText.hasPrefix(sourceText), finalText.count > sourceText.count {
            let suffix = String(finalText.dropFirst(sourceText.count))
            result += append(suffix)
        } else if sourceText.isEmpty {
            result += append(finalText)
        }
        if let tail = prepare(pending) { result.append(Phrase(text: tail, naturalBoundary: true)) }
        pending = ""
        return result
    }

    /// A short pause should not force half a word. Used for first-audio latency.
    mutating func flushAtWordBoundary() -> Phrase? {
        guard pending.count >= Self.minimumPartialPhrase,
              let boundary = pending.lastIndex(where: \.isWhitespace),
              pending.distance(from: pending.startIndex, to: boundary) >= Self.minimumPartialPhrase else {
            return nil
        }
        let prefix = String(pending[..<boundary])
        pending = String(pending[boundary...])
        guard let text = prepare(prefix) else { return nil }
        return Phrase(text: text, naturalBoundary: false)
    }

    private mutating func extractReady() -> [Phrase] {
        var result = [Phrase]()
        while !pending.isEmpty {
            if let boundary = pending.indices.first(where: { isNaturalBoundary(at: $0) }),
               pending.distance(from: pending.startIndex, to: boundary) >= 16 {
                let end = pending.index(after: boundary)
                let chunk = String(pending[..<end])
                pending = String(pending[end...])
                if let prepared = prepare(chunk) {
                    result.append(Phrase(text: prepared, naturalBoundary: true))
                }
                continue
            }
            guard pending.count >= Self.softPhraseLimit,
                  let split = pending.prefix(Self.softPhraseLimit)
                    .lastIndex(where: \.isWhitespace) else { break }
            let chunk = String(pending[..<split])
            pending = String(pending[split...])
            if let prepared = prepare(chunk) {
                result.append(Phrase(text: prepared, naturalBoundary: false))
            }
        }
        return result
    }

    private func isNaturalBoundary(at index: String.Index) -> Bool {
        let character = pending[index]
        guard ".!?;:\n".contains(character) else { return false }
        let previousWord = pending[..<index].split(whereSeparator: \.isWhitespace).last ?? ""
        if previousWord.contains("://") { return false }
        let next = pending.index(after: index)
        if next < pending.endIndex {
            if character == "." && (pending[next].isLetter || pending[next].isNumber) {
                return false // domains, abbreviations and decimal values
            }
            if character == ":" && pending[next] == "/" { return false }
        }
        return true
    }

    private mutating func prepare(_ raw: String) -> String? {
        // Keep speech readable; never feed unfinished Markdown code fences.
        let pieces = raw.components(separatedBy: "```")
        var plain = ""
        for (index, part) in pieces.enumerated() {
            if !insideCodeFence { plain += part }
            if index < pieces.count - 1 { insideCodeFence.toggle() }
        }
        let noLinks = plain.replacingOccurrences(
            of: #"https?://[^\s)]+"#, with: "a link", options: .regularExpression
        )
        let cleaned = noLinks
            .replacingOccurrences(of: #"(?m)^\s{0,3}(?:[-*#>]|\d+\.)\s+"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: "[`*_]", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[\s\n]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        spokenCharacterCount += cleaned.count
        return cleaned
    }
}
