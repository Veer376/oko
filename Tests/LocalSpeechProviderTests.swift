import Darwin
import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class LocalSpeechProviderTests: XCTestCase {
    private var directories: [URL] = []
    override func tearDown() {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories = []
        super.tearDown()
    }
    private func setup(_ mode: String = "normal", timeout: Double = 2,
                       idleWait: @escaping @MainActor (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) throws -> (LocalSpeechProvider, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("model.safetensors")); directories.append(root)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/local_tts_worker.py")
        var config = LocalSpeechConfiguration(python: URL(fileURLWithPath: "/usr/bin/python3"), script: fixture, model: root)
        config.environment["LOCAL_TTS_FIXTURE"] = mode
        config.loadTimeout = max(2, timeout); config.chunkTimeout = timeout
        return (LocalSpeechProvider(configuration: config, idleWait: idleWait), root)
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
    private func session(_ provider: LocalSpeechProvider, audio: @escaping @MainActor (Data) async -> Void = { _ in }) async throws -> any SpeechTextSession {
        try await provider.connect(onAudio: audio, onFinished: {}, onFailure: { _ in XCTFail("Unexpected callback failure") })
    }

    func testSilentSessionNeverLaunchesAndProductionResourceIsBundled() async throws {
        XCTAssertNotNil(LocalSpeechConfiguration.development())
        let (provider, root) = try setup()
        let s = try await session(provider)
        try await s.send(" \n", flush: true)
        s.cancel(); provider.shutdown(); await provider.waitForShutdown()
        XCTAssertEqual(provider.launches, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path))
    }

    func testPreparationLoadsWithoutSynthesisAndReusesUntilIdleExpiry() async throws {
        var deadline: CheckedContinuation<Void, Never>?
        let (provider, root) = try setup(idleWait: { seconds in
            XCTAssertEqual(seconds, 30)
            await withCheckedContinuation { deadline = $0 }
        })
        var packets = 0
        let s = try await session(provider, audio: { _ in packets += 1 })
        try await s.prepare()
        await wait { deadline != nil }
        XCTAssertEqual(provider.launches, 1)
        XCTAssertEqual(packets, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("requests").path))
        try await s.send("First actual answer.", flush: true)
        deadline?.resume(); deadline = nil // cancelled preload deadline cannot kill active synthesis
        XCTAssertEqual(provider.launches, 1)
        XCTAssertEqual(packets, 2)
        try await s.finish(); s.playbackFinished()
        await wait { deadline != nil }
        deadline?.resume(); deadline = nil
        await wait { !provider.hasWorker }
        await provider.waitForShutdown()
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
        await wait { !provider.hasWorker }
        await provider.waitForShutdown()
        try await s.send("Late answer.", flush: true)
        XCTAssertEqual(provider.launches, 2)
        s.cancel(); await provider.waitForShutdown()
    }

    func testPreparationCancellationAndShutdownDoNotResurrectWorker() async throws {
        for shutdown in [false, true] {
            let (provider, root) = try setup("hold_ready")
            let s = try await session(provider)
            let preparing = Task { try await s.prepare() }
            await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path) }
            let child = try pid(root)
            if shutdown { provider.shutdown() } else { s.cancel() }
            try Data().write(to: root.appendingPathComponent("release"))
            do { try await preparing.value; XCTFail("Obsolete preparation succeeded") } catch { }
            await provider.waitForShutdown()
            XCTAssertFalse(provider.hasWorker)
            XCTAssertEqual(kill(child, 0), -1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("requests").path))
        }
    }

    func testPreparationFailureDoesNotSynthesizeOrRetry() async throws {
        let (provider, root) = try setup("unavailable")
        let s = try await session(provider)
        do { try await s.prepare(); XCTFail("Preparation should fail") }
        catch { XCTAssertEqual(error as? SpeechFailure, .localNotConfigured) }
        s.cancel(); await provider.waitForShutdown()
        XCTAssertEqual(provider.launches, 1)
        XCTAssertFalse(provider.hasWorker)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("requests").path))
    }

    func testOrderedStreamingWarmReuseAndIdleUnload() async throws {
        var deadline: CheckedContinuation<Void, Never>?
        let (provider, root) = try setup(idleWait: { seconds in
            XCTAssertEqual(seconds, 30)
            await withCheckedContinuation { deadline = $0 }
        })
        var bytes = 0
        let first = try await session(provider, audio: { bytes += $0.count })
        try await first.send("First phrase.", flush: true)
        try await first.send("Second phrase.", flush: false)
        try await first.finish(); first.playbackFinished()
        await wait { deadline != nil }
        XCTAssertTrue(provider.hasWorker); let firstPID = try pid(root)
        let second = try await session(provider)
        deadline?.resume(); deadline = nil // cancelled old deadline cannot kill a new lease
        try await second.send("Next answer.", flush: true)
        XCTAssertEqual(provider.launches, 1); XCTAssertEqual(try pid(root), firstPID)
        XCTAssertEqual(bytes, 19200)
        let requests = try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(requests.count, 3)
        try await second.finish(); second.playbackFinished()
        await wait { deadline != nil }
        deadline?.resume(); deadline = nil
        await wait { !provider.hasWorker }
        await provider.waitForShutdown()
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
        await wait { !provider.hasWorker }
        await provider.waitForShutdown()
        try await waiting.send("Eventually there is text.", flush: true)
        XCTAssertEqual(provider.launches, 2)
        waiting.cancel(); await provider.waitForShutdown()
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
        XCTAssertEqual(provider.launches, 2); XCTAssertEqual(kill(oldPID, 0), -1)
        next.cancel(); provider.shutdown(); await provider.waitForShutdown()
    }

    func testCancellationDuringAudioDoesNotAcknowledgeOrPublishLateAudio() async throws {
        let (provider, root) = try setup()
        var packets = 0
        weak var reference: (any SpeechTextSession)?
        let old = try await session(provider, audio: { _ in packets += 1; reference?.cancel() })
        reference = old
        do { try await old.send("Interrupt me.", flush: true); XCTFail("Send should cancel") } catch { }
        await provider.waitForShutdown()
        XCTAssertEqual(packets, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("acks").path))
        XCTAssertFalse(provider.hasWorker)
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
        s.cancel(); await provider.waitForShutdown()
    }

    func testFailuresAreSpeechSpecificAndNeverRetryInput() async throws {
        for mode in ["invalid", "wrong_id", "unavailable", "crash", "oversized", "stall", "ignore_stop"] {
            let (provider, root) = try setup(mode, timeout: 0.3)
            let s = try await session(provider)
            do { try await s.send("Test failure.", flush: true); XCTFail("Expected failure for \(mode)") }
            catch { XCTAssertNotNil(error as? SpeechFailure, "\(error)") }
            s.cancel(); provider.shutdown(); await provider.waitForShutdown()
            XCTAssertEqual(provider.launches, 1)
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
        provider.shutdown(); await provider.waitForShutdown()
        XCTAssertFalse(provider.hasWorker); XCTAssertEqual(kill(child, 0), -1)
    }

    func testStopAfterSynthesisReapsInsteadOfKeepingWarm() async throws {
        let (provider, root) = try setup()
        let s = try await session(provider)
        try await s.send("Stop before playback drains.", flush: true)
        try await s.finish(); s.cancel()
        await provider.waitForShutdown()
        XCTAssertFalse(provider.hasWorker)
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
        XCTAssertEqual(texts.joined(separator: " "), input.trimmingCharacters(in: .whitespaces))
        s.cancel(); await provider.waitForShutdown()
    }

    func testHardPhraseLimitPreservesTextAndBoundsUnicode() {
        let input = Array(repeating: "This long sentence has no punctuation and must stay bounded", count: 15).joined(separator: " ")
        let parts = LocalSpeechPhrases.split(input)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.joined(separator: " "), input)
        XCTAssertTrue(parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.count <= 120 })
        let token = String(repeating: "a", count: 301)
        XCTAssertEqual(LocalSpeechPhrases.split(token).joined(), token)
        let unicode = String(repeating: "नमस्ते", count: 50)
        XCTAssertEqual(LocalSpeechPhrases.split(unicode).joined(), unicode)
        XCTAssertTrue(LocalSpeechPhrases.split(unicode).allSatisfy { $0.unicodeScalars.count <= 120 })
        XCTAssertEqual(LocalSpeechPhrases.split(" \n"), [])
    }
}
