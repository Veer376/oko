import Foundation
struct SpeechPhrase: Equatable, Sendable {
    enum Boundary: String, Sendable { case sentence, clause, forcedContinuation = "continuation", final }
    let text: String
    let boundary: Boundary
    var naturalBoundary: Bool { boundary != .forcedContinuation }
}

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

/// Pure, bounded text planning; no model/session ownership. Reparse only the
/// accepted (at most 6,000-character) source. Withhold the unfinished token so
/// split URLs, decimal punctuation and Markdown fences cannot be spoken early.
struct ChatterboxPhrasePlanner {
    static let maximumScalars = 120
    private static let payloadScalars = maximumScalars - 1 // reserve continuation/final punctuation
    private var accepted = ""
    private var pending = ""
    private var completed = false

    mutating func update(source: String, final: Bool) -> [SpeechPhrase] {
        guard !completed else { return [] }
        let stable: String
        if final { stable = source }
        else if let boundary = source.lastIndex(where: \.isWhitespace) { stable = String(source[...boundary]) }
        else { return [] }
        var plain = ""
        for (index, part) in stable.components(separatedBy: "```").enumerated() where index.isMultiple(of: 2) {
            plain += part
        }
        let clean = SpeechTextSanitizer.format(plain.replacingOccurrences(of: "…", with: ", "), preservingLines: true)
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
        while true {
            pending = pending.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pending.isEmpty else { break }
            let scan = pending.indices.prefix { count(through: $0) <= Self.maximumScalars }
            let sentence = scan.first(where: { sentenceEnd(at: $0) })
            if let sentence,
               Self.inferenceText(.init(text: String(pending[...sentence]), boundary: .sentence)).unicodeScalars.count <= Self.maximumScalars {
                result.append(take(through: sentence, boundary: .sentence)); continue
            }
            let length = pending.unicodeScalars.count
            if final, Self.inferenceText(.init(text: pending, boundary: .final)).unicodeScalars.count <= Self.maximumScalars {
                result.append(SpeechPhrase(text: pending, boundary: .final)); pending = ""; break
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
            // Buffer textual lookahead, never a larger inference input. At
            // completion use known remaining length to avoid a one-word tail.
            guard final || length >= Self.maximumScalars * 2 else { break }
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

var result = [String: [[String: String]]]()
for file in CommandLine.arguments.dropFirst() {
    let source = try String(contentsOfFile: file, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let name = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
    let phrases = ChatterboxPhrasePlanner.split(source)
    precondition(phrases.map(\.text).joined(separator: " ") == source)
    result[name] = phrases.map { phrase in
        let text = ChatterboxPhrasePlanner.inferenceText(phrase)
        precondition(text.unicodeScalars.count <= 120)
        return ["text": phrase.text, "boundary": phrase.boundary.rawValue, "inferenceText": text]
    }
}
let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(data)
