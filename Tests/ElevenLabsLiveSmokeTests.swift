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
}
