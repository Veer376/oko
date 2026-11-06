import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class PhononSpeechProviderTests: XCTestCase {
    func testVoiceSelectionAndLocalSpeechPolicy() {
        XCTAssertEqual(SpeechPlaybackConfiguration.gain(for: .phonon), 1.70)
        XCTAssertEqual(SpeechPlaybackConfiguration.gain(for: .elevenLabs), 1)
        XCTAssertEqual(ElevenLabsSpeechProvider(configuration: nil).playbackGain, 1)
        for voice in PhononVoice.curatedIDs.compactMap(PhononVoice.init(rawValue:)) {
            XCTAssertEqual(PhononSpeechProvider(voice: voice).playbackGain, 1.70)
        }
        XCTAssertEqual(PhononVoice.standard.rawValue, "default")
        XCTAssertEqual(PhononVoice.zoey.rawValue, "en_us_Zoey")
        XCTAssertEqual(PhononVoice.standard.title, "Default")
        XCTAssertEqual(PhononVoice.zoey.title, "Zoey")
        XCTAssertEqual(PhononVoice.zoey.group, "English · US")
        XCTAssertNil(PhononVoice(rawValue: "../../settings"))
        XCTAssertNil(PhononVoice(rawValue: "voice/invalid"))
        XCTAssertEqual(PhononVoice.available.first, .standard)
        if PhononSpeechSession.modelIsPresent {
            let voices = PhononVoice.available
            XCTAssertEqual(voices.count, 10, "Offer a manageable assistant shortlist")
            XCTAssertEqual(Set(voices.map(\.rawValue)).count, 10)
            XCTAssertTrue(voices.contains(.zoey))
            XCTAssertTrue(voices.contains(PhononVoice(rawValue: "en_us_Miles")!))
            XCTAssertTrue(voices.contains(PhononVoice(rawValue: "en_gb_Maeve")!))
            XCTAssertFalse(voices.contains { $0.rawValue.hasPrefix("characters_") })
            XCTAssertFalse(voices.contains(PhononVoice(rawValue: "en_gb_Lottie")!))
            XCTAssertNotNil(PhononVoice.zoey.details)
        }
        XCTAssertEqual(PhononVoice.preferred(rawValue: "characters_Old Mortlake"), .standard)
        XCTAssertEqual(PhononVoice.preferred(rawValue: "en_gb_Lottie"), .standard)
        XCTAssertEqual(PhononVoice.preferred(rawValue: "en_us_Zoey"), .zoey)
        XCTAssertEqual(PhononVoice.preferred(rawValue: nil), .standard)
        XCTAssertEqual(SpeechProviderChoice.allCases, [.phonon, .elevenLabs])
        XCTAssertEqual(PhononSpeechProvider(voice: .zoey).segmentationPolicy, .sentences)
        XCTAssertNil(PhononSpeechProvider(voice: .standard).firstAudioTimeout)
    }

    func testPreviewCanBeStoppedWithoutChangingVoiceSelection() {
        // A preview must remain separate from AppCoordinator's persisted voice.
        let controller = PhononVoicePreviewController()
        controller.toggle(.zoey)
        XCTAssertEqual(controller.activeVoice, .zoey)
        XCTAssertFalse(controller.isPlaying)
        controller.stop()
        XCTAssertNil(controller.activeVoice)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertNil(controller.errorMessage)
    }

    func testEveryCuratedVoiceHasDistinctExpressivePreviewCopy() {
        let curated = PhononVoice.curatedIDs.compactMap(PhononVoice.init(rawValue:))
        XCTAssertEqual(curated.count, 10)
        XCTAssertEqual(PhononVoicePreviewController.sampleTexts.count, curated.count)
        let samples = curated.map { PhononVoicePreviewController.sampleText(for: $0) }
        XCTAssertEqual(Set(samples).count, curated.count, "Every voice should audition different copy")
        for sample in samples {
            XCTAssertGreaterThanOrEqual(sample.split(separator: " ").count, 12)
            XCTAssertLessThanOrEqual(sample.split(separator: " ").count, 34)
        }
        XCTAssertNotEqual(PhononVoicePreviewController.sampleText(for: .zoey),
                          PhononVoicePreviewController.sampleText(for: .standard))
    }

    func testWorkerFrameValidation() throws {
        XCTAssertEqual(PhononWireEvent.decode(Data(#"{"type":"ready"}"#.utf8)), .ready)
        XCTAssertEqual(PhononWireEvent.decode(Data(#"{"type":"done","id":"a"}"#.utf8)), .done(id: "a"))
        let encoded = Data([0, 1, 127, 255]).base64EncodedString()
        let audio = Data("{\"type\":\"audio\",\"id\":\"x\",\"pcm\":\"\(encoded)\"}".utf8)
        XCTAssertEqual(PhononWireEvent.decode(audio), .audio(id: "x", pcm: Data([0, 1, 127, 255])))
        XCTAssertEqual(PhononWireEvent.decode(Data(#"{"type":"audio","id":"x","pcm":"!bad!"}"#.utf8)), .failed)
        XCTAssertEqual(PhononWireEvent.decode(Data(#"{"type":"audio","id":"x","pcm":"AA=="}"#.utf8)), .failed)
        XCTAssertEqual(PhononWireEvent.decode(Data(repeating: 65, count: 20_001)), .failed)
    }

    func testCancelledSessionRejectsNewWork() async throws {
        let provider = PhononSpeechProvider(voice: .standard)
        let session = try await provider.connect(onAudio: { _ in XCTFail("Cancelled session must not play") },
                                                 onFinished: { XCTFail("Cancelled session must not finish") },
                                                 onFailure: { _ in })
        session.cancel()
        do { try await session.prepare(); XCTFail("Cancelled session should not prepare") }
        catch is CancellationError { }
        do { try await session.send(.init(text: "hello", boundary: .final), flush: true); XCTFail("Cancelled session should not send") }
        catch is CancellationError { }
    }

    func testInstalledWorkerStreamsSelectedVoicesAndReapsProcess() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_PHONON_TEST"] == "1" else {
            throw XCTSkip("Opt-in real Core ML synthesis without microphone or speakers")
        }
        // Exercise Default, Zoey, and contrasting US/UK voices in the shortlist.
        let candidates: [PhononVoice] = [.standard, .zoey,
            PhononVoice(rawValue: "en_us_Miles")!,
            PhononVoice(rawValue: "en_gb_Maeve")!]
        for voice in candidates where PhononVoice.available.contains(voice) {
            let provider = PhononSpeechProvider(voice: voice)
            var bytes = 0
            var frames = 0
            var completed = false
            let session = try await provider.connect(onAudio: { pcm in
                XCTAssertEqual(pcm.count % 2, 0)
                bytes += pcm.count
                frames += 1
            }, onFinished: { completed = true }, onFailure: { error in XCTFail("Unexpected failure: \(error)") })
            let phonon = try XCTUnwrap(session as? PhononSpeechSession)
            try await session.prepare()
            XCTAssertNotNil(phonon.workerPID)
            try await session.send(.init(text: "Wait, seriously? That is incredible!", boundary: .sentence), flush: true)
            try await session.finish()
            XCTAssertTrue(completed)
            XCTAssertGreaterThan(frames, 2)
            XCTAssertGreaterThan(bytes, 48_000)
            session.playbackFinished()
            XCTAssertNil(phonon.workerPID)
        }
    }

    func testFullSpeechCoordinatorPathStreamsWithoutAudioDevice() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_PHONON_TEST"] == "1" else {
            throw XCTSkip("Opt-in real Core ML speech-coordinator test; no speaker")
        }
        var receivedBytes = 0
        var finishedTurns = 0
        var warnings: [String] = []
        let speech = SpeechCoordinator(
            makeProvider: { PhononSpeechProvider(voice: .standard) },
            makePlayer: { gain, playing, _ in
                XCTAssertEqual(gain, 1.70)
                return PhononTestPlayer(onPlaying: playing, onPCM: { receivedBytes += $0.count })
            },
            onPlaying: { _ in },
            onWarning: { warning in if let warning { warnings.append(warning) } },
            onFinished: { finishedTurns += 1 }
        )
        speech.begin(preload: true)
        speech.complete(finalText: "Wait, seriously? That is incredible!")
        for _ in 0..<400 where speech.isBusy {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(speech.isBusy, "Full Phonon speech turn should drain and stop")
        XCTAssertGreaterThan(receivedBytes, 48_000)
        XCTAssertEqual(finishedTurns, 1)
        XCTAssertTrue(warnings.isEmpty, "Unexpected TTS warning: \(warnings)")
    }
}

@MainActor
private final class PhononTestPlayer: SpeechAudioPlaying {
    private let onPlaying: @MainActor (Bool) -> Void
    private let onPCM: @MainActor (Data) -> Void
    private var started = false
    init(onPlaying: @escaping @MainActor (Bool) -> Void, onPCM: @escaping @MainActor (Data) -> Void) {
        self.onPlaying = onPlaying
        self.onPCM = onPCM
    }
    func appendPCM(_ bytes: Data) async throws {
        onPCM(bytes)
        if !started { started = true; onPlaying(true) }
    }
    func finish() throws { onPlaying(false) }
    func stop() {}
}
