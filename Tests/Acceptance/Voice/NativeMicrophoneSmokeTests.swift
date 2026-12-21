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

    /// The microphone a conversation uses on headphones, with whatever output is connected now.
    func testThePlainConversationMicrophoneDeliversAudioAndLetsGo() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_NATIVE_MIC_SMOKE"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_NATIVE_MIC_SMOKE=1; no automatic mic usage")
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw XCTSkip("The test-host app is not already authorized for microphone use; no prompt will be requested")
        }
        let stream = NativeConversationAudioStream()
        var route = stream.route
        route.echoCancelled = false
        var chunks = [Int](), failed = false
        stream.open(route, onAudio: { chunks.append($0.count) }, onFailure: { failed = true })
        for _ in 0..<150 where chunks.count < 10 && !failed { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(failed)
        XCTAssertGreaterThanOrEqual(chunks.count, 10)
        XCTAssertLessThan(chunks.max() ?? 0, 2 * 1_280, "Chunks stay short")
        stream.close()
        await stream.closed()
        let heard = chunks.count
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(chunks.count, heard, "Nothing is delivered after it closes")
    }

    /// Speaks a sentence from this Mac's speakers while the conversation's microphone stands by.
    /// Stay quiet while it runs: any talking it reports must be the Mac's own voice. It skips
    /// where the room is not quiet beforehand, because then it could not tell whose voice it was.
    func testTheMacsOwnVoiceIsNotHeardAsAPersonTalking() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_NATIVE_MIC_SMOKE"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_NATIVE_MIC_SMOKE=1; no automatic mic usage")
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw XCTSkip("The test-host app is not already authorized for microphone use; no prompt will be requested")
        }

        let stream = NativeConversationAudioStream()
        let route = stream.route
        guard route.echoCancelled else { throw XCTSkip("Headphones are connected: nothing to cancel") }
        let microphone = ConversationMicrophone(plain: MicrophoneCapture(), stream: stream)
        defer { microphone.standDown() }
        var heard = 0, events = [TalkOver](), reports = [TalkOverDetector.Report]()
        let synthesizer = AVSpeechSynthesizer()
        var spokenSince: ContinuousClock.Instant?
        let detector = TalkOverDetector(oko: {
            if synthesizer.isSpeaking, spokenSince == nil { spokenSince = .now }
            return .init(speakingFor: spokenSince.map { $0.duration(to: .now) / .seconds(1) })
        }, transcribe: { _ in "" }, onReport: { reports.append($0) }, onEvent: { events.append($0) })
        microphone.standBy { heard += $0.count; detector.receive($0) }
        for _ in 0..<150 where heard == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThan(heard, 0, "The echo-cancelled microphone delivered no audio")
        XCTAssertEqual(stream.route, route, "Opening it must not look like a change of devices")
        try await Task.sleep(for: .seconds(1))
        guard events.isEmpty else { throw XCTSkip("The room is not quiet: \(reports)") }

        synthesizer.speak(AVSpeechUtterance(string: "Sure. The quickest way to do that is to open the settings, pick the second tab, and turn on the option near the bottom."))
        for _ in 0..<100 where !synthesizer.isSpeaking { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(synthesizer.isSpeaking, "Nothing was spoken, so nothing was proven")
        while synthesizer.isSpeaking { try await Task.sleep(for: .milliseconds(100)) }
        detector.cancel()
        XCTAssertEqual(events, [], "The Mac's own voice was heard as someone talking: \(reports)")

        // The open microphone becomes the next recording without a gap.
        let session = UUID()
        var recorded = 0
        try await microphone.start(sessionID: session) { if case .frames(_, _, _, let pcm, _) = $0 { recorded += pcm.count } }
        try await Task.sleep(for: .milliseconds(200))
        let clip = await microphone.stop(sessionID: session)
        XCTAssertGreaterThan(recorded, 0)
        XCTAssertEqual(clip?.frameCount, recorded / 2)

        // Another microphone in this process works again only once this one is closed.
        microphone.standDown()
        try await Task.sleep(for: .milliseconds(500))
        await stream.closed()
    }
}
