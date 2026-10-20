import Foundation
import CryptoKit
import XCTest
@testable import MacVoiceCompanion

final class MoonshineTranscriptTests: XCTestCase {
    func testStableLinesReplaceRevisionsAndPreserveRepeatedPhrases() throws {
        var transcript = MoonshineTranscript()
        XCTAssertEqual(transcript.update(id: 9, text: "open", complete: false)?.text, "open")
        XCTAssertEqual(transcript.update(id: 9, text: "open the project", complete: false)?.revision, 2)
        XCTAssertNil(transcript.update(id: 9, text: "open the project", complete: false))
        XCTAssertEqual(transcript.update(id: 9, text: "yes", complete: true)?.provisional, false)
        XCTAssertEqual(transcript.update(id: 20, text: "yes", complete: true)?.text, "yes yes")
        XCTAssertEqual(try transcript.result(), .transcript("yes yes"))
    }
    func testNoSpeechAndFinalCallbackErrorAreDifferentOutcomes() throws {
        var transcript = MoonshineTranscript()
        XCTAssertEqual(try transcript.result(), .noSpeech)
        _ = transcript.update(id: 1, text: "partial words", complete: false)
        transcript.fail()
        XCTAssertThrowsError(try transcript.result()) { XCTAssertEqual($0 as? TranscriptionError, .localInference) }
    }
    func testWhitespaceLineCanBeRevisedAndHasNoInventedContent() throws {
        var transcript = MoonshineTranscript()
        _ = transcript.update(id: 1, text: " \n", complete: false)
        XCTAssertEqual(try transcript.result(), .noSpeech)
        _ = transcript.update(id: 1, text: "Hello.", complete: true)
        _ = transcript.update(id: 2, text: "Hello.", complete: false)
        XCTAssertEqual(try transcript.result(), .transcript("Hello. Hello."))
        XCTAssertThrowsError(try transcript.result(final: true))
    }
}

/// Test-only instrumentation; waits never hold the lock. The fake is called on
/// the real inference queue and deliberately blocks to exercise cancellation.
private final class MoonshineProbe: @unchecked Sendable {
    let lock = NSLock()
    let unblockLoad = DispatchSemaphore(value: 0), unblockSend = DispatchSemaphore(value: 0)
    let unblockFinish = DispatchSemaphore(value: 0)
    var blockLoad = false, blockSend = false, blockFinish = false
    private var loading = false, sending = false, finishing = false
    private var loads = 0, unloads = 0, starts = 0, cancels = 0
    private var payload = Data()
    var final: LiveTranscriptionResult = .transcript("recognized words")
    var finishError: TranscriptionError?
    private var callback: (@Sendable (LiveTranscriptSnapshot) -> Void)?
    var counts: (loads: Int, unloads: Int, starts: Int, cancels: Int) { lock.withLock { (loads, unloads, starts, cancels) } }
    var didLoad: Bool { lock.withLock { loading } }
    var didSend: Bool { lock.withLock { sending } }
    var didFinish: Bool { lock.withLock { finishing } }
    var bytes: Data { lock.withLock { payload } }
    func create() -> any MoonshineRecognizing {
        lock.withLock { loads += 1; loading = true }
        if blockLoad { _ = unblockLoad.wait(timeout: .now() + 5) }
        return ProbeRecognizer(self)
    }
    func started(_ callback: @escaping @Sendable (LiveTranscriptSnapshot) -> Void) {
        lock.withLock { starts += 1; payload = Data(); self.callback = callback }
    }
    func send(_ bytes: Data) {
        lock.withLock { sending = true; payload.append(bytes) }
        if blockSend { _ = unblockSend.wait(timeout: .now() + 5) }
        emit("live words", revision: 1)
    }
    func finish() {
        lock.withLock { finishing = true }
        if blockFinish { _ = unblockFinish.wait(timeout: .now() + 5) }
    }
    func cancelled() { lock.withLock { cancels += 1 } }
    func unloaded() { lock.withLock { unloads += 1 } }
    func emit(_ text: String, revision: UInt64) {
        let callback = lock.withLock { callback }
        callback?(.init(text: text, provisional: true, revision: revision))
    }
}
private final class ProbeRecognizer: MoonshineRecognizing {
    let probe: MoonshineProbe
    init(_ probe: MoonshineProbe) { self.probe = probe }
    func start(onSnapshot: @escaping @Sendable (LiveTranscriptSnapshot) -> Void) { probe.started(onSnapshot) }
    func addPCM(_ bytes: Data) { probe.send(bytes) }
    func finish() throws -> LiveTranscriptionResult {
        probe.finish()
        if let error = probe.finishError { throw error }
        return probe.final
    }
    func cancel() { probe.cancelled() }
    deinit { probe.unloaded() }
}
private actor MoonshineIdleClock {
    private var waits = [(Double, CheckedContinuation<Void, Error>)]()
    func wait(_ seconds: Double) async throws { try await withCheckedThrowingContinuation { waits.append((seconds, $0)) } }
    func durations() -> [Double] { waits.map(\.0) }
    func fire() { let old = waits; waits.removeAll(); old.forEach { $0.1.resume() } }
}
private actor SnapshotLog {
    private var values = [LiveTranscriptSnapshot]()
    func append(_ event: LiveTranscriptEvent) { if case .snapshot(let snapshot) = event { values.append(snapshot) } }
    func all() -> [LiveTranscriptSnapshot] { values }
}

@MainActor
final class MoonshineRuntimeTests: XCTestCase {
    private func runtime(_ probe: MoonshineProbe, clock: MoonshineIdleClock? = nil,
                         loadTimeout: Double = 2, operationTimeout: Double = 2) -> MoonshineRuntime {
        MoonshineRuntime(configuration: .init(model: URL(fileURLWithPath: "/unused-test-model"),
            loadTimeout: loadTimeout, operationTimeout: operationTimeout), makeEngine: { probe.create() },
            idleWait: { seconds in
                if let clock { try await clock.wait(seconds) }
                else { try await Task.sleep(for: .seconds(seconds)) }
            })
    }
    func testWarmReuseFreshStreamsAndProductionIdleDeadline() async throws {
        let probe = MoonshineProbe(), clock = MoonshineIdleClock()
        let runtime = runtime(probe, clock: clock)
        for _ in 0..<2 {
            let channel = try await runtime.connect(id: UUID()) { _ in }
            try await channel.sendPCM(Data([1, 2, 3, 4]))
            let result = try await channel.finish()
            XCTAssertEqual(result, .transcript("recognized words"))
            await channel.cancel() // completed cleanup must be idempotent
        }
        XCTAssertEqual(probe.counts.loads, 1); XCTAssertEqual(probe.counts.starts, 2)
        await wait { !(await clock.durations()).isEmpty }
        let durations = await clock.durations(); XCTAssertTrue(durations.allSatisfy { $0 == 30 })
        await clock.fire(); await wait { probe.counts.unloads == 1 }; await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.unloads, 1)
        runtime.shutdown(); await clock.fire()
    }
    func testReplacementDuringLoadCoalescesAndRejectsOldCompletion() async throws {
        let probe = MoonshineProbe(); probe.blockLoad = true
        let runtime = runtime(probe)
        let first = Task { try await runtime.connect(id: UUID()) { _ in } }
        await wait { probe.didLoad }
        let second = Task { try await runtime.connect(id: UUID()) { _ in } }
        do { _ = try await first.value; XCTFail("Replaced recording connected") } catch is CancellationError {} catch { XCTFail("\(error)") }
        probe.unblockLoad.signal()
        let channel = try await second.value
        XCTAssertEqual(probe.counts.loads, 1); XCTAssertEqual(probe.counts.starts, 1)
        await channel.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.unloads, 1)
    }
    func testCancelBlockedInferenceReturnsWithoutWaitingAndDropsLateSnapshots() async throws {
        let probe = MoonshineProbe(); probe.blockSend = true
        let runtime = runtime(probe), log = SnapshotLog()
        let channel = try await runtime.connect(id: UUID()) { event in Task { await log.append(event) } }
        let send = Task { try await channel.sendPCM(Data([0, 0])) }
        await wait { probe.didSend }
        await channel.cancel()
        // Await before releasing native fake: cancellation cannot join that call.
        do { try await send.value; XCTFail("Cancelled inference succeeded") } catch is CancellationError {} catch { XCTFail("\(error)") }
        probe.unblockSend.signal(); runtime.shutdown(); await runtime.waitForCleanup()
        let values = await log.all(); XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.counts.unloads, 1)
    }
    func testLoadTimeoutDoesNotBlockMainActorOrPublishLateModel() async {
        let probe = MoonshineProbe(); probe.blockLoad = true
        let runtime = runtime(probe, loadTimeout: 0.03)
        do { _ = try await runtime.connect(id: UUID()) { _ in }; XCTFail("Expected load timeout") }
        catch { XCTAssertEqual(error as? TranscriptionError, .localTimeout) }
        probe.unblockLoad.signal(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.starts, 0); XCTAssertEqual(probe.counts.unloads, 1)
        runtime.shutdown()
    }
    func testResetDuringLoadFencesCompletionAndFreshRecordingLoadsAgain() async throws {
        let probe = MoonshineProbe(); probe.blockLoad = true
        let runtime = runtime(probe)
        let load = Task { try await runtime.connect(id: UUID()) { _ in } }
        await wait { probe.didLoad }; runtime.shutdown()
        do { _ = try await load.value; XCTFail("Reset load connected") } catch is CancellationError {} catch { XCTFail("\(error)") }
        probe.unblockLoad.signal(); await runtime.waitForCleanup()
        probe.blockLoad = false
        let next = try await runtime.connect(id: UUID()) { _ in }
        XCTAssertEqual(probe.counts.loads, 2)
        await next.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.unloads, 2)
    }
    func testNoSpeechAndInferenceFailureRetireDifferently() async throws {
        let probe = MoonshineProbe(); probe.final = .noSpeech
        let runtime = runtime(probe)
        let quiet = try await runtime.connect(id: UUID()) { _ in }
        let result = try await quiet.finish(); XCTAssertEqual(result, .noSpeech)
        let next = try await runtime.connect(id: UUID()) { _ in }
        probe.finishError = .localInference
        do { _ = try await next.finish(); XCTFail("Expected failure") }
        catch { XCTAssertEqual(error as? TranscriptionError, .localInference) }
        await runtime.waitForCleanup(); XCTAssertEqual(probe.counts.unloads, 1)
        runtime.shutdown()
    }
    func testMemoryPressureDefersActiveRetirementAndPreventsIdleRetention() async throws {
        let probe = MoonshineProbe(); let runtime = runtime(probe)
        let channel = try await runtime.connect(id: UUID()) { _ in }
        runtime.memoryPressure(); XCTAssertEqual(probe.counts.unloads, 0)
        _ = try await channel.finish(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.unloads, 1)
        runtime.shutdown()
    }
    func testTaskCancellationDuringLoadRevokesBeforeNativeReturns() async {
        let probe = MoonshineProbe(); probe.blockLoad = true
        let runtime = runtime(probe)
        let load = Task { try await runtime.connect(id: UUID()) { _ in } }
        await wait { probe.didLoad }
        load.cancel()
        do { _ = try await load.value; XCTFail("Cancelled load connected") } catch is CancellationError {} catch { XCTFail("\(error)") }
        probe.unblockLoad.signal(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.starts, 0); XCTAssertEqual(probe.counts.unloads, 1)
        runtime.shutdown()
    }
    func testOldIdleTimerCannotRetireNewActiveStream() async throws {
        let probe = MoonshineProbe(), clock = MoonshineIdleClock()
        let runtime = runtime(probe, clock: clock)
        let first = try await runtime.connect(id: UUID()) { _ in }
        _ = try await first.finish()
        await wait { !(await clock.durations()).isEmpty }
        let next = try await runtime.connect(id: UUID()) { _ in }
        await clock.fire(); await Task.yield(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.unloads, 0)
        try await next.sendPCM(Data([1, 0]))
        await next.cancel(); runtime.shutdown(); await clock.fire(); await runtime.waitForCleanup()
    }
    func testOperationTimeoutRevokesLateResultAndRetiresAfterNativeReturns() async throws {
        let probe = MoonshineProbe(); probe.blockSend = true
        let runtime = runtime(probe, operationTimeout: 0.03)
        let channel = try await runtime.connect(id: UUID()) { _ in }
        do { try await channel.sendPCM(Data([0, 0])); XCTFail("Expected operation timeout") }
        catch { XCTAssertEqual(error as? TranscriptionError, .localTimeout) }
        probe.unblockSend.signal(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.unloads, 1)
        runtime.shutdown()
    }
    func testCancellationDuringFinalizationDoesNotAcceptLateSuccess() async throws {
        let probe = MoonshineProbe(); probe.blockFinish = true
        let runtime = runtime(probe)
        let channel = try await runtime.connect(id: UUID()) { _ in }
        let final = Task { try await channel.finish() }
        await wait { probe.didFinish }
        await channel.cancel()
        do { _ = try await final.value; XCTFail("Late final submitted") } catch is CancellationError {} catch { XCTFail("\(error)") }
        probe.unblockFinish.signal(); runtime.shutdown(); await runtime.waitForCleanup()
        XCTAssertEqual(probe.counts.unloads, 1)
    }
    private func wait(_ predicate: () async -> Bool) async {
        for _ in 0..<500 { if await predicate() { return }; try? await Task.sleep(for: .milliseconds(2)) }
        XCTFail("Expected lifecycle observation")
    }
}

@MainActor
final class MoonshineVoiceTests: XCTestCase {
    private func fixture(_ probe: MoonshineProbe, samples: Int = 4_000, amplitude: Float = 0) -> (StreamingVoiceController, MoonshineRuntime, MoonshineMicrophone, VoiceDelivery) {
        let mic = MoonshineMicrophone(clip: WAVEncoding.encode(ArraySlice(repeating: amplitude, count: samples)))
        let runtime = MoonshineRuntime(configuration: .init(model: URL(fileURLWithPath: "/test")), makeEngine: { probe.create() })
        let delivery = VoiceDelivery()
        let voice = StreamingVoiceController(recorder: mic, provider: TestMoonshineProvider(runtime: runtime),
            publish: { _ in }, onFinalTranscript: { delivery.texts.append($0); delivery.ids.append($1) })
        return (voice, runtime, mic, delivery)
    }
    func testSilentReleaseIsNeutralAndDoesNotSubmitOrSuggestMicrophoneFailure() async {
        let probe = MoonshineProbe(); probe.final = .noSpeech
        let (voice, runtime, mic, delivery) = fixture(probe)
        voice.press(); await wait { mic.started && voice.display.warning == nil }
        voice.release(); XCTAssertTrue(mic.halted)
        await wait { voice.display.phase == .idle }
        XCTAssertTrue(delivery.texts.isEmpty); XCTAssertNil(voice.display.failureCategory)
        XCTAssertEqual(probe.bytes.count, 8_000)
        runtime.shutdown(); await runtime.waitForCleanup()
    }
    func testBriefQuietWordBypassesCloudEnergyGateAndTailIsDeliveredOnce() async {
        let probe = MoonshineProbe(); probe.final = .transcript("yes")
        let (voice, runtime, mic, delivery) = fixture(probe, samples: 1_000, amplitude: 0.00001)
        voice.press(); await wait { mic.started && voice.display.warning == nil }
        mic.emit(.frames(duration: 0.02, rms: 0.00001, hasSignal: false, pcm: Data(mic.clip.wav.dropFirst(44).prefix(640))))
        XCTAssertEqual(voice.display.phase, .listening)
        voice.release(); XCTAssertTrue(mic.halted)
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(delivery.texts, ["yes"])
        XCTAssertEqual(probe.bytes, Data(mic.clip.wav.dropFirst(44)))
        voice.release(); XCTAssertEqual(delivery.texts.count, 1)
        voice.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
    }
    func testLiveRevisionsAreOrderedAndCannotSubmitBeforeRelease() async {
        let probe = MoonshineProbe()
        let (voice, runtime, mic, delivery) = fixture(probe, amplitude: 0.3)
        voice.press(); await wait { mic.started && voice.display.warning == nil }
        probe.emit("correct latest text", revision: 2)
        probe.emit("stale text", revision: 1)
        await wait { voice.display.transcript == "correct latest text" }
        XCTAssertTrue(voice.display.provisional); XCTAssertTrue(delivery.texts.isEmpty)
        voice.release(); await wait { voice.display.phase == .ready }
        XCTAssertEqual(delivery.texts, ["recognized words"])
        probe.emit("late replacement", revision: 100)
        await Task.yield(); XCTAssertEqual(voice.display.transcript, "recognized words")
        voice.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
    }
    func testFinalInferenceErrorNeverSubmitsVisiblePartialText() async {
        let probe = MoonshineProbe(); probe.finishError = .localInference
        let (voice, runtime, mic, delivery) = fixture(probe, amplitude: 0.2)
        voice.press(); await wait { mic.started && voice.display.warning == nil }
        probe.emit("partial text", revision: 1)
        await wait { voice.display.transcript == "partial text" }
        voice.release(); await wait { voice.display.phase == .failed }
        XCTAssertTrue(delivery.texts.isEmpty); XCTAssertEqual(voice.display.failureCategory, .localTranscription)
        XCTAssertTrue(mic.halted)
        voice.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
    }
    func testBacklogStopsCaptureWithLocalErrorInsteadOfDroppingAudio() async {
        let probe = MoonshineProbe()
        let (voice, runtime, mic, delivery) = fixture(probe)
        voice.press(); await wait { mic.started && voice.display.warning == nil }
        mic.emit(.frames(duration: 10, rms: 0.1, hasSignal: true, pcm: Data(repeating: 0, count: 320_000)))
        XCTAssertEqual(voice.display.phase, .failed); XCTAssertTrue(mic.halted)
        XCTAssertEqual(voice.display.failureCategory, .localTranscription); XCTAssertTrue(delivery.texts.isEmpty)
        voice.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
    }
    func testMissingModelFailsBeforeMicrophoneStarts() async {
        let mic = MoonshineMicrophone(clip: WAVEncoding.encode([]))
        let config = MoonshineConfiguration(model: URL(fileURLWithPath: "/nonexistent-moonshine-test-model"))
        let runtime = MoonshineRuntime(configuration: config)
        let voice = StreamingVoiceController(recorder: mic, provider: MoonshineProvider(runtime: runtime, configuration: config), publish: { _ in })
        voice.press()
        XCTAssertEqual(voice.display.phase, .failed); XCTAssertFalse(mic.started)
        XCTAssertEqual(voice.display.failureCategory, .localTranscription)
        voice.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
    }
    private func wait(_ predicate: () -> Bool) async {
        for _ in 0..<500 { if predicate() { return }; try? await Task.sleep(for: .milliseconds(2)) }
        XCTFail("Expected voice state")
    }
}
@MainActor private final class VoiceDelivery { var texts = [String](); var ids = [UUID]() }
private struct TestMoonshineProvider: LiveTranscriptionProvider {
    let runtime: MoonshineRuntime
    var configurationIssue: TranscriptionError? { nil }
    var presentation: LiveTranscriptionPresentation { .moonshine }
    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) async throws -> any LiveTranscriptionChannel {
        try await runtime.connect(id: sessionID, onEvent: onEvent)
    }
}
@MainActor private final class MoonshineMicrophone: VoiceCapturing {
    let clip: AudioClip
    var started = false, halted = false
    private var id: UUID?
    private var callback: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    init(clip: AudioClip) { self.clip = clip }
    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        id = sessionID; started = true; callback = onEvent
    }
    func emit(_ event: MicrophoneEvent) { callback?(event) }
    func snapshot(lastSeconds: Double?) async -> AudioClip? { clip }
    func halt(sessionID: UUID) { if id == sessionID { halted = true } }
    func stop(sessionID: UUID) async -> AudioClip? { id == sessionID ? clip : nil }
    func abort(sessionID: UUID) { if id == sessionID { halted = true; id = nil } }
}

final class MoonshineConfigurationTests: XCTestCase {
    func testReceiptAndHashesDetectChangedMissingAndEmptyAssets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = MoonshineConfiguration(model: root)
        var hashes = [String: String]()
        for file in MoonshineConfiguration.files {
            let bytes = Data(file.utf8)
            try bytes.write(to: root.appendingPathComponent(file))
            hashes[file] = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertFalse(config.installed, "Model files without a completed receipt are not installed")
        let receipt: [String: Any] = ["sdk": "0.1.5", "revision": "quantized_26_08_21", "sha256": hashes]
        try JSONSerialization.data(withJSONObject: receipt).write(to: root.appendingPathComponent("installation.json"))
        XCTAssertTrue(config.installed); XCTAssertNoThrow(try config.verifyInstallation())
        try Data("modified".utf8).write(to: root.appendingPathComponent("encoder.ort"))
        XCTAssertThrowsError(try config.verifyInstallation()) { XCTAssertEqual($0 as? TranscriptionError, .localModelLoad) }
        try Data().write(to: root.appendingPathComponent("encoder.ort"))
        XCTAssertFalse(config.installed)
        XCTAssertThrowsError(try config.verifyInstallation()) { XCTAssertEqual($0 as? TranscriptionError, .localModelMissing) }
    }
}
