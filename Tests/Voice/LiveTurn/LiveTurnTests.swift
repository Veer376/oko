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
        XCTAssertNil(activity.began)
        XCTAssertNil(activity.person)
        activity.append(Self.audio(.loud, seconds: 0.6))
        XCTAssertEqual(activity.pauses, [], "They are talking")
        activity.append(Self.audio(.quiet, seconds: 0.4))
        XCTAssertEqual(activity.heard, 1.82, accuracy: 0.001)
        XCTAssertEqual(activity.began ?? -1, 0.82, accuracy: 0.081)
        XCTAssertEqual(activity.person ?? 0, -15, accuracy: 1)
        XCTAssertEqual(activity.pauses.first?.end ?? -1, 1.42, accuracy: 0.001)
        XCTAssertEqual(activity.pauses.first?.quiet ?? -1, 0.4, accuracy: 0.001)
        XCTAssertEqual(activity.pauses.first?.enough, 0, "A quiet room adds nothing to the wait")
    }

    func testOddSizedChunksAreMeasuredAcrossTheirBoundaries() {
        var whole = SpeechActivity(), pieces = SpeechActivity()
        let audio = Self.audio(.quiet, seconds: 0.3) + Self.audio(.loud, seconds: 0.5) + Self.audio(.quiet, seconds: 0.3)
        whole.append(audio)
        for start in stride(from: 0, to: audio.count, by: 1_002) { pieces.append(audio[start..<min(start + 1_002, audio.count)]) }
        XCTAssertEqual(whole.began, pieces.began)
        XCTAssertEqual(whole.pauses, pieces.pauses)
        XCTAssertFalse(whole.pauses.isEmpty)
    }

    func testOneShoutIsNotHowLoudThePersonIs() {
        var activity = SpeechActivity()
        activity.append(levels: Array(repeating: -10, count: 15) + Array(repeating: -26, count: 100))
        XCTAssertEqual(activity.person ?? 0, -26, accuracy: 0.1)
    }

    // MARK: A room with other people in it

    func testOthersInTheRoomDoNotKeepTheTurnOpen() async {
        // The nearer the others come to the person's own loudness, the longer the pause has to last.
        for (others, words, wait) in [
            (Float(-48), "Play a song.", 0.9), (-44, "Play a song.", 1.0), (-40, "Play a song.", 1.5),
            (-36, "Play a song.", 2.2), (-33, "Play a song.", 3.5), (-31, "Play a song.", 6),
            (-48, "Play a song by the", 2.0), (-40, "Play a song by the", 3.5), // They may only have got softer.
        ] {
            let turn = Turn(words: [words])
            turn.hear(talk: -26, 1.52)
            for _ in 0..<90 where turn.ends.isEmpty { turn.hear(talk: others, 0.08); await turn.settle() }
            XCTAssertEqual(turn.ends.map(\.reason), [.silence], "Others at \(others) dBFS")
            XCTAssertEqual(turn.ends.first?.afterSpeech ?? 0, wait, accuracy: 0.11, "Others at \(others) dBFS")
            XCTAssertEqual(turn.ends.first?.words?.lowerBound, 0)
            XCTAssertEqual(turn.ends.first?.words?.upperBound ?? 0, 1.88, accuracy: 0.07, "Only the person's words are the request")
            XCTAssertEqual(turn.ends.first?.person ?? 0, -26, accuracy: 0.1)
        }
    }

    func testWhoeverIsMuchQuieterThanThePersonIsNotTalkingToOko() async {
        let turn = Turn(person: -26, words: ["What's next?"])
        turn.hear(talk: -38, 20)
        await turn.settle()
        XCTAssertEqual(turn.readings, 0, "Nobody reads what others say")
        turn.hear(talk: -26, 1)
        for _ in 0..<30 where turn.ends.isEmpty { turn.hear(talk: -38, 0.08); await turn.settle() }
        XCTAssertEqual(turn.ends.map(\.reason), [.silence])
        XCTAssertEqual(turn.ends.first?.words?.lowerBound ?? 0, 17, accuracy: 0.1, "From 3 s before they began")
        XCTAssertEqual(turn.ends.first?.words?.upperBound ?? 0, 21.4, accuracy: 0.1)

        let nobody = Turn(person: -26, words: [])
        nobody.hear(talk: -38, 60)
        XCTAssertEqual(nobody.ends.map(\.reason), [.nothingSaid], "Others talking for a minute do not keep the microphone open")
    }

    func testOthersAreNotAnsweredWhenNobodyAtTheMacSpeaks() async {
        XCTAssertEqual(MicrophoneScale.faintestVoice(on: .builtIn), -45)
        XCTAssertEqual(MicrophoneScale.faintestVoice(on: .bluetooth), SpeechActivity.quietest, "Its loudness says little")
        let silent = Turn(faintest: -45, words: ["Someone else's words."])
        for _ in 0..<5 { silent.hear(talk: -48, 5); silent.hear(.quiet, 1); await silent.settle() }
        XCTAssertEqual([silent.readings, silent.ends.count], [0, 0])
        silent.hear(talk: -40, 1)
        silent.hear(.quiet, 0.32); await silent.settle(); silent.hear(.quiet, 1)
        XCTAssertEqual(silent.ends.map(\.reason), [.silence], "A soft voice near the Mac is the person's")

        let faint = Turn(words: ["What's next?"])
        faint.hear(talk: -50, 1)
        faint.hear(.quiet, 0.32); await faint.settle(); faint.hear(.quiet, 1)
        XCTAssertEqual(faint.ends.map(\.reason), [.silence], "Some microphones deliver a near voice this faintly")
    }

    func testAPersonMaySpeakSofterThanLastTimeAndALoudVoiceAlwaysCounts() async {
        for (last, now) in [(Float(-26), Float(-33)), (-10, -33), (-50, -54), (-70, -50)] {
            let turn = Turn(person: last, words: ["What's next?"])
            turn.hear(talk: now, 1)
            turn.hear(.quiet, 0.32)
            await turn.settle()
            turn.hear(.quiet, 1)
            XCTAssertEqual(turn.ends.map(\.reason), [.silence], "\(last), then \(now) dBFS")
        }
    }

    func testOneLoudWordDoesNotMakeThePersonsOrdinaryVoiceTooSoft() {
        // A real conversation, in which the last turn was one loud word.
        let turns: [Float] = [-43.5, -36.5, -38.1, -36.2, -34.8, -35.8, -38.1, -40.1, -38.1, -32.9, -34.8, -36.1, -36.0, -34.1, -41.0, -15.1]
        var person = PersonsVoice(faintest: -45)
        XCTAssertNil(person.loudness)
        for turn in turns { person.spoke(turn) }
        XCTAssertEqual(person.loudness, -36.1)
        XCTAssertEqual(person.threshold, -44.1, accuracy: 0.01)
        person.spoke(nil)
        XCTAssertEqual(person.loudness, -36.1, "A turn in which nobody spoke says nothing")

        var early = PersonsVoice(turns: [-43.5], faintest: -45)
        early.spoke(-15.1)
        XCTAssertEqual(early.loudness, -43.5, "Of two, the softer one")
    }

    func testTheUsualLoudnessFollowsThePersonAndTheirMicrophone() {
        var person = PersonsVoice(turns: Array(repeating: -36, count: 10), faintest: -45)
        for _ in 0..<5 { person.spoke(-28) }
        XCTAssertEqual(person.loudness, -36)
        person.spoke(-28)
        XCTAssertEqual(person.loudness, -28, "Most of the last ten turns were this loud")
        person.faintest = -45
        XCTAssertEqual(person.loudness, -28)
        person.faintest = SpeechActivity.quietest
        XCTAssertNil(person.loudness, "Another kind of microphone hears them at another level")
    }

    func testSomeoneWhoMovedAwayFromTheMacIsHeardAfterAFewSeconds() async {
        let turn = Turn(person: -26, faintest: -45, words: ["What's next?"])
        turn.hear(.quiet, 1); turn.hear(talk: -40, 1); turn.hear(.quiet, 2.9)
        await turn.settle()
        XCTAssertEqual(turn.readings, 0, "Much softer than usual: it may be someone else")
        turn.hear(.quiet, 0.2)
        await turn.settle()
        turn.hear(.quiet, 0.1)
        XCTAssertEqual(turn.ends.map(\.reason), [.silence], "Nobody else spoke, so it was the person, and nothing they said is lost")
        XCTAssertEqual(turn.ends.first?.words?.upperBound ?? 0, 2.4, accuracy: 0.1)

        let others = Turn(person: -26, faintest: -45, words: ["Someone else's words."])
        others.hear(talk: -48, 20)
        await others.settle()
        XCTAssertEqual(others.readings, 0, "Across the room is still too far")
    }

    func testALongRequestIsNotCutShortWhereOthersFillItsPauses() async {
        let turn = Turn(words: Array(repeating: "and then", count: 80))
        for _ in 0..<30 { turn.hear(talk: -26, 1.6); turn.hear(talk: -36, 0.4); await turn.settle() }
        XCTAssertTrue(turn.ends.isEmpty, "A minute of talking, with breaths but no quiet")
        for _ in 0..<60 where turn.ends.isEmpty { turn.hear(talk: -36, 0.08); await turn.settle() }
        XCTAssertEqual(turn.ends.map(\.reason), [.silence])
        XCTAssertEqual(turn.ends.first?.words?.upperBound ?? 0, 60, accuracy: 0.2)
    }

    func testSoundThatNeverPausesIsSentRatherThanKeptWaiting() async {
        let turn = Turn(words: [])
        turn.hear(talk: -30, 19.9)
        XCTAssertTrue(turn.ends.isEmpty)
        turn.hear(talk: -30, 0.2)
        XCTAssertEqual(turn.ends.map(\.reason), [.endless])
        XCTAssertEqual(turn.ends.first?.words?.lowerBound, 0)
        XCTAssertEqual(turn.ends.first?.words?.upperBound ?? 0, 20, accuracy: 0.1, "All of it: nobody knows where the request is")

        let long = Turn(words: Array(repeating: "and then", count: 80))
        for _ in 0..<59 { long.hear(talk: -30, 1.6); long.hear(.quiet, 0.4); await long.settle() }
        XCTAssertTrue(long.ends.isEmpty, "Someone may talk for a long time")
        for _ in 0..<2 where long.ends.isEmpty { long.hear(talk: -30, 1.6); long.hear(.quiet, 0.4); await long.settle() }
        XCTAssertEqual(long.ends.map(\.reason), [.endless], "Two minutes is the longest turn")
    }

    func testAReadingThatNeverComesBackDoesNotHoldTheTurn() async {
        let turn = Turn(words: nil, stuck: true)
        turn.hear(.loud, 1)
        turn.hear(.quiet, 0.32)
        await turn.settle()
        turn.hear(.quiet, 2.9)
        XCTAssertTrue(turn.ends.isEmpty)
        turn.hear(.quiet, 0.2)
        XCTAssertEqual(turn.ends.map(\.reason), [.silence])
    }

    // MARK: Talking over Oko

    func testSomeoneAcrossTheRoomDoesNotInterruptButThePersonDoes() async {
        let listener = TalkOverListener(person: -26, words: ["Stop."])
        listener.hear(talk: -38, 20)
        await listener.settle()
        XCTAssertEqual(listener.events, [], "Much quieter than the person was")
        listener.hear(talk: -30, 0.6)
        XCTAssertEqual(listener.events.first, .began, "A little softer than before is still them")
    }

    func testWhatIsLeftOfOkosVoiceIsNotAVoice() {
        let listener = TalkOverListener()
        // Steady leftover below the level of a voice, then loud blips of two windows each.
        listener.hear(.leftover, 2)
        for _ in 0..<10 { listener.hear(.loud, 0.04); listener.hear(.leftover, 0.3) }
        XCTAssertEqual(listener.events, [])
        XCTAssertEqual(listener.detector.voiceBegan, 0, "Nobody's words would open a recording now")
    }

    func testASoftSpokenPersonGetsThroughOkosFirstWordsAndItsEcho() {
        let echo = TalkOverDetector.Echo(level: -26, timesHeard: 1)
        for listener in [TalkOverListener(person: -36), TalkOverListener(person: -36, echo: echo)] {
            listener.speakingFor = 0.5
            listener.hear(talk: -44, 1)
            XCTAssertEqual(listener.events, [])
            listener.hear(talk: -36, 0.3)
            XCTAssertEqual(listener.events, [.began])
        }
    }

    func testAPersonIsHeardAtOnceAndRecognisedByTheirWords() async {
        let listener = TalkOverListener(words: ["wait, what about"], saying: "I can point at things and walk you through tasks. ")
        listener.hear(.leftover, 1)
        listener.hear(.loud, 0.12)
        XCTAssertEqual(listener.events, [.began], "0.12 s of voice, and Oko's own begins to fade")
        XCTAssertEqual(listener.detector.voiceBegan, 0.27, accuracy: 0.001, "0.15 s before the first loud sound belongs to the words")
        listener.hear(.loud, 0.4)
        await wait { listener.events.count == 2 }
        XCTAssertEqual(listener.events, [.began, .person])
        XCTAssertEqual(listener.read, [0.67], "All of it is read, lead-in included")
        listener.hear(.loud, 0.04)
        XCTAssertEqual(listener.events, [.began, .person, .person], "It repeats until the answer gives way")
        listener.detector.cancel()
        listener.hear(.loud, 0.4)
        XCTAssertEqual(listener.events.count, 3)
        XCTAssertEqual(listener.reports.map(\.finding), [.began, .person, .listened])
        XCTAssertEqual(listener.reports[1].words, 3)
    }

    func testOneShortWordIsReadAsSoonAsItIsOver() async {
        let listener = TalkOverListener(words: ["Stop."], saying: "I can walk you through it step by step. ")
        listener.hear(.leftover, 0.5)
        listener.hear(.loud, 0.3)
        listener.hear(.quiet, 0.28)
        XCTAssertEqual(listener.events, [.began])
        listener.hear(.quiet, 0.04)
        await wait { listener.events.count == 2 }
        XCTAssertEqual(listener.events, [.began, .person])
    }

    func testANoiseMakesOkoFadeOnlyForAMoment() async {
        let listener = TalkOverListener(words: [""], saying: "Sure. ")
        listener.hear(.echo, 0.2)
        listener.hear(.quiet, 0.32)
        await wait { listener.events.count == 2 }
        XCTAssertEqual(listener.events, [.began, .nobody])
        XCTAssertEqual(listener.detector.echo, .init(), "A noise says nothing about Oko's own voice")
        listener.hear(.echo, 1)
        XCTAssertEqual(listener.events, [.began, .nobody], "The same sound does not make this answer fade again")
        listener.hear(.loud, 0.2)
        XCTAssertEqual(listener.events, [.began, .nobody, .began], "A voice still does")
    }

    func testOkoHearingItselfAsksForALouderVoiceForTheRestOfTheConversation() async {
        let listener = TalkOverListener(words: ["quick brief"], saying: "Here's a quick brief. ")
        listener.hear(.echo, 0.3)
        listener.hear(.quiet, 0.32)
        await wait { listener.events.count == 2 }
        XCTAssertEqual(listener.events, [.began, .nobody])
        listener.hear(.echo, 1)
        XCTAssertEqual(listener.events, [.began, .nobody], "Its own voice, as loud as before, no longer makes it fade")
        let next = TalkOverListener(echo: listener.detector.echo)
        next.hear(.echo, 1)
        XCTAssertEqual(next.events, [], "nor in the next answer")
        next.hear(.loud, 0.2)
        XCTAssertEqual(next.events, [.began])
    }

    func testOkosFirstWordsAskForALouderVoiceWhileEchoCancellationFindsItsPlace() {
        let listener = TalkOverListener(saying: "Good to know. How did I do? ")
        listener.speakingFor = 0.1
        listener.hear(.echo, 1)
        XCTAssertEqual(listener.events, [])
        listener.speakingFor = 2
        listener.hear(.echo, 0.2)
        XCTAssertEqual(listener.events, [.began], "Later the same level is a voice")
        let other = TalkOverListener(saying: "Good to know. ")
        other.speakingFor = 0.1
        other.hear(.loud, 0.2)
        XCTAssertEqual(other.events, [.began], "A person can still cut in on the first words")
    }

    func testWhereOkoKeepsFadingForItselfItSpeaksOnUntilItHasReadAPersonsWords() async {
        let listener = TalkOverListener(words: ["quick brief", "stop please"], saying: "Here's a quick brief. ", echo: .init(timesHeard: 3))
        listener.hear(.echo, 0.3)
        listener.hear(.quiet, 0.32)
        await listener.settle()
        XCTAssertEqual(listener.events, [], "It neither fades for its own voice nor stops")
        XCTAssertEqual(listener.reports.map(\.finding), [.began, .ownVoice])
        listener.hear(.loud, 0.5)
        listener.hear(.quiet, 0.32)
        await listener.settle()
        XCTAssertEqual(listener.events.first, .person)
    }

    func testOnHeadphonesOkoSpeaksOnThroughNoisesAndStopsForWords() async {
        let listener = TalkOverListener(words: ["", "what about tomorrow"], saying: "Sure. ", fadesFirst: false)
        listener.speakingFor = 0.1 // There is no echo to outdo, not even in its first words.
        listener.hear(.echo, 0.3)
        listener.hear(.quiet, 0.32)
        await listener.settle()
        XCTAssertEqual(listener.events, [])
        listener.hear(.loud, 0.6)
        await listener.settle()
        XCTAssertEqual(listener.events, [.person])
        XCTAssertEqual(listener.detector.voiceBegan, 0.75, accuracy: 0.001, "Nothing said before that is lost")
    }

    func testOkosWordsWhileItsVoiceFadesAreNotAPersonsButThoseAfterItAre() async {
        let listener = TalkOverListener(words: Array(repeating: "quick brief", count: 4), saying: "Here's a quick brief. ")
        listener.hear(.loud, 0.12)
        for _ in 0..<2 {
            listener.hear(.loud, 0.4)
            await listener.settle()
            XCTAssertEqual(listener.events, [.began], "So far it could still be Oko, ever softer")
        }
        XCTAssertEqual(listener.read.count, 2, "All of it, twice; none of it can be told from Oko's by when it was said")
        listener.hear(.loud, 0.4)
        await listener.settle()
        XCTAssertEqual(listener.events, [.began, .person])
        XCTAssertEqual(listener.read.count, 4)
        XCTAssertEqual(listener.read.last ?? 0, 1.2 - SpeechFade.fall - 0.25, accuracy: 0.001,
                       "Only what was heard from 0.25 s after Oko's voice was gone")
    }

    func testAPersonsWordsCountAtTheFirstReadingWhileOkoIsStillFading() async {
        let listener = TalkOverListener(words: ["quick brief no wait stop"], saying: "Here's a quick brief. ")
        listener.speakingFor = 3
        listener.hear(.loud, 0.52)
        await listener.settle()
        XCTAssertEqual(listener.events, [.began, .person], "Some of the words are Oko's, but not all")
        XCTAssertEqual(listener.read.count, 1)
        XCTAssertLessThan(0.4, SpeechFade.fall, "That was before Oko was silent")
    }

    func testAContinuingSoundWithoutWordsIsNobodyAfterTwoSeconds() async {
        let listener = TalkOverListener()
        for step in 1...6 {
            listener.hear(.loud, 0.4)
            await listener.settle()
            XCTAssertEqual(listener.events, step < 6 ? [.began] : [.began, .nobody])
        }
    }

    // MARK: Detector

    func testAFinishedRequestIsSentAtTheFirstPause() async {
        let judge = TurnJudgeFixture(verdicts: [.send])
        var ends: [LiveTurnEnd] = [], asked = 0
        let detector = LiveTurnDetector(judge: judge, transcribe: { _ in asked += 1; return "Open Safari." }) { ends.append($0) }
        detector.receive(Self.audio(.quiet, seconds: 0.2) + Self.audio(.loud, seconds: 0.8))
        for _ in 0..<3 { detector.receive(Self.audio(.quiet, seconds: 0.1)) }
        await wait { !ends.isEmpty }
        XCTAssertEqual(ends.first?.reason, .judged)
        XCTAssertEqual(ends.first?.afterSpeech ?? 0, 0.3, accuracy: 0.001)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(judge.heard, ["Open Safari."])
    }

    func testEachPauseIsToldOnceBeforeTheTurnCanEnd() async {
        let turn = Turn(words: ["Look at this", "Look at this and at the chart?"])
        turn.hear(.quiet, 3)
        XCTAssertEqual(turn.pauses, 0, "Nobody has spoken")
        turn.hear(.loud, 0.8); turn.hear(.quiet, 0.2)
        XCTAssertEqual(turn.pauses, 0, "Too short to be a pause")
        turn.hear(.quiet, 0.12); await turn.settle()
        XCTAssertEqual(turn.pauses, 1)
        turn.hear(.quiet, 0.24); await turn.settle()
        XCTAssertEqual(turn.pauses, 1)
        turn.hear(.loud, 0.8); turn.hear(.quiet, 0.32)
        XCTAssertEqual([turn.pauses, turn.ends.count], [2, 0], "They went on: the next pause is another one")
        await turn.settle(); turn.hear(.quiet, 0.4)
        XCTAssertEqual([turn.pauses, turn.ends.count], [2, 1])
    }

    func testAWaitKeepsListeningUntilTheTwoSecondFallback() async {
        let judge = TurnJudgeFixture(verdicts: [.wait])
        var ends: [LiveTurnEnd] = []
        let detector = LiveTurnDetector(judge: judge, transcribe: { _ in "set a timer for" }) { ends.append($0) }
        detector.receive(Self.audio(.loud, seconds: 0.8))
        detector.receive(Self.audio(.quiet, seconds: 0.4))
        await wait { judge.heard.count == 1 }
        XCTAssertTrue(ends.isEmpty)
        for _ in 0..<16 { detector.receive(Self.audio(.quiet, seconds: 0.1)) }
        XCTAssertEqual(ends.map(\.reason), [.silence])
        XCTAssertEqual(ends.first?.afterSpeech ?? 0, 2, accuracy: 0.001)
        XCTAssertEqual(judge.heard.count, 1, "One pause is judged once")
    }

    func testAVerdictThatReturnsAfterNewSpeechIsIgnored() async {
        let judge = TurnJudgeFixture(verdicts: [.send, .send], delay: .milliseconds(150))
        var ends: [LiveTurnEnd] = []
        let detector = LiveTurnDetector(judge: judge, transcribe: { _ in "I have two questions" }) { ends.append($0) }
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

    func testWithoutAJudgeTheWordsDecideHowLongToWait() async {
        for (words, wait) in [("What does the red line mean?", 0.6), ("Open the second tab.", 0.9),
                              ("Set a timer for 10.", 1.2), ("Open Safari and search for", 2.0)] {
            let turn = Turn(words: [words])
            turn.hear(.loud, 0.8)
            turn.hear(.quiet, 0.32)
            await turn.settle()
            XCTAssertTrue(turn.ends.isEmpty)
            turn.hear(.quiet, 2)
            XCTAssertEqual(turn.ends.map(\.reason), [.silence], words)
            XCTAssertEqual(turn.ends.first?.afterSpeech ?? 0, wait, accuracy: 0.04, words)
            XCTAssertEqual(turn.readings, 1, "One pause is read once")
        }
    }

    func testGoingOnTalkingMakesTheWordsSoFarStale() async {
        let turn = Turn(words: ["What does this mean?", "What does this mean and"])
        turn.hear(.loud, 0.8)
        turn.hear(.quiet, 0.48)
        await turn.settle()
        turn.hear(.loud, 0.4)
        turn.hear(.quiet, 0.48)
        await turn.settle()
        turn.hear(.quiet, 1)
        XCTAssertTrue(turn.ends.isEmpty, "The second pause ends in the middle of a sentence")
        turn.hear(.quiet, 1)
        XCTAssertEqual(turn.ends.first?.afterSpeech ?? 0, 2, accuracy: 0.04)
    }

    func testANoiseNeitherEndsTheTurnNorKeepsTheMicrophoneOpen() async {
        let turn = Turn(words: ["", "", "Can you see this?"])
        for _ in 0..<2 {
            turn.hear(.loud, 0.4) // A chair, a cough.
            turn.hear(.quiet, 0.32)
            await turn.settle()
            turn.hear(.quiet, 5)
        }
        XCTAssertTrue(turn.ends.isEmpty)
        turn.hear(.loud, 0.8)
        turn.hear(.quiet, 0.32)
        await turn.settle()
        turn.hear(.quiet, 0.4)
        XCTAssertEqual(turn.ends.map(\.reason), [.silence], "Words afterwards are a request")

        let noisy = Turn(words: [])
        for _ in 0..<12 {
            noisy.hear(.loud, 0.4)
            noisy.hear(.quiet, 0.32)
            await noisy.settle()
            noisy.hear(.quiet, 4.6)
        }
        XCTAssertEqual(noisy.ends.map(\.reason), [.nothingSaid], "A minute without words, however noisy, is the end")
    }

    func testWordsThatCannotBeReadStillEndTheTurn() async {
        let turn = Turn(words: nil)
        turn.hear(.loud, 0.8)
        turn.hear(.quiet, 0.32)
        await turn.settle()
        turn.hear(.quiet, 1)
        XCTAssertEqual(turn.ends.map(\.reason), [.silence])
        XCTAssertEqual(turn.ends.first?.afterSpeech ?? 0, 1.2, accuracy: 0.04)
    }

    func testAMinuteOfNothingEndsWithoutARequestAndCancelStopsDeciding() {
        let turn = Turn(words: [])
        turn.hear(.quiet, 59.9)
        XCTAssertTrue(turn.ends.isEmpty)
        turn.hear(.quiet, 0.12)
        XCTAssertEqual(turn.ends.map(\.reason), [.nothingSaid])

        let cancelled = Turn(words: [])
        cancelled.detector.cancel()
        cancelled.hear(.quiet, 61)
        XCTAssertTrue(cancelled.ends.isEmpty)
    }

    func testHowFinishedARequestSounds() {
        for (text, ending) in [
            ("What does the red line mean?", RequestEnding.question), ("Open the second tab. ", .statement), ("Turn it off, please!", .statement),
            ("Set a timer for 10.", .unsure), ("Hey.", .unsure), ("Okay, so.", .unsure), ("what is ai dystopia", .unsure),
            ("Can you write an email to my manager saying that?", .unsure),
            ("Open Safari and search for", .unfinished), ("First, open the settings,", .unfinished), ("", .nothing), (" … ", .nothing),
        ] { XCTAssertEqual(RequestEnding(text), ending, text) }
    }

    func testTheJudgeSeesBareLowercaseWords() {
        XCTAssertEqual(AppleTurnJudge.bare("Set a timer for 10."), "set a timer for 10")
        XCTAssertEqual(AppleTurnJudge.bare("  What's next?\n"), "what's next")
        XCTAssertEqual(AppleTurnJudge.bare("…"), "")
    }

    // MARK: The press that starts it

    /// Plays `keys` to the latch, read every 15 ms: "2" both keys down, "1" one of them, "0" neither,
    /// "k" both while another key is typed. Returns what happened. The first tap counts.
    private func gestures(_ keys: String) -> [String] {
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        var latch = ModifierHotkeyLatch(), typed: UInt32 = 0, heard = [String]()
        _ = latch.sample(flags: 0, at: 0)
        for (index, key) in keys.enumerated() {
            if key == "k" { typed += 1 }
            let flags = key == "0" ? 0 : key == "1" ? ModifierHotkeyLatch.command : pair
            switch latch.sample(flags: flags, at: 1 + Double(index) * 0.015, keyDownCount: typed) {
            case .down: heard.append(latch.pressIsExtraTap ? "extra" : "down")
            case .up(let release):
                heard.append(release == .tap ? "tap" : "hold")
                if heard == ["down", "tap"] { latch.absorbExtraTaps() }
            case .invalidated: heard.append("other key")
            case .none: break
            }
        }
        return heard
    }

    func testOnePressIsHeardAtAnyPace() {
        XCTAssertEqual(gestures("222220000"), ["down", "tap"], "75 ms")
        XCTAssertEqual(gestures("12222222222222222222222100"), ["down", "tap"], "An unhurried press of a third of a second")
        XCTAssertEqual(gestures("1222221111222221000"), ["down", "tap"], "Tapped twice with one key staying down")
        XCTAssertEqual(gestures(String(repeating: "2", count: 30) + "00"), ["down", "hold"], "Longer than 0.4 s asks once")
        XCTAssertEqual(gestures("22000000"), [], "Brushing the keys does nothing")
        XCTAssertEqual(gestures("22222k0000"), ["down", "other key"], "Another shortcut")
    }

    func testQuickExtraTapsBelongToTheFirst() {
        XCTAssertEqual(gestures("222220000022222000002222200"), ["down", "tap", "extra", "tap", "extra", "tap"])
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        var latch = ModifierHotkeyLatch()
        func tap(at start: TimeInterval) -> Bool {
            _ = latch.sample(flags: pair, at: start)
            _ = latch.sample(flags: pair, at: start + 0.05)
            let extra = latch.pressIsExtraTap
            XCTAssertEqual(latch.sample(flags: 0, at: start + 0.1), .up(.tap))
            return extra
        }
        _ = latch.sample(flags: 0, at: 0)
        XCTAssertFalse(tap(at: 1.0))
        XCTAssertFalse(tap(at: 1.3), "Nothing was said to have counted yet")
        latch.absorbExtraTaps()
        XCTAssertEqual([1.6, 2.2, 2.8].map(tap), [true, true, true])
        XCTAssertFalse(tap(at: 3.0), "Impatient tapping counts again 1.5 s after the tap that counted")
    }

    func testOkosOwnWordsHeardOverItsAnswerAreNotAPersonTalking() {
        func verdict(_ heard: String, saying: String, loud: Bool = false) -> OwnVoice.Verdict {
            OwnVoice.verdict(heard: OwnVoice.words(heard), saying: saying, loud: loud)
        }
        // Heard over Oko's answers on MacBook speakers, 18 Dec 2026.
        XCTAssertEqual(verdict("Hey then", saying: "Hey there! What can I help you with? "), .ownVoice)
        let capabilities = "I can do a lot. I can explain what's on your screen, point at things, and walk you through tasks step by step. "
        XCTAssertEqual(verdict("I can explain", saying: capabilities), .ownVoice)
        XCTAssertEqual(verdict("I can explain whats on you screen", saying: capabilities), .ownVoice, "A misheard sound or two is still Oko")
        XCTAssertEqual(verdict("What you can do?", saying: "Hey! I'm here whenever you're ready. Just tell me what you'd like to do, or ask about something on your screen. "),
                       .person)
        XCTAssertEqual(verdict("wait, stop for a second", saying: capabilities), .person)
        XCTAssertEqual(verdict("explain what can you do", saying: capabilities), .person, "A person's words after a scrap of Oko's are a person")
        XCTAssertEqual(verdict("what about tomorrow", saying: ""), .person)
        XCTAssertEqual(verdict("", saying: capabilities), .noWords)

        // One word alone.
        XCTAssertEqual(verdict("Stop!", saying: capabilities), .person, "Close to \"step\", but a short word must be Oko's exactly")
        XCTAssertEqual(verdict("step", saying: capabilities), .ownVoice)
        XCTAssertEqual(verdict("step", saying: capabilities, loud: true), .person, "Oko's own voice does not come back loud")
        XCTAssertEqual(verdict("explained", saying: capabilities), .ownVoice, "A long word may be misheard")
        XCTAssertEqual(verdict("tomorrow", saying: capabilities), .person)
    }

    func testATurnedOffAppleJudgeIsNotAvailable() {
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

/// A hands-free turn without a judge, whose words at each pause are scripted; nil cannot be read.
@MainActor
private final class Turn {
    private(set) var ends = [LiveTurnEnd]()
    private(set) var readings = 0
    private(set) var pauses = 0
    private(set) var detector: LiveTurnDetector!

    init(person: Float? = nil, faintest: Float = SpeechActivity.quietest, words: [String]?, stuck: Bool = false) {
        var words = words
        detector = LiveTurnDetector(person: .init(turns: person.map { [$0] } ?? [], faintest: faintest), judge: TurnJudgeFixture(verdicts: [], available: false), transcribe: { [weak self] _ in
            self?.readings += 1
            if stuck { try await Task.sleep(for: .seconds(60)) }
            guard words != nil else { throw TranscriptionError.localInference }
            return words?.isEmpty == false ? words!.removeFirst() : ""
        }, onPause: { [weak self] in self?.pauses += 1 }) { [weak self] in self?.ends.append($0) }
    }

    /// Lets a reading in progress finish.
    func settle() async { for _ in 0..<20 { await Task.yield() } }

    func hear(_ loudness: LiveTurnAudio.Loudness, _ seconds: Double) {
        let audio = LiveTurnAudio.pcm(loudness, seconds: seconds)
        for start in stride(from: 0, to: audio.count, by: 1_280) { detector.receive(audio[start..<min(start + 1_280, audio.count)]) }
    }

    /// Someone talking this loud, in dBFS: syllables with short gaps between them.
    func hear(talk level: Float, _ seconds: Double) {
        for chunk in 0..<Int((seconds * 25).rounded()) { detector.receive(levels: [level, chunk.isMultiple(of: 2) ? -65 : level]) }
    }
}

/// Hears what a test plays while Oko answers, and reads the next scripted words each time it asks.
@MainActor
private final class TalkOverListener {
    private(set) var events = [TalkOver]()
    private(set) var reports = [TalkOverDetector.Report]()
    /// The length of each stretch of audio whose words were asked for.
    private(set) var read = [TimeInterval]()
    private(set) var detector: TalkOverDetector!

    var speakingFor: TimeInterval?

    init(person: Float? = nil, words: [String] = [], saying: String = "", fadesFirst: Bool = true, echo: TalkOverDetector.Echo = .init()) {
        var words = words
        detector = TalkOverDetector(person: .init(turns: person.map { [$0] } ?? []), fadesFirst: fadesFirst, echo: echo, oko: { [weak self] in .init(text: saying, speakingFor: self?.speakingFor) }, transcribe: { [weak self] audio in
            self?.read.append(Double(audio.count / 2) / 16_000)
            await Task.yield()
            return words.isEmpty ? "" : words.removeFirst()
        }, onReport: { [weak self] in self?.reports.append($0) }, onEvent: { [weak self] in self?.events.append($0) })
    }

    /// Lets a reading in progress finish.
    func settle() async { for _ in 0..<20 { await Task.yield() } }

    /// In 40 ms chunks, as the microphone delivers them.
    func hear(_ loudness: LiveTurnAudio.Loudness, _ seconds: Double) { hear(LiveTurnAudio.pcm(loudness, seconds: seconds)) }

    /// Someone talking this loud, in dBFS.
    func hear(talk level: Float, _ seconds: Double) { hear(LiveTurnAudio.talk(level, seconds: seconds)) }

    private func hear(_ audio: Data) {
        for start in stride(from: 0, to: audio.count, by: 1_280) { detector.receive(audio[start..<min(start + 1_280, audio.count)]) }
    }
}

/// 16 kHz PCM16 for hands-free tests: quiet is faint noise, loud is a 220 Hz tone well above it.
enum LiveTurnAudio {
    /// `leftover` is about -50 dBFS: what echo cancellation leaves of Oko's own voice. `echo` is
    /// about -38 dBFS: the same where it does badly.
    enum Loudness { case quiet, leftover, echo, loud }

    static func pcm(_ loudness: Loudness, seconds: Double) -> Data {
        let count = Int((seconds * 16_000).rounded())
        var samples = [Int16](repeating: 0, count: count)
        for index in 0..<count {
            samples[index] = switch loudness {
            case .loud: Int16(8_000 * sin(Double(index) * 2 * .pi * 220 / 16_000))
            case .leftover: Int16(150 * sin(Double(index) * 2 * .pi * 220 / 16_000))
            case .echo: Int16(600 * sin(Double(index) * 2 * .pi * 220 / 16_000))
            case .quiet: Int16(index % 7 - 3)
            }
        }
        return samples.withUnsafeBytes { Data($0) }
    }

    /// A tone this loud, in dBFS, with short gaps as between syllables.
    static func talk(_ level: Float, seconds: Double) -> Data {
        let peak = 32_768 * pow(10, Double(level) / 20) * 2.squareRoot()
        let samples = (0..<Int((seconds * 16_000).rounded())).map { index in
            (index / 320) % 4 == 3 ? Int16(index % 7 - 3) : Int16(peak * sin(Double(index) * 2 * .pi * 220 / 16_000))
        }
        return samples.withUnsafeBytes { Data($0) }
    }
}
