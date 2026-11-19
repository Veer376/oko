import Foundation
import XCTest
import AVFoundation
@testable import Oko

@MainActor
final class InteractionTraceTests: XCTestCase {
    func testAudioDiagnosticsAreTypedAndOldRecordsStillDecode() async throws {
        let (store, directory) = createStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = store.begin(conversationID: UUID(), provider: "gemini", trigger: .shortcut)
        let format = AudioFormatDiagnostic(AVAudioFormat(commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000, channels: 1, interleaved: false)!)
        let device = AudioDeviceDiagnostic(id: 123, transport: .bluetooth, sampleRate: 16_000, alive: true)
        let diagnostic = AudioCaptureDiagnostic(engine: AudioEngineDiagnostic(running: false,
            inputHardware: format, inputTap: format, defaultInput: device, defaultOutput: nil),
            engineGeneration: 2, workerGeneration: 0, recoveryAttempt: 0,
            acceptingInput: false, tapInstalled: false, capturedFrames: 3_200,
            stopReason: .release, startErrorCode: nil)
        session.event(.microphoneEngineStopped, audio: diagnostic)
        await store.flush()
        let record = try XCTUnwrap(store.records(for: session.id).last)
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(InteractionTraceRecord.self, from: data)
        XCTAssertEqual(decoded.audio, diagnostic)
        XCTAssertTrue(decoded.timelineLine.contains("stop=release"))
        XCTAssertTrue(decoded.timelineLine.contains("123/bluetooth/16000Hz"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let audio = try XCTUnwrap(json["audio"] as? [String: Any])
        XCTAssertEqual(Set(audio.keys), ["engine", "engineGeneration", "workerGeneration",
            "recoveryAttempt", "acceptingInput", "tapInstalled", "capturedFrames", "stopReason"])
        json.removeValue(forKey: "audio")
        let legacy = try JSONDecoder().decode(InteractionTraceRecord.self,
            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(legacy.audio)
        XCTAssertEqual(legacy.event, .microphoneEngineStopped)
    }

    private func createStore(maximumBytes: UInt64 = 512 * 1024) -> (InteractionTraceStore, URL) {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("companion-trace-test-\(UUID().uuidString)")
        return (InteractionTraceStore(writer: TraceFileWriter(
            directory: path, maximumBytes: maximumBytes
        )), path)
    }

    func testConversationCorrelationAndChronologicalSequence() async throws {
        let (store, directory) = createStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let conversation = UUID()
        let first = store.begin(conversationID: conversation, provider: "gemini", trigger: .shortcut)
        first.event(.shortcutPressed)
        first.event(.voicePreparing)
        first.event(.microphonePermissionGranted)
        first.event(.microphoneEngineStarted)
        first.event(.microphoneFirstFrames)
        first.event(.shortcutReleased)
        first.event(.transcriptionCompleted)
        first.event(.codexSubmitted)
        first.event(.codexFirstToken)
        first.event(.interactionCompleted)
        let second = store.begin(conversationID: conversation, provider: "gemini", trigger: .shortcut)
        second.event(.shortcutPressed)
        second.event(.interactionFailed, failure: .providerTimeout)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.conversationID, second.conversationID)
        let firstEvents = store.records(for: first.id)
        XCTAssertEqual(firstEvents.first?.event, .interactionStarted)
        XCTAssertEqual(firstEvents.last?.event, .interactionCompleted)
        XCTAssertEqual(firstEvents.map(\.sequence), Array(1...11))
        XCTAssertEqual(firstEvents.map(\.elapsedMilliseconds), firstEvents
            .map(\.elapsedMilliseconds).sorted())
        XCTAssertTrue(store.latestTimeline().contains("providerTimeout"))
        XCTAssertFalse(store.latestTimeline().contains("codexFirstToken"))

        await store.flush()
        let file = directory.appendingPathComponent("interactions.jsonl")
        let data = try Data(contentsOf: file)
        let lines = data.split(separator: 10)
        XCTAssertEqual(lines.count, 14)
        let decoded = try lines.map { try JSONDecoder().decode(InteractionTraceRecord.self, from: Data($0)) }
        XCTAssertEqual(decoded.first?.interactionID, first.id)
        XCTAssertEqual(decoded.last?.interactionID, second.id)
        XCTAssertEqual(decoded.last?.failure, .providerTimeout)
    }

    func testLogAllowsOnlyMetadataAndUsesPrivatePermissions() async throws {
        let (store, directory) = createStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = store.begin(conversationID: UUID(), provider: "groq", trigger: .menu)
        session.event(.interactionFailed, failure: .providerUnauthorized)
        await store.flush()
        let file = directory.appendingPathComponent("interactions.jsonl")
        let contents = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(contents.contains("prompt"))
        XCTAssertFalse(contents.contains("transcript"))
        XCTAssertFalse(contents.contains("apiKey"))
        XCTAssertTrue(contents.contains("providerUnauthorized"))
        let directoryMode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
        let fileMode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(directoryMode?.intValue, 0o700)
        XCTAssertEqual(fileMode?.intValue, 0o600)
    }

    func testRotationKeepsTwoBoundedFiles() async throws {
        let (store, directory) = createStore(maximumBytes: 640)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = store.begin(conversationID: UUID(), provider: "gemini", trigger: .shortcut)
        for _ in 0..<80 { session.event(.microphoneFirstFrames) }
        await store.flush()
        let current = directory.appendingPathComponent("interactions.jsonl")
        let old = directory.appendingPathComponent("interactions.previous.jsonl")
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        let size = try FileManager.default.attributesOfItem(atPath: current.path)[.size] as? NSNumber
        XCTAssertLessThanOrEqual(size?.intValue ?? 0, 640)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
    }

    func testErrorMappingDoesNotLeakServerMessage() {
        XCTAssertEqual(CodexAgentError.turnFailed("my transcript and credential").traceFailure, .codexFailed)
        XCTAssertEqual(CodexAgentError.localRequestFailed("Workspace unavailable.").traceFailure, .localRequestFailed)
        XCTAssertEqual(TranscriptionError.localTimeout.traceFailure, .localTimeout)
        XCTAssertEqual(MicrophoneError.noSamples.traceFailure, .microphoneNoSamples)
        XCTAssertEqual(MicrophoneError.denied.traceFailure, .microphoneDenied)
    }
}
