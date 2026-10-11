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
        var transcript = LiveTranscriptAccumulator()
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
        XCTAssertEqual(text, "Hello from live transcription.")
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
final class GeminiVoiceControllerTests: XCTestCase {
    func testShortRecordingUsesConfiguredWhisperFallbackWithoutWaitingForGeminiTimeout() async {
        let microphone = FakeGeminiMicrophone() // 1-second WAV fixture
        let channel = FakeLiveChannel()
        var delivered = [String]()
        let voice = GeminiVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: channel),
            fallback: FixtureWhisper(result: .success("Short speech transcribed"))
        ) { _ in } onFinalTranscript: { delivered.append($0) }
        voice.press()
        await wait { microphone.didStart }
        microphone.emit(.frames(duration: 0.3, rms: 0.2, hasSignal: true,
                                pcm: Data(repeating: 1, count: 9_600)))
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(voice.display.transcript, "Short speech transcribed")
        XCTAssertEqual(delivered, ["Short speech transcribed"])
        XCTAssertTrue(microphone.halted)
        voice.cancel()
    }

    func testFailedShortRecordingFallbackRetainsGeminiPath() async {
        let microphone = FakeGeminiMicrophone()
        let voice = GeminiVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel()),
            fallback: FixtureWhisper(result: .failure(.network))
        ) { _ in }
        voice.press()
        await wait { microphone.didStart }
        microphone.emit(.frames(duration: 0.3, rms: 0.2, hasSignal: true))
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(voice.display.transcript, "Final Gemini speech")
        voice.cancel()
    }

    func testGeminiSocketFailureDoesNotEndRecordingWhenFallbackIsAvailable() async {
        let microphone = FakeGeminiMicrophone()
        let emitter = FakeGeminiEvents()
        let voice = GeminiVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel(), events: emitter),
            fallback: FixtureWhisper(result: .success("Recovered after socket failure"))
        ) { _ in }
        voice.press()
        await wait { microphone.didStart }
        let id = voice.sessionID!
        await wait { voice.display.warning == nil }
        await emitter.emit(.failure(.serviceUnavailable), session: id)
        await wait { voice.display.warning?.contains("recording continues") == true }
        XCTAssertNotEqual(voice.display.phase, .failed)
        XCTAssertTrue(microphone.isActive)
        microphone.emit(.frames(duration: 0.5, rms: 0.2, hasSignal: true))
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(voice.display.transcript, "Recovered after socket failure")
        voice.cancel()
    }

    func testCancelledFallbackCannotPublishPreviousAnswer() async {
        let microphone = FakeGeminiMicrophone()
        var delivered = [String]()
        let voice = GeminiVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel()),
            fallback: FixtureWhisper(result: .success("Late result"), delayMs: 250)
        ) { _ in } onFinalTranscript: { delivered.append($0) }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        try? await Task.sleep(for: .milliseconds(45))
        voice.cancel()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertEqual(voice.display.phase, .idle)
    }

    func testLongGeminiFinalTimeoutFallsBackToRecordedWAV() async {
        let microphone = FakeGeminiMicrophone()
        microphone.fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 48_000))
        let channel = FakeLiveChannel(finishFailure: .timeout)
        var delivered = [String]()
        let voice = GeminiVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: channel),
            fallback: FixtureWhisper(result: .success("Recovered long utterance"))
        ) { _ in } onFinalTranscript: { delivered.append($0) }
        voice.press()
        await wait { microphone.didStart }
        microphone.emit(.frames(duration: 3.0, rms: 0.3, hasSignal: true,
                                pcm: Data(repeating: 5, count: 24_000)))
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(delivered, ["Recovered long utterance"])
        XCTAssertEqual(voice.display.failureCategory, nil)
        voice.cancel()
    }

    func testLateGeminiConnectionFailureAfterReleaseUsesFallback() async {
        let microphone = FakeGeminiMicrophone()
        let voice = GeminiVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel(), failing: true,
                                         connectionDelayMillis: 120),
            fallback: FixtureWhisper(result: .success("Transcribed without live connection"))
        ) { _ in }
        voice.press()
        await wait { microphone.didStart }
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(voice.display.transcript, "Transcribed without live connection")
        voice.cancel()
    }

    func testBothRecognizersFailWithoutRepeatingGroqOrMislabelingSilence() async {
        let microphone = FakeGeminiMicrophone()
        let whisper = CountingFailedWhisper()
        let voice = GeminiVoiceController(
            recorder: microphone,
            provider: FakeGeminiProvider(channel: FakeLiveChannel(finishFailure: .timeout)),
            fallback: whisper
        ) { _ in }
        voice.press()
        await wait { microphone.didStart }
        microphone.emit(.frames(duration: 0.4, rms: 0.2, hasSignal: true))
        voice.release()
        await wait { voice.display.phase == .failed }
        let attempts = await whisper.attempts()
        XCTAssertEqual(attempts, 1, "The secondary provider must never be billed twice")
        XCTAssertEqual(voice.display.warning, TranscriptionError.empty.userMessage)
        XCTAssertEqual(voice.display.failureCategory, .transcription)
        voice.cancel()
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
        let controller = GeminiVoiceController(
            recorder: recorder,
            provider: FakeGeminiProvider(channel: channel)
        ) { _ in } onFinalTranscript: { delivered.append($0) }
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
        let controller = GeminiVoiceController(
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
        let controller = GeminiVoiceController(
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
        let controller = GeminiVoiceController(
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
        let controller = GeminiVoiceController(
            recorder: recorder,
            provider: FakeGeminiProvider(channel: FakeLiveChannel(), events: emitter)
        ) { _ in }
        controller.press()
        await wait { recorder.didStart }
        let old = controller.sessionID!
        controller.cancel()
        controller.press()
        await wait { controller.sessionID != old && controller.display.warning == nil }
        await emitter.emit(.final("A stale command."), session: old)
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

private struct FixtureWhisper: TranscriptionProvider {
    let result: Result<String, TranscriptionError>
    var delayMs = 0
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) async throws -> String {
        if delayMs > 0 { try await Task.sleep(for: .milliseconds(delayMs)) }
        return try result.get()
    }
}

private actor CountingFailedWhisper: TranscriptionProvider {
    private var count = 0
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) throws -> String {
        count += 1
        throw TranscriptionError.empty
    }
    func attempts() -> Int { count }
}

@MainActor
private final class FakeGeminiMicrophone: VoiceCapturing {
    var didStart = false
    var halted = false
    var isActive = false
    private var session: UUID?
    private var callback: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    var fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 16_000))

    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        session = sessionID
        callback = onEvent
        didStart = true
        isActive = true
        halted = false
    }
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
    private var bytes = 0
    let finishFailure: TranscriptionError?
    init(finishFailure: TranscriptionError? = nil) { self.finishFailure = finishFailure }
    func sendPCM(_ pcm: Data) { bytes += pcm.count }
    func finish() throws -> String {
        if let finishFailure { throw finishFailure }
        return "Final Gemini speech"
    }
    func cancel() {}
    func totalAudioBytes() -> Int { bytes }
}
