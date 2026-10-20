import Foundation

/// Only provisional text is heuristically combined. Full-utterance finalization
/// replaces it verbatim; no stitched preview is considered authoritative.
struct TranscriptAssembler {
    private(set) var previewText = ""
    private(set) var finalText: String?
    private(set) var revision = 0

    mutating func acceptPreview(_ text: String) {
        guard finalText == nil else { return }
        let incoming = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !incoming.isEmpty else { return }
        guard !previewText.isEmpty else {
            previewText = incoming
            revision += 1
            return
        }
        let oldWords = previewText.split(separator: " ").map(String.init)
        let newWords = incoming.split(separator: " ").map(String.init)
        let maxOverlap = min(oldWords.count, newWords.count, 16)
        var matched = 0
        if maxOverlap > 0 {
            for count in stride(from: maxOverlap, through: 1, by: -1) {
                if zip(oldWords.suffix(count), newWords.prefix(count)).allSatisfy({
                    Self.normalize($0.0) == Self.normalize($0.1)
                }) {
                    matched = count
                    break
                }
            }
        }
        // Don't append a duplicate snapshot or a subset of the existing tail.
        if matched == newWords.count { return }
        let remainder = newWords.dropFirst(matched).joined(separator: " ")
        previewText += " " + remainder
        revision += 1
    }

    mutating func acceptFinal(_ text: String) {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        finalText = normalized
        previewText = normalized
        revision += 1
    }

    private static func normalize(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
}

/// Rate budget policy stays outside networking so it can be tested with fake time.
struct PreviewPolicy {
    static let interval: TimeInterval = 4
    static let window: TimeInterval = 4.8
    static let minimumClip: TimeInterval = 1.2
    static let maximumDuration: TimeInterval = 120
    private(set) var lastSentAt: TimeInterval = 0
    private(set) var blockedUntil: TimeInterval = 0

    mutating func canSend(at duration: TimeInterval, isBusy: Bool) -> Bool {
        guard !isBusy, duration >= Self.minimumClip,
              duration >= lastSentAt + Self.interval,
              duration >= blockedUntil else { return false }
        lastSentAt = duration
        return true
    }

    mutating func backOff(from duration: TimeInterval, retryAfter: TimeInterval?) {
        blockedUntil = duration + max(12, retryAfter ?? 30)
    }

    mutating func disable() {
        blockedUntil = .infinity
    }
}
