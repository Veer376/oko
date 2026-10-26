import Foundation
import XCTest
@testable import MacVoiceCompanion

/// File/pipe fixtures only: no model, microphone or speakers.
@MainActor
final class SpeechLatencyTests: XCTestCase {
    private func records(_ root: URL) throws -> [DiagnosticRecord] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }.sorted { $0.sequence < $1.sequence }
    }
    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition did not become true")
    }
    func testFirstPhraseMilestonesAreOrderedCorrelatedAndContentFree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("model.safetensors"))
        let store = DiagnosticStore(directory: root.appendingPathComponent("diagnostics"))
        let runtime = LocalSpeechRuntime(diagnostics: store)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/local_tts_worker.py")
        let configuration = LocalSpeechConfiguration(python: URL(fileURLWithPath: "/usr/bin/python3"), script: fixture, model: root)
        let provider = LocalSpeechProvider(configuration: configuration, runtime: runtime)
        var packets = 0
        let speech = SpeechCoordinator(makeProvider: { provider }, makePlayer: { playing, _ in
            LatencyPlayer(onPlaying: playing, onPacket: { packets += 1 })
        }, onPlaying: { _ in }, onWarning: { warning in XCTAssertNil(warning) }, diagnostics: store)
        let context = store.context(interaction: UUID(), conversation: UUID())
        speech.begin(context: context, preload: true)
        // Enough stable text for the earlier first cut, but not the old 240-scalar threshold.
        let answer = String(repeating: "word ", count: 33)
        speech.receive(delta: answer)
        await wait { packets == 2 }
        XCTAssertEqual(runtime.launches, 1)
        speech.complete(finalText: answer)
        await wait { !speech.isBusy }
        runtime.shutdown(); await runtime.waitForShutdown(); await store.flush()
        let rows = try records(store.directory)
        let names = ["speechFirstPhraseReady", "speechFirstPhraseSendStarted", "localSpeechFirstRequestStarted",
                     "localSpeechFirstInferenceDispatchStarted", "localSpeechFirstPacketReceived", "speechFirstAudio", "playbackStarted"]
        let milestones = rows.filter { names.contains($0.event) }
        XCTAssertEqual(milestones.map(\.event), names)
        XCTAssertEqual(Set(milestones.compactMap { $0.context.playbackID }).count, 1)
        XCTAssertTrue(milestones.allSatisfy { $0.context.interactionID == context.interactionID })
        let inference = try XCTUnwrap(rows.first { $0.event == "localSpeechFirstInferenceDispatchStarted" })
        let audio = try XCTUnwrap(rows.first { $0.event == "localSpeechFirstPacketReceived" })
        XCTAssertNotNil(inference.context.connectionID); XCTAssertNotNil(inference.context.rpcID)
        XCTAssertEqual(inference.context, audio.context)
        XCTAssertEqual(rows.filter { $0.event == "speechPreparationCompleted" }.count, 1)
        let encoded = try JSONEncoder().encode(milestones)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("word"))
        XCTAssertEqual(store.health.droppedRecords, 0)
        XCTAssertFalse(runtime.hasWorker)
    }
    func testCancelledPreparationCannotEmitLateReadyOrDispatchMilestones() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = DiagnosticStore(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let provider = HeldPreparationProvider()
        let speech = SpeechCoordinator(makeProvider: { provider }, makePlayer: { _, _ in
            XCTFail("Cancelled preparation must not create a player")
            return LatencyPlayer(onPlaying: { _ in }, onPacket: {})
        }, onPlaying: { _ in }, onWarning: { _ in }, diagnostics: store)
        speech.begin(context: store.context(interaction: UUID()), preload: true)
        speech.receive(delta: String(repeating: "word ", count: 33))
        await wait { provider.resume != nil }
        speech.cancel()
        provider.resume?.resume(); provider.resume = nil
        // Join the cancelled sender through its deferred preparation callback.
        await wait { provider.returned }
        await store.flush()
        let rows = try records(root)
        XCTAssertEqual(rows.filter { $0.event == "speechFirstPhraseReady" }.count, 1)
        XCTAssertFalse(rows.contains { ["speechPreparationCompleted", "speechFirstPhraseSendStarted", "speechFirstAudio"].contains($0.event) })
        XCTAssertEqual(provider.sends, 0)
    }
}

@MainActor
private final class LatencyPlayer: SpeechAudioPlaying {
    let onPlaying: @MainActor (Bool) -> Void
    let onPacket: @MainActor () -> Void
    private var started = false
    init(onPlaying: @escaping @MainActor (Bool) -> Void, onPacket: @escaping @MainActor () -> Void) {
        self.onPlaying = onPlaying; self.onPacket = onPacket
    }
    func appendPCM(_ bytes: Data) async throws {
        onPacket()
        if !started { started = true; onPlaying(true) }
    }
    func finish() throws { onPlaying(false) }
    func stop() {}
}

@MainActor
private final class HeldPreparationProvider: SpeechStreamingProvider, SpeechTextSession {
    var segmentationPolicy: SpeechSegmentationPolicy { .boundedClauses }
    var firstAudioTimeout: Double? { nil }
    var resume: CheckedContinuation<Void, Never>?
    var returned = false
    var sends = 0
    func connect(onAudio: @escaping @MainActor (Data) async -> Void, onFinished: @escaping @MainActor () -> Void,
                 onFailure: @escaping @MainActor (SpeechFailure) -> Void) async throws -> any SpeechTextSession { self }
    func prepare() async throws {
        await withCheckedContinuation { resume = $0 }
        returned = true
    }
    func send(_ phrase: SpeechPhrase, flush: Bool) async throws { sends += 1 }
    func finish() async throws {}
    func cancel() {}
}
