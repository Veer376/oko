import Foundation
import XCTest
@testable import MacVoiceCompanion

final class VoiceModelsTests: XCTestCase {
    func testWAVHeaderMono16kAndAmplitude() {
        let clip = WAVEncoding.encode(ArraySlice(repeating: 0.25, count: 16_000))
        XCTAssertEqual(clip.wav.count, 32_044)
        XCTAssertEqual(String(decoding: clip.wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: clip.wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: clip.wav[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(clip.wav[22], 1) // channel count
        XCTAssertEqual(clip.wav[24], 0x80) // 16000 samples/sec, low byte
        XCTAssertEqual(clip.wav[25], 0x3e)
        XCTAssertEqual(clip.wav[34], 16) // bits/sample
        XCTAssertEqual(clip.frameCount, 16_000)
        XCTAssertEqual(clip.duration, 1, accuracy: 0.0001)
        XCTAssertEqual(clip.rms, 0.25, accuracy: 0.0001)
    }

    func testSilenceIsNotUsableAndShortClipIsRejected() {
        let silent = WAVEncoding.encode(ArraySlice(repeating: 0, count: 16_000))
        XCTAssertFalse(silent.isUsable)
        XCTAssertEqual(silent.rms, 0)
        let short = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 800))
        XCTAssertFalse(short.isUsable)
    }

    func testTranscriptOverlapPreventsDuplicationAndFinalReplacesPreview() {
        var assembler = TranscriptAssembler()
        assembler.acceptPreview("Open the project from")
        assembler.acceptPreview("project from my desktop")
        XCTAssertEqual(assembler.previewText, "Open the project from my desktop")
        let revision = assembler.revision
        assembler.acceptPreview("project from my desktop")
        XCTAssertEqual(assembler.revision, revision)
        assembler.acceptFinal("Open the project on my desktop.")
        XCTAssertEqual(assembler.previewText, "Open the project on my desktop.")
        XCTAssertEqual(assembler.finalText, "Open the project on my desktop.")
        assembler.acceptPreview("irrelevant stale preview")
        XCTAssertEqual(assembler.previewText, "Open the project on my desktop.")
    }

    func testPreviewBudgetThrottleAndBackoff() {
        var policy = PreviewPolicy()
        XCTAssertFalse(policy.canSend(at: 3, isBusy: false))
        XCTAssertTrue(policy.canSend(at: 4.0, isBusy: false))
        XCTAssertFalse(policy.canSend(at: 5, isBusy: true))
        XCTAssertTrue(policy.canSend(at: 8, isBusy: false))
        policy.backOff(from: 8, retryAfter: 14)
        XCTAssertFalse(policy.canSend(at: 20, isBusy: false))
        XCTAssertTrue(policy.canSend(at: 22, isBusy: false))
        policy.disable()
        XCTAssertFalse(policy.canSend(at: 100, isBusy: false))
    }

    func testTypedGroqStatuses() {
        XCTAssertEqual(TranscriptionError.from(status: 401, retryAfter: nil), .unauthorized)
        XCTAssertEqual(TranscriptionError.from(status: 413, retryAfter: nil), .unsupportedAudio)
        XCTAssertEqual(TranscriptionError.from(status: 500, retryAfter: nil), .serviceUnavailable)
        XCTAssertEqual(TranscriptionError.from(status: 429, retryAfter: "19"), .rateLimited(retryAfter: 19))
    }
}

@MainActor
final class VoiceSessionTests: XCTestCase {
    func testLongRecordingContinuesUntilReleaseOrCancel() async {
        for cancel in [false, true] {
            var delivered = [String]()
            let recorder = FakeVoiceRecorder()
            let controller = VoiceSessionController(
                recorder: recorder, provider: FixedTranscriber(result: .success("Complete recording")),
                publish: { _ in }, onFinalTranscript: { text, _ in delivered.append(text) })
            controller.press()
            await wait { recorder.startCount == 1 }
            for duration in [119.0, 120.0, 121.0, 3_600.0] {
                recorder.emit(.frames(duration: duration, rms: 0.3, hasSignal: true))
                XCTAssertEqual(controller.display.phase, .listening)
                XCTAssertEqual(controller.display.elapsed, duration)
                XCTAssertTrue(controller.display.microphoneActive)
                XCTAssertTrue(recorder.holdingCapture)
                XCTAssertTrue(delivered.isEmpty)
            }
            if cancel {
                controller.cancel()
                XCTAssertEqual(controller.display.phase, .idle)
                XCTAssertTrue(delivered.isEmpty)
            } else {
                controller.release()
                await wait { controller.display.phase == .ready }
                XCTAssertEqual(delivered, ["Complete recording"])
                controller.cancel()
            }
            XCTAssertTrue(recorder.halted)
        }
    }

    func testPreviewTimeoutRemainsListeningButFinalTimeoutIsTerminal() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder,
            provider: FixedTranscriber(result: .failure(.timeout))
        ) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.frames(duration: 4.1, rms: 0.3, hasSignal: true))
        await wait { controller.display.warning?.contains("Live transcript update delayed") == true }
        XCTAssertEqual(controller.display.phase, .listening)
        XCTAssertTrue(controller.display.microphoneActive)
        XCTAssertNotEqual(activityFixture(
            voice: controller.display, agent: CodexAgentDisplay()
        ).phase, .failed)
        controller.release()
        XCTAssertNil(controller.display.warning, "Preview warning cannot survive into finalization")
        await wait { controller.display.phase == .failed }
        XCTAssertTrue(controller.display.warning?.contains("Final transcription timed out") == true)
        XCTAssertEqual(controller.display.failureCategory, .transcription)
        XCTAssertTrue(activityFixture(voice: controller.display, agent: CodexAgentDisplay()).detail.contains(VoiceFailureCategory.transcription.guidance))
    }

    func testEmptyPreviewDoesNotShowNeedsAttentionOrSilenceWarning() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder,
            provider: FixedTranscriber(result: .failure(.empty))
        ) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.frames(duration: 4.1, rms: 0.00005, hasSignal: true))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.display.phase, .listening)
        XCTAssertNil(controller.display.warning)
        XCTAssertNotEqual(activityFixture(
            voice: controller.display, agent: CodexAgentDisplay()
        ).phase, .failed)
        controller.cancel()
    }

    func testPressFramesReleaseAndFinalTranscript() async {
        let recorder = FakeVoiceRecorder()
        var delivered = [String]()
        let store = InteractionTraceStore(writer: TraceFileWriter(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("groq-trace-\(UUID().uuidString)")
        ))
        let trace = store.begin(conversationID: UUID(), provider: "groq", trigger: .shortcut)
        let controller = VoiceSessionController(
            recorder: recorder, provider: FixedTranscriber(result: .success("Open the project"))
        ) { _ in } onFinalTranscript: { text, _ in delivered.append(text) }
        controller.setTrace(trace)
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.frames(duration: 1.1, rms: 0.1, hasSignal: true))
        XCTAssertEqual(controller.display.phase, .listening)
        XCTAssertTrue(controller.display.microphoneActive)
        controller.release()
        XCTAssertTrue(recorder.halted)
        XCTAssertEqual(controller.display.phase, .finalizing)
        XCTAssertFalse(controller.display.microphoneActive)
        await wait { controller.display.phase == .ready }
        XCTAssertEqual(controller.display.transcript, "Open the project")
        XCTAssertFalse(controller.display.provisional)
        XCTAssertEqual(delivered, ["Open the project"])
        let timeline = store.records(for: trace.id).map(\.event)
        XCTAssertTrue(timeline.contains(.microphoneFirstFrames))
        XCTAssertTrue(timeline.contains(.transcriptionFinalizing))
        XCTAssertTrue(timeline.contains(.transcriptionCompleted))
    }

    func testPreviewFailureDoesNotStopRecording() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder,
            provider: FixedTranscriber(result: .failure(.rateLimited(retryAfter: 30)))
        ) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.frames(duration: 4.1, rms: 0.3, hasSignal: true))
        await wait { controller.display.warning?.contains("rate limit") == true }
        XCTAssertEqual(controller.display.phase, .listening)
        XCTAssertTrue(controller.display.microphoneActive)
        XCTAssertFalse(recorder.halted)
        controller.release()
        XCTAssertTrue(recorder.halted)
        await wait { controller.display.phase == .failed }
        XCTAssertFalse(controller.display.microphoneActive)
    }

    func testPermissionDeniedDoesNotClaimListening() async {
        let recorder = FakeVoiceRecorder()
        recorder.startError = .denied
        let controller = VoiceSessionController(
            recorder: recorder, provider: FixedTranscriber(result: .success("unused"))
        ) { _ in }
        controller.press()
        await wait { controller.display.phase == .failed }
        XCTAssertFalse(controller.display.microphoneActive)
        XCTAssertEqual(recorder.startCount, 1)
    }

    func testReleaseBeforeStartDoesNotSubmitAudio() async {
        let recorder = FakeVoiceRecorder()
        recorder.delayStart = true
        let counter = CountingTranscriber()
        let controller = VoiceSessionController(recorder: recorder, provider: counter) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        controller.release()
        XCTAssertEqual(controller.display.phase, .idle)
        XCTAssertFalse(controller.display.microphoneActive)
        recorder.completeStart()
        await Task.yield()
        XCTAssertNotEqual(controller.display.phase, .listening)
        let count = await counter.callCount()
        XCTAssertEqual(count, 0)
    }

    func testZeroSampleReleaseCancelsWithoutCallingBatchProvider() async {
        let recorder = FakeVoiceRecorder()
        recorder.fixture = WAVEncoding.encode([])
        let counter = CountingTranscriber()
        let controller = VoiceSessionController(recorder: recorder, provider: counter) { _ in }
            onFinalTranscript: { _, _ in XCTFail("Empty recording must not submit") }
        controller.press()
        await wait { recorder.startCount == 1 }
        controller.release()
        await wait { controller.display.phase == .idle }
        XCTAssertTrue(recorder.halted)
        XCTAssertNil(controller.display.warning)
        let calls = await counter.callCount()
        XCTAssertEqual(calls, 0)
    }

    func testRapidRepressIgnoresOldFinalResponse() async {
        let recorder = FakeVoiceRecorder()
        let transcriber = PausingTranscriber()
        let controller = VoiceSessionController(recorder: recorder, provider: transcriber) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.frames(duration: 1.5, rms: 0.1, hasSignal: true))
        controller.release()
        await wait { await transcriber.callCount() == 1 }

        controller.press()
        await wait { recorder.startCount == 2 }
        recorder.emit(.frames(duration: 1.5, rms: 0.1, hasSignal: true))
        controller.release()
        await wait { await transcriber.callCount() == 2 }
        await transcriber.resolve(index: 0, text: "Wrong old transcript")
        await Task.yield()
        XCTAssertNotEqual(controller.display.transcript, "Wrong old transcript")
        await transcriber.resolve(index: 1, text: "New transcript")
        await wait { controller.display.phase == .ready }
        XCTAssertEqual(controller.display.transcript, "New transcript")
    }

    func testMicrophoneInterruptionStopsHardwareImmediately() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder, provider: FixedTranscriber(result: .success("unused"))
        ) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.frames(duration: 0.6, rms: 0.1, hasSignal: true))
        recorder.emit(.failure(.interrupted))
        XCTAssertTrue(recorder.halted)
        XCTAssertFalse(controller.display.microphoneActive)
        XCTAssertEqual(controller.display.phase, .failed)
        recorder.emit(.frames(duration: 2, rms: 0.2, hasSignal: true))
        XCTAssertEqual(controller.display.phase, .failed)
    }

    func testCaptureReadyBeforeHealthBatchAndCancelRejectsLateReadiness() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(recorder: recorder,
            provider: FixedTranscriber(result: .success("unused"))) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.captureStarted(frameCount: 160))
        XCTAssertTrue(controller.display.microphoneActive)
        XCTAssertEqual(controller.display.elapsed, 0)
        controller.cancel()
        recorder.emit(.captureStarted(frameCount: 160))
        XCTAssertFalse(controller.display.microphoneActive)
    }

    func testEngineStartedButNoPCMFramesFailsClosed() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder, provider: FixedTranscriber(result: .success("unused"))
        ) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        // Start reports success, but the real-time audio tap never delivers frames.
        // The watchdog must stop the recorder and never claim to be listening.
        try? await Task.sleep(for: .seconds(2.65))
        XCTAssertEqual(controller.display.phase, .failed)
        XCTAssertFalse(controller.display.microphoneActive)
        XCTAssertTrue(controller.display.warning?.contains("did not deliver") == true)
        XCTAssertTrue(recorder.halted)
    }

    func testMutedMicrophoneWarnsDuringRecordingButEndsQuietly() async {
        let recorder = FakeVoiceRecorder()
        recorder.fixture = WAVEncoding.encode(ArraySlice(repeating: 0, count: 16_000))
        let controller = VoiceSessionController(
            recorder: recorder, provider: FixedTranscriber(result: .success("unused"))
        ) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        recorder.emit(.frames(duration: 3, rms: 0, hasSignal: false))
        XCTAssertEqual(controller.display.phase, .preparing)
        XCTAssertNotNil(controller.display.warning)
        controller.release()
        await wait { controller.display.phase == .idle }
        XCTAssertEqual(controller.display, VoiceDisplay())
    }

    func testMissingProviderConfigFailsBeforeMicrophoneStart() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder, provider: UnconfiguredTranscriber()
        ) { _ in }
        controller.press()
        XCTAssertEqual(controller.display.phase, .failed)
        XCTAssertTrue(controller.display.warning?.contains("key") == true)
        XCTAssertEqual(recorder.startCount, 0)
        XCTAssertFalse(controller.display.microphoneActive)
    }

    func testStaleMicrophoneEventsNeverAffectNewSession() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder, provider: FixedTranscriber(result: .success("Done"))
        ) { _ in }
        controller.press()
        await wait { recorder.startCount == 1 }
        let oldID = controller.currentSession!
        recorder.emit(.frames(duration: 0.5, rms: 0.2, hasSignal: true))
        controller.release()
        controller.press()
        await wait { recorder.startCount == 2 }
        let newID = controller.currentSession!
        XCTAssertNotEqual(oldID, newID)
        recorder.emit(.failure(.interrupted), for: oldID)
        XCTAssertNotEqual(controller.display.phase, .failed)
        recorder.emit(.frames(duration: 1.5, rms: 0.2, hasSignal: true), for: newID)
        XCTAssertEqual(controller.display.phase, .listening)
        controller.cancel()
    }

    func testRepeatedPress50TimesNeverCreatesConcurrentCapture() async {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceSessionController(
            recorder: recorder, provider: FixedTranscriber(result: .success("Done"))
        ) { _ in }
        for _ in 0..<50 {
            controller.press()
            controller.press() // duplicate physical key-down
            controller.release()
            controller.cancel()
        }
        await Task.yield()
        XCTAssertEqual(controller.display.phase, .idle)
        XCTAssertFalse(controller.display.microphoneActive)
        XCTAssertFalse(recorder.holdingCapture)
    }

    private func wait(
        _ condition: @escaping @MainActor () async -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<100 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for expected state", file: file, line: line)
    }
}

@MainActor
private final class FakeVoiceRecorder: VoiceCapturing {
    var startCount = 0
    var startError: MicrophoneError?
    var delayStart = false
    private var startContinuation: CheckedContinuation<Void, Error>?
    var halted = false
    private var activeSession: UUID?
    private var callback: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    private var callbacks: [UUID: @MainActor @Sendable (MicrophoneEvent) -> Void] = [:]
    var holdingCapture: Bool { activeSession != nil }
    var fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 16_000))

    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        startCount += 1
        if let startError { throw startError }
        if delayStart {
            try await withCheckedThrowingContinuation { continuation in
                self.startContinuation = continuation
            }
        }
        try Task.checkCancellation()
        activeSession = sessionID
        halted = false
        callback = onEvent
        callbacks[sessionID] = onEvent
    }

    func completeStart() {
        startContinuation?.resume()
        startContinuation = nil
    }
    func emit(_ event: MicrophoneEvent) { callback?(event) }
    func emit(_ event: MicrophoneEvent, for sessionID: UUID) {
        callbacks[sessionID]?(event)
    }
    func snapshot(lastSeconds: Double?) async -> AudioClip? { fixture }
    func halt(sessionID: UUID) {
        if activeSession == sessionID { halted = true }
    }
    func stop(sessionID: UUID) async -> AudioClip? {
        guard activeSession == sessionID else { return nil }
        halted = true
        activeSession = nil
        return fixture
    }
    func abort(sessionID: UUID) {
        if activeSession == sessionID {
            halted = true
            activeSession = nil
        }
    }
}

private struct UnconfiguredTranscriber: TranscriptionProvider {
    var configurationIssue: TranscriptionError? { .notConfigured }
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) async throws -> String {
        throw TranscriptionError.notConfigured
    }
}

private struct FixedTranscriber: TranscriptionProvider {
    let result: Result<String, TranscriptionError>
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) async throws -> String {
        try result.get()
    }
}

private actor CountingTranscriber: TranscriptionProvider {
    private var count = 0
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) async throws -> String {
        count += 1
        return "unused"
    }
    func callCount() -> Int { count }
}

private actor PausingTranscriber: TranscriptionProvider {
    private var waiters: [CheckedContinuation<String, Error>] = []
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose, language: String?) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }
    func callCount() -> Int { waiters.count }
    func resolve(index: Int, text: String) {
        waiters[index].resume(returning: text)
    }
}
