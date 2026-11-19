/// Apple's modules send replaceable volatile text, then final segments in order.
/// On macOS 27.0.1 the short-form dictation presets (`.phrase`, `.shortDictation`)
/// deliver a single result that is never flagged final, so volatile text still
/// pending when the result stream ends completes the transcript.
public struct TranscriptAssembly: Sendable {
    private var finalized = ""
    private var volatile = ""

    public init() {}

    public mutating func add(_ text: String, isFinal: Bool) {
        if isFinal {
            finalized = Self.join(finalized, text)
            volatile = ""
        } else {
            volatile = text
        }
    }

    public var text: String { Self.join(finalized, volatile) }

    static func join(_ head: String, _ tail: String) -> String {
        guard let last = head.last, let first = tail.first else { return head + tail }
        return last.isWhitespace || first.isWhitespace ? head + tail : head + " " + tail
    }
}
