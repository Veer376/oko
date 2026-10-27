import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Explicit opt-in cached models; PCM is discarded, with no native audio device.
@MainActor
final class LocalProviderLiveTests: XCTestCase {
    func testKokoroIntactFirecrawlSentencesReuseIdleExpiryAndCapacityFailure() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LOCAL_PROVIDERS_TEST"] == "1" else {
            throw XCTSkip("Opt-in cached-model file test; no microphone/speakers")
        }
        let runtime = LocalSpeechRuntime()
        var configuration = try XCTUnwrap(KokoroConfiguration.development(voice: .heart))
        configuration.idleSeconds = 1
        XCTAssertEqual(configuration.segmentationPolicy, .sentences)
        let provider = LocalSpeechProvider(configuration: configuration, runtime: runtime)
        var bytes = 0
        let first = try await provider.connect(onAudio: { bytes += $0.count }, onFinished: {}, onFailure: { _ in XCTFail() })
        try await first.prepare()
        XCTAssertEqual(bytes, 0)
        for sentence in KokoroSentenceTests.sentences {
            try await first.send(.init(text: sentence, boundary: .sentence), flush: true)
        }
        try await first.finish(); first.playbackFinished()
        XCTAssertGreaterThan(bytes, 4800)
        let next = try await provider.connect(onAudio: { bytes += $0.count }, onFinished: {}, onFailure: { _ in XCTFail() })
        try await next.send(.init(text: KokoroSentenceTests.sentences[2], boundary: .sentence), flush: true)
        XCTAssertEqual(runtime.launches, 1)
        try await next.finish(); next.playbackFinished()
        for _ in 0..<400 {
            if !runtime.hasWorker { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(runtime.hasWorker)
        await runtime.waitForShutdown()
        let rejected = try await provider.connect(onAudio: { _ in XCTFail("Capacity rejection emitted PCM") },
                                                   onFinished: {}, onFailure: { _ in XCTFail() })
        do {
            try await rejected.send(String(repeating: "This sentence remains unbroken ", count: 50) + ".", flush: true)
            XCTFail("Expected native context rejection")
        } catch { XCTAssertEqual(error as? SpeechFailure, .localSentenceTooLong) }
        rejected.cancel(); await runtime.waitForShutdown()
        XCTAssertFalse(runtime.hasWorker)
    }

    func testCachedVoicesAndNanoSwitchSeriallyThenIdleAndCancelCleanly() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LOCAL_PROVIDERS_TEST"] == "1" else {
            throw XCTSkip("Opt-in: scripts/test-integration.sh local-providers")
        }
        let runtime = LocalSpeechRuntime()
        defer { runtime.shutdown() }
        var configurations = try KokoroVoice.allCases.map { voice in
            try XCTUnwrap(KokoroConfiguration.development(voice: voice))
        }
        configurations.append(try XCTUnwrap(NanoConfiguration.development()))
        configurations.append(try XCTUnwrap(KokoroConfiguration.development(voice: .heart)))
        for (index, var configuration) in configurations.enumerated() {
            configuration.idleSeconds = 1
            let provider = LocalSpeechProvider(configuration: configuration, runtime: runtime)
            var bytes = 0
            var completed = false
            let session = try await provider.connect(onAudio: { bytes += $0.count },
                onFinished: { completed = true }, onFailure: { _ in XCTFail("Unexpected failure callback") })
            try await session.prepare()
            XCTAssertEqual(bytes, 0)
            XCTAssertEqual(runtime.launches, index + 1)
            try await session.send("The cache is ready. Let's build something useful.", flush: true)
            try await session.finish()
            XCTAssertTrue(completed)
            XCTAssertGreaterThan(bytes, 4800)
            print("LOCAL_PROVIDER_SAMPLE index=\(index) bytes=\(bytes) launches=\(runtime.launches)")
            session.playbackFinished()
        }
        for _ in 0..<400 {
            if !runtime.hasWorker { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(runtime.hasWorker)
        await runtime.waitForShutdown()
        let provider = KokoroSpeechProvider(voice: .heart, runtime: runtime)
        var packets = 0
        weak var current: (any SpeechTextSession)?
        let session = try await provider.connect(onAudio: { _ in packets += 1; current?.cancel() },
            onFinished: { XCTFail("Cancelled session completed") }, onFailure: { _ in })
        current = session
        do { try await session.send("Cancel after this packet.", flush: true); XCTFail("Should cancel") }
        catch is CancellationError { }
        XCTAssertEqual(packets, 1)
        await runtime.waitForShutdown()
        XCTAssertFalse(runtime.hasWorker)
    }
}
