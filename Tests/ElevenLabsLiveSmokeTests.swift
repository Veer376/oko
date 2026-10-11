import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Explicitly opt-in, billed-provider check. It uses the production Swift
/// WebSocket adapter but never plays, logs or persists the generated audio.
@MainActor
final class ElevenLabsLiveSmokeTests: XCTestCase {
    func testRealProviderGeneratesAndFinalizesShortPCMStream() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LIVE_ELEVENLABS_TEST"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_RUN_LIVE_ELEVENLABS_TEST=1; consumes ElevenLabs quota")
        }
        guard DevelopmentCredentials.elevenLabsKey() != nil else {
            throw XCTSkip("Set ELEVENLABS_API_KEY in ~/.config/projects/.env or the environment")
        }

        let terminal = expectation(description: "ElevenLabs finalized PCM stream")
        var audioBytes = 0
        var failure: SpeechFailure?
        let provider = ElevenLabsSpeechProvider()
        let session = try await provider.connect(
            onAudio: { audio in
                audioBytes += audio.count
            },
            onFinished: { terminal.fulfill() },
            onFailure: { reason in
                failure = reason
                terminal.fulfill()
            }
        )
        defer { session.cancel() }

        try await session.send("Hello. This is a short streaming voice check.", flush: true)
        try await session.finish()
        await fulfillment(of: [terminal], timeout: 30)

        XCTAssertNil(failure, "Live TTS transport must finish without a speech-only failure")
        XCTAssertGreaterThan(audioBytes, 2_400, "Expected actual 24 kHz PCM audio bytes")
        XCTAssertEqual(audioBytes % 2, 0, "PCM16 stream must contain complete samples")
    }

    /// Opt-in only: plays one short live ElevenLabs utterance through the
    /// production coordinator and native output engine. No microphone is used.
    func testRealStreamingSpeechIsAudibleAndStopsAfterLastBuffer() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LIVE_ELEVENLABS_AUDIO_TEST"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_RUN_LIVE_ELEVENLABS_AUDIO_TEST=1; audible and billed")
        }
        guard DevelopmentCredentials.elevenLabsKey() != nil else {
            throw XCTSkip("Configure ELEVENLABS_API_KEY in the existing development environment")
        }

        var playbackStates = [Bool]()
        var warnings = [String]()
        let speech = SpeechCoordinator(
            onPlaying: { playbackStates.append($0) },
            onWarning: { warning in if let warning { warnings.append(warning) } }
        )
        defer { speech.cancel() }

        let text = "Hello from Companion. This is a live streaming speech check."
        speech.begin()
        speech.receive(delta: text)
        speech.complete(finalText: text)

        for _ in 0..<600 {
            if !speech.isBusy || !warnings.isEmpty { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(warnings.isEmpty, "The speech-only path should not report a warning")
        XCTAssertEqual(playbackStates, [true, false], "Live speech should begin and finish exactly once")
        XCTAssertFalse(speech.isBusy, "The speech session must release after audio playback")
    }
}
