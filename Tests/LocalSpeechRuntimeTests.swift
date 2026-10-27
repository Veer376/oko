import Darwin
import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class LocalSpeechRuntimeTests: XCTestCase {
    private var directories: [URL] = []
    override func tearDown() {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories = []
        super.tearDown()
    }
    private func setup(_ mode: String = "normal", timeout: Double = 2,
                       idleWait: @escaping @MainActor (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
                       policy: SpeechSegmentationPolicy = .boundedClauses) throws -> (ChatterboxSpeechProvider, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("model.safetensors")); directories.append(root)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/local_tts_worker.py")
        var config = LocalSpeechConfiguration(python: URL(fileURLWithPath: "/usr/bin/python3"), script: fixture, model: root)
        config.environment["LOCAL_TTS_FIXTURE"] = mode
        config.loadTimeout = max(2, timeout); config.chunkTimeout = timeout
        config.segmentationPolicy = policy
        return (ChatterboxSpeechProvider(configuration: config, runtime: LocalSpeechRuntime(idleWait: idleWait)), root)
    }
    private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition did not become true", file: file, line: line)
    }
    private func pid(_ root: URL) throws -> pid_t {
        try XCTUnwrap(pid_t(String(contentsOf: root.appendingPathComponent("started"), encoding: .utf8)))
    }
    private func session(_ provider: ChatterboxSpeechProvider, audio: @escaping @MainActor (Data) async -> Void = { _ in }) async throws -> any SpeechTextSession {
        try await provider.connect(onAudio: audio, onFinished: {}, onFailure: { _ in XCTFail("Unexpected callback failure") })
    }

    func testSilentSessionNeverLaunchesAndProductionResourceIsBundled() async throws {
        XCTAssertNotNil(ChatterboxConfiguration.development())
        let (provider, root) = try setup()
        let s = try await session(provider)
        try await s.send(" \n", flush: true)
        s.cancel(); provider.runtime.shutdown(); await provider.runtime.waitForShutdown()
        XCTAssertEqual(provider.runtime.launches, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path))
    }

    func testPreparationLoadsWithoutSynthesisAndReusesUntilIdleExpiry() async throws {
        var deadline: CheckedContinuation<Void, Never>?
        let (provider, root) = try setup(idleWait: { seconds in
            XCTAssertEqual(seconds, 60)
            await withCheckedContinuation { deadline = $0 }
        })
        var packets = 0
        let s = try await session(provider, audio: { _ in packets += 1 })
        try await s.prepare()
        await wait { deadline != nil }
        XCTAssertEqual(provider.runtime.launches, 1)
        XCTAssertEqual(packets, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("requests").path))
        try await s.send("First actual answer.", flush: true)
        deadline?.resume(); deadline = nil // cancelled preload deadline cannot kill active synthesis
        XCTAssertEqual(provider.runtime.launches, 1)
        XCTAssertEqual(packets, 2)
        try await s.finish(); s.playbackFinished()
        await wait { deadline != nil }
        deadline?.resume(); deadline = nil
        await wait { !provider.runtime.hasWorker }
        await provider.runtime.waitForShutdown()
    }

    func testPreparedModelExpiresWhileWaitingAndReloadsForLateText() async throws {
        var deadline: CheckedContinuation<Void, Never>?
        let (provider, _) = try setup(idleWait: { _ in
            await withCheckedContinuation { deadline = $0 }
        })
        let s = try await session(provider)
        try await s.prepare()
        await wait { deadline != nil }
        deadline?.resume(); deadline = nil
        await wait { !provider.runtime.hasWorker }
        await provider.runtime.waitForShutdown()
        try await s.send("Late answer.", flush: true)
        XCTAssertEqual(provider.runtime.launches, 2)
        s.cancel(); await provider.runtime.waitForShutdown()
    }

    func testPreparationCancellationAndShutdownDoNotResurrectWorker() async throws {
        for shutdown in [false, true] {
            let (provider, root) = try setup("hold_ready")
            let s = try await session(provider)
            let preparing = Task { try await s.prepare() }
            await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path) }
            let child = try pid(root)
            if shutdown { provider.runtime.shutdown() } else { s.cancel() }
            try Data().write(to: root.appendingPathComponent("release"))
            do { try await preparing.value; XCTFail("Obsolete preparation succeeded") } catch { }
            await provider.runtime.waitForShutdown()
            XCTAssertFalse(provider.runtime.hasWorker)
            XCTAssertEqual(kill(child, 0), -1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("requests").path))
        }
    }

    func testPreparationFailureDoesNotSynthesizeOrRetry() async throws {
        let (provider, root) = try setup("unavailable")
        let s = try await session(provider)
        do { try await s.prepare(); XCTFail("Preparation should fail") }
        catch { XCTAssertEqual(error as? SpeechFailure, .localNotConfigured) }
        s.cancel(); await provider.runtime.waitForShutdown()
        XCTAssertEqual(provider.runtime.launches, 1)
        XCTAssertFalse(provider.runtime.hasWorker)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("requests").path))
    }

    func testOrderedStreamingWarmReuseAndIdleUnload() async throws {
        var deadline: CheckedContinuation<Void, Never>?
        let (provider, root) = try setup(idleWait: { seconds in
            XCTAssertEqual(seconds, 60)
            await withCheckedContinuation { deadline = $0 }
        })
        var bytes = 0
        let first = try await session(provider, audio: { bytes += $0.count })
        try await first.send("First phrase.", flush: true)
        try await first.send("Second phrase.", flush: false)
        try await first.finish(); first.playbackFinished()
        await wait { deadline != nil }
        XCTAssertTrue(provider.runtime.hasWorker); let firstPID = try pid(root)
        let second = try await session(provider)
        deadline?.resume(); deadline = nil // cancelled old deadline cannot kill a new lease
        try await second.send("Next answer.", flush: true)
        XCTAssertEqual(provider.runtime.launches, 1); XCTAssertEqual(try pid(root), firstPID)
        XCTAssertEqual(bytes, 19200)
        let requests = try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(requests.count, 3)
        try await second.finish(); second.playbackFinished()
        await wait { deadline != nil }
        deadline?.resume(); deadline = nil
        await wait { !provider.runtime.hasWorker }
        await provider.runtime.waitForShutdown()
        XCTAssertEqual(kill(firstPID, 0), -1)
    }

    func testWaitingForTextDoesNotPinWarmWorker() async throws {
        var deadline: CheckedContinuation<Void, Never>?
        let (provider, _) = try setup(idleWait: { _ in
            await withCheckedContinuation { deadline = $0 }
        })
        let first = try await session(provider)
        try await first.send("Initial answer.", flush: true)
        try await first.finish(); first.playbackFinished()
        await wait { deadline != nil }
        let waiting = try await session(provider) // Codex may think for minutes.
        deadline?.resume(); deadline = nil
        await wait { !provider.runtime.hasWorker }
        await provider.runtime.waitForShutdown()
        try await waiting.send("Eventually there is text.", flush: true)
        XCTAssertEqual(provider.runtime.launches, 2)
        waiting.cancel(); await provider.runtime.waitForShutdown()
    }

    func testCancelDuringLoadingReapsAndReplacementSucceeds() async throws {
        let (provider, root) = try setup("hold_ready")
        let old = try await session(provider)
        let pending = Task { try await old.send("Will cancel during loading.", flush: true) }
        await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path) }
        let oldPID = try pid(root)
        old.cancel()
        try Data().write(to: root.appendingPathComponent("release"))
        let next = try await session(provider)
        try await next.send("Replacement speech.", flush: true)
        do { try await pending.value; XCTFail("Old send succeeded") } catch { }
        XCTAssertEqual(provider.runtime.launches, 2); XCTAssertEqual(kill(oldPID, 0), -1)
        next.cancel(); provider.runtime.shutdown(); await provider.runtime.waitForShutdown()
    }

    func testCancellationDuringAudioDoesNotAcknowledgeOrPublishLateAudio() async throws {
        let (provider, root) = try setup()
        var packets = 0
        weak var reference: (any SpeechTextSession)?
        let old = try await session(provider, audio: { _ in packets += 1; reference?.cancel() })
        reference = old
        do { try await old.send("Interrupt me.", flush: true); XCTFail("Send should cancel") } catch { }
        await provider.runtime.waitForShutdown()
        XCTAssertEqual(packets, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("acks").path))
        XCTAssertFalse(provider.runtime.hasWorker)
    }

    func testAudioBackpressureRequiresAcknowledgementBeforeNextChunk() async throws {
        let (provider, root) = try setup()
        var continuation: CheckedContinuation<Void, Never>?
        var packets = 0
        let s = try await session(provider, audio: { _ in
            packets += 1
            if packets == 1 { await withCheckedContinuation { continuation = $0 } }
        })
        let sending = Task { try await s.send("Bounded audio.", flush: true) }
        await wait { continuation != nil }
        XCTAssertEqual(packets, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("acks").path))
        continuation?.resume(); try await sending.value
        XCTAssertEqual(packets, 2)
        s.cancel(); await provider.runtime.waitForShutdown()
    }

    func testFailuresAreSpeechSpecificAndNeverRetryInput() async throws {
        for mode in ["invalid", "wrong_id", "unavailable", "crash", "oversized", "stall", "ignore_stop"] {
            let (provider, root) = try setup(mode, timeout: 0.3)
            let s = try await session(provider)
            do { try await s.send("Test failure.", flush: true); XCTFail("Expected failure for \(mode)") }
            catch { XCTAssertNotNil(error as? SpeechFailure, "\(error)") }
            s.cancel(); provider.runtime.shutdown(); await provider.runtime.waitForShutdown()
            XCTAssertEqual(provider.runtime.launches, 1)
            let child = try pid(root); XCTAssertEqual(kill(child, 0), -1, mode)
            let requests = (try? String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8)) ?? ""
            XCTAssertLessThanOrEqual(requests.split(separator: "\n").count, 1)
        }
    }

    func testShutdownReapsWarmWorkerAndStderrCannotBlockProtocol() async throws {
        let (provider, root) = try setup("stderr")
        let s = try await session(provider)
        try await s.send("Progress output is drained.", flush: true)
        try await s.finish(); s.playbackFinished()
        let child = try pid(root)
        provider.runtime.shutdown(); await provider.runtime.waitForShutdown()
        XCTAssertFalse(provider.runtime.hasWorker); XCTAssertEqual(kill(child, 0), -1)
    }

    func testStopAfterSynthesisReapsInsteadOfKeepingWarm() async throws {
        let (provider, root) = try setup()
        let s = try await session(provider)
        try await s.send("Stop before playback drains.", flush: true)
        try await s.finish(); s.cancel()
        await provider.runtime.waitForShutdown()
        XCTAssertFalse(provider.runtime.hasWorker)
        XCTAssertEqual(kill(try pid(root), 0), -1)
    }

    func testFinalOnlyLongSentenceIsSplitBeforeInference() async throws {
        let (provider, root) = try setup()
        let s = try await session(provider)
        let input = String(repeating: "long sentence without punctuation ", count: 14)
        try await s.send(input, flush: true)
        let lines = try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8).split(separator: "\n")
        let texts = try lines.map { line in
            try XCTUnwrap((JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String])?["text"])
        }
        XCTAssertGreaterThan(texts.count, 1)
        XCTAssertTrue(texts.allSatisfy { $0.unicodeScalars.count <= 120 })
        XCTAssertEqual(texts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.")) }.joined(separator: " "), input.trimmingCharacters(in: .whitespaces))
        s.cancel(); await provider.runtime.waitForShutdown()
    }

    func testContinuationBoundaryReachesWorkerWithoutSyntheticFullStop() async throws {
        let (provider, root) = try setup()
        let s = try await session(provider)
        XCTAssertEqual(provider.segmentationPolicy, .boundedClauses)
        try await s.send(SpeechPhrase(text: "Keep this connected to the following clause", boundary: .forcedContinuation), flush: true)
        try await s.send(SpeechPhrase(text: "rather than starting a separate sentence.", boundary: .sentence), flush: false)
        let lines = try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8).split(separator: "\n")
        let requests = try lines.map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]) }
        XCTAssertEqual(requests[0]["boundary"], "continuation")
        XCTAssertEqual(requests[0]["text"], "Keep this connected to the following clause,")
        XCTAssertEqual(requests[1]["boundary"], "sentence")
        XCTAssertEqual(provider.runtime.launches, 1)
        s.cancel(); await provider.runtime.waitForShutdown()
    }

    func testSentencePolicyDoesNotResplitOrChangeLongSentenceAtRuntime() async throws {
        let (provider, root) = try setup(policy: .sentences)
        let s = try await session(provider)
        for (index, text) in KokoroSentenceTests.sentences.enumerated() {
            try await s.send(.init(text: text, boundary: .sentence), flush: index == 0)
        }
        // A manual final fragment also preserves its punctuation exactly.
        try await s.send("No invented comma", flush: false)
        let lines = try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8).split(separator: "\n")
        let requests = try lines.map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]) }
        XCTAssertEqual(requests.compactMap { $0["text"] }, KokoroSentenceTests.sentences + ["No invented comma"])
        XCTAssertEqual(requests.compactMap { $0["boundary"] }, ["sentence", "sentence", "sentence", "final"])
        XCTAssertEqual(provider.runtime.launches, 1)
        try await s.finish(); s.playbackFinished()
        XCTAssertTrue(provider.runtime.hasWorker)
        provider.runtime.shutdown(); await provider.runtime.waitForShutdown()
    }

    func testSentenceCapacityFailureIsTruthfulAndReapsWithoutReplay() async throws {
        let (provider, root) = try setup("sentence_too_long", policy: .sentences)
        let s = try await session(provider, audio: { _ in XCTFail("Rejected sentence emitted audio") })
        do { try await s.send(KokoroSentenceTests.sentences[2], flush: true); XCTFail("Expected capacity failure") }
        catch { XCTAssertEqual(error as? SpeechFailure, .localSentenceTooLong) }
        s.cancel(); await provider.runtime.waitForShutdown()
        XCTAssertFalse(provider.runtime.hasWorker)
        XCTAssertEqual(provider.runtime.launches, 1)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8).split(separator: "\n").count, 1)
    }

    func testSentenceTextBudgetFailsBeforeSendingAndCancellationRejectsLateAudio() async throws {
        let (provider, root) = try setup(policy: .sentences)
        let s = try await session(provider)
        do { try await s.send(String(repeating: "x", count: 6001), flush: true); XCTFail("Expected bounded rejection") }
        catch { XCTAssertEqual(error as? SpeechFailure, .localSentenceTooLong) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path))
        s.cancel()
        var packets = 0
        weak var active: (any SpeechTextSession)?
        let next = try await session(provider, audio: { _ in packets += 1; active?.cancel() })
        active = next
        do { try await next.send(KokoroSentenceTests.sentences[2], flush: true); XCTFail("Expected cancellation") }
        catch is CancellationError { }
        await provider.runtime.waitForShutdown()
        XCTAssertEqual(packets, 1)
        XCTAssertFalse(provider.runtime.hasWorker)
    }

    func testHardPhraseLimitPreservesTextAndBoundsUnicode() {
        let input = Array(repeating: "This long sentence has no punctuation and must stay bounded", count: 15).joined(separator: " ")
        let parts = BoundedSpeechPhrasePlanner.split(input).map(\.text)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.joined(separator: " "), input)
        XCTAssertTrue(parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.count <= 120 })
        let token = String(repeating: "a", count: 301)
        XCTAssertEqual(BoundedSpeechPhrasePlanner.split(token).map(\.text).joined(), token)
        let unicode = String(repeating: "नमस्ते", count: 50)
        XCTAssertEqual(BoundedSpeechPhrasePlanner.split(unicode).map(\.text).joined(), unicode)
        XCTAssertTrue(BoundedSpeechPhrasePlanner.split(unicode).allSatisfy { BoundedSpeechPhrasePlanner.inferenceText($0).unicodeScalars.count <= 120 })
        XCTAssertEqual(BoundedSpeechPhrasePlanner.split(" \n"), [])
    }

    func testProviderSwitchReapsPreviousProcessBeforeLaunchingNextAndRejectsOldCallbacks() async throws {
        let (first, root) = try setup()
        let old = try await session(first)
        try await old.send("First provider.", flush: true)
        try await old.finish(); old.playbackFinished()
        let previous = try pid(root)
        let (template, nextRoot) = try setup()
        var nextConfig = try XCTUnwrap(template.configuration)
        nextConfig.environment["PREVIOUS_WORKER_PID"] = String(previous)
        let next = LocalSpeechProvider(configuration: nextConfig, runtime: first.runtime)
        let current = try await next.connect(onAudio: { _ in }, onFinished: {}, onFailure: { _ in })
        try await current.prepare()
        XCTAssertEqual(first.runtime.launches, 2)
        XCTAssertEqual(kill(previous, 0), -1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: nextRoot.appendingPathComponent("overlap").path))
        old.cancel() // Late release of the old lease cannot retire the replacement.
        XCTAssertTrue(first.runtime.hasWorker)
        try await current.send("Second provider.", flush: true)
        current.cancel(); await first.runtime.waitForShutdown()
    }

    func testVoiceChangeRetiresWarmWorkerEvenWhenModelAndPythonAreIdentical() async throws {
        let (first, root) = try setup()
        let original = try await session(first)
        try await original.send("Original voice.", flush: true)
        try await original.finish(); original.playbackFinished()
        let previous = try pid(root)
        var config = try XCTUnwrap(first.configuration)
        config.arguments = ["another-voice"]
        let replacement = LocalSpeechProvider(configuration: config, runtime: first.runtime)
        let next = try await replacement.connect(onAudio: { _ in }, onFinished: {}, onFailure: { _ in })
        try await next.send("New voice.", flush: true)
        XCTAssertEqual(first.runtime.launches, 2)
        XCTAssertEqual(kill(previous, 0), -1)
        next.cancel(); await first.runtime.waitForShutdown()
    }

    func testRapidProviderChangesDuringLoadingCannotResurrectObsoleteWorkers() async throws {
        let (first, firstRoot) = try setup("hold_ready")
        let old = try await session(first)
        let loading = Task { try await old.prepare() }
        await wait { FileManager.default.fileExists(atPath: firstRoot.appendingPathComponent("started").path) }
        let oldPID = try pid(firstRoot)
        let (secondTemplate, secondRoot) = try setup("hold_ready")
        let second = LocalSpeechProvider(configuration: secondTemplate.configuration, runtime: first.runtime)
        let intermediate = try await second.connect(onAudio: { _ in XCTFail("Obsolete audio") }, onFinished: {}, onFailure: { _ in })
        let intermediateLoad = Task { try await intermediate.prepare() }
        let (thirdTemplate, thirdRoot) = try setup()
        var config = try XCTUnwrap(thirdTemplate.configuration)
        config.environment["PREVIOUS_WORKER_PID"] = String(oldPID)
        let third = LocalSpeechProvider(configuration: config, runtime: first.runtime)
        let latest = try await third.connect(onAudio: { _ in }, onFinished: {}, onFailure: { _ in })
        try await latest.send("Only the current provider speaks.", flush: true)
        do { try await loading.value; XCTFail("Old preparation succeeded") } catch { }
        do { try await intermediateLoad.value; XCTFail("Intermediate preparation succeeded") } catch { }
        old.cancel(); intermediate.cancel()
        XCTAssertTrue(first.runtime.hasWorker)
        XCTAssertEqual(kill(oldPID, 0), -1)
        if FileManager.default.fileExists(atPath: secondRoot.appendingPathComponent("started").path) {
            XCTAssertEqual(kill(try pid(secondRoot), 0), -1)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: thirdRoot.appendingPathComponent("overlap").path))
        latest.cancel(); await first.runtime.waitForShutdown()
    }

    func testUnavailableSelectedProviderDoesNotReuseOrFallBackToPreviousModel() async throws {
        let (first, _) = try setup()
        let old = try await session(first)
        try await old.send("Already warm.", flush: true)
        try await old.finish(); old.playbackFinished()
        let missing = LocalSpeechProvider(configuration: nil, runtime: first.runtime)
        let next = try await missing.connect(onAudio: { _ in XCTFail("Unexpected fallback") }, onFinished: {}, onFailure: { _ in })
        do { try await next.prepare(); XCTFail("Missing selected provider should fail") }
        catch { XCTAssertEqual(error as? SpeechFailure, .localNotConfigured) }
        next.cancel(); await first.runtime.waitForShutdown()
        XCTAssertEqual(first.runtime.launches, 1)
        XCTAssertFalse(first.runtime.hasWorker)
    }

    func testProviderResourcesAndVoiceConfigurationsPreserveExistingPreferenceKeys() throws {
        XCTAssertEqual(SpeechProviderChoice(rawValue: "chatterbox"), .chatterbox)
        XCTAssertEqual(SpeechProviderChoice(rawValue: "elevenLabs"), .elevenLabs)
        for voice in KokoroVoice.allCases {
            let config = try XCTUnwrap(KokoroConfiguration.development(voice: voice))
            XCTAssertEqual(config.arguments, [voice.rawValue])
            XCTAssertTrue(config.requiredModelFiles.contains("voices/\(voice.rawValue).safetensors"))
            XCTAssertEqual(config.loadTimeout, 60)
            XCTAssertEqual(config.segmentationPolicy, .sentences)
        }
        let nano = try XCTUnwrap(NanoConfiguration.development())
        XCTAssertTrue(nano.requiredModelFiles.contains("t3_nano_v1.safetensors"))
        XCTAssertFalse(nano.requiredModelFiles.contains("model.safetensors"))
        XCTAssertNotNil(Bundle.main.url(forResource: "local_speech_protocol", withExtension: "py"))
        XCTAssertNil(KokoroSpeechProvider(voice: .heart, runtime: LocalSpeechRuntime()).firstAudioTimeout)
        XCTAssertNil(NanoSpeechProvider(runtime: LocalSpeechRuntime()).firstAudioTimeout)
        XCTAssertEqual(ElevenLabsSpeechProvider().firstAudioTimeout, 12)
    }
}
