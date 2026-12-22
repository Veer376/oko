import Foundation
import XCTest
@testable import Oko

@MainActor
final class SpeechCoordinatorTests: XCTestCase {
    func testHarnessVoiceUsesStreamedSpeechAndStopAllowsTheNextAnswer() async throws {
        let setup = setupSpeech(), voice = ShortcutStopVoice()
        let first = ModelStreamParserTests.sse(
            #"{"type":"response.output_item.done","item":{"type":"reasoning","id":"r","summary":[{"type":"summary_text","text":"Private to the speech path."}]}}"#,
            #"{"type":"response.output_item.done","item":{"type":"message","role":"assistant","phase":"commentary","id":"p","content":[{"type":"output_text","text":"Checking."}]}}"#,
            #"{"type":"response.output_item.added","item":{"type":"message","role":"assistant","phase":"final_answer","id":"a"}}"#,
            #"{"type":"response.output_text.delta","item_id":"a","delta":"The answer is beginning.\n\n```oko\ninsert_here(text: \"never insert or speak this\")\n```\n"}"#)
        let runtime = try HarnessTestModel.runtime([.init(body: first, keepOpen: true), .init(body: HarnessTestModel.recording("text"))])
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, harness: runtime, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent,
                                 speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        func speak(_ text: String) throws {
            app.keyDown(); let recording = try XCTUnwrap(voice.recordingID)
            app.keyUp(); deliverFinalTranscript(text, recordingID: recording, to: app)
        }
        try speak("One question")
        await wait { agent.display.answer.contains("beginning") && setup.provider.sessions.first?.messages.isEmpty == false }
        XCTAssertTrue(agent.display.phase.isRunning)
        XCTAssertEqual(agent.display.answer.trimmingCharacters(in: .whitespacesAndNewlines), "The answer is beginning.")
        XCTAssertEqual(agent.timeline.items.filter { $0.kind == .commentary }.map(\.text), ["Private to the speech path.", "Checking."])
        let firstSession = try XCTUnwrap(setup.provider.sessions.first)
        XCTAssertTrue(firstSession.messages.map(\.text).contains("Checking."))
        XCTAssertFalse(firstSession.messages.contains { $0.text.contains("Private") || $0.text.contains("insert") })
        app.stopAnswer()
        await wait { agent.display.phase == .interrupted && firstSession.cancelled }
        try speak("Another question")
        await wait { agent.display.phase == .completed && setup.provider.sessions.last?.finishCount == 1 }
        XCTAssertEqual(agent.display.answer, "Sky.")
        XCTAssertEqual(setup.provider.sessions.last?.messages.map(\.text), ["Sky."])
        setup.speech.cancel(); await agent.shutdown()
    }

    func testPlaybackGainIsFrozenBeforeFirstAudioAndRefreshedForNextTurn() async {
        let setup = setupSpeech()
        setup.provider.playbackGain = 1.70
        setup.speech.begin()
        await wait { setup.provider.sessions.count == 1 }
        setup.provider.playbackGain = 1.20
        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(setup.gains, [1.70])
        setup.speech.cancel()
        setup.speech.begin()
        await wait { setup.provider.sessions.count == 2 }
        // A stale provider callback must not create a player for the new turn.
        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(setup.gains, [1.70])
        await setup.provider.sessions[1].emitAudio()
        XCTAssertEqual(setup.gains, [1.70, 1.20])
        setup.speech.cancel()
    }

    func testHoldingPausesTheAnswerAndSpeechThatBeginsMeanwhileWaits() async {
        let setup = setupSpeech()
        setup.speech.hold() // Someone talks while Oko is still thinking.
        setup.speech.begin()
        await wait { setup.provider.sessions.count == 1 }
        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(setup.players[0].calls, ["hold", "append"], "Its first audio waits in the player")
        setup.speech.resume()
        setup.speech.resume()
        setup.speech.hold()
        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(setup.players[0].calls, ["hold", "append", "resume", "hold", "append"])
        XCTAssertTrue(setup.speech.isBusy, "A held answer is not over")
        setup.speech.cancel()
        XCTAssertTrue(setup.speech.isHeld, "The pause belongs to the listening, not to one answer")
        setup.speech.resume()
        XCTAssertFalse(setup.speech.isHeld)
    }

    func testOkosOwnVoiceIsWhatAMicrophoneCouldHearOfTheAnswer() async {
        let setup = setupSpeech()
        setup.speech.begin()
        setup.speech.complete(finalText: "Good to know.")
        await wait { setup.provider.sessions.count == 1 }
        XCTAssertEqual(setup.speech.ownVoice, .init(text: "Good to know. "), "Handed to the voice, not audible yet")
        await setup.provider.sessions[0].emitAudio()
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertGreaterThan(setup.speech.ownVoice.speakingFor ?? 0, 0.02)
        setup.players[0].completePlayback() // A short gap between two phrases.
        XCTAssertNil(setup.speech.ownVoice.speakingFor)
        await setup.provider.sessions[0].emitAudio()
        XCTAssertGreaterThan(setup.speech.ownVoice.speakingFor ?? 0, 0.02, "It is still the same stretch of speaking")
        setup.speech.cancel()
        XCTAssertNil(setup.speech.ownVoice.speakingFor)
    }

    func testAPauseThatNobodyEndsEndsByItself() async {
        let provider = FakeSpeechProvider()
        let speech = SpeechCoordinator(makeProvider: { provider }, onPlaying: { _ in }, onWarning: { _ in }, longestHold: 0.05)
        speech.hold()
        XCTAssertTrue(speech.isHeld)
        await wait { !speech.isHeld }
        speech.resume()
        speech.hold()
        XCTAssertTrue(speech.isHeld, "The next voice is given its own time")
        await wait { !speech.isHeld }
    }

    func testAnAnswerCancelledWhileItsVoiceFadesStopsAtOnceAndTheNextOneWaitsForTheDecision() async {
        let setup = setupSpeech()
        setup.speech.begin()
        await wait { setup.provider.sessions.count == 1 }
        await setup.provider.sessions[0].emitAudio()
        setup.speech.hold()
        setup.speech.hold()
        setup.speech.cancel()
        XCTAssertEqual(setup.players[0].calls, ["append", "hold"])
        XCTAssertEqual(setup.players[0].stopCount, 1)
        setup.speech.begin()
        await wait { setup.provider.sessions.count == 2 }
        await setup.provider.sessions[1].emitAudio()
        XCTAssertEqual(setup.players[1].calls, ["hold", "append"])
        setup.speech.resume()
        XCTAssertEqual(setup.players[1].calls, ["hold", "append", "resume"])
        XCTAssertEqual(setup.players[0].calls, ["append", "hold"], "The old voice does not come back")
        setup.speech.cancel()
    }

    func testLiveCommentaryIsVoiceOnlyAndFinalRemainsSeparate() async throws {
        for voiceOrigin in [false, true] {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
            let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
            app.attachWindowContext = false
            if voiceOrigin {
                app.keyDown(); let recording = try XCTUnwrap(voice.recordingID)
                app.keyUp(); deliverFinalTranscript("Open my file", recordingID: recording, to: app)
            } else { agent.submit("Open my file") }
            await wait { worker.started }
            worker.answerItem("progress", text: "", completed: false, phase: "commentary")
            worker.answerDelta("progress", text: "Opening your file.")
            worker.answerItem("progress", text: "Opening your file.", completed: true, phase: "commentary")
            if voiceOrigin {
                await wait { setup.provider.sessions.first?.messageFlushes == 1 }
                let session = try XCTUnwrap(setup.provider.sessions.first)
                XCTAssertEqual(session.messages.map(\.text), ["Opening your file."])
                XCTAssertEqual(session.finishCount, 0)
            } else { XCTAssertTrue(setup.provider.sessions.isEmpty) }
            worker.answerItem("final", text: "Your file is open.", completed: true)
            worker.complete("Your file is open.")
            await wait { agent.display.phase == .completed }
            XCTAssertEqual(agent.display.answer, "Your file is open.")
            if voiceOrigin {
                await wait { setup.provider.sessions[0].finishCount == 1 }
                XCTAssertEqual(setup.provider.sessions[0].messages.map(\.text), ["Opening your file.", "Your file is open."])
            } else { XCTAssertTrue(setup.provider.sessions.isEmpty) }
            setup.speech.cancel(); await agent.shutdown()
        }
    }
    func testMessageBoundariesSpeakShortProgressBeforeTurnCompletionAndKeepProviderOpen() async throws {
        let setup = setupSpeech()
        setup.provider.segmentationPolicy = .sentences
        setup.speech.begin()
        setup.speech.receive(message: .init(turnID: "t", itemID: "p", phase: "commentary", delta: "Checking", completed: false))
        await wait { setup.provider.sessions.count == 1 }
        XCTAssertTrue(setup.provider.sessions[0].messages.isEmpty)
        setup.speech.receive(message: .init(turnID: "t", itemID: "p", phase: "commentary", delta: "", completed: true))
        await wait { setup.provider.sessions[0].messages.count == 1 }
        XCTAssertEqual(setup.provider.sessions[0].messages[0].text, "Checking")
        XCTAssertEqual(setup.provider.sessions[0].finishCount, 0)
        setup.speech.receive(message: .init(turnID: "t", itemID: "p", phase: "commentary", delta: "duplicate", completed: true))
        setup.speech.receive(message: .init(turnID: "t", itemID: "f", phase: "final_answer", delta: "Your file is open.", completed: true))
        setup.speech.completeTurn(fallbackFinalText: "")
        await wait { setup.provider.sessions[0].finishCount == 1 }
        XCTAssertEqual(setup.provider.sessions[0].messages.map(\.text), ["Checking", "Your file is open."])
        XCTAssertEqual(setup.provider.sessions[0].messageFlushes, 2)
        setup.speech.cancel()
    }
    func testMessageFormattingDoesNotLeakIntoFinalAndManualReplayIsFinalOnly() async {
        let setup = setupSpeech()
        setup.speech.begin()
        setup.speech.receive(message: .init(turnID: "t", itemID: "p", phase: "commentary", delta: "**Checking**", completed: true))
        setup.speech.receive(message: .init(turnID: "t", itemID: "f", phase: "final_answer", delta: "Done.", completed: true))
        setup.speech.completeTurn(fallbackFinalText: "")
        await wait { setup.provider.sessions.first?.finishCount == 1 }
        XCTAssertEqual(setup.provider.sessions[0].messages.map(\.text), ["Checking", "Done."])
        setup.speech.cancel(); setup.speech.begin(); setup.speech.complete(finalText: "Done.")
        await wait { setup.provider.sessions.count == 2 && setup.provider.sessions[1].finishCount == 1 }
        XCTAssertEqual(setup.provider.sessions[1].messages.map(\.text), ["Done."])
        setup.speech.cancel()
    }
    func testCommentaryThenFinalOnlyRunnerReconcilesFallbackOnce() async {
        let setup = setupSpeech()
        setup.speech.begin()
        setup.speech.receive(message: .init(turnID: "t", itemID: "p", phase: "commentary", delta: "Searching.", completed: true))
        setup.speech.completeTurn(fallbackFinalText: "Found it.")
        await wait { setup.provider.sessions.first?.finishCount == 1 }
        XCTAssertEqual(setup.provider.sessions[0].messages.map(\.text), ["Searching.", "Found it."])
        setup.speech.cancel()
    }
    func testMessageBudgetIsSharedAcrossProgressAndFinal() async {
        let setup = setupSpeech()
        setup.speech.begin()
        for index in 0..<80 {
            setup.speech.receive(message: .init(turnID: "t", itemID: String(index), phase: "commentary",
                delta: String(repeating: "word ", count: 20), completed: true))
        }
        setup.speech.completeTurn(fallbackFinalText: "Must not reset the budget.")
        await wait { setup.provider.sessions.first?.finishCount == 1 }
        XCTAssertLessThanOrEqual(setup.provider.sessions[0].messages.reduce(0) { $0 + $1.text.count }, 6000)
        XCTAssertFalse(setup.provider.sessions[0].messages.contains { $0.text.contains("reset the budget") })
        XCTAssertEqual(setup.warnings.compactMap { $0 }.filter { $0.contains("limited") }.count, 1)
        setup.speech.cancel()
    }
    func testPlaybackGapDoesNotEndNarrationOrLoseFollowingMessage() async {
        let setup = setupSpeech()
        setup.speech.begin()
        setup.speech.receive(message: .init(turnID: "t", itemID: "p", phase: "commentary", delta: "Searching.", completed: true))
        await wait { setup.provider.sessions.first?.messages.count == 1 }
        await setup.provider.sessions[0].emitAudio()
        setup.players[0].completePlayback()
        XCTAssertTrue(setup.speech.isBusy); XCTAssertFalse(setup.speech.isPlaying)
        setup.speech.receive(message: .init(turnID: "t", itemID: "f", phase: "final_answer", delta: "Found it.", completed: true))
        setup.speech.completeTurn(fallbackFinalText: "")
        await wait { setup.provider.sessions[0].finishCount == 1 }
        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(setup.events, [true, false, true])
        setup.provider.sessions[0].finishRemote(); setup.players[0].completePlayback()
        XCTAssertFalse(setup.speech.isBusy)
    }
    func testTapAndHoldNarrateFreshAndSteeredAnswers() async throws {
        for dropOneKey in [false, true] {
            for running in [false, true] {
                let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
                let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
                let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
                app.attachWindowContext = false
                if running { agent.submit("Original"); await wait { worker.started } }
                let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
                app.testShortcutSample(flags: 0, at: 0)
                app.testShortcutSample(flags: pair, at: 1)
                app.testShortcutSample(flags: pair, at: 1.05)
                let recording = try XCTUnwrap(voice.recordingID)
                if dropOneKey {
                    app.testShortcutSample(flags: ModifierHotkeyLatch.command, at: 1.2)
                }
                app.testShortcutSample(flags: 0, at: 1.5)
                deliverFinalTranscript("A spoken question", recordingID: recording, to: app)
                if running {
                    await wait { worker.directions == ["A spoken question"] }
                    XCTAssertTrue(setup.provider.sessions.isEmpty, "Steered narration must await the exact echo")
                    worker.echoDirection()
                } else {
                    await wait { worker.started }
                }
                worker.answerItem("answer", text: "A spoken answer.", completed: false)
                worker.answerDelta("answer", text: "A spoken answer. ")
                worker.answerItem("answer", text: "A spoken answer.", completed: true)
                worker.complete("A spoken answer.")
                await wait { setup.provider.sessions.first?.finishCount == 1 }
                let session = try XCTUnwrap(setup.provider.sessions.first,
                    "Hold must narrate even after single-key slip: dropOneKey=\(dropOneKey), steering=\(running)")
                XCTAssertEqual(session.messages.map(\.text), ["A spoken answer."])
                await session.emitAudio()
                XCTAssertEqual(setup.players.first?.appended, 1)
                XCTAssertEqual(worker.stops, 0)
                setup.speech.cancel(); await agent.shutdown()
            }
        }
    }

    func testSynchronousCaptureFailureCannotLatchOnRelease() async {
        let setup = setupSpeech(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { ShortcutStopWorker() }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        voice.onPress = { app.testVoiceDisplay(.init(phase: .failed)) }
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.05)
        app.testShortcutSample(flags: 0, at: 1.1)
        XCTAssertFalse(app.isRecordingHeld)
        XCTAssertEqual(voice.presses, 1); XCTAssertEqual(voice.releases, 0)
        voice.onPress = nil; await agent.shutdown()
    }

    func testResetCancelsLatchedCaptureAndRejectsItsLateTranscript() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.05)
        let old = try XCTUnwrap(voice.recordingID)
        app.reset()
        app.testVoiceTranscript("Obsolete input", recordingID: old)
        for _ in 0..<5 { await Task.yield() }
        XCTAssertFalse(app.isRecordingHeld)
        XCTAssertEqual(voice.cancellations, 1); XCTAssertEqual(voice.releases, 0)
        XCTAssertEqual(worker.runs, 0)
        await agent.shutdown()
    }

    func testToggleTranscriptSteersOnlyAfterSecondPressAndCannotRestartOnRelease() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        agent.submit("Original"); await wait { worker.started }
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.05)
        let recording = try XCTUnwrap(voice.recordingID)
        app.testShortcutSample(flags: ModifierHotkeyLatch.option, at: 1.1)
        app.testShortcutSample(flags: ModifierHotkeyLatch.option, at: 1.6)
        XCTAssertTrue(app.isRecordingHeld); XCTAssertEqual(voice.releases, 0)
        XCTAssertEqual(voice.presses, 1); XCTAssertTrue(worker.directions.isEmpty)
        app.testShortcutSample(flags: 0, at: 1.7)
        XCTAssertFalse(app.isRecordingHeld); XCTAssertEqual(voice.releases, 1)
        app.testVoiceDisplay(.init(phase: .finalizing))
        app.testShortcutSample(flags: pair, at: 2.5)
        app.testShortcutSample(flags: pair, at: 2.55)
        app.testShortcutSample(flags: 0, at: 2.95) // Holding during finalization cannot start a new recording.
        app.testShortcutSample(flags: pair, at: 3)
        app.testShortcutSample(flags: pair, at: 3.05)
        app.testShortcutSample(flags: 0, at: 3.35)
        XCTAssertEqual(voice.presses, 1); XCTAssertEqual(voice.releases, 1)
        deliverFinalTranscript("New direction", recordingID: recording, to: app)
        await wait { worker.directions == ["New direction"] }
        XCTAssertEqual(worker.runs, 1); XCTAssertEqual(worker.stops, 0)
        app.stopAnswer(); await agent.shutdown()
    }

    func testAShortPressWhileWorkingGoesLiveAndTheWorkGoesOn() async throws {
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option

        // The agent is running: nothing stops, and what is said next joins the turn in progress.
        do {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice()
            let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
            app.attachWindowContext = false
            agent.submit("Original"); await wait { worker.started }
            app.testShortcutSample(flags: 0, at: 0)
            app.testShortcutSample(flags: pair, at: 1.00)
            app.testShortcutSample(flags: pair, at: 1.05)
            app.testShortcutSample(flags: 0, at: 1.15)
            XCTAssertTrue(app.isRecordingHeld)
            XCTAssertEqual([voice.presses, voice.handsFree, voice.releases, voice.cancellations], [1, 1, 0, 0], "One recording, from the moment the keys went down")
            XCTAssertEqual(app.testShortcutCues, [.press])
            let recording = try XCTUnwrap(voice.recordingID)
            voice.endTurn(.init(reason: .judged, afterSpeech: 0.5))
            deliverFinalTranscript("Also do this", recordingID: recording, to: app)
            await wait { worker.directions == ["Also do this"] }
            XCTAssertEqual(app.testStopAnswerCount, 0)
            XCTAssertEqual([worker.runs, worker.stops], [1, 0])
            app.stopAnswer(); await agent.shutdown()
        }

        // Oko is speaking: its voice makes room at once.
        do {
            let setup = setupSpeech(), voice = HandsFreeVoice()
            let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { ShortcutStopWorker() }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
            app.attachWindowContext = false
            setup.speech.begin(); await wait { setup.provider.sessions.count == 1 }
            await setup.provider.sessions[0].emitAudio()
            XCTAssertTrue(setup.speech.isPlaying)
            app.testShortcutSample(flags: 0, at: 0)
            app.testShortcutSample(flags: pair, at: 1.00)
            app.testShortcutSample(flags: pair, at: 1.05)
            XCTAssertFalse(setup.speech.isPlaying, "Speech stops as the keys go down")
            app.testShortcutSample(flags: 0, at: 1.15)
            XCTAssertTrue(app.isRecordingHeld)
            XCTAssertEqual(voice.handsFree, 1)
            XCTAssertEqual(app.testStopAnswerCount, 0)
            app.stopAnswer(); await agent.shutdown()
        }

        // Another key during the press (Cmd+Opt+V, Cmd+Opt+Arrow): some other shortcut. Nothing starts or stops.
        do {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice()
            let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
            app.attachWindowContext = false
            agent.submit("Original"); await wait { worker.started }
            app.testShortcutSample(flags: 0, at: 0, keyDownCount: 5)
            app.testShortcutSample(flags: pair, at: 1.00, keyDownCount: 5)
            app.testShortcutSample(flags: pair, at: 1.05, keyDownCount: 5)
            app.testShortcutSample(flags: 0, at: 1.12, keyDownCount: 6)
            for _ in 0..<5 { await Task.yield() }
            XCTAssertFalse(app.isRecordingHeld)
            XCTAssertEqual([app.testStopAnswerCount, worker.stops, voice.handsFree, voice.releases], [0, 0, 0, 0])
            XCTAssertEqual(voice.cancellations, 1)
            app.stopAnswer(); await agent.shutdown()
        }
    }

    /// The setup's trial question is asked by holding.
    func testAShortPressInTheSetupsKeyStepStartsNoConversation() async {
        let setup = setupSpeech(), voice = HandsFreeVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { ShortcutStopWorker() }, publish: { _ in })
        let suite = "setup-keys-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try! JSONEncoder().encode(SetupCheckpoint(step: .keys)), forKey: NotchOnboarding.key)
        let onboarding = NotchOnboarding(defaults, readPrerequisites: { .readyFixture })
        onboarding.show()
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: onboarding)
        app.attachWindowContext = false
        XCTAssertTrue(onboarding.shown); XCTAssertEqual(onboarding.step, .keys)
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1.00)
        app.testShortcutSample(flags: pair, at: 1.05)
        app.testShortcutSample(flags: 0, at: 1.15)
        XCTAssertEqual([voice.presses, voice.handsFree, voice.releases], [1, 0, 1])
        XCTAssertFalse(app.isRecordingHeld)
        onboarding.hide(); await agent.shutdown()
    }

    func testHoldWhileWorkingSubmitsAndDoesNotCallStop() async throws {
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        agent.submit("Original"); await wait { worker.started }
        XCTAssertTrue(app.isWorking)
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1.00)
        app.testShortcutSample(flags: pair, at: 1.05)
        let recording = try XCTUnwrap(voice.recordingID)
        app.testShortcutSample(flags: 0, at: 1.50)
        deliverFinalTranscript("Steer this turn", recordingID: recording, to: app)
        await wait { worker.directions == ["Steer this turn"] }
        XCTAssertEqual(app.testStopAnswerCount, 0)
        XCTAssertEqual(worker.stops, 0)
        XCTAssertEqual(voice.releases, 1)
        XCTAssertEqual(voice.cancellations, 0)
        XCTAssertEqual(app.testShortcutCues, [.press, .release])
        XCTAssertEqual(app.testShortcutCueLevels, [1, 1], "One question sounds as it always has")
        app.stopAnswer(); await agent.shutdown()
    }

    func testControlOptionDoesNothingInAnyState() async throws {
        let ctrlOpt = CGEventFlags.maskControl.rawValue | ModifierHotkeyLatch.option
        for state in ["idle", "agentRunning", "speechPlaying", "manualRecording"] {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
            let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
            app.attachWindowContext = false
            if state == "agentRunning" {
                agent.submit("Original"); await wait { worker.started }
            } else if state == "speechPlaying" {
                setup.speech.begin(); await wait { setup.provider.sessions.count == 1 }
                await setup.provider.sessions[0].emitAudio()
                XCTAssertTrue(setup.speech.isPlaying)
            } else if state == "manualRecording" {
                app.toggleManualRecording()
                XCTAssertTrue(app.isRecordingHeld)
            }
            let initialPresses = voice.presses
            app.testShortcutSample(flags: 0, at: 0)
            app.testShortcutSample(flags: ctrlOpt, at: 1.00)
            app.testShortcutSample(flags: ctrlOpt, at: 1.10)
            app.testShortcutSample(flags: ctrlOpt, at: 1.40)
            app.testShortcutSample(flags: 0, at: 1.50)
            for _ in 0..<5 { await Task.yield() }
            XCTAssertEqual(app.testStopAnswerCount, 0, state)
            XCTAssertEqual(worker.stops, 0, state)
            XCTAssertEqual(voice.presses, initialPresses, state)
            XCTAssertEqual(voice.releases, 0, state)
            XCTAssertEqual(voice.cancellations, 0, state)
            XCTAssertTrue(app.testShortcutCues.isEmpty, state)
            if state == "speechPlaying" { XCTAssertTrue(setup.speech.isPlaying) }
            if state == "manualRecording" { XCTAssertTrue(app.isRecordingHeld) }
            if state == "agentRunning" { XCTAssertTrue(agent.display.phase.isRunning) }
            app.stopAnswer(); await agent.shutdown()
        }
    }

    func testFailedCaptureCannotBecomeLatchedOnLaterReleaseAndCanRecover() async {
        let setup = setupSpeech(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { ShortcutStopWorker() }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.05)
        app.testVoiceDisplay(.init(phase: .failed))
        app.testShortcutSample(flags: 0, at: 1.1)
        XCTAssertFalse(app.isRecordingHeld); XCTAssertEqual(voice.releases, 0)
        app.testVoiceDisplay(.init(phase: .listening))
        app.testShortcutSample(flags: pair, at: 2)
        app.testShortcutSample(flags: pair, at: 2.05)
        XCTAssertTrue(app.isRecordingHeld); XCTAssertEqual(voice.presses, 2)
        app.testShortcutSample(flags: 0, at: 2.6)
        XCTAssertFalse(app.isRecordingHeld); XCTAssertEqual(voice.releases, 1)
        app.stopAnswer(); await agent.shutdown()
    }

    func testOneShortPressListensHandsFreeUntilTheTurnEndsOrAnotherPress() async {
        enum Ending { case judged, tap, nothingSaid, otherShortcut }
        for ending in [Ending.judged, .tap, .nothingSaid, .otherShortcut] {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice()
            let suite = "short-press-\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, onRawDelta: { _ in }, publish: { _ in })
            let coordinator = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
            coordinator.attachWindowContext = false
            voice.onPress = { [weak coordinator] in coordinator?.testVoiceDisplay(VoiceDisplay(phase: .listening)) }
            let pair = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
            func tap(at start: TimeInterval) {
                coordinator.testShortcutSample(flags: pair, at: start)
                coordinator.testShortcutSample(flags: pair, at: start + 0.05)
                coordinator.testShortcutSample(flags: 0, at: start + 0.1)
            }
            coordinator.testShortcutSample(flags: 0, at: 0)
            tap(at: 1.0)
            XCTAssertEqual([voice.presses, voice.releases, voice.handsFree], [1, 0, 1], "The recording goes on after the keys are up")
            tap(at: 1.3); tap(at: 1.6); tap(at: 1.9)
            XCTAssertEqual([voice.presses, voice.releases, voice.handsFree], [1, 0, 1], "Quick extra taps change nothing")
            XCTAssertTrue(coordinator.isRecordingHeld)
            switch ending {
            case .judged: voice.endTurn(.init(reason: .judged, afterSpeech: 0.3))
            case .tap: tap(at: 3.0)
            case .nothingSaid: voice.endTurn(.init(reason: .nothingSaid, afterSpeech: 0))
            case .otherShortcut:
                coordinator.testShortcutSample(flags: pair, at: 3.0)
                coordinator.testShortcutSample(flags: pair, at: 3.05)
                coordinator.testShortcutSample(flags: pair, at: 3.1, keyDownCount: 1)
                coordinator.testShortcutSample(flags: 0, at: 3.2, keyDownCount: 1)
                XCTAssertTrue(coordinator.isRecordingHeld, "Another shortcut with the same keys leaves the listening alone")
                XCTAssertEqual([voice.releases, voice.cancellations], [0, 0])
                coordinator.stopAnswer(); await agent.shutdown(); continue
            }
            XCTAssertFalse(coordinator.isRecordingHeld)
            XCTAssertEqual(voice.presses, 1)
            XCTAssertEqual(voice.releases, ending == .nothingSaid ? 0 : 1)
            XCTAssertEqual(voice.cancellations, ending == .nothingSaid ? 1 : 0)
            await agent.shutdown()
        }
    }

    func testLiveConversationListensAgainAfterEachSpokenAnswerUntilStopped() async throws {
        enum Ending { case nothingSaid, tapBeforeSpeaking, stopWhileAnswering, pressAgainAfterStop, holdWhileAnswering, talkedOver }
        for ending in [Ending.nothingSaid, .tapBeforeSpeaking, .stopWhileAnswering, .pressAgainAfterStop, .holdWhileAnswering, .talkedOver] {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice()
            let suite = "live-conversation-\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, onRawDelta: { _ in }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
            app.attachWindowContext = false
            voice.onPress = { [weak app] in app?.testVoiceDisplay(VoiceDisplay(phase: .listening)) }
            let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
            func tap(at start: TimeInterval) {
                app.testShortcutSample(flags: pair, at: start)
                app.testShortcutSample(flags: pair, at: start + 0.05)
                app.testShortcutSample(flags: 0, at: start + 0.1)
            }
            app.testShortcutSample(flags: 0, at: 0)
            tap(at: 1.0)
            XCTAssertEqual([voice.presses, voice.handsFree], [1, 1])
            voice.endTurn(.init(reason: .judged, afterSpeech: 0.5))
            XCTAssertTrue(voice.standingBy, "The microphone stays open from the send, so the answer can be talked over")
            app.testVoiceDisplay(VoiceDisplay(phase: .finalizing))
            voice.hear(.person)
            XCTAssertEqual(voice.presses, 1, "Talking while the turn's words are still being read starts nothing yet")
            tap(at: 3.0)
            XCTAssertEqual([voice.presses, voice.cancellations], [1, 0], "Nor does a press then lose them")
            deliverFinalTranscript("What is on my screen", recordingID: try XCTUnwrap(voice.recordingID), to: app)
            await wait { worker.started }

            if ending == .stopWhileAnswering {
                voice.hear(.began)
                tap(at: 5.0)
                XCTAssertFalse(setup.speech.isHeld, "Stop leaves no pause behind")
                XCTAssertEqual(worker.stops, 1, "A press while Oko answers stops it")
                for _ in 0..<10 { await Task.yield() }
                XCTAssertFalse(app.isRecordingHeld, "and leaves: nothing listens again")
                XCTAssertEqual(voice.handsFree, 1)
                XCTAssertFalse(voice.standingBy, "The microphone closes with the conversation")
                XCTAssertEqual(app.testShortcutCues, [.press, .release, .press, .cancel])
                XCTAssertEqual(app.testShortcutCueLevels, [1, 0.5, 0.5, 0.5], "Only the press that begins it is as loud as a single question")
                await agent.shutdown(); continue
            }
            if ending == .pressAgainAfterStop {
                tap(at: 5.0); tap(at: 5.6)
                XCTAssertEqual(worker.stops, 1)
                XCTAssertEqual(voice.handsFree, 2, "Leaving is over at once: the next press begins a new conversation")
                XCTAssertTrue(app.isRecordingHeld)
                XCTAssertEqual(app.testShortcutCueLevels.last, 1)
                app.stopAnswer(); await agent.shutdown(); continue
            }
            if ending == .holdWhileAnswering {
                app.testShortcutSample(flags: pair, at: 5.0)
                app.testShortcutSample(flags: pair, at: 5.05)
                XCTAssertFalse(voice.standingBy, "Holding asks once: the conversation is over")
                app.testShortcutSample(flags: 0, at: 6.0)
                XCTAssertEqual([voice.presses, voice.handsFree, voice.releases], [2, 1, 2])
                XCTAssertEqual(worker.stops, 0, "and what was said joins the answer")
                app.stopAnswer(); await agent.shutdown(); continue
            }

            worker.answerItem("answer", text: "A spoken answer.", completed: false)
            worker.answerDelta("answer", text: "A spoken answer. ")
            worker.answerItem("answer", text: "A spoken answer.", completed: true)
            worker.complete("A spoken answer.")
            await wait { setup.provider.sessions.count == 1 && agent.display.phase == .completed }
            for _ in 0..<10 { await Task.yield() }
            XCTAssertFalse(app.isRecordingHeld, "Oko's own voice starts no recording")
            XCTAssertEqual(voice.presses, 1)

            if ending == .talkedOver {
                let cues = app.testShortcutCues.count
                XCTAssertTrue(setup.speech.isBusy)
                XCTAssertEqual(voice.oko?(), .init(text: "A spoken answer. "), "Handed to the voice, not audible yet")
                voice.hear(.began)
                XCTAssertTrue(setup.speech.isHeld, "Oko's voice fades from the moment it hears another")
                voice.hear(.nobody)
                XCTAssertFalse(setup.speech.isHeld, "and goes on when it was nobody's")
                XCTAssertTrue(setup.speech.isBusy)
                XCTAssertEqual(voice.presses, 1)
                voice.hear(.began)
                voice.hear(.person)
                XCTAssertFalse(setup.speech.isBusy, "A person's words end the answer")
                XCTAssertFalse(setup.speech.isHeld, "The next answer is not held")
                XCTAssertEqual([voice.presses, voice.handsFree], [2, 2], "and listens, still hands-free")
                XCTAssertTrue(app.isRecordingHeld)
                XCTAssertEqual(app.testShortcutCues.count, cues, "No cue plays over the person's words")
                XCTAssertEqual(worker.stops, 0, "Their words go to the turn in progress")
                voice.hear(.person)
                XCTAssertEqual(voice.presses, 2, "A recording is not interrupted by its own speaker")

                // A turn without words listens again; a second one in a row ends the conversation.
                func endWithoutWords() {
                    voice.endTurn(.init(reason: .silence, afterSpeech: 2))
                    app.testVoiceDisplay(VoiceDisplay(phase: .finalizing))
                    app.testVoiceDisplay(VoiceDisplay())
                }
                endWithoutWords()
                await wait { voice.handsFree == 3 }
                XCTAssertTrue(app.isRecordingHeld)
                endWithoutWords()
                for _ in 0..<10 { await Task.yield() }
                XCTAssertEqual(voice.handsFree, 3)
                XCTAssertFalse(app.isRecordingHeld)
                XCTAssertFalse(voice.standingBy, "Noise alone cannot keep the microphone open")
                await agent.shutdown(); continue
            }

            setup.speech.cancel()
            app.testSpeechFinished()
            await wait { voice.handsFree == 2 }
            XCTAssertTrue(app.isRecordingHeld, "Once the answer has been spoken, Oko listens again hands-free")
            XCTAssertEqual(voice.presses, 2)

            if ending == .tapBeforeSpeaking {
                tap(at: 9.0)
                app.testVoiceDisplay(VoiceDisplay(phase: .finalizing))
                app.testVoiceDisplay(VoiceDisplay())
            } else {
                voice.endTurn(.init(reason: .nothingSaid, afterSpeech: 0))
                XCTAssertEqual(voice.cancellations, 1)
            }
            XCTAssertFalse(app.isRecordingHeld)
            app.testSpeechFinished()
            for _ in 0..<10 { await Task.yield() }
            XCTAssertEqual(voice.presses, 2, "Saying nothing, or a press before saying anything, ends the conversation")
            XCTAssertFalse(voice.standingBy)
            await agent.shutdown()
        }
    }

    func testEveryLiveTurnIsSentWithTheScreenAsThePersonFellQuiet() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice(), screen = ScreenFixture()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.screenCapturer = screen
        defer { deleteCaptures(of: worker) }
        voice.onPress = { [weak app] in app?.testVoiceDisplay(VoiceDisplay(phase: .listening)) }
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        func tap(at start: TimeInterval) {
            app.testShortcutSample(flags: pair, at: start)
            app.testShortcutSample(flags: pair, at: start + 0.05)
            app.testShortcutSample(flags: 0, at: start + 0.1)
        }
        func see(_ showing: String) async {
            let before = screen.captures
            screen.showing = showing
            voice.pause()
            await wait { screen.captures == before + 1 }
        }
        func say(_ words: String) throws {
            voice.endTurn(.init(reason: .silence, afterSpeech: 0.6))
            deliverFinalTranscript(words, recordingID: try XCTUnwrap(voice.recordingID), to: app)
        }
        func answer(_ id: String) async {
            worker.answerItem(id, text: "An answer.", completed: true)
            worker.complete("An answer.")
            await wait { agent.display.phase == .completed }
        }

        // The window changed after the keys went down: the picture is of what they ended on.
        screen.showing = "before talking"
        app.testShortcutSample(flags: 0, at: 0)
        tap(at: 1.0)
        await wait { screen.captures == 1 }
        await see("the error")
        try say("What does this mean")
        await wait { worker.runs == 1 }
        XCTAssertEqual(worker.screens, [["the error"]])

        // Listening again looks at nothing until someone has spoken; going on after a pause looks again.
        await answer("one")
        setup.speech.cancel(); app.testSpeechFinished()
        await wait { voice.handsFree == 2 }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(screen.captures, 2, "While nobody talks, nothing is captured")
        await see("the first tab")
        await see("the second tab")
        try say("And this one")
        await wait { worker.runs == 2 }
        XCTAssertEqual(worker.screens.last, ["the second tab"], "One picture, the newest")

        // Words over the answer join it, with what is on the screen then.
        worker.answerItem("two", text: "A long answer.", completed: false)
        voice.hear(.person)
        XCTAssertEqual(voice.handsFree, 3)
        await see("another window")
        try say("No, this")
        await wait { worker.directions == ["No, this"] }
        XCTAssertEqual(worker.screens.last, ["another window"])
        worker.echoDirection()
        await answer("three")
        setup.speech.cancel(); app.testSpeechFinished()
        await wait { voice.handsFree == 4 }

        // A press sends without a pause: it looks as the keys go down.
        screen.showing = "sent by hand"
        tap(at: 20)
        deliverFinalTranscript("Read it", recordingID: try XCTUnwrap(voice.recordingID), to: app)
        await wait { worker.runs == 3 }
        XCTAssertEqual(worker.screens.last, ["sent by hand"])

        // The switch in Settings counts here too.
        await answer("four")
        setup.speech.cancel(); app.testSpeechFinished()
        await wait { voice.handsFree == 5 }
        app.attachWindowContext = false
        let before = screen.captures
        voice.pause()
        try say("Without looking")
        await wait { worker.runs == 4 }
        XCTAssertEqual(worker.screens.last, [])
        XCTAssertEqual(screen.captures, before)
        app.stopAnswer(); await agent.shutdown()
    }

    func testALateScreenHoldsUpALiveTurnForHalfASecondAtMost() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice(), screen = ScreenFixture()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.screenCapturer = screen
        voice.onPress = { [weak app] in app?.testVoiceDisplay(VoiceDisplay(phase: .listening)) }
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        screen.stuck = true
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.05)
        app.testShortcutSample(flags: 0, at: 1.1)
        voice.pause()
        voice.endTurn(.init(reason: .silence, afterSpeech: 0.6))
        let sent = ContinuousClock.now
        deliverFinalTranscript("Tell me a story", recordingID: try XCTUnwrap(voice.recordingID), to: app)
        await wait { worker.started }
        let waited = ContinuousClock.now - sent
        XCTAssertGreaterThanOrEqual(waited, .milliseconds(450))
        XCTAssertLessThan(waited, .milliseconds(1_000))
        XCTAssertEqual(worker.screens, [[]], "It goes without the picture")
        app.stopAnswer(); await agent.shutdown()
    }

    func testAHeldQuestionIsSentWithTheScreenFromWhenTheKeysWentDown() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice(), screen = ScreenFixture()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.screenCapturer = screen
        defer { deleteCaptures(of: worker) }
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        screen.showing = "at the press"
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.05)
        await wait { screen.captures == 1 }
        screen.showing = "later"
        app.testShortcutSample(flags: 0, at: 3)
        deliverFinalTranscript("What is this", recordingID: try XCTUnwrap(voice.recordingID), to: app)
        await wait { worker.started }
        XCTAssertEqual(worker.screens, [["at the press"]])
        XCTAssertEqual(screen.captures, 1)
        app.stopAnswer(); await agent.shutdown()
    }

    /// The app keeps what it sends for a day; a test leaves nothing behind.
    private func deleteCaptures(of worker: ShortcutStopWorker) {
        for attachment in worker.attachments {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: attachment.path).deletingLastPathComponent())
        }
    }

    func testLiveConversationWithoutListeningWhileAnsweringStillListensAgainAfterTheAnswer() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = HandsFreeVoice()
        let suite = "live-conversation-closed-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, onRawDelta: { _ in }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        app.listensWhileAnswering = false
        defer { app.listensWhileAnswering = true }
        voice.onPress = { [weak app] in app?.testVoiceDisplay(VoiceDisplay(phase: .listening)) }
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        func tap(at start: TimeInterval) {
            app.testShortcutSample(flags: pair, at: start)
            app.testShortcutSample(flags: pair, at: start + 0.05)
            app.testShortcutSample(flags: 0, at: start + 0.1)
        }
        app.testShortcutSample(flags: 0, at: 0)
        tap(at: 1.0)
        voice.endTurn(.init(reason: .judged, afterSpeech: 0.5))
        XCTAssertFalse(voice.standingBy, "Turned off, no microphone stays open through the answer")
        deliverFinalTranscript("What is on my screen", recordingID: try XCTUnwrap(voice.recordingID), to: app)
        await wait { worker.started }
        worker.answerItem("answer", text: "A spoken answer.", completed: false)
        worker.answerDelta("answer", text: "A spoken answer. ")
        worker.answerItem("answer", text: "A spoken answer.", completed: true)
        worker.complete("A spoken answer.")
        await wait { setup.provider.sessions.count == 1 && agent.display.phase == .completed }
        XCTAssertTrue(setup.speech.isBusy)
        XCTAssertFalse(voice.standingBy)

        setup.speech.cancel()
        app.testSpeechFinished()
        await wait { voice.handsFree == 2 }
        XCTAssertTrue(app.isRecordingHeld, "The conversation still listens again once the answer has been spoken")
        XCTAssertEqual(voice.presses, 2)
        await agent.shutdown()
    }

    func testHoldingWithEitherKeyListensAndSendsOnReleaseWithoutStoppingAgent() async {
        for (speaking, running) in [(true, true), (true, false), (false, true), (false, false)] {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
            let suite = "shortcut-stop-\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            var lateText = [String]()
            let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker },
                onRawDelta: { lateText.append($0) }, publish: { _ in })
            if running {
                agent.submit("Fixture")
                await wait { worker.started }
            }
            if speaking {
                setup.speech.begin()
                await wait { setup.provider.sessions.count == 1 }
                await setup.provider.sessions[0].emitAudio()
                XCTAssertTrue(setup.speech.isPlaying)
            }
            let coordinator = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
            coordinator.attachWindowContext = false
            let pair = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
            coordinator.testShortcutSample(flags: 0, at: 0)
            coordinator.testShortcutSample(flags: pair, at: 1)
            coordinator.testShortcutSample(flags: pair, at: 1.05)
            XCTAssertFalse(setup.speech.isBusy)
            XCTAssertEqual(worker.stops, 0)
            if speaking {
                XCTAssertEqual(setup.players[0].stopCount, 1)
                XCTAssertTrue(setup.provider.sessions[0].cancelled)
                await setup.provider.sessions[0].emitAudio()
                XCTAssertEqual(setup.players[0].appended, 1, "Late audio cannot resume playback")
            }
            worker.emitLate()
            XCTAssertEqual(lateText, running ? ["Obsolete answer"] : [], "Agent work continues after speech cancellation")
            coordinator.testShortcutSample(flags: CGEventFlags.maskCommand.rawValue, at: 1.2)
            XCTAssertEqual(voice.presses, 1)
            XCTAssertEqual(voice.releases, 0)
            XCTAssertTrue(coordinator.isRecordingHeld)
            coordinator.testShortcutSample(flags: 0, at: 2)
            XCTAssertEqual(voice.releases, 1, "Releasing both keys sends immediately")
            XCTAssertEqual(voice.presses, 1)
            XCTAssertEqual(voice.releases, 1)
            XCTAssertFalse(coordinator.isRecordingHeld)
            await agent.shutdown()
        }
    }

    func testShortcutHoldSteersAndWaitsForExactEchoBeforeNarratingNewItems() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        app.testShortcutSample(flags: 0, at: 0)
        app.testVoiceDisplay(.init(phase: .listening))
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.48)
        let first = try XCTUnwrap(voice.recordingID)
        app.testShortcutSample(flags: 0, at: 1.5)
        deliverFinalTranscript("First question", recordingID: first, to: app)
        await wait { worker.started && setup.provider.sessions.count == 1 }
        worker.answerItem("old", text: "An earlier answer.", completed: false)
        worker.answerDelta("old", text: "An earlier answer. ")
        await wait { setup.provider.sessions[0].messages.count == 1 }
        await (try XCTUnwrap(setup.provider.sessions.first)).emitAudio()

        app.testVoiceDisplay(.init(phase: .listening))
        app.testShortcutSample(flags: pair, at: 2)
        app.testShortcutSample(flags: pair, at: 2.05)
        XCTAssertFalse(setup.speech.isBusy)
        XCTAssertEqual(worker.stops, 0)
        app.testShortcutSample(flags: pair, at: 2.48)
        let second = try XCTUnwrap(voice.recordingID)
        worker.answerDelta("old", text: " Still answering the old request.")
        app.testShortcutSample(flags: 0, at: 2.5)
        deliverFinalTranscript("New direction", recordingID: second, to: app)
        await wait { worker.directions == ["New direction"] && agent.timeline.items.last(where: { $0.kind == .user })?.status == "completed" }
        worker.answerDelta("old", text: " More old output after acknowledgement.")
        XCTAssertEqual(setup.provider.sessions.count, 1, "Acknowledgement must not restart speech")
        worker.answerItem("old", text: "Authoritatively revised earlier answer.", completed: true)
        worker.echoDirection()
        worker.echoDirection() // started/completed user echoes must enable speech once.
        await wait { setup.provider.sessions.count == 2 }
        worker.answerDelta("old", text: " Late old fragment.")
        worker.answerItem("new", text: "", completed: false)
        worker.answerDelta("new", text: "The updated answer.")
        worker.answerItem("new", text: "The updated answer. Final correction.", completed: true)
        worker.complete("Authoritatively revised earlier answer.\n\nThe updated answer. Final correction.")
        await wait { setup.provider.sessions[1].finishCount == 1 }
        XCTAssertEqual(setup.provider.sessions[1].messages.map(\.text), ["The updated answer.", "Final correction."])
        XCTAssertEqual(setup.provider.sessions.count, 2)
        XCTAssertEqual(worker.runs, 1); XCTAssertEqual(worker.stops, 0)
        XCTAssertTrue(agent.display.answer.contains("earlier answer"), "Full output remains available in the UI")
        XCTAssertTrue(agent.display.queuedQuestions.isEmpty)
        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(try XCTUnwrap(setup.players.first).appended, 1)
        setup.speech.cancel()
        await agent.shutdown()
    }

    func testSilentAndCancelledHoldsLeaveAgentRunningAndSendNothing() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        agent.submit("Original"); await wait { worker.started }
        app.testVoiceDisplay(.init(phase: .listening)); app.keyDown()
        let silent = try XCTUnwrap(voice.recordingID)
        app.keyUp(); app.testVoiceDisplay(.init())
        app.testVoiceTranscript("  ", recordingID: silent)
        app.testVoiceDisplay(.init(phase: .listening)); app.keyDown()
        let obsolete = try XCTUnwrap(voice.recordingID)
        app.keyUp(); app.keyDown() // New invocation supersedes the earlier handoff.
        app.testVoiceTranscript("Late transcript", recordingID: obsolete)
        app.keyUp(); app.testVoiceDisplay(.init())
        for _ in 0..<8 { await Task.yield() }
        XCTAssertEqual(worker.runs, 1); XCTAssertEqual(worker.stops, 0)
        XCTAssertTrue(worker.directions.isEmpty); XCTAssertTrue(setup.provider.sessions.isEmpty)
        app.stopAnswer(); await wait { agent.display.phase == .interrupted }
        XCTAssertEqual(worker.stops, 1, "Explicit Stop must still cancel agent work")
        worker.emitLate()
        await agent.shutdown()
    }

    func testVoiceReleasedAfterOriginalTurnEndsStartsNewTurnInSameConversation() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        agent.submit("Original"); await wait { worker.started }
        let conversation = agent.conversationID
        app.testVoiceDisplay(.init(phase: .listening)); app.keyDown()
        let recording = try XCTUnwrap(voice.recordingID)
        worker.complete("Old final"); await wait { agent.display.phase == .completed }
        app.keyUp(); deliverFinalTranscript("New question", recordingID: recording, to: app)
        await wait { worker.runs == 2 && setup.provider.sessions.count == 1 }
        XCTAssertEqual(agent.conversationID, conversation)
        XCTAssertTrue(worker.directions.isEmpty); XCTAssertEqual(worker.stops, 0)
        app.stopAnswer(); await agent.shutdown()
    }

    func testMissingEchoAndEchoAfterTerminalCannotSpeakOldFinal() async throws {
        for stop in [false, true] {
            let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
            let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, speech: setup.speech, setup: .completedFixture())
            app.attachWindowContext = false
            agent.submit("Original"); await wait { worker.started }
            app.testVoiceDisplay(.init(phase: .listening)); app.keyDown()
            let recording = try XCTUnwrap(voice.recordingID)
            app.keyUp(); deliverFinalTranscript("New direction", recordingID: recording, to: app)
            await wait { worker.directions.count == 1 }
            worker.answerDelta("old", text: "Earlier response after acknowledgement.")
            if stop { app.stopAnswer() } else { worker.complete("Earlier response.") }
            await wait { agent.display.phase == (stop ? .interrupted : .completed) }
            worker.echoDirection(); worker.answerDelta("late", text: "Late callback.")
            for _ in 0..<8 { await Task.yield() }
            XCTAssertTrue(setup.provider.sessions.isEmpty)
            XCTAssertEqual(worker.stops, stop ? 1 : 0)
            await agent.shutdown()
        }
    }

    func testAPressWhileARequestIsOnItsWayLosesNeitherTheRequestNorItsSpokenAnswer() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        app.keyDown()
        let recording = try XCTUnwrap(voice.recordingID)
        app.keyUp(); deliverFinalTranscript("Pending request", recordingID: recording, to: app)
        let pair = ModifierHotkeyLatch.command | ModifierHotkeyLatch.option
        app.testShortcutSample(flags: 0, at: 0)
        app.testShortcutSample(flags: pair, at: 1)
        app.testShortcutSample(flags: pair, at: 1.05)
        app.testShortcutSample(flags: 0, at: 1.08)
        await wait { worker.started }
        worker.complete("The answer is still spoken.")
        await wait { agent.display.phase == .completed }
        XCTAssertEqual(worker.runs, 1); XCTAssertEqual(worker.stops, 0)
        XCTAssertEqual(voice.presses, 1)
        await wait { setup.provider.sessions.count == 1 }
        setup.speech.cancel(); await agent.shutdown()
    }

    func testSteeredNarrationKeepsProgressAndFinalItemsInOrder() async throws {
        let setup = setupSpeech(), worker = ShortcutStopWorker(), voice = ShortcutStopVoice()
        let agent = AgentCoordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, speech: setup.speech, setup: .completedFixture())
        app.attachWindowContext = false
        agent.submit("Original"); await wait { worker.started }
        worker.answerItem("old", text: "Old final.", completed: true)
        app.keyDown()
        let recording = try XCTUnwrap(voice.recordingID)
        app.keyUp(); deliverFinalTranscript("Direction", recordingID: recording, to: app)
        await wait { worker.directions.count == 1 }
        worker.echoDirection()
        worker.answerItem("first", text: "First updated answer.", completed: true)
        worker.answerItem("commentary", text: "", completed: false, phase: "commentary")
        worker.answerDelta("commentary", text: "More progress.")
        worker.answerItem("commentary", text: "More progress.", completed: true, phase: "commentary")
        worker.answerItem("second", text: "", completed: false)
        worker.answerDelta("second", text: "Second updated answer. ")
        await wait { setup.provider.sessions.first?.messages.count == 3 }
        worker.answerItem("second", text: "Second updated answer. Final suffix.", completed: true)
        worker.complete("Old final.\n\nFirst updated answer.\n\nSecond updated answer. Final suffix.")
        await wait { setup.provider.sessions.first?.finishCount == 1 }
        XCTAssertEqual(try XCTUnwrap(setup.provider.sessions.first).messages.map(\.text),
                       ["First updated answer.", "More progress.", "Second updated answer.", "Final suffix."])
        setup.speech.cancel(); await agent.shutdown()
    }

    func testSteeredSpeechNeverRepeatsThePreviousAnswer() async {
        for final in ["Old answer. New direction.", "Old\n\nanswer. New direction."] {
            let setup = setupSpeech()
            setup.speech.begin(automaticSubmissionID: UUID(), omittingPrefix: "Old answer. ")
            setup.speech.receive(delta: "New direction.")
            setup.speech.complete(finalText: final)
            await wait { setup.provider.sessions.first?.finishCount == 1 }
            XCTAssertEqual(setup.provider.sessions[0].messages.map(\.text).joined(), "New direction.")
            setup.speech.cancel()
        }
    }
    func testLocalDeadlineRemainsWithWorkerDuringPreparationWhileRemoteKeepsWatchdog() async {
        for timeout: Double? in [nil, 12] {
            let provider = FakeSpeechProvider()
            provider.firstAudioTimeout = timeout
            var prepared: CheckedContinuation<Void, Never>?
            var deadline: CheckedContinuation<Void, Never>?
            var deadlineCalls = 0
            provider.preparation = { await withCheckedContinuation { prepared = $0 } }
            let coordinator = SpeechCoordinator(makeProvider: { provider }, onPlaying: { _ in },
                onWarning: { _ in }, firstAudioWait: { seconds in
                    XCTAssertEqual(seconds, 12)
                    deadlineCalls += 1
                    await withCheckedContinuation { deadline = $0 }
                })
            coordinator.begin(preload: true)
            coordinator.complete(finalText: "A complete answer.")
            await wait { prepared != nil }
            if timeout != nil { await wait { deadlineCalls == 1 } }
            XCTAssertEqual(deadlineCalls, timeout == nil ? 0 : 1)
            XCTAssertTrue(provider.sessions[0].messages.isEmpty)
            prepared?.resume(); prepared = nil
            await wait { provider.sessions[0].finishCount == 1 }
            coordinator.cancel()
            deadline?.resume(); deadline = nil
        }
    }
    func testPreloadWithoutTextOrAudioAndLazyDefault() async {
        let setup = setupSpeech()
        setup.speech.begin(preload: true)
        await wait { setup.provider.sessions.first?.prepareCount == 1 }
        XCTAssertTrue(setup.provider.sessions[0].messages.isEmpty)
        XCTAssertTrue(setup.players.isEmpty)
        setup.speech.cancel()
        XCTAssertTrue(setup.provider.sessions[0].cancelled)
        setup.speech.begin()
        await wait { setup.provider.sessions.count == 2 }
        XCTAssertEqual(setup.provider.sessions[1].prepareCount, 0)
        setup.speech.cancel()
    }

    func testCancelledPreparationCannotSendBufferedTextOrAffectReplacement() async {
        let setup = setupSpeech()
        var continuation: CheckedContinuation<Void, Never>?
        // Hold preparation while an old answer is buffered and a new turn replaces it.
        setup.provider.preparation = { await withCheckedContinuation { continuation = $0 } }
        setup.speech.begin(preload: true)
        await wait { continuation != nil }
        let old = setup.provider.sessions[0]
        setup.speech.complete(finalText: "Buffered old answer.")
        setup.speech.cancel()
        setup.provider.preparation = nil
        setup.speech.begin(preload: true)
        setup.speech.complete(finalText: "Replacement answer.")
        continuation?.resume()
        await wait { setup.provider.sessions.count == 2 && setup.provider.sessions[1].finishCount == 1 }
        XCTAssertTrue(old.cancelled)
        XCTAssertTrue(old.messages.isEmpty)
        XCTAssertEqual(setup.provider.sessions[1].prepareCount, 1)
        XCTAssertEqual(setup.provider.sessions[1].messages.count, 1)
        setup.speech.cancel()
    }

    func testBoundedPolicyHoldsIncompleteTextAndCompletesWithoutIsolatedTail() async {
        let setup = setupSpeech()
        setup.provider.segmentationPolicy = .boundedClauses
        setup.speech.begin()
        let prefix = "I can help you compare these options and choose a reliable approach "
        setup.speech.receive(delta: prefix)
        await wait { !setup.provider.sessions.isEmpty }
        // Explicitly wait beyond the legacy timer. A new provider policy must
        // not manufacture a phrase merely to win first-audio latency.
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(setup.provider.sessions[0].messages.isEmpty)
        setup.speech.receive(delta: "to keep the voice connected.")
        setup.speech.complete(finalText: prefix + "to keep the voice connected.")
        await wait { setup.provider.sessions[0].finishCount == 1 }
        XCTAssertEqual(setup.provider.sessions[0].messages.map(\.text), [prefix + "to keep the voice connected."])
        XCTAssertEqual(setup.provider.sessions[0].messages.first?.boundary, .sentence)
        setup.speech.cancel()
    }

    func testManualPlaybackCompletionAndCancellationClearSelectionOnce() async {
        let setup = setupSpeech()
        // No begin: neither deltas nor terminal text may open the speech provider.
        setup.speech.receive(delta: "Automatic output")
        setup.speech.complete(finalText: "Automatic output")
        XCTAssertTrue(setup.provider.sessions.isEmpty)
        setup.speech.begin()
        setup.speech.complete(finalText: "Manually selected response.")
        await wait { !setup.provider.sessions.isEmpty }
        await setup.provider.sessions[0].emitAudio()
        await wait { setup.provider.sessions[0].finishCount == 1 }
        setup.provider.sessions[0].finishRemote()
        await wait { !setup.players.isEmpty && setup.players[0].finishCount == 1 }
        setup.players[0].completePlayback()
        XCTAssertEqual(setup.finished, 1)
        XCTAssertEqual(setup.provider.sessions[0].playbackFinishedCount, 1)
        setup.speech.cancel()
        XCTAssertEqual(setup.finished, 1)
        setup.speech.begin(); setup.speech.cancel()
        XCTAssertEqual(setup.finished, 2)
    }

    func testSpeechStartsFromRawStreamingTextBeforeCodexCompletes() async {
        let setup = setupSpeech()
        setup.speech.begin()
        await wait { !setup.provider.sessions.isEmpty }
        setup.speech.receive(delta: "A properly complete sentence that can be spoken. ")
        await wait { setup.provider.sessions[0].messages.count == 1 }
        XCTAssertEqual(setup.provider.sessions[0].messages[0].flush, true)
        XCTAssertTrue(setup.provider.sessions[0].messages[0].text.hasPrefix("A properly complete"))
        XCTAssertEqual(setup.provider.sessions[0].finishCount, 0, "Do not wait for final answer to send text")

        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(setup.events, [true], "Speaking activates only when audio reaches the player")
        setup.speech.receive(delta: " This is a second sentence.")
        setup.speech.complete(finalText: "A properly complete sentence that can be spoken. This is a second sentence.")
        await wait { setup.provider.sessions[0].finishCount == 1 }
        setup.provider.sessions[0].finishRemote()
        await wait { setup.players[0].finishCount == 1 }
        XCTAssertEqual(setup.warnings.compactMap { $0 }, [])
        setup.players[0].completePlayback()
        XCTAssertNil(setup.speech.turnID, "Completed playback must release its turn and idle suppression")
    }

    func testNewTurnImmediatelyStopsAudioAndRejectsLateOldPackets() async {
        let setup = setupSpeech()
        setup.speech.begin()
        setup.speech.receive(delta: "This is one answer being spoken aloud.")
        await wait { setup.provider.sessions.count == 1 }
        await setup.provider.sessions[0].emitAudio()
        XCTAssertEqual(setup.events, [true])
        let obsolete = setup.provider.sessions[0]

        setup.speech.cancel() // equivalent to shortcut-down cancellation
        XCTAssertEqual(setup.players[0].stopCount, 1)
        XCTAssertTrue(obsolete.cancelled)
        XCTAssertEqual(setup.events, [true, false])
        setup.speech.begin()
        await wait { setup.provider.sessions.count == 2 }
        await obsolete.emitAudio()
        obsolete.fail(.connection)
        obsolete.finishRemote()
        XCTAssertEqual(setup.players[0].appended, 1)
        XCTAssertEqual(setup.players.count, 1, "Late chunks must not construct a player for the new turn")
        XCTAssertTrue(setup.warnings.compactMap { $0 }.isEmpty)
        setup.speech.cancel()
    }

    func testEmptyFinalAnswerStopsWithoutFinishingRemoteOrSpokenAudio() async {
        let setup = setupSpeech()
        setup.speech.begin()
        await wait { !setup.provider.sessions.isEmpty }
        setup.speech.complete(finalText: "")
        XCTAssertNil(setup.speech.turnID)
        XCTAssertTrue(setup.provider.sessions[0].cancelled)
        XCTAssertTrue(setup.players.isEmpty, "Silent turns never create an audio engine")
    }

    func testFormattingAppliesToStreamedAndManualFinalOnlySpeech() async throws {
        let source = "## Answer\n\n**Ready**.\n\n```swift\nprivate_code()\n```\n\nRead [the documentation](https://example.org/path).\n"
        for policy in [SpeechSegmentationPolicy.adaptive, .boundedClauses] {
            var outputs = [String]()
            for streaming in [false, true] {
                let setup = setupSpeech()
                setup.provider.segmentationPolicy = policy
                setup.speech.begin()
                if streaming { for character in source { setup.speech.receive(delta: String(character)) } }
                setup.speech.complete(finalText: source)
                await wait { setup.provider.sessions.first?.finishCount == 1 }
                let session = try XCTUnwrap(setup.provider.sessions.first)
                let output = session.messages.map(\.text).joined(separator: " ")
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                outputs.append(output)
                XCTAssertTrue(output.contains("See the code in the conversation."), output)
                XCTAssertTrue(output.contains("the documentation"), output)
                XCTAssertFalse(output.contains("private_code")); XCTAssertFalse(output.contains("https://"))
                XCTAssertTrue(setup.players.isEmpty, "Formatting must not allocate a native audio engine")
                setup.speech.cancel()
            }
            XCTAssertEqual(outputs.first, outputs.last)
        }
    }

    func testCancellationDiscardsHeldMarkdownWithoutContaminatingReplacement() async throws {
        for policy in [SpeechSegmentationPolicy.adaptive, .boundedClauses] {
            for held in ["Read [private](https://private.example", "```swift\nprivate_code()", "| Private | Secret |\n| ---", "| Private | Secret |\n| --- | --- |\n| A | B |\n", "1. **Unfinished"] {
                let setup = setupSpeech()
                setup.provider.segmentationPolicy = policy
                setup.speech.begin()
                setup.speech.receive(delta: held)
                await wait { setup.provider.sessions.count == 1 }
                let old = setup.provider.sessions[0]
                setup.speech.cancel()
                setup.speech.begin()
                setup.speech.complete(finalText: "A clean replacement answer.")
                await wait { setup.provider.sessions.count == 2 && setup.provider.sessions[1].finishCount == 1 }
                let fresh = setup.provider.sessions[1]
                XCTAssertEqual(fresh.messages.map(\.text).joined(separator: " "), "A clean replacement answer.")
                await old.emitAudio(); old.finishRemote(); old.fail(.connection)
                XCTAssertTrue(old.cancelled); XCTAssertTrue(setup.players.isEmpty)
                XCTAssertTrue(setup.warnings.compactMap { $0 }.isEmpty)
                setup.speech.cancel()
            }
        }
    }

    func testDecorativeEmojiOnlyAnswerIsSilentWithoutAudioOrRemoteFinish() async throws {
        for policy in [SpeechSegmentationPolicy.adaptive, .boundedClauses] {
            let setup = setupSpeech()
            setup.provider.segmentationPolicy = policy
            setup.speech.begin()
            await wait { setup.provider.sessions.count == 1 }
            setup.speech.complete(finalText: "🎉 😊 👨‍👩‍👧‍👦")
            XCTAssertFalse(setup.speech.isBusy)
            XCTAssertTrue(setup.provider.sessions[0].cancelled)
            XCTAssertEqual(setup.provider.sessions[0].finishCount, 0)
            XCTAssertTrue(setup.players.isEmpty)
        }
    }

    func testFormattingFallbackEmitsOneContentFreeDiagnostic() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), provider = FakeSpeechProvider()
        let speech = SpeechCoordinator(makeProvider: { provider }, onPlaying: { _ in }, onWarning: { _ in }, diagnostics: store)
        speech.begin(context: store.context(interaction: UUID()))
        speech.receive(delta: "A ")
        speech.receive(delta: "complete first sentence. | Secret | Amount |\n| ---")
        speech.complete(finalText: "A complete first sentence. | Secret | Amount |\n| ---")
        speech.complete(finalText: "Late duplicate")
        await wait { provider.sessions.first?.finishCount == 1 }
        speech.cancel(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap { url in
                try Data(contentsOf: url).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        let fallback = rows.filter { $0.event == "speechFormattingFallback" }
        XCTAssertEqual(fallback.count, 1)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(fallback), as: UTF8.self).contains("Secret"))
        XCTAssertNotNil(fallback.first?.context.playbackID)
    }

    func testSelectedProviderTagCapabilityIsFrozenForSpeechTurn() async throws {
        let setup = setupSpeech()
        setup.provider.supportedTextTags = ["[chuckle]"]
        setup.speech.begin()
        setup.provider.supportedTextTags = [] // A live setting cannot rewrite this speech turn.
        setup.speech.complete(finalText: "**Hello** [chuckle] welcome.")
        await wait { setup.provider.sessions.first?.finishCount == 1 }
        XCTAssertEqual(try XCTUnwrap(setup.provider.sessions.first).messages.map(\.text).joined(separator: " "), "Hello [chuckle] welcome.")
        setup.speech.cancel()
        setup.speech.begin()
        setup.speech.complete(finalText: "**Hello** [chuckle] welcome.")
        await wait { setup.provider.sessions.count == 2 && setup.provider.sessions[1].finishCount == 1 }
        XCTAssertEqual(setup.provider.sessions[1].messages.map(\.text).joined(separator: " "), "Hello chuckle welcome.")
        setup.speech.cancel()
    }

    func testProviderFailureDoesNotBecomeCodexFailure() async {
        let setup = setupSpeech()
        setup.speech.begin()
        await wait { !setup.provider.sessions.isEmpty }
        setup.provider.sessions[0].fail(.connection)
        XCTAssertNil(setup.speech.turnID)
        XCTAssertEqual(setup.warnings.compactMap { $0 }, [SpeechFailure.connection.userMessage])
        XCTAssertTrue(setup.players.isEmpty)
    }

    func testCancellationDuringLateProviderConnectionRejectsStaleSession() async {
        let provider = FakeSpeechProvider()
        provider.connectDelay = .milliseconds(110)
        let setup = setupSpeech(provider: provider)
        setup.speech.begin()
        setup.speech.cancel()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(setup.speech.turnID)
        XCTAssertTrue(setup.players.isEmpty)
        XCTAssertTrue(setup.provider.sessions.isEmpty || setup.provider.sessions[0].cancelled)
    }

    func testWordBoundaryTimerEmitsWithoutWaitingForFinalAnswer() async {
        let setup = setupSpeech()
        setup.speech.begin()
        await wait { !setup.provider.sessions.isEmpty }
        setup.speech.receive(delta: "This fairly long and meaningful phrase should be spoken promptly even if the model is not using punctuation yet")
        await wait { setup.provider.sessions[0].messages.count > 0 }
        XCTAssertEqual(setup.provider.sessions[0].finishCount, 0)
        setup.speech.cancel()
    }

    func testRemoteFinalWithoutAudioReportsSpeechOnlyWarning() async {
        let setup = setupSpeech()
        setup.speech.begin()
        await wait { !setup.provider.sessions.isEmpty }
        setup.speech.complete(finalText: "A short but complete text answer.")
        await wait { setup.provider.sessions[0].finishCount == 1 }
        setup.provider.sessions[0].finishRemote()
        XCTAssertEqual(setup.warnings.compactMap { $0 }, [SpeechFailure.invalidAudio.userMessage])
        XCTAssertTrue(setup.players.isEmpty)
        XCTAssertNil(setup.speech.turnID)
    }

    func testLengthWarningIsPublishedOnlyOnceAcrossManyDeltas() async {
        let setup = setupSpeech()
        setup.speech.begin()
        setup.speech.receive(delta: String(repeating: "word ", count: 1400))
        setup.speech.receive(delta: String(repeating: "extra ", count: 100))
        XCTAssertEqual(setup.warnings.compactMap { $0 }.filter { $0.contains("limited") }.count, 1)
        setup.speech.cancel()
    }

    private func setupSpeech(provider: FakeSpeechProvider = FakeSpeechProvider()) -> TestSpeech {
        let setup = TestSpeech(provider: provider)
        setup.speech = SpeechCoordinator(
            makeProvider: { setup.provider },
            makePlayer: { gain, playing, failure in
                setup.gains.append(gain)
                let player = FakeSpeechPlayer(onPlaying: playing, onFailure: failure)
                setup.players.append(player)
                return player
            },
            onPlaying: { setup.events.append($0) },
            onWarning: { setup.warnings.append($0) },
            onFinished: { setup.finished += 1 }
        )
        return setup
    }

    private func deliverFinalTranscript(_ text: String, recordingID: UUID, to app: AppCoordinator) {
        // The recorder publishes ready before its callback. Idle means the
        // capture was cancelled or retired and releases the recording binding.
        app.testVoiceDisplay(.init(phase: .ready, transcript: text))
        app.testVoiceTranscript(text, recordingID: recordingID)
    }

    func testBluetoothDisconnectBeforeFirstAudioPausesWithoutSpeakingOutLoud() async throws {
        let provider = FakeSpeechProvider()
        let routeMonitor = FakeAudioOutputRouteMonitor(route: .privateAudio)
        var players = [FakeSpeechPlayer]()
        var warnings = [String?]()
        var beatFallbacks = 0
        let speech = SpeechCoordinator(
            makeProvider: { provider },
            makePlayer: { _, onPlaying, onFailure in
                let player = FakeSpeechPlayer(onPlaying: onPlaying, onFailure: onFailure)
                players.append(player)
                return player
            },
            outputRouteMonitor: routeMonitor,
            onPlaying: { _ in },
            onWarning: { warnings.append($0) }
        )
        speech.onBeatFallback = { beatFallbacks += 1 }
        speech.begin()
        speech.receive(delta: "Hello from Oko.")
        await wait { !provider.sessions.isEmpty }
        let session = try XCTUnwrap(provider.sessions.first)

        // Earbuds power off while Oko is still thinking, before first PCM arrives.
        routeMonitor.transition(to: .builtInSpeaker)
        await session.emitAudio()

        XCTAssertTrue(players.isEmpty, "Must never open speaker playback after headphones disconnect")
        XCTAssertNil(speech.failure, "Headphone disconnect is a privacy pause, not a playback error")
        XCTAssertEqual(beatFallbacks, 1)
        XCTAssertEqual(warnings.last ?? nil, "Audio paused — headphones disconnected.")
    }

    func testBluetoothDisconnectMidPlaybackPausesCleanlyEvenWhenEngineConfigChangesFirst() async throws {
        let provider = FakeSpeechProvider()
        let routeMonitor = FakeAudioOutputRouteMonitor(route: .privateAudio)
        var players = [FakeSpeechPlayer]()
        var warnings = [String?]()
        var beatFallbacks = 0
        let speech = SpeechCoordinator(
            makeProvider: { provider },
            makePlayer: { _, onPlaying, onFailure in
                let player = FakeSpeechPlayer(onPlaying: onPlaying, onFailure: onFailure)
                players.append(player)
                return player
            },
            outputRouteMonitor: routeMonitor,
            onPlaying: { _ in },
            onWarning: { warnings.append($0) }
        )
        speech.onBeatFallback = { beatFallbacks += 1 }
        speech.begin()
        speech.receive(delta: "Speaking into your earbuds.")
        await wait { !provider.sessions.isEmpty }
        let session = try XCTUnwrap(provider.sessions.first)
        await session.emitAudio()
        let player = try XCTUnwrap(players.first)
        XCTAssertTrue(speech.isPlaying)

        // Simulate macOS switching default output to built-in speakers and firing
        // AVAudioEngineConfigurationChange (.playback) before the CoreAudio listener fires.
        routeMonitor.currentRoute = .builtInSpeaker
        player.onFailure(.playback)

        XCTAssertFalse(speech.isPlaying)
        XCTAssertEqual(player.stopCount, 1)
        XCTAssertNil(speech.failure, "Privacy disconnect must not surface a playback error")
        XCTAssertEqual(beatFallbacks, 1)
        XCTAssertEqual(warnings.last ?? nil, "Audio paused — headphones disconnected.")
    }

    private func wait(_ condition: @escaping @MainActor () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Condition never became true", file: file, line: line)
    }
}

@MainActor
private final class FakeAudioOutputRouteMonitor: AudioOutputRouteMonitoring {
    var currentRoute: AudioOutputRouteKind?
    private var onChange: (@MainActor (AudioOutputRouteKind?) -> Void)?
    init(route: AudioOutputRouteKind?) { self.currentRoute = route }
    func start(onChange: @escaping @MainActor (AudioOutputRouteKind?) -> Void) { self.onChange = onChange }
    func stop() { onChange = nil }
    func transition(to next: AudioOutputRouteKind?) {
        currentRoute = next
        onChange?(next)
    }
}

@MainActor
private final class HandsFreeVoice: VoiceInteractionHandling {
    var recordingID: UUID?
    var presses = 0, releases = 0, cancellations = 0, handsFree = 0
    var onPress: (() -> Void)?
    private var turnEnd: (@MainActor (LiveTurnEnd) -> Void)?
    func setTrace(_ trace: InteractionTraceSession?) {}
    func press() { presses += 1; recordingID = UUID(); onPress?() }
    func release() { releases += 1 }
    func cancel() { cancellations += 1; recordingID = nil }
    private var onPause: (@MainActor () -> Void)?
    func listenHandsFree(onPause: @escaping @MainActor () -> Void,
                         onTurnEnd: @escaping @MainActor (LiveTurnEnd) -> Void) -> Bool {
        handsFree += 1; self.onPause = onPause; turnEnd = onTurnEnd; return true
    }
    func pause() { onPause?() }
    func endTurn(_ end: LiveTurnEnd) { turnEnd?(end) }
    private var onHeard: (@MainActor (TalkOver) -> Void)?
    private(set) var oko: (@MainActor () -> OkosVoice)?
    var standingBy: Bool { onHeard != nil }
    func standBy(oko: @escaping @MainActor () -> OkosVoice, onHeard: @escaping @MainActor (TalkOver) -> Void) {
        self.oko = oko; self.onHeard = onHeard
    }
    func standDown() { onHeard = nil; oko = nil }
    /// What the open microphone hears while it stands by.
    func hear(_ heard: TalkOver) { onHeard?(heard) }
}

private final class ShortcutStopVoice: VoiceInteractionHandling {
    var recordingID: UUID?
    var presses = 0, releases = 0, cancellations = 0
    var onPress: (() -> Void)?
    func setTrace(_ trace: InteractionTraceSession?) {}
    func press() { presses += 1; recordingID = UUID(); onPress?() }
    func release() { releases += 1 }
    func cancel() { cancellations += 1; recordingID = nil }
}

/// A screen that changes while someone talks. A capture reads what is on it at that moment.
private final class ScreenFixture: WindowContextCapturing, @unchecked Sendable {
    private let lock = NSLock()
    private var state = (showing: "", stuck: false, captures: 0)
    var showing: String { get { lock.withLock { state.showing } } set { lock.withLock { state.showing = newValue } } }
    /// Captures do not finish until they are given up.
    var stuck: Bool { get { lock.withLock { state.stuck } } set { lock.withLock { state.stuck = newValue } } }
    var captures: Int { lock.withLock { state.captures } }

    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        let now = lock.withLock { state.captures += 1; return state }
        if now.stuck { try await Task.sleep(for: .seconds(60)) }
        var packet = WindowContextPacket(source: source, invokedAt: invokedAt)
        packet.focusedField = .init(signature: .init(role: "AXTextArea"), text: .init(status: "available", text: now.showing, startUTF16: 0),
                                     selection: .init(status: "unavailable", startUTF16: 0, lengthUTF16: 0, text: ""))
        return .init(packet: packet, image: .init(png: Data([1, 2, 3]), width: 800, height: 600, capturedAt: invokedAt))
    }
}

@MainActor
private final class ShortcutStopWorker: AgentRunning {
    /// What each request and each addition to it showed of the screen.
    private(set) var screens = [[String]]()
    private(set) var attachments = [AgentAttachment]()
    private func see(_ sent: [AgentAttachment]) {
        attachments += sent
        screens.append(sent.map { $0.context?.capturedScreenshot == nil ? "no picture" : $0.context?.focusedField?.text.text ?? "" })
    }
    var started = false, stops = 0, runs = 0
    var directions = [String]()
    private var directionID: UUID?
    private var content: (@MainActor (AgentClientEvent) -> Void)?
    private var delta: (@MainActor (String) -> Void)?
    private var waiter: CheckedContinuation<(text: String, threadID: String), Error>?
    func observeContent(_ handler: @escaping @MainActor (AgentClientEvent) -> Void) { content = handler }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        started = true; runs += 1; delta = onDelta
        content?(.inputSent); content?(.turnStarted("shortcut-turn")); onWorking()
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL, onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        see(attachments)
        return try await run(prompt: prompt, threadID: threadID, scene: scene, workspace: workspace, onDelta: onDelta, onWorking: onWorking)
    }
    func emitLate() { delta?("Obsolete answer") }
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL, onDispatched: @escaping @MainActor () -> Void) async throws {
        see(attachments); directions.append(prompt); directionID = inputID; onDispatched()
    }
    func echoDirection() {
        guard let directionID else { return }
        content?(.item(turnID: "shortcut-turn", value: .object(["id": .string("direction"), "clientId": .string(directionID.uuidString), "type": .string("userMessage"), "content": .array([.object(["type": .string("text"), "text": .string(directions.last ?? "")])])]), completed: true))
    }
    func answerItem(_ id: String, text: String, completed: Bool, phase: String = "final_answer") {
        content?(.item(turnID: "shortcut-turn", value: .object(["id": .string(id), "type": .string("agentMessage"), "text": .string(text), "phase": .string(phase)]), completed: completed))
    }
    func answerDelta(_ id: String, text: String) {
        content?(.itemDelta(turnID: "shortcut-turn", itemID: id, kind: "agentMessage", delta: text)); delta?(text)
    }
    func complete(_ text: String) { waiter?.resume(returning: (text, "fixture-thread")); waiter = nil }
    func stop() {
        stops += 1
        let pending = waiter; waiter = nil
        pending?.resume(throwing: AgentError.interrupted)
    }
}

@MainActor
private final class TestSpeech {
    var gains: [Float] = []
    var finished = 0
    let provider: FakeSpeechProvider
    var speech: SpeechCoordinator!
    var players = [FakeSpeechPlayer]()
    var events = [Bool]()
    var warnings = [String?]()
    init(provider: FakeSpeechProvider) { self.provider = provider }
}

@MainActor
private final class FakeSpeechProvider: SpeechStreamingProvider {
    var playbackGain: Float = 1
    var sessions = [FakeSpeechSession]()
    var segmentationPolicy: SpeechSegmentationPolicy = .adaptive
    var firstAudioTimeout: Double? = 12
    var supportedTextTags: Set<String> = []
    var connectDelay: Duration = .zero
    var preparation: (@MainActor () async throws -> Void)?
    func connect(onAudio: @escaping @MainActor (Data) async -> Void,
                 onFinished: @escaping @MainActor () -> Void,
                 onFailure: @escaping @MainActor (SpeechFailure) -> Void)
        async throws -> any SpeechTextSession {
        if connectDelay > .zero { try? await Task.sleep(for: connectDelay) }
        let session = FakeSpeechSession(onAudio: onAudio, onFinished: onFinished, onFailure: onFailure)
        session.preparation = preparation
        sessions.append(session)
        return session
    }
}

@MainActor
private final class FakeSpeechSession: SpeechTextSession {
    struct Message { let text: String; let flush: Bool; let boundary: SpeechPhrase.Boundary }
    var messages = [Message]()
    var prepareCount = 0
    var preparation: (@MainActor () async throws -> Void)?
    var finishCount = 0
    var messageFlushes = 0
    var playbackFinishedCount = 0
    var cancelled = false
    let onAudio: @MainActor (Data) async -> Void
    let onFinished: @MainActor () -> Void
    let onFailure: @MainActor (SpeechFailure) -> Void
    init(onAudio: @escaping @MainActor (Data) async -> Void,
         onFinished: @escaping @MainActor () -> Void,
         onFailure: @escaping @MainActor (SpeechFailure) -> Void) {
        self.onAudio = onAudio
        self.onFinished = onFinished
        self.onFailure = onFailure
    }
    func prepare() async throws { prepareCount += 1; try await preparation?() }
    func send(_ phrase: SpeechPhrase, flush: Bool) async throws { messages.append(.init(text: phrase.text, flush: flush, boundary: phrase.boundary)) }
    func finish() async throws { finishCount += 1 }
    func flushMessage() async throws { messageFlushes += 1 }
    func playbackFinished() { playbackFinishedCount += 1; cancel() }
    func cancel() { cancelled = true }
    func emitAudio() async { await onAudio(Data(repeating: 1, count: 4_800)) }
    func finishRemote() { onFinished() }
    func fail(_ reason: SpeechFailure) { onFailure(reason) }
}

@MainActor
private final class FakeSpeechPlayer: SpeechAudioPlaying {
    private var active = false
    let onPlaying: @MainActor (Bool) -> Void
    let onFailure: @MainActor (SpeechFailure) -> Void
    var appended = 0
    var stopCount = 0
    var finishCount = 0
    var calls = [String]()
    init(onPlaying: @escaping @MainActor (Bool) -> Void,
         onFailure: @escaping @MainActor (SpeechFailure) -> Void) {
        self.onPlaying = onPlaying
        self.onFailure = onFailure
    }
    func hold() { calls.append("hold") }
    func resume() { calls.append("resume") }
    func appendPCM(_ bytes: Data) async throws {
        appended += 1
        calls.append("append")
        if !active { active = true; onPlaying(true) }
    }
    func finish() throws { finishCount += 1 }
    func stop() { stopCount += 1; if active { active = false; onPlaying(false) } }
    func completePlayback() { if active { active = false; onPlaying(false) } }
}
