import Foundation

/// Provider-specific response semantics are normalized here.
/// Interim hypotheses REPLACE one another; final utterance segments APPEND.
enum GeminiTranscriptUpdate { case interim(String), final(String) }

struct GeminiTranscriptAccumulator {
    private(set) var committed = ""
    private(set) var interim = ""
    private(set) var finalRevision = 0

    var displayText: String {
        [committed, interim].filter { !$0.isEmpty }.joined(separator: " ")
    }

    mutating func apply(_ event: GeminiTranscriptUpdate) {
        switch event {
        case .interim(let text):
            interim = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .final(let text):
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            // A duplicate final packet is not a second utterance.
            if !committed.isEmpty, committed == value || committed.hasSuffix(" " + value) {
                interim = ""
                return
            }
            committed = [committed, value].filter { !$0.isEmpty }.joined(separator: " ")
            interim = ""
            finalRevision += 1
        }
    }
}
