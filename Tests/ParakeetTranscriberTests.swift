import XCTest
@testable import Oko

final class ParakeetTranscriberTests: XCTestCase {
    func testLivePreviewAndThirtySecondStyleRetirement() async throws {
        try requireOptIn()
        let runtime = ParakeetWorkerRuntime(paths: VoiceModelTestPaths.bundled, idleSeconds: 1.0)
        let events = ParakeetEvents()
        let provider = ParakeetTranscriber(runtime: runtime)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LocalASR.wav")
        let audio = try Data(contentsOf: fixture).dropFirst(44)
        let channel = try await provider.connect(sessionID: UUID()) { event in
            Task { await events.append(event) }
        }
        try await channel.sendPCM(Data(audio.prefix(105_000)))
        for _ in 0..<70 {
            if await events.hasPreview { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let showedPreview = await events.hasPreview
        XCTAssertTrue(showedPreview, "Partial transcript should appear before release")
        try await channel.sendPCM(Data(audio.dropFirst(105_000)))
        guard case .transcript(let text) = try await channel.finish() else {
            XCTFail("Expected final text")
            return
        }
        XCTAssertTrue(text.localizedCaseInsensitiveContains("heat pump"))
        let warmPID = await runtime.runningPID()
        XCTAssertNotNil(warmPID, "Completed live request must leave the worker warm")
        await channel.cancel()
        let second = try await provider.connect(sessionID: UUID(), onEvent: { _ in })
        let reusedPID = await runtime.runningPID()
        XCTAssertEqual(reusedPID, warmPID, "Second session reuses loaded model")
        try await second.sendPCM(Data(audio))
        _ = try await second.finish()
        await second.cancel()
        try await Task.sleep(for: .seconds(1.5))
        let retiredPID = await runtime.runningPID()
        XCTAssertNil(retiredPID, "Worker must retire after the idle deadline")
    }

    func testCancelledChannelNeverPublishesATranscript() async throws {
        try requireOptIn()
        let channel = try await ParakeetTranscriber(runtime: .init(paths: VoiceModelTestPaths.bundled))
            .connect(sessionID: UUID(), onEvent: { _ in })
        await channel.cancel()
        do {
            _ = try await channel.finish()
            XCTFail("Cancelled recording must not be submitted")
        } catch is CancellationError {
            // Expected: cancellation ends the entire session, not just capture.
        }
    }

    func testParakeetFinalizesSpeechAfterTwoMinutes() async throws {
        try requireOptIn()
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LocalASR.wav")
        let speech = Data(try Data(contentsOf: fixture).dropFirst(44))
        let runtime = ParakeetWorkerRuntime(paths: VoiceModelTestPaths.bundled)
        let provider = ParakeetTranscriber(runtime: runtime)
        let channel = try await provider.connect(sessionID: UUID(), onEvent: { _ in })
        do {
            // Match the failing session: 600 batches of 200 ms, then more input.
            // The only speech is after the former cap; its transcript proves
            // the tail was retained through finalization rather than truncated.
            let silence = Data(count: WAVEncoding.rate * 2 / 5)
            for _ in 0..<600 { try await channel.sendPCM(silence) }
            try await channel.sendPCM(speech)
            do {
                try await channel.sendPCM(Data([0]))
                XCTFail("An incomplete PCM16 sample must still be rejected")
            } catch TranscriptionError.unsupportedAudio {}
            let result = try await channel.finish()
            if case .transcript(let text) = result {
                XCTAssertTrue(text.localizedCaseInsensitiveContains("heat pump"), text)
            } else {
                XCTFail("Expected speech after the old two-minute boundary")
            }
        } catch {
            await channel.cancel()
            await runtime.shutdown()
            throw error
        }
        await channel.cancel()
        await runtime.shutdown()
    }

    private func requireOptIn() throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LOCAL_STT_TEST"] == "1" else {
            throw XCTSkip("Opt in to real Core ML recognition; no microphone")
        }
        _ = try VoiceModelTestPaths.bundled.invocation(for: .parakeet)
    }
}

private actor ParakeetEvents {
    private var snapshots: [LiveTranscriptSnapshot] = []
    var hasPreview: Bool { snapshots.contains { $0.provisional && !$0.text.isEmpty } }
    func append(_ event: LiveTranscriptEvent) {
        if case .snapshot(let value) = event { snapshots.append(value) }
    }
}
