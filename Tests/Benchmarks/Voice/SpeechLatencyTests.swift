import Foundation
import XCTest
@testable import Oko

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
    func testCancelledPreparationCannotEmitLateReadyOrDispatchMilestones() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = DiagnosticStore(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let provider = HeldPreparationProvider()
        let speech = SpeechCoordinator(makeProvider: { provider }, makePlayer: { _, _, _ in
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
    func hold() {}
    func resume() {}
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
