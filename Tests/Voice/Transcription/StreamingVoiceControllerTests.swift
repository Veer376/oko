import AVFoundation
import Foundation
import XCTest
@testable import Oko

@MainActor
final class StreamingVoiceControllerTests: XCTestCase {
    func testLongRecordingContinuesUntilReleaseOrCancel() async {
        for cancel in [false, true] {
            var delivered = [String]()
            let recorder = CaptureFixture()
            let controller = StreamingVoiceController(
                recorder: recorder, provider: TranscriberFixture(channel: FakeLiveChannel()),
                publish: { _ in }, onFinalTranscript: { text, _ in delivered.append(text) })
            controller.press()
            await wait { recorder.didStart }
            for duration in [119.0, 120.0, 121.0, 3_600.0] {
                recorder.emit(.frames(duration: duration, rms: 0.3, hasSignal: true))
                XCTAssertEqual(controller.display.phase, .listening)
                XCTAssertEqual(controller.display.elapsed, duration)
                XCTAssertTrue(controller.display.microphoneActive)
                XCTAssertTrue(recorder.isActive)
                XCTAssertTrue(delivered.isEmpty)
            }
            if cancel {
                controller.cancel()
                XCTAssertEqual(controller.display.phase, .idle)
                XCTAssertTrue(delivered.isEmpty)
            } else {
                controller.release()
                await wait { controller.display.phase == .ready }
                XCTAssertEqual(delivered, ["Final local transcript"])
                controller.cancel()
            }
            XCTAssertTrue(recorder.halted)
        }
    }

    func testTalkingOverTheAnswerIsReadByParakeetAndOpensTheNextRecording() async {
        let script = TalkOverScript(["Hey then", "wait what about tomorrow"])
        let conversation = ConversationFixture()
        let voice = StreamingVoiceController(recorder: CaptureFixture(), conversation: conversation,
                                             provider: TalkOverTranscriber(script: script), publish: { _ in })
        var heard = [TalkOver]()
        voice.standBy(oko: { .init(text: "Hey there! What can I help you with? ") }, onHeard: { heard.append($0) })
        conversation.hear(.echo, 0.3); conversation.hear(.quiet, 0.4)
        await wait { heard == [.began, .nobody] }
        conversation.hear(.loud, 0.4); conversation.hear(.quiet, 0.4)
        await wait { heard.contains(.person) }
        let checked = await script.checked
        XCTAssertEqual(checked.count, 2)
        XCTAssertNil(conversation.beginsAgo)
        voice.press()
        // The 0.8 s since the voice began and its lead-in: the words are part of the recording.
        XCTAssertEqual(conversation.beginsAgo ?? 0, 0.95, accuracy: 0.05)
        let events = heard.count
        conversation.hear(.loud, 0.4)
        XCTAssertEqual(heard.count, events, "Later talking belongs to the recording")
        voice.cancel()
    }

    func testAMicrophoneThatHearsOkoWithoutEchoCancellationGetsIt() async {
        let script = TalkOverScript(["quick brief", "quick brief"])
        let conversation = ConversationFixture()
        conversation.cancelsEcho = false
        let voice = StreamingVoiceController(recorder: CaptureFixture(), conversation: conversation,
                                             provider: TalkOverTranscriber(script: script), publish: { _ in })
        var heard = [TalkOver]()
        for answer in 1...2 {
            voice.standBy(oko: { .init(text: "Here's a quick brief. ") }, onHeard: { heard.append($0) })
            XCTAssertFalse(conversation.wasToldItHearsOko)
            conversation.hear(.loud, 0.3); conversation.hear(.quiet, 0.4)
            await wait { await script.checked.count == answer }
            for _ in 0..<20 { await Task.yield() }
        }
        XCTAssertEqual(heard, [], "Its own words neither pause nor stop it")
        voice.standBy(oko: { .init() }, onHeard: { heard.append($0) })
        XCTAssertTrue(conversation.wasToldItHearsOko)
    }

    func testTheNextRecordingWaitsForARunningReadingBecauseParakeetServesOneSession() async {
        let script = TalkOverScript(["Hey then"], finishDelayMillis: 80)
        let conversation = ConversationFixture()
        let voice = StreamingVoiceController(recorder: CaptureFixture(), conversation: conversation,
                                             provider: TalkOverTranscriber(script: script), publish: { _ in })
        voice.standBy(oko: { .init(text: "Hey there! ") }, onHeard: { _ in })
        conversation.hear(.echo, 0.3); conversation.hear(.quiet, 0.4)
        await wait { await script.steps == ["connect"] }
        voice.press()
        await wait { await script.steps.count == 3 }
        let steps = await script.steps
        XCTAssertEqual(steps, ["connect", "finish", "connect"])
        voice.cancel()
    }

    func testNoFrameReleaseCancelsWithoutFinalizationOrSubmissionAndCanRepress() async {
        let microphone = CaptureFixture()
        microphone.fixture = WAVEncoding.encode([])
        let channel = FakeLiveChannel()
        let emitter = TranscriptEventsFixture()
        var delivered = [String]()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: TranscriberFixture(channel: channel, events: emitter)) { _ in }
            onFinalTranscript: { text, _ in delivered.append(text) }
        voice.press()
        await wait { microphone.didStart && voice.display.warning == nil }
        let old = voice.sessionID!
        voice.release()
        XCTAssertTrue(microphone.halted)
        await wait { voice.display.phase == .idle }
        await emitter.emit(.snapshot(.init(text: "Late text must not submit", provisional: false, revision: 1)), session: old)
        await Task.yield()
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertTrue(voice.display.transcript.isEmpty)
        let finishes = await channel.finishCount()
        let bytes = await channel.totalAudioBytes()
        XCTAssertEqual(finishes, 0)
        XCTAssertEqual(bytes, 0)
        microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 5_000))
        voice.press()
        await wait { microphone.starts == 2 && voice.display.warning == nil }
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(delivered, ["Final local transcript"])
        voice.cancel()
    }

    func testReleaseDuringPendingStartupIsNeutralAndLateStartupCannotReviveIt() async {
        let microphone = CaptureFixture()
        microphone.delayStart = true
        let channel = FakeLiveChannel()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: TranscriberFixture(channel: channel, connectionDelayMillis: 150)) { _ in }
            onFinalTranscript: { _, _ in XCTFail("Cancelled startup must not submit") }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        XCTAssertEqual(voice.display.phase, .idle)
        XCTAssertTrue(microphone.halted)
        microphone.completeStart()
        try? await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(voice.display.phase, .idle)
        XCTAssertFalse(voice.display.microphoneActive)
        let finishes = await channel.finishCount()
        XCTAssertEqual(finishes, 0)
    }

    func testParakeetShortClipsAreDiscardedAndExactMinimumCanSubmit() async throws {
        let minimum = try XCTUnwrap(ParakeetTranscriber(runtime: .init()).minimumFinalAudioFrames)
        XCTAssertEqual(minimum, 4_800)
        let microphone = CaptureFixture()
        let channel = FakeLiveChannel(finalText: "Parakeet fixture")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = InteractionTraceStore(writer: TraceFileWriter(directory: directory), persistLegacy: false)
        var delivered = [String]()
        let voice = StreamingVoiceController(recorder: microphone, provider: TranscriberFixture(
            channel: channel, minimumFinalAudioFrames: minimum
        )) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        for (index, count) in [11, 1_611, minimum - 1, minimum].enumerated() {
            microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: count))
            let trace = store.begin(conversationID: UUID(), provider: "parakeet", trigger: .shortcut)
            voice.setTrace(trace)
            voice.press()
            await wait { microphone.starts == index + 1 }
            voice.release()
            if count < minimum {
                await wait { voice.display.phase == .idle }
                XCTAssertEqual(voice.display, VoiceDisplay())
                XCTAssertNil(voice.sessionID)
                XCTAssertEqual(store.records(for: trace.id).last?.event, .transcriptionTooShort)
                XCTAssertTrue(delivered.isEmpty)
                let finishes = await channel.finishCount()
                let bytes = await channel.totalAudioBytes()
                XCTAssertEqual(finishes, 0)
                XCTAssertEqual(bytes, 0)
            } else {
                await wait { voice.display.phase == .ready }
                XCTAssertEqual(delivered, ["Parakeet fixture"])
                let bytes = await channel.totalAudioBytes()
                XCTAssertEqual(bytes, minimum * 2)
            }
        }
        voice.cancel()
    }

    func testCaptureReadyWhileTranscriptionConnectionIsStillLoading() async {
        let microphone = CaptureFixture()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: TranscriberFixture(channel: FakeLiveChannel(), connectionDelayMillis: 60_000)) { _ in }
        voice.press()
        await wait { microphone.didStart }
        microphone.emit(.captureStarted(frameCount: 160))
        XCTAssertTrue(voice.display.microphoneActive)
        XCTAssertEqual(voice.display.phase, .preparing, "Provider is still connecting; capture readiness is independent")
        voice.cancel()
    }

    func testCaptureReadyDoesNotRequireSpeechOrHealthBatchAndCannotReviveCancelledSession() async {
        let microphone = CaptureFixture()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: TranscriberFixture(channel: FakeLiveChannel())) { _ in }
        voice.press()
        await wait { microphone.didStart }
        XCTAssertFalse(voice.display.microphoneActive)
        microphone.emit(.captureStarted(frameCount: 160))
        XCTAssertTrue(voice.display.microphoneActive)
        XCTAssertEqual(voice.display.elapsed, 0)
        voice.cancel()
        microphone.emit(.captureStarted(frameCount: 160))
        XCTAssertFalse(voice.display.microphoneActive)
    }

    func testMicrophoneActivityRequiresActualFramesAfterEngineStart() async {
        let microphone = CaptureFixture()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: TranscriberFixture(channel: FakeLiveChannel())) { _ in }
        voice.press()
        await wait { microphone.didStart }
        XCTAssertFalse(voice.display.microphoneActive)
        microphone.emit(.frames(duration: 0.2, rms: 0.1, hasSignal: true))
        XCTAssertTrue(voice.display.microphoneActive)
        voice.cancel()
    }

    func testShortRecordingFinalizes() async {
        let microphone = CaptureFixture()
        microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 5_000))
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let voice = StreamingVoiceController(
            recorder: microphone, provider: TranscriberFixture(channel: channel)
        ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(delivered, ["Final local transcript"])
        let bytes = await channel.totalAudioBytes()
        let finishes = await channel.finishCount()
        XCTAssertEqual(bytes, microphone.fixture.frameCount * 2)
        XCTAssertEqual(finishes, 1)
        voice.cancel()
    }

    func testFinalFailuresForShortAndLongRecordingsStayLocal() async {
        for frames in [16_000, 48_000] {
            for failure in [TranscriptionError.localTimeout, .localInference, .localBacklog] {
                let microphone = CaptureFixture()
                microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: frames))
                let channel = FakeLiveChannel(finishFailure: failure)
                var delivered = [String]()
                let voice = StreamingVoiceController(
                    recorder: microphone, provider: TranscriberFixture(channel: channel)
                ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
                voice.press()
                await wait { microphone.didStart }
                voice.release()
                await wait { voice.display.phase == .failed }
                XCTAssertTrue(delivered.isEmpty)
                XCTAssertFalse(voice.display.microphoneActive)
                XCTAssertEqual(voice.display.warning, failure.userMessage)
                XCTAssertEqual(voice.display.failureCategory, .localTranscription)
                let finishes = await channel.finishCount()
                XCTAssertEqual(finishes, 1)
                voice.cancel()
            }
        }
    }

    func testLateConnectionFailureAfterReleasePreservesActualError() async {
        let microphone = CaptureFixture()
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let voice = StreamingVoiceController(
            recorder: microphone,
            provider: TranscriberFixture(channel: channel, failing: true, connectionDelayMillis: 120)
        ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { voice.display.phase == .failed }
        XCTAssertEqual(voice.display.warning, TranscriptionError.localModelLoad.userMessage)
        XCTAssertEqual(voice.display.failureCategory, .localTranscription)
        XCTAssertTrue(delivered.isEmpty)
        let finishes = await channel.finishCount()
        XCTAssertEqual(finishes, 0)
        voice.cancel()
    }

    func testCancelledFinalCannotPublishIntoNewSession() async {
        let microphone = CaptureFixture()
        let channel = FakeLiveChannel(finishDelayMillis: 150)
        var delivered = [String]()
        let voice = StreamingVoiceController(
            recorder: microphone, provider: TranscriberFixture(channel: channel)
        ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { await channel.finishCount() == 1 }
        let oldSession = voice.sessionID
        voice.press()
        XCTAssertNotEqual(voice.sessionID, oldSession)
        try? await Task.sleep(for: .milliseconds(220))
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertTrue(voice.display.transcript.isEmpty)
        voice.cancel()
    }

    func testEmptyFinalEndsQuietly() async {
        let microphone = CaptureFixture()
        let voice = StreamingVoiceController(recorder: microphone, provider: TranscriberFixture(
            channel: FakeLiveChannel(finalText: " \n")
        )) { _ in } onFinalTranscript: { _, _ in XCTFail("Empty final must not submit") }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { voice.display.phase == .idle }
        XCTAssertEqual(voice.display, VoiceDisplay())
    }

    func testMissingModelFailsBeforeMicrophoneStarts() {
        let microphone = CaptureFixture()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: TranscriberFixture(channel: FakeLiveChannel(), configurationIssue: .localModelMissing)) { _ in }
        voice.press()
        XCTAssertFalse(microphone.didStart)
        XCTAssertEqual(voice.display.phase, .failed)
        XCTAssertEqual(voice.display.failureCategory, .localTranscription)
    }

    func testReleaseStopsMicrophoneAndFinalizesLive() async {
        let recorder = CaptureFixture()
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let store = InteractionTraceStore(writer: TraceFileWriter(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("parakeet-trace-\(UUID().uuidString)")
        ))
        let trace = store.begin(conversationID: UUID(), provider: "parakeet", trigger: .shortcut)
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: TranscriberFixture(channel: channel)
        ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        controller.setTrace(trace)
        controller.press()
        await wait { recorder.didStart }
        recorder.emit(.frames(duration: 0.4, rms: 0.25, hasSignal: true, pcm: Data(repeating: 7, count: 6_400)))
        await wait { controller.display.phase == .listening }
        controller.release()
        XCTAssertTrue(recorder.halted)
        XCTAssertFalse(controller.display.microphoneActive)
        await wait { controller.display.phase == .ready }
        XCTAssertEqual(controller.display.transcript, "Final local transcript")
        XCTAssertEqual(delivered, ["Final local transcript"])
        let timeline = store.records(for: trace.id).map(\.event)
        XCTAssertTrue(timeline.contains(.voicePreparing))
        XCTAssertTrue(timeline.contains(.transcriptionConnecting))
        XCTAssertTrue(timeline.contains(.transcriptionConnected))
        XCTAssertTrue(timeline.contains(.microphoneFirstFrames))
        XCTAssertTrue(timeline.contains(.microphoneFirstSignal))
        XCTAssertTrue(timeline.contains(.transcriptionFinalizing))
        XCTAssertTrue(timeline.contains(.transcriptionCompleted))
        let sent = await channel.totalAudioBytes()
        XCTAssertEqual(sent, recorder.fixture.frameCount * 2)
        controller.cancel()
    }

    func testProviderFailureFailsClosedAndMicCanRestart() async {
        let recorder = CaptureFixture()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: TranscriberFixture(channel: FakeLiveChannel(), failing: true)
        ) { _ in }
        controller.press()
        await wait { controller.display.phase == .failed }
        XCTAssertFalse(controller.display.microphoneActive)
        controller.press()
        await wait { controller.display.phase == .failed }
        XCTAssertFalse(recorder.isActive)
    }

    func testReleaseBeforeWorkerIsReadyFlushesWholeAudio() async {
        let recorder = CaptureFixture()
        let channel = FakeLiveChannel()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: TranscriberFixture(channel: channel, connectionDelayMillis: 420)
        ) { _ in }
        controller.press()
        await wait { recorder.didStart }
        recorder.emit(.frames(duration: 0.2, rms: 0.2, hasSignal: true,
                              pcm: Data(repeating: 8, count: 6_400)))
        controller.release()
        XCTAssertTrue(recorder.halted)
        await wait { controller.display.phase == .ready }
        let uploaded = await channel.totalAudioBytes()
        XCTAssertEqual(uploaded, recorder.fixture.frameCount * 2,
                       "Must deliver both early PCM and the unsent resampler tail")
        controller.cancel()
    }

    func testWorkerFailureImmediatelyTurnsOffMic() async {
        let recorder = CaptureFixture()
        let channel = FakeLiveChannel()
        let emitter = TranscriptEventsFixture()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: TranscriberFixture(channel: channel, events: emitter)
        ) { _ in }
        controller.press()
        await wait { recorder.didStart && controller.display.warning == nil }
        let id = controller.sessionID!
        recorder.emit(.frames(duration: 0.3, rms: 0.1, hasSignal: true,
                              pcm: Data(repeating: 1, count: 9_600)))
        await emitter.emit(.failure(.localInference), session: id)
        await wait { controller.display.phase == .failed }
        XCTAssertTrue(recorder.halted)
        XCTAssertFalse(controller.display.microphoneActive)
    }

    func testOldWorkerEventsCannotChangeNewSession() async {
        let recorder = CaptureFixture()
        let emitter = TranscriptEventsFixture()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: TranscriberFixture(channel: FakeLiveChannel(), events: emitter)
        ) { _ in }
        controller.press()
        await wait { recorder.didStart }
        let old = controller.sessionID!
        controller.cancel()
        controller.press()
        await wait { controller.sessionID != old && controller.display.warning == nil }
        await emitter.emit(.snapshot(.init(text: "A stale command.", provisional: false, revision: 1)), session: old)
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(controller.display.transcript.contains("stale"))
        controller.cancel()
    }

    func testSlowWorkerStartupBuffersLongRecordingPastOldNineSecondLimit() async {
        let recorder = CaptureFixture()
        let twentySecondsBytes = 20 * 16_000 * 2
        recorder.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.25, count: 20 * 16_000))
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: TranscriberFixture(channel: channel, connectionDelayMillis: 200),
            publish: { _ in },
            onFinalTranscript: { text, _ in delivered.append(text) }
        )
        controller.press()
        await wait { recorder.didStart }
        // Stream 20 seconds of PCM while the local worker is still cold-starting.
        let oneSecondPCM = Data(repeating: 4, count: 16_000 * 2)
        for second in 1...20 {
            recorder.emit(.frames(duration: Double(second), rms: 0.25, hasSignal: true, pcm: oneSecondPCM))
        }
        XCTAssertNotEqual(controller.display.phase, .failed)
        await wait { controller.display.phase == .listening }
        controller.release()
        await wait { controller.display.phase == .ready }
        XCTAssertEqual(delivered, ["Final local transcript"])
        let sent = await channel.totalAudioBytes()
        XCTAssertEqual(sent, twentySecondsBytes)
        controller.cancel()
    }

    func testExceedingPendingBufferFailsWithLocalBacklog() async {
        let recorder = CaptureFixture()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: TranscriberFixture(channel: FakeLiveChannel(), connectionDelayMillis: 60_000),
            maxPendingBytes: 1_000,
            publish: { _ in }
        )
        controller.press()
        await wait { recorder.didStart }
        recorder.emit(.frames(duration: 0.5, rms: 0.2, hasSignal: true, pcm: Data(repeating: 3, count: 1_200)))
        XCTAssertEqual(controller.display.phase, .failed)
        XCTAssertTrue(recorder.halted)
        XCTAssertFalse(controller.display.microphoneActive)
        XCTAssertEqual(controller.display.warning, TranscriptionError.localBacklog.userMessage)
        XCTAssertEqual(controller.display.failureCategory, .localTranscription)
        controller.cancel()
    }

    func testHandsFreeKeepsRecordingAndEndsWhenTheJudgeHearsAFinishedRequest() async {
        let recorder = CaptureFixture()
        let channel = FakeLiveChannel()
        let judge = TurnJudgeFixture(verdicts: [.send])
        var delivered = [String](), ends = [LiveTurnEnd]()
        let controller = StreamingVoiceController(recorder: recorder, provider: TranscriberFixture(channel: channel),
                                                  turnJudge: judge) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        XCTAssertFalse(controller.listenHandsFree { _ in }, "Nothing to continue before a recording starts")
        controller.press()
        await wait { recorder.didStart }
        recorder.emit(.frames(duration: 0.2, rms: 0.2, hasSignal: true, pcm: LiveTurnAudio.pcm(.quiet, seconds: 0.2)))
        await wait { controller.display.phase == .listening }
        XCTAssertTrue(controller.listenHandsFree { ends.append($0) })
        recorder.emit(.frames(duration: 1.0, rms: 0.4, hasSignal: true, pcm: LiveTurnAudio.pcm(.loud, seconds: 0.8)))
        recorder.emit(.frames(duration: 1.2, rms: 0.0, hasSignal: true, pcm: LiveTurnAudio.pcm(.quiet, seconds: 0.2)))
        XCTAssertTrue(ends.isEmpty, "0.2 s is not yet a pause")
        recorder.emit(.frames(duration: 1.4, rms: 0.0, hasSignal: true, pcm: LiveTurnAudio.pcm(.quiet, seconds: 0.2)))
        await wait { !ends.isEmpty }
        XCTAssertEqual(ends.first?.reason, .judged)
        XCTAssertEqual(judge.heard, ["Text so far"])
        let asked = await channel.soFarCount()
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(recorder.didStart && !recorder.halted, "The detector decides; the owner of the keys releases")
        controller.release()
        await wait { controller.display.phase == .ready }
        XCTAssertEqual(delivered, ["Final local transcript"])
        let part = await channel.finished.first ?? nil
        XCTAssertEqual(part?.lowerBound, 0)
        XCTAssertEqual(part?.upperBound ?? 0, 1.4, accuracy: 0.001, "Up to just after the last word, counted from the start of the recording")
        controller.cancel()
    }

    func testWhenTheKeysEndAHandsFreeTurnEverythingRecordedIsTheRequest() async {
        let recorder = CaptureFixture()
        let channel = FakeLiveChannel()
        let controller = StreamingVoiceController(recorder: recorder, provider: TranscriberFixture(channel: channel),
                                                  turnJudge: TurnJudgeFixture(verdicts: [], available: false)) { _ in }
        controller.press()
        await wait { recorder.didStart }
        recorder.emit(.frames(duration: 0.4, rms: 0.4, hasSignal: true, pcm: LiveTurnAudio.pcm(.loud, seconds: 0.4)))
        XCTAssertTrue(controller.listenHandsFree { _ in XCTFail("The keys ended it") })
        recorder.emit(.frames(duration: 1, rms: 0.4, hasSignal: true, pcm: LiveTurnAudio.pcm(.loud, seconds: 0.6)))
        controller.release()
        await wait { controller.display.phase == .ready }
        let parts = await channel.finished
        XCTAssertEqual(parts, [nil])
        controller.cancel()
    }

    func testTheNextTurnGoesByHowLoudThePersonUsuallyIsNotByTheLastTurn() async {
        let recorder = CaptureFixture()
        var ends = [LiveTurnEnd]()
        let controller = StreamingVoiceController(recorder: recorder, provider: TranscriberFixture(channel: FakeLiveChannel()),
                                                  turnJudge: TurnJudgeFixture(verdicts: [], available: false), faintestVoice: { -45 }) { _ in }
        // Two ordinary turns, one loud word, and an ordinary turn again.
        for (count, level) in [Float(-38), -38, -12, -38].enumerated() {
            controller.press()
            await wait { recorder.starts == count + 1 }
            recorder.emit(.frames(duration: 0.2, rms: 0.2, hasSignal: true, pcm: LiveTurnAudio.pcm(.quiet, seconds: 0.2)))
            await wait { controller.display.phase == .listening }
            XCTAssertTrue(controller.listenHandsFree { ends.append($0) })
            recorder.emit(.frames(duration: 1, rms: 0.4, hasSignal: true, pcm: LiveTurnAudio.talk(level, seconds: 1)))
            for step in 1...10 where ends.count == count {
                recorder.emit(.frames(duration: 1 + Double(step) * 0.2, rms: 0, hasSignal: true, pcm: LiveTurnAudio.pcm(.quiet, seconds: 0.2)))
                for _ in 0..<20 { await Task.yield() }
            }
            await wait { ends.count == count + 1 }
            XCTAssertEqual(ends.last?.person ?? 0, level, accuracy: 0.5)
            controller.release()
            await wait { controller.display.phase == .ready }
        }
        XCTAssertEqual(ends.map(\.reason), Array(repeating: .silence, count: 4))
        controller.cancel()
    }

    func testCancelEndsHandsFreeListeningWithoutATurnEnd() async {
        let recorder = CaptureFixture()
        var ends = [LiveTurnEnd]()
        let controller = StreamingVoiceController(recorder: recorder, provider: TranscriberFixture(channel: FakeLiveChannel()),
                                                  turnJudge: TurnJudgeFixture(verdicts: [.send])) { _ in }
        controller.press()
        await wait { recorder.didStart }
        XCTAssertTrue(controller.listenHandsFree { ends.append($0) })
        controller.cancel()
        recorder.emit(.frames(duration: 9, rms: 0, hasSignal: true, pcm: LiveTurnAudio.pcm(.quiet, seconds: 9)))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(ends.isEmpty)
    }

    func testVoiceFailureProjectionJoinsWarningAndGuidanceWithoutDoublePeriod() {
        let voice = VoiceDisplay(
            phase: .failed,
            warning: TranscriptionError.localBacklog.userMessage,
            failureCategory: .localTranscription
        )
        let snapshot = IslandActivityProjection.snapshot(
            id: "voice-failure",
            revision: 1,
            voice: voice,
            voiceRelevant: true,
            agent: AgentDisplay(),
            speechPlaying: false,
            speechBusy: false,
            preparingSubmission: false,
            preview: ""
        )
        XCTAssertFalse(snapshot.detail.contains(".."))
        XCTAssertEqual(
            snapshot.detail,
            "\(TranscriptionError.localBacklog.userMessage) \(VoiceFailureCategory.localTranscription.guidance)"
        )
    }

    private func wait(
        _ condition: @escaping @MainActor () async -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}

@MainActor
private final class CaptureFixture: VoiceCapturing {
    var didStart = false
    var halted = false
    var isActive = false
    var starts = 0
    var delayStart = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var session: UUID?
    private var callback: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    var fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 16_000))

    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        starts += 1
        session = sessionID
        callback = onEvent
        didStart = true
        isActive = true
        halted = false
        if delayStart { await withCheckedContinuation { startWaiter = $0 } }
    }
    func completeStart() { startWaiter?.resume(); startWaiter = nil }
    func emit(_ event: MicrophoneEvent) { callback?(event) }
    func snapshot(lastSeconds: Double?) async -> AudioClip? { fixture }
    func halt(sessionID: UUID) {
        if session == sessionID { halted = true; isActive = false }
    }
    func stop(sessionID: UUID) async -> AudioClip? {
        guard session == sessionID else { return nil }
        isActive = false
        session = nil
        return fixture
    }
    func abort(sessionID: UUID) {
        if session == sessionID { halted = true; isActive = false; session = nil }
    }
}

private struct TranscriberFixture: LiveTranscriptionProvider {
    let channel: FakeLiveChannel
    var failing = false
    var connectionDelayMillis = 0
    var events: TranscriptEventsFixture?
    var minimumFinalAudioFrames: Int? = WAVEncoding.rate * 3 / 10
    var configurationIssue: TranscriptionError?
    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) async throws -> any LiveTranscriptionChannel {
        if connectionDelayMillis > 0 {
            try await Task.sleep(for: .milliseconds(connectionDelayMillis))
        }
        if failing { throw TranscriptionError.localModelLoad }
        if let events { await events.register(session: sessionID, callback: onEvent) }
        return channel
    }
}

private actor TranscriptEventsFixture {
    private var callbacks: [UUID: @Sendable (LiveTranscriptEvent) -> Void] = [:]
    func register(session: UUID, callback: @escaping @Sendable (LiveTranscriptEvent) -> Void) {
        callbacks[session] = callback
    }
    func emit(_ event: LiveTranscriptEvent, session: UUID) {
        callbacks[session]?(event)
    }
}

private actor FakeLiveChannel: LiveTranscriptionChannel {
    var bytes = 0
    private var finishes = 0
    let finishFailure: TranscriptionError?
    let finishDelayMillis: Int
    let finalText: String
    init(finishFailure: TranscriptionError? = nil, finishDelayMillis: Int = 0,
         finalText: String = "Final local transcript") {
        self.finishFailure = finishFailure
        self.finishDelayMillis = finishDelayMillis
        self.finalText = finalText
    }
    private var soFar = 0
    /// The part each finish asked for; nil for the whole recording.
    private(set) var finished = [Range<TimeInterval>?]()
    func sendPCM(_ data: Data) { bytes += data.count }
    func transcriptSoFar(in part: Range<TimeInterval>) async throws -> String { soFar += 1; return "Text so far" }
    func soFarCount() -> Int { soFar }
    func finish(_ part: Range<TimeInterval>?) async throws -> LiveTranscriptionResult {
        finishes += 1
        finished.append(part)
        // Deliberately return even after cancellation to exercise the controller's guard.
        if finishDelayMillis > 0 { try? await Task.sleep(for: .milliseconds(finishDelayMillis)) }
        if let finishFailure { throw finishFailure }
        return .transcript(finalText)
    }
    func cancel() {}
    func totalAudioBytes() -> Int { bytes }
    func finishCount() -> Int { finishes }
}

/// A conversation's open microphone that hears what the test plays.
@MainActor
private final class ConversationFixture: ConversationListening {
    private var onAudio: (@MainActor (Data) -> Void)?
    private(set) var beginsAgo: TimeInterval?
    var cancelsEcho = true
    private(set) var wasToldItHearsOko = false
    func hearsOko() { wasToldItHearsOko = true }
    func standBy(onAudio: @escaping @MainActor (Data) -> Void) { self.onAudio = onAudio }
    func standDown() { onAudio = nil }
    func nextRecording(beginsAgo seconds: TimeInterval) { beginsAgo = seconds }
    func hear(_ loudness: LiveTurnAudio.Loudness, _ seconds: Double) {
        let audio = LiveTurnAudio.pcm(loudness, seconds: seconds)
        for start in stride(from: 0, to: audio.count, by: 1_280) { onAudio?(audio[start..<min(start + 1_280, audio.count)]) }
    }
}

/// Answers each Parakeet session with the next scripted text, and records the order of
/// sessions opened and finished.
private actor TalkOverScript {
    private var texts: [String]
    private let finishDelayMillis: Int
    private(set) var checked = [Int]()
    private(set) var steps = [String]()
    init(_ texts: [String], finishDelayMillis: Int = 0) { self.texts = texts; self.finishDelayMillis = finishDelayMillis }
    func connected() { steps.append("connect") }
    func finish(bytes: Int) async -> String {
        if finishDelayMillis > 0 { try? await Task.sleep(for: .milliseconds(finishDelayMillis)) }
        checked.append(bytes)
        steps.append("finish")
        return texts.isEmpty ? "" : texts.removeFirst()
    }
}

private struct TalkOverTranscriber: LiveTranscriptionProvider {
    let script: TalkOverScript
    var configurationIssue: TranscriptionError? { nil }
    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) async throws -> any LiveTranscriptionChannel {
        await script.connected()
        return TalkOverChannel(script: script)
    }
}

private actor TalkOverChannel: LiveTranscriptionChannel {
    let script: TalkOverScript
    private var bytes = 0
    init(script: TalkOverScript) { self.script = script }
    func sendPCM(_ data: Data) { bytes += data.count }
    func finish(_ part: Range<TimeInterval>?) async throws -> LiveTranscriptionResult {
        let text = await script.finish(bytes: bytes)
        return text.isEmpty ? .noSpeech : .transcript(text)
    }
    func cancel() {}
}
