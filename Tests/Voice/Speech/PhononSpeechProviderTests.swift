import Foundation
import XCTest
@testable import Oko

@MainActor
final class PhononSpeechProviderTests: XCTestCase {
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
        let provider = PhononSpeechProvider()
        let session = try await provider.connect(onAudio: { _ in XCTFail("Cancelled session must not play") },
                                                 onFinished: { XCTFail("Cancelled session must not finish") },
                                                 onFailure: { _ in })
        session.cancel()
        do { try await session.prepare(); XCTFail("Cancelled session should not prepare") }
        catch is CancellationError { }
        do { try await session.send(.init(text: "hello", boundary: .final), flush: true); XCTFail("Cancelled session should not send") }
        catch is CancellationError { }
    }

    func testBundledWorkerStreamsTheBuildVoiceAndReapsProcess() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_PHONON_TEST"] == "1" else {
            throw XCTSkip("Opt in to real Core ML synthesis; no speaker")
        }
        var bytes = 0, frames = 0
        var completed = false
        let session = try await PhononSpeechProvider(paths: VoiceModelTestPaths.bundled).connect(onAudio: { pcm in
            XCTAssertEqual(pcm.count % 2, 0)
            bytes += pcm.count
            frames += 1
        }, onFinished: { completed = true }, onFailure: { error in XCTFail("Unexpected failure: \(error)") })
        defer { session.cancel() }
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

    func testFullSpeechCoordinatorPathStreamsWithoutAudioDevice() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_PHONON_TEST"] == "1" else {
            throw XCTSkip("Opt-in real Core ML speech-coordinator test; no speaker")
        }
        var receivedBytes = 0
        var finishedTurns = 0
        var warnings: [String] = []
        let speech = SpeechCoordinator(
            makeProvider: { PhononSpeechProvider(paths: VoiceModelTestPaths.bundled) },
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
    func hold() {}
    func resume() {}
}
