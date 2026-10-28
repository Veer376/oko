import Foundation

/// Converts arbitrary Codex deltas into ordered, speakable phrases without
/// waiting for the complete answer. Never treats a display refresh as a delta.
struct SpeechTextSegmenter {
    typealias Phrase = SpeechPhrase
    let policy: SpeechSegmentationPolicy
    private var bounded = BoundedSpeechPhrasePlanner()
    private var formatter: SpokenResponseFormatter
    private var spokenText = ""
    private var completed = false
    private var inputTruncated = false
    private let inputLimit: Int
    init(policy: SpeechSegmentationPolicy = .adaptive, preservingTags: Set<String> = [], inputLimit: Int = Self.maximumInputCharacters) {
        self.inputLimit = max(0, min(Self.maximumInputCharacters, inputLimit))
        self.policy = policy
        bounded = BoundedSpeechPhrasePlanner(sentencesOnly: policy == .sentences)
        formatter = SpokenResponseFormatter(preservingTags: preservingTags)
    }

    private(set) var sourceText = ""
    private var pending = ""
    private(set) var spokenCharacterCount = 0
    var usedConservativeFallback: Bool { formatter.usedConservativeFallback }
    static let maximumInputCharacters = 6_000
    static let softPhraseLimit = 120
    static let minimumPartialPhrase = 45

    mutating func append(_ delta: String) -> [Phrase] {
        guard !completed, !delta.isEmpty else { return [] }
        let available = inputLimit - sourceText.count
        if delta.count > available { inputTruncated = true }
        guard available > 0 else { return [] }
        let accepted = String(delta.prefix(available))
        sourceText += accepted
        return consume(formatter.append(accepted), final: false)
    }

    /// Raw source is retained for authoritative-final reconciliation. Formatting
    /// happens once, before either phrase policy; a revised final cannot replay
    /// speech already sent. Completion also flushes held Markdown state once.
    mutating func complete(finalText: String) -> [Phrase] {
        guard !completed else { return [] }
        var result = [Phrase]()
        if finalText.hasPrefix(sourceText), finalText.count > sourceText.count {
            result += append(String(finalText.dropFirst(sourceText.count)))
        }
        completed = true
        // A turn budget is not an utterance boundary. The coordinator already
        // reports the speech limit; do not speak a manufactured partial tail.
        if policy == .sentences, inputTruncated { return result }
        result += consume(formatter.complete(), final: true)
        return result
    }

    private mutating func consume(_ delta: String, final: Bool) -> [Phrase] {
        spokenText += delta
        if policy != .adaptive {
            let phrases = bounded.update(source: spokenText, final: final)
            spokenCharacterCount += phrases.reduce(0) { $0 + $1.text.count }
            return phrases
        }
        pending += delta
        var phrases = extractReady()
        if final {
            if let tail = prepare(pending) { phrases.append(Phrase(text: tail, boundary: .final)) }
            pending = ""
        }
        return phrases
    }

    /// The formatter has already withheld incomplete source tokens. Flush this
    /// stable phrase on the adaptive timer without imposing a second word delay.
    mutating func flushAtWordBoundary() -> Phrase? {
        guard policy == .adaptive, pending.count >= Self.minimumPartialPhrase,
              let text = prepare(pending) else { return nil }
        pending = ""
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
        let plain = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return nil }
        spokenCharacterCount += plain.count
        return plain
    }
}
