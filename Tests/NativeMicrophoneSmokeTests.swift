import AVFoundation
import XCTest
@testable import MacVoiceCompanion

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
}
