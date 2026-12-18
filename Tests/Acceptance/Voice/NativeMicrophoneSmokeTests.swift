import AVFoundation
import XCTest
@testable import Oko

/// Hardware-level diagnostic, deliberately excluded from the ordinary suite.
/// No provider, networking, permissions reset, or audio file persistence.
@MainActor
final class NativeMicrophoneSmokeTests: XCTestCase {
    func testExistingAuthorizedInputProducesFramesAndStopsCleanly() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_NATIVE_MIC_SMOKE"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_NATIVE_MIC_SMOKE=1; no automatic mic usage")
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw XCTSkip("The test-host app is not already authorized for microphone use; no prompt will be requested")
        }

        let recorder = MicrophoneCapture()
        let session = UUID()
        var frameCount = 0
        var failures = [MicrophoneError]()
        defer { recorder.abort(sessionID: session) }
        try await recorder.start(sessionID: session) { event in
            switch event {
            case .captureStarted: break
            case .frames: frameCount += 1
            case .recovering: break // bounded recovery is nonterminal
            case .failure(let error): failures.append(error)
            }
        }

        // Even a silent microphone should provide PCM buffers. Do not assert
        // nonzero speech signal or save/send potentially private microphone audio.
        for _ in 0..<150 where frameCount == 0 && failures.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(failures.isEmpty, "Audio engine failed during the short hardware capture: \(failures)")
        XCTAssertGreaterThan(frameCount, 0, "The input tap failed to produce PCM frames")

        let clip = await recorder.stop(sessionID: session)
        XCTAssertNotNil(clip)
        XCTAssertGreaterThan(clip?.frameCount ?? 0, 0)
    }

    /// Speaks a sentence from this Mac's speakers while the conversation's microphone stands by.
    /// Stay quiet while it runs: any talking it reports must be the Mac's own voice.
    func testTheMacsOwnVoiceIsNotHeardAsAPersonTalking() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_NATIVE_MIC_SMOKE"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_NATIVE_MIC_SMOKE=1; no automatic mic usage")
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw XCTSkip("The test-host app is not already authorized for microphone use; no prompt will be requested")
        }

        let microphone = ConversationMicrophone(
            plain: MicrophoneCapture(),
            echoCancelled: MicrophoneCapture(engine: NativeMicrophoneAudioEngine(echoCancelled: true)))
        var reports = 0
        microphone.standBy { _ in reports += 1 }
        defer { microphone.standDown() }
        try await Task.sleep(for: .seconds(1))

        let synthesizer = AVSpeechSynthesizer()
        synthesizer.speak(AVSpeechUtterance(string: "Sure. The quickest way to do that is to open the settings, pick the second tab, and turn on the option near the bottom."))
        for _ in 0..<100 where !synthesizer.isSpeaking { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(synthesizer.isSpeaking, "Nothing was spoken, so nothing was proven")
        while synthesizer.isSpeaking { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(reports, 0, "The Mac's own voice was heard as a person talking")

        // The open microphone becomes the next recording, and it has been hearing all along.
        let session = UUID()
        var opening = 0
        try await microphone.start(sessionID: session) { if case .frames(_, _, _, let pcm) = $0 { opening += pcm.count } }
        XCTAssertGreaterThan(opening, 0, "The echo-cancelled microphone delivered no audio")
        let clip = await microphone.stop(sessionID: session)
        XCTAssertGreaterThan(clip?.frameCount ?? 0, 0)
    }
}
