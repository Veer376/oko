import Foundation

/// Pure, bounded phrase planning over the formatter's stable spoken prefix.
/// Markdown and source-token stability belong to SpokenResponseFormatter; this
/// owner only chooses inference-sized sentence/clause boundaries.
struct BoundedSpeechPhrasePlanner {
    /// Complete-sentence providers own their own inference limits; never manufacture a clause
    /// or length-based cut; bounded clauses remain available for future providers.
    let sentencesOnly: Bool
    init(sentencesOnly: Bool = false) { self.sentencesOnly = sentencesOnly }
    static let maximumScalars = 120
    private static let payloadScalars = maximumScalars - 1 // reserve continuation/final punctuation
    private var accepted = ""
    private var pending = ""
    private var completed = false
    private var emittedAny = false

    mutating func update(source: String, final: Bool) -> [SpeechPhrase] {
        guard !completed else { return [] }
        let clean = source.replacingOccurrences(of: "…", with: ", ")
        // Only stable prefixes are consumed. Never replay already emitted text.
        guard clean.hasPrefix(accepted) else { return [] }
        pending += clean.dropFirst(accepted.count)
        accepted = clean
        completed = final
        return extract(final: final)
    }

    /// Also bounds direct/manual session callers which bypass the coordinator.
    static func split(_ text: String, boundary: SpeechPhrase.Boundary = .final) -> [SpeechPhrase] {
        var planner = Self()
        planner.pending = text.replacingOccurrences(of: "…", with: ", ").trimmingCharacters(in: .whitespacesAndNewlines)
        var phrases = planner.extract(final: true)
        if let last = phrases.popLast() {
            phrases.append(SpeechPhrase(text: last.text, boundary: boundary == .final ? last.boundary : boundary))
        }
        return phrases
    }

    private mutating func extract(final: Bool) -> [SpeechPhrase] {
        var result = [SpeechPhrase]()
        defer { emittedAny = emittedAny || !result.isEmpty }
        while true {
            // A stable spoken delta can end in whitespace. Keep that separator
            // until the following delta arrives; trimming it here joins words.
            pending = String(pending.drop(while: \.isWhitespace))
            guard !pending.isEmpty else { break }
            let scan = pending.indices.prefix { sentencesOnly || count(through: $0) <= Self.maximumScalars }
            let sentence = scan.first(where: { sentenceEnd(at: $0) })
            if let sentence,
               sentencesOnly || Self.inferenceText(.init(text: String(pending[...sentence]), boundary: .sentence)).unicodeScalars.count <= Self.maximumScalars {
                result.append(take(through: sentence, boundary: .sentence)); continue
            }
            if sentencesOnly {
                if final {
                    result.append(.init(text: pending.trimmingCharacters(in: .whitespacesAndNewlines), boundary: .final))
                    pending = ""
                }
                break
            }
            let length = pending.unicodeScalars.count
            if final, Self.inferenceText(.init(text: pending, boundary: .final)).unicodeScalars.count <= Self.maximumScalars {
                result.append(SpeechPhrase(text: pending.trimmingCharacters(in: .whitespacesAndNewlines), boundary: .final)); pending = ""; break
            }
            // Retain short tails rather than committing a long clause followed
            // by a tiny isolated remainder. Final fitting sentences win above.
            let clause = scan.last(where: {
                ",;:\n".contains(pending[$0]) && count(through: $0) >= 40 && count(through: $0) <= Self.payloadScalars
                    && length - count(through: $0) >= 24
            })
            if let clause {
                result.append(take(through: clause, boundary: .clause)); continue
            }
            // Start an unpunctuated answer earlier, retaining at least 40
            // scalars beyond the bounded first phrase to avoid a tiny tail.
            // Later phrases retain the full lookahead for continuity. Token
            // stability, sentence/clause preference and final rebalancing stay
            // unchanged; this never increases the model input size.
            let lookahead = !emittedAny && result.isEmpty ? Self.maximumScalars + 40 : Self.maximumScalars * 2
            guard final || length >= lookahead else { break }
            let chunks = Int(ceil(Double(length) / Double(Self.payloadScalars)))
            let target = final && chunks == 2 ? Int(ceil(Double(length) / 2)) : Self.payloadScalars
            let candidates = scan.filter {
                pending[$0].isWhitespace && pending[..<$0].unicodeScalars.count > 0
                    && pending[..<$0].unicodeScalars.count <= Self.payloadScalars
            }
            let split = candidates.min {
                abs(pending[..<$0].unicodeScalars.count - target) < abs(pending[..<$1].unicodeScalars.count - target)
            }
            if let split {
                let text = String(pending[..<split])
                pending = String(pending[split...])
                result.append(SpeechPhrase(text: text, boundary: .forcedContinuation))
            } else {
                // Pathological unbroken token: scalars, not grapheme counts,
                // match Python len(). Keep every scalar in order.
                let prefix = String(pending.unicodeScalars.prefix(min(target, Self.payloadScalars)))
                pending = String(pending.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
                result.append(SpeechPhrase(text: prefix, boundary: .forcedContinuation))
            }
        }
        return result
    }

    static func inferenceText(_ phrase: SpeechPhrase) -> String {
        var text = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if phrase.boundary == .clause || phrase.boundary == .forcedContinuation {
            if text.hasSuffix(":") || text.hasSuffix(";") { text.removeLast(); text += "," }
            else if !".!?,-".contains(text.last!) { text += "," }
        } else if !".!?,-".contains(text.last!) { text += "." }
        return text
    }

    private func count(through index: String.Index) -> Int { pending[...index].unicodeScalars.count }
    private mutating func take(through index: String.Index, boundary: SpeechPhrase.Boundary) -> SpeechPhrase {
        let end = pending.index(after: index)
        let text = String(pending[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        pending = String(pending[end...])
        return SpeechPhrase(text: text, boundary: boundary)
    }
    private func sentenceEnd(at index: String.Index) -> Bool {
        var punctuation = index
        while "\"'”’)]".contains(pending[punctuation]), punctuation > pending.startIndex {
            punctuation = pending.index(before: punctuation)
        }
        let ch = pending[punctuation]
        guard ".!?".contains(ch) else { return false }
        let next = pending.index(after: index)
        if next < pending.endIndex, !pending[next].isWhitespace { return false }
        if ch == "." {
            let token = pending[..<punctuation].split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
            let abbreviations = ["mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "e.g", "i.e"]
            if abbreviations.contains(token.lowercased()) || (token.count == 1 && token.first?.isUppercase == true) { return false }
        }
        return true
    }
}
