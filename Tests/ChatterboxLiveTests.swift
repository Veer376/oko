import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Opt-in real cached MLX model. PCM is discarded; no speaker or microphone.
@MainActor
final class ChatterboxLiveTests: XCTestCase {
    func testCachedModelStreamsReusesAndUnloads() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LOCAL_TTS_TEST"] == "1" else {
            throw XCTSkip("Opt-in: scripts/test-integration.sh local-speech")
        }
        var config = try XCTUnwrap(ChatterboxConfiguration.development())
        config.idleSeconds = 1 // Exercise the actual timer without a 30-second test sleep.
        let provider = ChatterboxSpeechProvider(configuration: config)
        defer { provider.runtime.shutdown() }
        for index in 0..<2 {
            let started = ProcessInfo.processInfo.systemUptime
            var first: Double?
            var bytes = 0
            var finished = false
            let session = try await provider.connect(onAudio: { pcm in
                if first == nil { first = ProcessInfo.processInfo.systemUptime - started }
                bytes += pcm.count
            }, onFinished: { finished = true }, onFailure: { _ in XCTFail("Unexpected callback") })
            try await session.prepare()
            XCTAssertEqual(bytes, 0, "Preparation must not synthesize or publish PCM")
            XCTAssertFalse(finished)
            XCTAssertEqual(provider.runtime.launches, 1)
            print("LOCAL_TTS_PREPARED index=\(index) elapsed=\(ProcessInfo.processInfo.systemUptime - started)")
            try await session.send("Oh, that's interesting! Tell me more about it.", flush: true)
            try await session.finish()
            XCTAssertTrue(finished); XCTAssertGreaterThan(bytes, 4800); XCTAssertNotNil(first)
            print("LOCAL_TTS_SAMPLE index=\(index) firstPCM=\(first ?? -1) total=\(ProcessInfo.processInfo.systemUptime - started) bytes=\(bytes)")
            // Natural playback release returns the worker warm; the next
            // iteration acquires it before the shortened idle timer expires.
            if index == 0 { session.playbackFinished() }
            else {
                XCTAssertEqual(provider.runtime.launches, 1)
                session.playbackFinished()
            }
        }
        for _ in 0..<400 {
            if !provider.runtime.hasWorker { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(provider.runtime.hasWorker)
        await provider.runtime.waitForShutdown()
        weak var reference: (any SpeechTextSession)?
        var packets = 0
        let interrupt = try await provider.connect(onAudio: { _ in packets += 1; reference?.cancel() },
                                               onFinished: { XCTFail("Cancelled synthesis completed") },
                                               onFailure: { _ in })
        reference = interrupt
        do { try await interrupt.send("This synthesis will be interrupted.", flush: true); XCTFail("Should cancel") }
        catch is CancellationError { }
        XCTAssertEqual(packets, 1); XCTAssertEqual(provider.runtime.launches, 2)
        await provider.runtime.waitForShutdown()
        XCTAssertFalse(provider.runtime.hasWorker)
    }
}
