import Foundation
/// Converts arbitrary Codex deltas into ordered, speakable phrases without
/// waiting for the complete answer. Never treats a display refresh as a delta.
struct SpeechTextSegmenter {
    typealias Phrase = SpeechPhrase
    let policy: SpeechSegmentationPolicy
    private var bounded = BoundedSpeechPhrasePlanner()
    init(policy: SpeechSegmentationPolicy = .adaptive) { self.policy = policy }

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
        if policy == .boundedClauses { return extractBounded(final: false) }
        pending += accepted
        return extractReady()
    }

    /// Codex can provide a final answer even when it emitted no deltas.
    /// Only append a missing suffix when the streamed prefix actually matches.
    mutating func complete(finalText: String) -> [Phrase] {
        if policy == .boundedClauses {
            if finalText.hasPrefix(sourceText) {
                sourceText += finalText.dropFirst(sourceText.count).prefix(Self.maximumInputCharacters - sourceText.count)
            }
            return extractBounded(final: true)
        }
        var result = [Phrase]()
        if finalText.hasPrefix(sourceText), finalText.count > sourceText.count {
            let suffix = String(finalText.dropFirst(sourceText.count))
            result += append(suffix)
        } else if sourceText.isEmpty {
            result += append(finalText)
        }
        if let tail = prepare(pending) { result.append(Phrase(text: tail, boundary: .final)) }
        pending = ""
        return result
    }

    private mutating func extractBounded(final: Bool) -> [Phrase] {
        let phrases = bounded.update(source: sourceText, final: final)
        spokenCharacterCount += phrases.reduce(0) { $0 + $1.text.count }
        return phrases
    }

    /// A short pause should not force half a word. Used for first-audio latency.
    mutating func flushAtWordBoundary() -> Phrase? {
        guard policy == .adaptive, pending.count >= Self.minimumPartialPhrase,
              let boundary = pending.lastIndex(where: \.isWhitespace),
              pending.distance(from: pending.startIndex, to: boundary) >= Self.minimumPartialPhrase else {
            return nil
        }
        let prefix = String(pending[..<boundary])
        pending = String(pending[boundary...])
        guard let text = prepare(prefix) else { return nil }
        return Phrase(text: text, boundary: .forcedContinuation)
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
                    result.append(Phrase(text: prepared, boundary: .sentence))
                }
                continue
            }
            guard pending.count >= Self.softPhraseLimit,
                  let split = pending.prefix(Self.softPhraseLimit)
                    .lastIndex(where: \.isWhitespace) else { break }
            let chunk = String(pending[..<split])
            pending = String(pending[split...])
            if let prepared = prepare(chunk) {
                result.append(Phrase(text: prepared, boundary: .forcedContinuation))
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
        let cleaned = SpeechTextSanitizer.format(plain)
        guard !cleaned.isEmpty else { return nil }
        spokenCharacterCount += cleaned.count
        return cleaned
    }
}

/// Shared surface cleanup. Adaptive streaming retains its existing fence state;
/// bounded planning reparses a stable source prefix to handle split delimiters.
enum SpeechTextSanitizer {
    static func format(_ plain: String, preservingLines: Bool = false) -> String {
        let noLinks = plain.replacingOccurrences(
            of: #"https?://[^\s)]+"#, with: "a link", options: .regularExpression
        )
        return noLinks
            .replacingOccurrences(of: preservingLines
                                  ? #"(?m)^[ \t]{0,3}(?:[-*#>]|\d+\.)[ \t]+"#
                                  : #"(?m)^\s{0,3}(?:[-*#>]|\d+\.)\s+"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: "[`*_]", with: "", options: .regularExpression)
            .replacingOccurrences(of: preservingLines ? #"[^\S\n]+"# : #"[\s\n]+"#,
                                  with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
import Foundation

