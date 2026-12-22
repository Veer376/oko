import Foundation

/// What the open microphone heard while Oko was answering.
enum TalkOver: Equatable, Sendable {
    /// A voice, whose is not known yet. Oko's own fades until it is.
    case began
    /// Someone other than Oko: the answer should give way. Repeats until it does.
    case person
    /// Nobody: a sound without words, or Oko's own voice. The answer goes on.
    case nobody
}

/// Oko's own voice, which the microphone may hear too.
struct OkosVoice: Equatable, Sendable {
    /// Everything it has been given to say in this answer.
    var text = ""
    /// How long it has been speaking; nil while it is quiet.
    var speakingFor: TimeInterval?
}

/// Decides whether someone is talking over Oko's answer, from the open microphone's 16 kHz mono PCM16.
/// Oko's voice begins to fade as soon as it hears another; the words then settle whose that was.
///
///   level (dBFS) per 20 ms window
///   listening ─ 6 of the last 10 windows about as loud as the person was ─► .began
///   from then on, whichever comes first:
///     0.3 s of quiet ─► words in all of it ─┬─ none, or only Oko's own ─► .nobody, and listening again
///                                           └─ any others ──────────────► .person
///     still talking ──► the same words, every 0.4 s. Once Oko's voice has faded and died away
///                       in the room (0.75 s), any word is .person; 2 s without one is .nobody
///
/// Someone much quieter than the person at the Mac is not talking to Oko and does not count.
///
/// Measured on 21 Dec 2026 (MacBook speakers and microphone, volume 25–75%, macOS's automatic
/// gain on), as the level six of ten windows hold: a person talking over Oko -22 dBFS; what is
/// left of Oko's voice at most -47 dBFS in 28 of 29 takes, -42 in the other. But after someone
/// else had talked in the room, echo cancellation lost its place, and Oko's next sentence came
/// back at -31 dBFS, loudest as it began. So its first words ask for a louder voice, and whatever
/// made it fade for nothing has to get louder to do so again. Neither ever asks for more than the
/// person's own loudness.
///
/// On headphones the microphone cannot hear Oko, but nothing removes typing and other noises
/// either. There, and where Oko keeps hearing itself, it speaks on until it has read words
/// that are not its own (`fadesFirst`), about 0.4 s later than it would have begun to fade.
@MainActor
final class TalkOverDetector {
    struct Timing: Equatable, Sendable {
        /// Quiet after which what was said is complete.
        var pause: TimeInterval = 0.3
        /// How often the words of someone who keeps talking are read.
        var again: TimeInterval = 0.4
        /// After this much talking without a word it is a noise.
        var wordless: TimeInterval = 2
        /// How long Oko goes on speaking, ever softer, once it has heard a voice.
        var fade: TimeInterval = SpeechFade.fall
        /// How long after Oko is silent the microphone can still hear it.
        var settle: TimeInterval = 0.25
        /// How long echo cancellation takes to find its place once Oko speaks.
        var firstWords: TimeInterval = 1.5
    }

    /// How Oko's own voice has come back to the microphone in this conversation. Each answer's
    /// detector starts from what the last one learned.
    struct Echo: Equatable, Sendable {
        /// The level a voice must reach to be louder than it; none while it has not been heard.
        var level: Float = -120
        /// How many times Oko has read its own words.
        var timesHeard = 0
        /// Fading for a voice would mean fading for itself, again and again.
        var isTooStrong: Bool { timesHeard >= 3 }
    }

    /// Loudness, timing and the number of words of what was heard; never the words.
    struct Report: Codable, Equatable, Sendable {
        /// `listened` sums up the whole time, so a voice that was missed can be explained.
        enum Finding: String, Codable, Sendable { case began, person, ownVoice, noWords, listened }
        let finding: Finding
        /// The loudest level that 6 of 10 windows held, and the level needed, in dBFS.
        let level: Float
        let needed: Float
        /// From the start of the voice, or of the listening, to this report.
        let seconds: TimeInterval
        var words = 0
    }

    /// What a voice has to reach while the person has not been heard yet.
    nonisolated static let ordinaryLevel: Float = -40
    nonisolated static let firstWordsLevel: Float = -30
    /// However loud Oko's own voice comes back, a person this loud still interrupts it.
    nonisolated static let highestLevel: Float = -26
    private static let span = 10, enough = 6
    /// Audio kept from before the first loud window: a word starts softly.
    private static let leadIn: TimeInterval = 0.15
    /// The most talking read at once: the latest 4 s.
    private static let readable: TimeInterval = 4

    private struct Talk {
        /// Where the voice, Oko's fade, the last loud window and the last reading were, in bytes
        /// heard.
        let start: Int
        let began: Int
        var lastLoud: Int
        var lastRead: Int
        var level: Float
        /// Set once a person has been heard.
        var person = false
    }

    private let timing: Timing
    private let fadesFirst: Bool
    private let oko: @MainActor () -> OkosVoice
    private let transcribe: @MainActor (Data) async -> String
    private let onEvent: @MainActor (TalkOver) -> Void
    private let onReport: @MainActor (Report) -> Void

    private(set) var echo: Echo
    /// What a voice has to reach: to be the person's rather than someone's across the room; over
    /// Oko's first words, and at most after a noise; at most over Oko's echo.
    private let voice: Float, overFirstWords: Float, overEcho: Float
    /// The level louder than the sounds without words so far, for this answer only.
    private var noise: Float = -120
    private var needed = TalkOverDetector.ordinaryLevel
    private var loudest: Float = -120
    private var levels = PCMLevels()
    private var recent = [Float]()
    /// Everything counted from the first audio, in bytes.
    private var heard = 0
    private var measured = 0
    private var audio = Data()
    private var talk: Talk?
    private var reading: Task<Void, Never>?
    private var ended = false

    init(person: PersonsVoice = .init(), fadesFirst: Bool = true, echo: Echo = .init(), timing: Timing = .init(),
         oko: @escaping @MainActor () -> OkosVoice,
         transcribe: @escaping @MainActor (Data) async -> String,
         onReport: @escaping @MainActor (Report) -> Void = { _ in },
         onEvent: @escaping @MainActor (TalkOver) -> Void) {
        voice = person.loudness == nil ? Self.ordinaryLevel : person.threshold
        overFirstWords = min(Self.firstWordsLevel, (person.loudness ?? 0) - 4)
        overEcho = min(Self.highestLevel, (person.loudness ?? 0) - 2)
        self.echo = echo
        self.echo.level = min(echo.level, overEcho)
        self.fadesFirst = fadesFirst && !echo.isTooStrong
        self.timing = timing
        self.oko = oko
        self.transcribe = transcribe
        self.onReport = onReport
        self.onEvent = onEvent
    }

    /// How long ago the voice being heard began, first sounds included; 0 while nobody talks.
    /// A recording that starts now should begin there.
    var voiceBegan: TimeInterval {
        if let talk { return Self.seconds(heard - talk.start) }
        // Too short to be sure of, but it may be the start of a word.
        guard recent.lazy.filter({ $0 >= self.needed }).count >= 2 else { return 0 }
        return Self.seconds(heard - firstLoud)
    }

    func receive(_ pcm: Data) {
        guard !ended else { return }
        heard += pcm.count
        audio.append(pcm)
        let first = fadesFirst && oko().speakingFor.map { $0 < timing.firstWords } ?? false
        needed = max(voice, echo.level, noise, first ? overFirstWords : -120)
        for level in levels.append(pcm) { measure(level) }
        // A voice is noticed within its first 0.2 s; once it is, only its last 4 s are read.
        let extra = audio.count - Self.bytes(talk == nil ? 1 : Self.readable)
        if extra > 0 { audio.removeFirst(extra) }
        guard let talk else { return }
        if talk.person { onEvent(.person) } else { read(talk) }
    }

    /// Stops deciding. A reading in progress finishes, and its words are ignored.
    func cancel() {
        guard !ended else { return }
        ended = true
        reading = nil
        guard heard > 0 else { return }
        onReport(.init(finding: .listened, level: loudest, needed: needed, seconds: Self.seconds(heard)))
    }

    // MARK: Levels

    private func measure(_ level: Float) {
        measured += PCMLevels.window * 2
        recent.append(level)
        if recent.count > Self.span { recent.removeFirst() }
        guard recent.count >= Self.enough else { return }
        let held = recent.sorted(by: >)[Self.enough - 1]
        loudest = max(loudest, held)
        if var talk {
            talk.level = max(talk.level, held)
            if level >= max(voice, echo.level) - 6 { talk.lastLoud = measured } // A voice has softer parts.
            self.talk = talk
        } else if held >= needed {
            talk = Talk(start: firstLoud, began: heard, lastLoud: measured, lastRead: heard, level: held)
            report(.began)
            if fadesFirst { onEvent(.began) }
        }
    }

    /// Where the first loud window of the last 10 began, lead-in included.
    private var firstLoud: Int {
        let index = recent.firstIndex { $0 >= needed } ?? recent.count
        return max(0, measured - (recent.count - index) * PCMLevels.window * 2 - Self.bytes(Self.leadIn))
    }

    // MARK: Words

    private func read(_ talk: Talk) {
        guard reading == nil else { return }
        let quiet = Self.seconds(measured - talk.lastLoud) >= timing.pause
        guard quiet || Self.seconds(heard - talk.lastRead) >= timing.again else { return }
        self.talk?.lastRead = heard
        let all = stretch(from: talk.start)
        // Oko is not speaking in it, so its words are nobody else's but the person's.
        let sinceQuiet = fadesFirst ? stretch(from: talk.began + Self.bytes(timing.fade + timing.settle)) : Data()
        let read = heard
        reading = Task { [weak self] in
            guard let transcribe = self?.transcribe else { return }
            var words = OwnVoice.words(await transcribe(all))
            guard let self, !ended else { return }
            var verdict = OwnVoice.verdict(heard: words, saying: oko().text, loud: talk.level >= max(voice, echo.level) + 10)
            if verdict != .person, sinceQuiet.count >= Self.bytes(0.3) {
                let since = OwnVoice.words(await transcribe(sinceQuiet))
                guard !ended else { return }
                if !since.isEmpty { words = since; verdict = .person }
            }
            reading = nil
            conclude(verdict, words: words.count, upTo: read)
        }
    }

    private func conclude(_ verdict: OwnVoice.Verdict, words: Int, upTo read: Int) {
        guard var talk else { return }
        if verdict == .person {
            talk.person = true
            self.talk = talk
            report(.person, words: words)
            onEvent(.person)
            return
        }
        // More was said while the words were read: they are not all of it.
        let over = talk.lastLoud <= read && Self.seconds(measured - talk.lastLoud) >= timing.pause
        guard over || Self.seconds(heard - talk.began) >= timing.wordless else { return }
        report(verdict == .ownVoice ? .ownVoice : .noWords, words: words)
        if verdict == .ownVoice {
            echo.level = min(overEcho, max(echo.level, talk.level + 4))
            echo.timesHeard += 1
        } else {
            noise = min(overFirstWords, max(noise, talk.level + 4))
        }
        self.talk = nil
        recent = []
        if fadesFirst { onEvent(.nobody) }
    }

    private func stretch(from start: Int) -> Data {
        let wanted = min(heard - start, Self.bytes(Self.readable))
        return wanted > 0 ? Data(audio.suffix(wanted)) : Data()
    }

    private func report(_ finding: Report.Finding, words: Int = 0) {
        guard let talk else { return }
        onReport(.init(finding: finding, level: talk.level, needed: needed, seconds: Self.seconds(heard - talk.start), words: words))
    }

    private static func bytes(_ seconds: TimeInterval) -> Int { Int((seconds * Double(PCMLevels.sampleRate)).rounded()) * 2 }
    private static func seconds(_ bytes: Int) -> TimeInterval { Double(bytes / 2) / Double(PCMLevels.sampleRate) }
}
