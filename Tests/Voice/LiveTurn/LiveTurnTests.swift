import Foundation
import XCTest
@testable import Oko

@MainActor
final class LiveTurnTests: XCTestCase {
    // MARK: Speech activity

    func testSpeechIsLoudnessAboveTheRoomAndAClickIsNot() {
        var activity = SpeechActivity()
        activity.append(Self.audio(.quiet, seconds: 0.5))
        activity.append(Self.audio(.loud, seconds: 0.02)) // one 20 ms click
        activity.append(Self.audio(.quiet, seconds: 0.3))
        XCTAssertNil(activity.lastSpeech)
        activity.append(Self.audio(.loud, seconds: 0.6))
        activity.append(Self.audio(.quiet, seconds: 0.4))
        XCTAssertEqual(activity.heard, 1.82, accuracy: 0.001)
        XCTAssertEqual(activity.speech, 0.6, accuracy: 0.001)
        XCTAssertEqual(activity.silence ?? -1, 0.4, accuracy: 0.001)
    }

    func testOddSizedChunksAreMeasuredAcrossTheirBoundaries() {
        var whole = SpeechActivity(), pieces = SpeechActivity()
        let audio = Self.audio(.quiet, seconds: 0.3) + Self.audio(.loud, seconds: 0.5) + Self.audio(.quiet, seconds: 0.3)
        whole.append(audio)
        for start in stride(from: 0, to: audio.count, by: 1_002) { pieces.append(audio[start..<min(start + 1_002, audio.count)]) }
        XCTAssertEqual(whole.speech, pieces.speech, accuracy: 0.001)
        XCTAssertEqual(whole.lastSpeech ?? -1, pieces.lastSpeech ?? -2, accuracy: 0.001)
    }

    // MARK: Talking over Oko

    func testWhatIsLeftOfOkosVoiceIsNotAPersonTalking() {
        var onset = SpeechOnset()
        // Steady leftover below the level of a voice, then loud blips of two windows each.
        XCTAssertFalse(onset.append(Self.audio(.leftover, seconds: 2)))
        for _ in 0..<10 {
            XCTAssertFalse(onset.append(Self.audio(.loud, seconds: 0.04) + Self.audio(.leftover, seconds: 0.3)))
        }
    }

    func testAPersonTalkingIsHeardWithinAThirdOfASecond() {
        var onset = SpeechOnset()
        XCTAssertFalse(onset.append(Self.audio(.leftover, seconds: 1)))
        XCTAssertFalse(onset.append(Self.audio(.loud, seconds: 0.14)))
        XCTAssertTrue(onset.append(Self.audio(.loud, seconds: 0.02)), "0.16 s of voice within 0.3 s is talking")
        _ = onset.append(Self.audio(.quiet, seconds: 0.3))
        XCTAssertFalse(onset.append(Self.audio(.quiet, seconds: 0.2)), "It ends once the voice has")
    }

    // MARK: Detector

    func testAFinishedRequestIsSentAtTheFirstPause() async {
        let judge = TurnJudgeFixture(verdicts: [.send])
        var ends: [LiveTurnEnd] = [], asked = 0
        let detector = LiveTurnDetector(judge: judge, transcribe: { asked += 1; return "Open Safari." }) { ends.append($0) }
        detector.receive(Self.audio(.quiet, seconds: 0.2) + Self.audio(.loud, seconds: 0.8))
        for _ in 0..<3 { detector.receive(Self.audio(.quiet, seconds: 0.1)) }
        await wait { !ends.isEmpty }
        XCTAssertEqual(ends.first?.reason, .judged)
        XCTAssertEqual(ends.first?.afterSpeech ?? 0, 0.3, accuracy: 0.001)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(judge.heard, ["Open Safari."])
    }

    func testAWaitKeepsListeningUntilTheTwoSecondFallback() async {
        let judge = TurnJudgeFixture(verdicts: [.wait])
        var ends: [LiveTurnEnd] = []
        let detector = LiveTurnDetector(judge: judge, transcribe: { "set a timer for" }) { ends.append($0) }
        detector.receive(Self.audio(.loud, seconds: 0.8))
        detector.receive(Self.audio(.quiet, seconds: 0.4))
        await wait { judge.heard.count == 1 }
        XCTAssertTrue(ends.isEmpty)
        for _ in 0..<16 { detector.receive(Self.audio(.quiet, seconds: 0.1)) }
        XCTAssertEqual(ends, [.init(reason: .silence, afterSpeech: 2.0)])
        XCTAssertEqual(judge.heard.count, 1, "One pause is judged once")
    }

    func testAVerdictThatReturnsAfterNewSpeechIsIgnored() async {
        let judge = TurnJudgeFixture(verdicts: [.send, .send], delay: .milliseconds(150))
        var ends: [LiveTurnEnd] = []
        let detector = LiveTurnDetector(judge: judge, transcribe: { "I have two questions" }) { ends.append($0) }
        detector.receive(Self.audio(.loud, seconds: 0.8) + Self.audio(.quiet, seconds: 0.3))
        await wait { judge.started == 1 }
        detector.receive(Self.audio(.loud, seconds: 0.5)) // They go on while the judge thinks.
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(ends.isEmpty, "The first SEND judged words that were no longer the end")
        detector.receive(Self.audio(.quiet, seconds: 0.3))
        await wait { !ends.isEmpty }
        XCTAssertEqual(ends.first?.reason, .judged)
        XCTAssertEqual(judge.started, 2)
    }

    func testWithoutAJudgeALongerSilenceEndsTheTurn() {
        let judge = TurnJudgeFixture(verdicts: [], available: false)
        var ends: [LiveTurnEnd] = []
        let detector = LiveTurnDetector(judge: judge, transcribe: { XCTFail("No transcript is needed"); return "" }) { ends.append($0) }
        detector.receive(Self.audio(.loud, seconds: 0.8))
        detector.receive(Self.audio(.quiet, seconds: 1.0))
        XCTAssertTrue(ends.isEmpty)
        detector.receive(Self.audio(.quiet, seconds: 0.2))
        XCTAssertEqual(ends, [.init(reason: .silence, afterSpeech: 1.2)])
        XCTAssertTrue(judge.heard.isEmpty)
    }

    func testNothingSaidEndsWithoutARequestAndCancelStopsDeciding() {
        var ends: [LiveTurnEnd] = []
        let detector = LiveTurnDetector(judge: TurnJudgeFixture(verdicts: []), transcribe: { "" }) { ends.append($0) }
        detector.receive(Self.audio(.quiet, seconds: 7.9))
        XCTAssertTrue(ends.isEmpty)
        detector.receive(Self.audio(.quiet, seconds: 0.1))
        XCTAssertEqual(ends.map(\.reason), [.nothingSaid])

        var later: [LiveTurnEnd] = []
        let cancelled = LiveTurnDetector(judge: TurnJudgeFixture(verdicts: []), transcribe: { "" }) { later.append($0) }
        cancelled.cancel()
        cancelled.receive(Self.audio(.quiet, seconds: 9))
        XCTAssertTrue(later.isEmpty)
    }

    func testTheJudgeSeesBareLowercaseWords() {
        XCTAssertEqual(AppleTurnJudge.bare("Set a timer for 10."), "set a timer for 10")
        XCTAssertEqual(AppleTurnJudge.bare("  What's next?\n"), "what's next")
        XCTAssertEqual(AppleTurnJudge.bare("…"), "")
    }

    // MARK: Double tap

    func testASecondPressSoonAfterATapIsADoubleTap() {
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        var latch = ModifierHotkeyLatch()
        func tap(at start: TimeInterval) -> Bool {
            XCTAssertEqual(latch.sample(flags: pair, at: start), .none)
            XCTAssertEqual(latch.sample(flags: pair, at: start + 0.05), .down)
            let follows = latch.pressFollowsTap
            XCTAssertEqual(latch.sample(flags: 0, at: start + 0.1), .up(.tap))
            return follows
        }
        _ = latch.sample(flags: 0, at: 0)
        XCTAssertFalse(tap(at: 1.0))
        XCTAssertTrue(tap(at: 1.4), "Pressed 0.3 s after the first tap's release")
        XCTAssertFalse(tap(at: 1.8), "A double tap does not start a third")
        XCTAssertFalse(tap(at: 2.5), "Pressed 0.6 s after the release is a new tap")

        // A hold followed by a quick tap is not a double tap.
        XCTAssertEqual(latch.sample(flags: pair, at: 4.0), .none)
        XCTAssertEqual(latch.sample(flags: pair, at: 4.05), .down)
        XCTAssertEqual(latch.sample(flags: 0, at: 5.0), .up(.hold))
        XCTAssertFalse(tap(at: 5.2))
    }

    func testOkosOwnWordsHeardOverItsAnswerAreNotAPersonTalking() {
        // Heard over Oko's answers on MacBook speakers, 18 Dec 2026.
        XCTAssertEqual(OwnVoice.verdict(heard: "Hey then", saying: "Hey there! What can I help you with? "), .ownVoice)
        let capabilities = "I can do a lot. I can explain what's on your screen, point at things, and walk you through tasks step by step. "
        XCTAssertEqual(OwnVoice.verdict(heard: "I can explain", saying: capabilities), .ownVoice)
        XCTAssertEqual(OwnVoice.verdict(heard: "I can explain whats on you screen", saying: capabilities), .ownVoice,
                       "A misheard sound or two is still Oko")
        XCTAssertEqual(OwnVoice.verdict(heard: "What you can do?", saying: "Hey! I'm here whenever you're ready. Just tell me what you'd like to do, or ask about something on your screen. "),
                       .person)
        XCTAssertEqual(OwnVoice.verdict(heard: "wait, stop for a second", saying: capabilities), .person)
        XCTAssertEqual(OwnVoice.verdict(heard: "explain what can you do", saying: capabilities), .person,
                       "A person's words after a scrap of Oko's are a person")
        XCTAssertEqual(OwnVoice.verdict(heard: "what about tomorrow", saying: ""), .person)
    }

    func testOneWordOverTheAnswerIsTooLittleToTell() {
        XCTAssertEqual(OwnVoice.verdict(heard: "stop", saying: "Walk you through it step by step. "), .unclear)
        XCTAssertEqual(OwnVoice.verdict(heard: "Hey", saying: "Hey there! "), .unclear)
        XCTAssertEqual(OwnVoice.verdict(heard: "", saying: "Hey there! "), .unclear)
    }

    func testATurnedOffAppleJudgeIsNotAvailableSoTurnsEndOnSilence() {
        let on = TurnSwitch(value: true)
        let judge = AppleTurnJudge(isEnabled: { on.value })
        on.value = false
        XCTAssertFalse(judge.isAvailable, "Read when each listening starts, so turning it off takes effect on the next turn")
    }

    // MARK: Fixtures

    private final class TurnSwitch: @unchecked Sendable {
        var value: Bool
        init(value: Bool) { self.value = value }
    }

    private static func audio(_ loudness: LiveTurnAudio.Loudness, seconds: Double) -> Data {
        LiveTurnAudio.pcm(loudness, seconds: seconds)
    }

    private func wait(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition never became true", file: file, line: line)
    }
}

/// Answers verdicts in order; records what it was asked.
final class TurnJudgeFixture: TurnJudging, @unchecked Sendable {
    private let lock = NSLock()
    private var verdicts: [TurnVerdict]
    private var asked: [String] = []
    private var begun = 0
    let isAvailable: Bool
    let delay: Duration

    init(verdicts: [TurnVerdict], available: Bool = true, delay: Duration = .zero) {
        self.verdicts = verdicts
        isAvailable = available
        self.delay = delay
    }

    var heard: [String] { lock.withLock { asked } }
    var started: Int { lock.withLock { begun } }

    func prepare() async {}

    func verdict(on transcript: String) async -> TurnVerdict? {
        lock.withLock { begun += 1 }
        if delay > .zero { try? await Task.sleep(for: delay) }
        return lock.withLock {
            asked.append(transcript)
            return verdicts.isEmpty ? nil : verdicts.removeFirst()
        }
    }
}

/// 16 kHz PCM16 for hands-free tests: quiet is faint noise, loud is a 220 Hz tone well above it.
enum LiveTurnAudio {
    /// `leftover` is about -50 dBFS: what echo cancellation leaves of Oko's own voice.
    enum Loudness { case quiet, leftover, loud }

    static func pcm(_ loudness: Loudness, seconds: Double) -> Data {
        let count = Int((seconds * 16_000).rounded())
        var samples = [Int16](repeating: 0, count: count)
        for index in 0..<count {
            samples[index] = switch loudness {
            case .loud: Int16(8_000 * sin(Double(index) * 2 * .pi * 220 / 16_000))
            case .leftover: Int16(150 * sin(Double(index) * 2 * .pi * 220 / 16_000))
            case .quiet: Int16(index % 7 - 3)
            }
        }
        return samples.withUnsafeBytes { Data($0) }
    }
}
