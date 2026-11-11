import XCTest
@testable import MacVoiceCompanion

final class LocalASRProviderTests: XCTestCase {
    func testOnlyQwenSupportsVocabulary() {
        XCTAssertTrue(VoiceProviderChoice.qwen06.supportsVocabulary)
        XCTAssertTrue(VoiceProviderChoice.qwen17.supportsVocabulary)
        XCTAssertFalse(VoiceProviderChoice.parakeet.supportsVocabulary)
        XCTAssertFalse(VoiceProviderChoice.gemini.supportsVocabulary)
        XCTAssertFalse(VoiceProviderChoice.groq.supportsVocabulary)
        XCTAssertEqual(VoiceProviderChoice(rawValue: "moonshine"), nil)
    }

    func testVocabularyIsTrimmedDeduplicatedAndCaseInsensitive() {
        XCTAssertEqual(
            LocalASRProvider.terms(" Aryaveer, heat pump\n AppCoordinator.swift,aryaveer ,  CORS  , "),
            ["Aryaveer", "heat pump", "AppCoordinator.swift", "CORS"]
        )
    }

    func testVocabularyHasLimits() {
        XCTAssertEqual(LocalASRProvider.terms((0..<60).map { "term\($0)" }.joined(separator: ",")).count, 40)
        XCTAssertTrue(LocalASRProvider.terms(String(repeating: "A", count: 81)).isEmpty)
        XCTAssertTrue(LocalASRProvider.terms(" , \n ").isEmpty)
    }

    func testLocalChoicesHaveIndependentPresentations() {
        XCTAssertTrue(LocalASRProvider(model: .parakeet, vocabulary: "").presentation.local)
        XCTAssertTrue(LocalASRProvider(model: .qwen06, vocabulary: "").presentation.local)
        XCTAssertTrue(LocalASRProvider(model: .qwen17, vocabulary: "").presentation.local)
        XCTAssertFalse(LocalASRProvider(model: .parakeet, vocabulary: "").presentation.streaming)
        XCTAssertTrue(LocalASRProvider(model: .parakeet, vocabulary: "", live: true).presentation.streaming)
        XCTAssertEqual(LocalASRProvider(model: .parakeet, vocabulary: "").presentation.name, "Parakeet Ultra")
        XCTAssertEqual(LocalASRProvider(model: .qwen06, vocabulary: "").presentation.name, "Qwen3-ASR")
        XCTAssertEqual(LocalASRProvider(model: .parakeet, vocabulary: "").minimumFinalAudioFrames, 4_800)
        XCTAssertNil(LocalASRProvider(model: .qwen06, vocabulary: "").minimumFinalAudioFrames)
        XCTAssertNil(LocalASRProvider(model: .qwen17, vocabulary: "").minimumFinalAudioFrames)
    }

    func testLivePreviewAndThirtySecondStyleRetirement() async throws {
        guard LocalASRPaths.installed(.parakeet, live: true) else {
            throw XCTSkip("Native live Parakeet worker not installed")
        }
        let runtime = LocalASRWarmRuntime(idleSeconds: 1.0)
        let events = LocalASREventRecorder()
        let provider = LocalASRProvider(model: .parakeet, vocabulary: "",
                                       live: true, warmRuntime: runtime)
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

    func testLiveQwenVocabularyAndCancellation() async throws {
        guard LocalASRPaths.installed(.qwen06, live: true) else {
            throw XCTSkip("Qwen worker not installed")
        }
        let runtime = LocalASRWarmRuntime(idleSeconds: 1.0)
        let provider = LocalASRProvider(model: .qwen06, vocabulary: "heat pump, Antigravity IDE",
                                       live: true, warmRuntime: runtime)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LocalASR.wav")
        let audio = try Data(contentsOf: fixture).dropFirst(44)
        let channel = try await provider.connect(sessionID: UUID(), onEvent: { _ in })
        try await channel.sendPCM(Data(audio))
        guard case .transcript(let text) = try await channel.finish() else {
            XCTFail("Expected Qwen transcript")
            return
        }
        XCTAssertTrue(text.contains("heat pump"))
        let runningPID = await runtime.runningPID()
        XCTAssertNotNil(runningPID)
        await channel.cancel()
        let cancelled = try await provider.connect(sessionID: UUID(), onEvent: { _ in })
        await cancelled.cancel()
        do {
            _ = try await cancelled.finish()
            XCTFail("Cancelled session must not produce a final transcript")
        } catch is CancellationError {}
        let afterCancelPID = await runtime.runningPID()
        XCTAssertNil(afterCancelPID, "Cancellation must stop the worker")
    }

    func testCancelledChannelNeverPublishesATranscript() async throws {
        guard LocalASRPaths.installed(.parakeet) else { throw XCTSkip("Local engine not installed") }
        let channel = try await LocalASRProvider(model: .parakeet, vocabulary: "")
            .connect(sessionID: UUID(), onEvent: { _ in })
        await channel.cancel()
        do {
            _ = try await channel.finish()
            XCTFail("Cancelled recording must not be submitted")
        } catch is CancellationError {
            // Expected: cancellation ends the entire session, not just capture.
        }
    }

    func testLiveParakeetFinalizesSpeechAfterTwoMinutes() async throws {
        try await assertParakeetFinalizesSpeechAfterTwoMinutes(live: true)
    }

    func testBatchParakeetFinalizesSpeechAfterTwoMinutes() async throws {
        try await assertParakeetFinalizesSpeechAfterTwoMinutes(live: false)
    }

    private func assertParakeetFinalizesSpeechAfterTwoMinutes(live: Bool) async throws {
        guard LocalASRPaths.installed(.parakeet, live: live) else {
            throw XCTSkip("Parakeet \(live ? "worker" : "CLI") not installed")
        }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LocalASR.wav")
        let speech = Data(try Data(contentsOf: fixture).dropFirst(44))
        let runtime = live ? LocalASRWarmRuntime() : nil
        let provider = LocalASRProvider(model: .parakeet, vocabulary: "", live: live, warmRuntime: runtime)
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
            await runtime?.shutdown()
            throw error
        }
        await channel.cancel()
        await runtime?.shutdown()
    }

    func testRealLocalEnginesWithKnownSpeech() async throws {
        guard [VoiceProviderChoice.parakeet, .qwen06, .qwen17].allSatisfy({ LocalASRPaths.installed($0) }) else {
            throw XCTSkip("Optional local ASR models not installed on this machine")
        }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LocalASR.wav")
        let data = try Data(contentsOf: fixture)
        XCTAssertGreaterThan(data.count, 44)
        let pcm = data.dropFirst(44)
        for model in [VoiceProviderChoice.parakeet, .qwen06, .qwen17] {
            let provider = LocalASRProvider(model: model, vocabulary: "heat pump,Antigravity IDE,Codex App Server")
            let channel = try await provider.connect(sessionID: UUID(), onEvent: { _ in })
            try await channel.sendPCM(Data(pcm))
            let result = try await channel.finish()
            guard case .transcript(let text) = result else {
                XCTFail("Expected transcript from \(model)")
                continue
            }
            XCTAssertTrue(text.localizedCaseInsensitiveContains("heat pump"), text)
            await channel.cancel()
        }
    }
}

private actor LocalASREventRecorder {
    private var snapshots: [LiveTranscriptSnapshot] = []
    var hasPreview: Bool { snapshots.contains { $0.provisional && !$0.text.isEmpty } }
    func append(_ event: LiveTranscriptEvent) {
        if case .snapshot(let value) = event { snapshots.append(value) }
    }
}
