import AppKit
import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Manual-only playback test. Synthesizes a short tone using the real output
/// device, without microphone access, API keys, or ElevenLabs credits.
@MainActor
final class NativeSpeechSmokeTests: XCTestCase {
    func testSyntheticPCMPlaysAndFinishesWithoutResidualAudio() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_SPEECH_SMOKE"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_SPEECH_SMOKE=1; may emit a short audible tone")
        }
        guard NSScreen.screens.first != nil else {
            throw XCTSkip("A macOS output session is required")
        }
        var states = [Bool]()
        var failures = [SpeechFailure]()
        let player = StreamingPCMPlayer(
            onPlaying: { states.append($0) },
            onFailure: { failures.append($0) }
        )
        defer { player.stop() }

        // 350ms of a low-volume 440 Hz sine wave; split deliberately at an
        // odd byte boundary to test streamed PCM fragment reassembly.
        var pcm = Data()
        for frame in 0..<8_400 {
            let value = Int16(sin(Double(frame) * 2 * .pi * 440 / 24_000) * 4_000)
            let bits = UInt16(bitPattern: value)
            pcm.append(UInt8(bits & 0xff))
            pcm.append(UInt8(bits >> 8))
        }
        try await player.appendPCM(Data(pcm.prefix(1_501)))
        try await player.appendPCM(Data(pcm.dropFirst(1_501)))
        try player.finish()
        for _ in 0..<160 where states.last != false && failures.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(failures, [])
        XCTAssertEqual(states, [true, false], "The player must stop after the last queued sample")
    }
}
