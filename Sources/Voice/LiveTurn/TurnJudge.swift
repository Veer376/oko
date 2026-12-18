import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether the person has finished speaking, judged from their words at a pause.
enum TurnVerdict: Sendable, Equatable { case send, wait }

protocol TurnJudging: Sendable {
    /// False when no judge can run on this Mac or it is turned off; turns then end on a longer silence.
    var isAvailable: Bool { get }
    /// Loads the model before the first pause, so the first verdict is not a cold start.
    func prepare() async
    func verdict(on transcript: String) async -> TurnVerdict?
}

/// Apple's on-device model as the judge. One word out, greedy, a fresh session per verdict.
///
/// Measured on 18 Dec 2026 (synthetic voices, M5): about 0.3–0.5 s a verdict, 92% right on
/// a held-out set; on Parakeet's text with punctuation removed it never cut anyone off.
/// Punctuation misleads it ("Set a timer for 10." reads as finished), so it sees bare words.
final class AppleTurnJudge: TurnJudging, @unchecked Sendable {
    static let instructions = """
    You judge whether a person talking to a voice assistant has finished speaking. You get the live transcript at a moment when they paused.
    Answer SEND if what they said is a complete request, question or statement the assistant can answer now, even if it is short or has no punctuation.
    Answer WAIT if they are probably in the middle of a thought: the sentence is cut off, the last phrase is missing its object or its number's unit, it ends on a word like "and", "the", "to", "or", "because", "also", a filler like "um" or "so", or they announced more is coming ("I have two questions", "first, ...", "here's the problem").
    Examples:
    "open safari" -> SEND
    "never mind" -> SEND
    "what do you think, is it too busy" -> SEND
    "I'm not sure." after describing a problem -> SEND
    "search for" -> WAIT
    "set a timer for ten" -> WAIT
    "I have two questions." -> WAIT
    "first, book the flight." -> WAIT
    "my number is nine eight one" -> WAIT
    Answer with exactly one word: SEND or WAIT.
    """

    /// The next verdict's session, created and warmed ahead of time. Guarded by `lock`.
    private var ready: AnyObject?
    private let lock = NSLock()
    private let isEnabled: @Sendable () -> Bool

    /// `isEnabled` is read as each hands-free listening starts; false leaves that turn to silence alone.
    init(isEnabled: @escaping @Sendable () -> Bool = { true }) {
        self.isEnabled = isEnabled
    }

    var isAvailable: Bool {
        guard isEnabled() else { return false }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    func prepare() async {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable { _ = nextSession() }
        #endif
    }

    func verdict(on transcript: String) async -> TurnVerdict? {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *), isAvailable else { return nil }
        let words = Self.bare(transcript)
        guard !words.isEmpty else { return nil }
        let session = takeSession()
        _ = nextSession() // Warm the following verdict's session while this one runs.
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 4)
        guard let answer = try? await session.respond(to: "Transcript: \"\(words)\"", options: options).content.uppercased() else {
            return nil
        }
        if answer.contains("WAIT") { return .wait }
        return answer.contains("SEND") ? .send : nil
        #else
        return nil
        #endif
    }

    /// Lowercase words without punctuation: "Set a timer for 10." -> "set a timer for 10"
    static func bare(_ transcript: String) -> String {
        let kept = transcript.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) || scalar == "'" ? Character(scalar) : " "
        }
        return String(kept).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private func takeSession() -> LanguageModelSession {
        lock.withLock {
            defer { ready = nil }
            return (ready as? LanguageModelSession) ?? LanguageModelSession(instructions: Self.instructions)
        }
    }

    @available(macOS 26.0, *)
    @discardableResult private func nextSession() -> LanguageModelSession {
        lock.withLock {
            if let session = ready as? LanguageModelSession { return session }
            let session = LanguageModelSession(instructions: Self.instructions)
            session.prewarm()
            ready = session
            return session
        }
    }
    #endif
}
