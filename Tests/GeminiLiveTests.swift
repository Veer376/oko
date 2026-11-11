import AVFoundation
import Foundation
import XCTest
@testable import MacVoiceCompanion

final class GeminiWireTests: XCTestCase {
    func testDeveloperEnvParsesWhitespaceAndSkipsCommentsWithoutKeyLeak() {
        let value = DevelopmentCredentials.parseKey(
            named: "GEMINI_API_KEY",
            contents: "# GEMINI_API_KEY=ignore\nGEMINI_API_KEY = local-test-secret\nGROQ_API_KEY=other"
        )
        XCTAssertEqual(value, "local-test-secret")
        XCTAssertNil(DevelopmentCredentials.parseKey(
            named: "GOOGLE_API_KEY", contents: "GEMINI_API_KEY=only-this"
        ))
        XCTAssertNotNil(GeminiLiveProvider(key: nil).configurationIssue)
    }

    func testLiveSetupAndAudioProtocol() throws {
        let payload = Data([0, 1, 255, 127])
        let setup = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(GeminiWire.setup().utf8)) as? [String: Any])
        let config = try XCTUnwrap(setup["setup"] as? [String: Any])
        XCTAssertEqual(config["model"] as? String, "models/gemini-3.5-transcribe-live")
        XCTAssertEqual((config["generationConfig"] as? [String: Any])?["responseModalities"] as? [String], ["TEXT"])
        XCTAssertEqual((config["inputAudioTranscription"] as? [String: Any])?["mode"] as? String, "VERBATIM")
        let realtime = config["realtimeInputConfig"] as? [String: Any]
        XCTAssertEqual((realtime?["automaticActivityDetection"] as? [String: Any])?["disabled"] as? Bool, true)
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(GeminiWire.audio(payload).utf8)) as? [String: Any])
        let blob = (frame["realtimeInput"] as? [String: Any])?["audio"] as? [String: Any]
        XCTAssertEqual(blob?["mimeType"] as? String, "audio/pcm;rate=16000")
        XCTAssertEqual(Data(base64Encoded: blob?["data"] as? String ?? ""), payload)
    }

    func testInterimAndFinalAreDifferentEvents() throws {
        let interim = try GeminiWire.parse(Data(#"{"serverContent":{"interimInputTranscription":{"text":"open the"}}}"#.utf8))
        XCTAssertEqual(interim.interim, "open the")
        XCTAssertNil(interim.final)
        let final = try GeminiWire.parse(Data(#"{"serverContent":{"inputTranscription":{"text":"Open the project."},"turnComplete":true}}"#.utf8))
        XCTAssertEqual(final.final, "Open the project.")
        XCTAssertTrue(final.turnComplete)
        XCTAssertTrue(try GeminiWire.parse(Data(#"{"setupComplete":{}}"#.utf8)).setupComplete)
    }

    func testFinalSegmentsAppendButInterimReplaces() {
        var transcript = GeminiTranscriptAccumulator()
        transcript.apply(.interim("hello"))
        transcript.apply(.interim("hello world"))
        XCTAssertEqual(transcript.displayText, "hello world")
        transcript.apply(.final("Hello world."))
        transcript.apply(.interim("now open"))
        transcript.apply(.interim("now open the file"))
        XCTAssertEqual(transcript.displayText, "Hello world. now open the file")
        transcript.apply(.final("Now open the file."))
        XCTAssertEqual(transcript.displayText, "Hello world. Now open the file.")
        transcript.apply(.final("Now open the file."))
        XCTAssertEqual(transcript.displayText, "Hello world. Now open the file.")
    }

    func testScriptedWebSocketHandshakeAudioThenFinal() async throws {
        let socket = ScriptedGeminiSocket()
        let stream = GeminiLiveChannel(socket: socket) { _ in }
        try await stream.connect()
        try await stream.sendPCM(Data([2, 3, 4, 5]))
        let text = try await stream.finish()
        XCTAssertEqual(text, .transcript("Hello from live transcription."))
        let messages = await socket.sentMessages()
        XCTAssertEqual(messages.count, 4)
        XCTAssertTrue(messages[0].contains("gemini-3.5-transcribe-live"))
        XCTAssertEqual(messages[1], GeminiWire.activityStart)
        XCTAssertTrue(messages[2].contains("audio/pcm;rate=16000"))
        XCTAssertEqual(messages[3], GeminiWire.activityEnd)
        await stream.cancel()
    }
}

private actor ScriptedGeminiSocket: GeminiSocket {
    private var replies = [Data(#"{"setupComplete":{}}"#.utf8)]
    private var waiter: CheckedContinuation<Data, Error>?
    private var messages = [String]()
    private var closed = false

    func send(_ text: String) throws {
        guard !closed else { throw TranscriptionError.network }
        messages.append(text)
        if text == GeminiWire.activityEnd {
            enqueue(Data(#"{"serverContent":{"inputTranscription":{"text":"Hello from live transcription."},"turnComplete":true}}"#.utf8))
        }
    }

    func receive() async throws -> Data {
        if !replies.isEmpty { return replies.removeFirst() }
        if closed { throw TranscriptionError.network }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    private func enqueue(_ data: Data) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: data)
        } else { replies.append(data) }
    }

    func close() {
        closed = true
        waiter?.resume(throwing: CancellationError())
        waiter = nil
    }

    func sentMessages() -> [String] { messages }
}

@MainActor
final class StreamingVoiceControllerTests: XCTestCase {
    func testLongRecordingContinuesUntilReleaseOrCancel() async {
        for cancel in [false, true] {
            var delivered = [String]()
            let recorder = FakeGeminiMicrophone()
            let controller = StreamingVoiceController(
                recorder: recorder, provider: FakeGeminiProvider(channel: FakeLiveChannel()),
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
                XCTAssertEqual(delivered, ["Final Gemini speech"])
                controller.cancel()
            }
            XCTAssertTrue(recorder.halted)
        }
    }

    func testNoFrameReleaseCancelsWithoutFinalizationOrSubmissionAndCanRepress() async {
        let microphone = FakeGeminiMicrophone()
        microphone.fixture = WAVEncoding.encode([])
        let channel = FakeLiveChannel()
        let emitter = FakeGeminiEvents()
        var delivered = [String]()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: FakeGeminiProvider(channel: channel, events: emitter)) { _ in }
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
        microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 4_000))
        voice.press()
        await wait { microphone.starts == 2 && voice.display.warning == nil }
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(delivered, ["Final Gemini speech"])
        voice.cancel()
    }

    func testReleaseDuringPendingStartupIsNeutralAndLateStartupCannotReviveIt() async {
        let microphone = FakeGeminiMicrophone()
        microphone.delayStart = true
        let channel = FakeLiveChannel()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: FakeGeminiProvider(channel: channel, connectionDelayMillis: 150)) { _ in }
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

    func testGeminiShortCaptureWithSignalEndsQuietly() async {
        let microphone = FakeGeminiMicrophone()
        microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 800))
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: FakeGeminiProvider(channel: channel)) { _ in }
            onFinalTranscript: { text, _ in delivered.append(text) }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { voice.display.phase == .idle }
        XCTAssertEqual(voice.display, VoiceDisplay())
        XCTAssertTrue(delivered.isEmpty)
        let finishes = await channel.finishCount()
        XCTAssertEqual(finishes, 0)
        voice.cancel()
    }

    func testParakeetShortClipsAreDiscardedAndExactMinimumCanSubmit() async throws {
        let minimum = try XCTUnwrap(LocalASRProvider(model: .parakeet, vocabulary: "").minimumFinalAudioFrames)
        XCTAssertEqual(minimum, 4_800)
        let microphone = FakeGeminiMicrophone()
        let channel = FakeLiveChannel(finalText: "Parakeet fixture")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = InteractionTraceStore(writer: TraceFileWriter(directory: directory), persistLegacy: false)
        var delivered = [String]()
        let voice = StreamingVoiceController(recorder: microphone, provider: FakeGeminiProvider(
            channel: channel, presentation: .parakeet, minimumFinalAudioFrames: minimum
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
        let microphone = FakeGeminiMicrophone()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel(), connectionDelayMillis: 60_000)) { _ in }
        voice.press()
        await wait { microphone.didStart }
        microphone.emit(.captureStarted(frameCount: 160))
        XCTAssertTrue(voice.display.microphoneActive)
        XCTAssertEqual(voice.display.phase, .preparing, "Provider is still connecting; capture readiness is independent")
        voice.cancel()
    }

    func testCaptureReadyDoesNotRequireSpeechOrHealthBatchAndCannotReviveCancelledSession() async {
        let microphone = FakeGeminiMicrophone()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel())) { _ in }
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
        let microphone = FakeGeminiMicrophone()
        let voice = StreamingVoiceController(recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel())) { _ in }
        voice.press()
        await wait { microphone.didStart }
        XCTAssertFalse(voice.display.microphoneActive)
        microphone.emit(.frames(duration: 0.2, rms: 0.1, hasSignal: true))
        XCTAssertTrue(voice.display.microphoneActive)
        voice.cancel()
    }

    func testShortRecordingFinalizesWithGemini() async {
        let microphone = FakeGeminiMicrophone()
        microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 4_000))
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let voice = StreamingVoiceController(
            recorder: microphone, provider: FakeGeminiProvider(channel: channel)
        ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(delivered, ["Final Gemini speech"])
        let bytes = await channel.totalAudioBytes()
        let finishes = await channel.finishCount()
        XCTAssertEqual(bytes, microphone.fixture.frameCount * 2)
        XCTAssertEqual(finishes, 1)
        voice.cancel()
    }

    func testFinalFailuresForShortAndLongRecordingsRemainGeminiFailures() async {
        for frames in [16_000, 48_000] {
            for failure in [TranscriptionError.timeout, .network,
                            .serviceUnavailable, .invalidResponse] {
                let microphone = FakeGeminiMicrophone()
                microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: frames))
                let channel = FakeLiveChannel(finishFailure: failure)
                var delivered = [String]()
                let voice = StreamingVoiceController(
                    recorder: microphone, provider: FakeGeminiProvider(channel: channel)
                ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
                voice.press()
                await wait { microphone.didStart }
                voice.release()
                await wait { voice.display.phase == .failed }
                XCTAssertTrue(delivered.isEmpty)
                XCTAssertFalse(voice.display.microphoneActive)
                XCTAssertEqual(voice.display.warning, failure.userMessage)
                XCTAssertEqual(voice.display.failureCategory, .transcription)
                let finishes = await channel.finishCount()
                XCTAssertEqual(finishes, 1)
                voice.cancel()
            }
        }
    }

    func testLateConnectionFailureAfterReleasePreservesActualError() async {
        let microphone = FakeGeminiMicrophone()
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let voice = StreamingVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: channel, failing: true, connectionDelayMillis: 120)
        ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { voice.display.phase == .failed }
        XCTAssertEqual(voice.display.warning, TranscriptionError.unauthorized.userMessage)
        XCTAssertEqual(voice.display.failureCategory, .transcription)
        XCTAssertTrue(delivered.isEmpty)
        let finishes = await channel.finishCount()
        XCTAssertEqual(finishes, 0)
        voice.cancel()
    }

    func testCancelledFinalCannotPublishIntoNewSession() async {
        let microphone = FakeGeminiMicrophone()
        let channel = FakeLiveChannel(finishDelayMillis: 150)
        var delivered = [String]()
        let voice = StreamingVoiceController(
            recorder: microphone, provider: FakeGeminiProvider(channel: channel)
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
        for failure in [nil, TranscriptionError.empty] {
            let microphone = FakeGeminiMicrophone()
            let voice = StreamingVoiceController(recorder: microphone, provider: FakeGeminiProvider(
                channel: FakeLiveChannel(finishFailure: failure, finalText: " \n")
            )) { _ in } onFinalTranscript: { _, _ in XCTFail("Empty final must not submit") }
            voice.press()
            await wait { microphone.didStart }
            voice.release()
            await wait { voice.display.phase == .idle }
            XCTAssertEqual(voice.display, VoiceDisplay())
        }
    }

    func testReleaseStopsMicrophoneAndFinalizesLive() async {
        let recorder = FakeGeminiMicrophone()
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let store = InteractionTraceStore(writer: TraceFileWriter(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("gemini-trace-\(UUID().uuidString)")
        ))
        let trace = store.begin(conversationID: UUID(), provider: "gemini", trigger: .shortcut)
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: FakeGeminiProvider(channel: channel)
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
        XCTAssertEqual(controller.display.transcript, "Final Gemini speech")
        XCTAssertEqual(delivered, ["Final Gemini speech"])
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
        let recorder = FakeGeminiMicrophone()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: FakeGeminiProvider(channel: FakeLiveChannel(), failing: true)
        ) { _ in }
        controller.press()
        await wait { controller.display.phase == .failed }
        XCTAssertFalse(controller.display.microphoneActive)
        controller.press()
        await wait { controller.display.phase == .failed }
        XCTAssertFalse(recorder.isActive)
    }

    func testReleaseBeforeGeminiConnectionCompletesFlushesWholeAudio() async {
        let recorder = FakeGeminiMicrophone()
        let channel = FakeLiveChannel()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: FakeGeminiProvider(channel: channel, connectionDelayMillis: 420)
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

    func testGeminiTransportFailureImmediatelyTurnsOffMic() async {
        let recorder = FakeGeminiMicrophone()
        let channel = FakeLiveChannel()
        let emitter = FakeGeminiEvents()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: FakeGeminiProvider(channel: channel, events: emitter)
        ) { _ in }
        controller.press()
        await wait { recorder.didStart && controller.display.warning == nil }
        let id = controller.sessionID!
        recorder.emit(.frames(duration: 0.3, rms: 0.1, hasSignal: true,
                              pcm: Data(repeating: 1, count: 9_600)))
        await emitter.emit(.failure(.serviceUnavailable), session: id)
        await wait { controller.display.phase == .failed }
        XCTAssertTrue(recorder.halted)
        XCTAssertFalse(controller.display.microphoneActive)
    }

    func testOldGeminiEventsCannotChangeNewSession() async {
        let recorder = FakeGeminiMicrophone()
        let emitter = FakeGeminiEvents()
        let controller = StreamingVoiceController(
            recorder: recorder,
            provider: FakeGeminiProvider(channel: FakeLiveChannel(), events: emitter)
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
private final class FakeGeminiMicrophone: VoiceCapturing {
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

private struct FakeGeminiProvider: LiveTranscriptionProvider {
    let channel: FakeLiveChannel
    var failing = false
    var connectionDelayMillis = 0
    var events: FakeGeminiEvents?
    var presentation: LiveTranscriptionPresentation = .gemini
    var minimumFinalAudioFrames: Int? = AudioClip.minimumUsableFrames
    var configurationIssue: TranscriptionError? { nil }
    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) async throws -> any LiveTranscriptionChannel {
        if connectionDelayMillis > 0 {
            try await Task.sleep(for: .milliseconds(connectionDelayMillis))
        }
        if failing { throw TranscriptionError.unauthorized }
        if let events { await events.register(session: sessionID, callback: onEvent) }
        return channel
    }
}

private actor FakeGeminiEvents {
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
         finalText: String = "Final Gemini speech") {
        self.finishFailure = finishFailure
        self.finishDelayMillis = finishDelayMillis
        self.finalText = finalText
    }
    func sendPCM(_ data: Data) { bytes += data.count }
    func finish() async throws -> LiveTranscriptionResult {
        finishes += 1
        // Deliberately return even after cancellation to exercise the controller's guard.
        if finishDelayMillis > 0 { try? await Task.sleep(for: .milliseconds(finishDelayMillis)) }
        if let finishFailure { throw finishFailure }
        return .transcript(finalText)
    }
    func cancel() {}
    func totalAudioBytes() -> Int { bytes }
    func finishCount() -> Int { finishes }
}
