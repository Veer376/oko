import Darwin
import Foundation
import XCTest
@testable import MacVoiceCompanion

private final class MoonshineLiveObservations: @unchecked Sendable {
    private let lock = NSLock()
    private var first: Double?
    private var count = 0
    func receive(_ event: LiveTranscriptEvent) {
        if case .snapshot(let value) = event, !value.text.isEmpty {
            lock.withLock { if first == nil { first = ProcessInfo.processInfo.systemUptime }; count += 1 }
        }
    }
    var snapshot: (first: Double?, count: Int) { lock.withLock { (first, count) } }
}

/// Explicit cached-model, file-only acceptance. No microphone, speaker, cloud
/// request or model download. The input is a synthetic committed TTS fixture.
@MainActor
final class MoonshineLiveTests: XCTestCase {
    func testNativeModelStreamsReusesFinalizesSilenceAndReleases() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["COMPANION_RUN_LOCAL_STT_TEST"] == "1" else {
            throw XCTSkip("Opt-in: scripts/test-integration.sh local-stt")
        }
        var configuration = MoonshineConfiguration.development()
        configuration.idleSeconds = 1
        guard configuration.installed else { throw XCTSkip("Provision the pinned Moonshine model first") }
        let input = try XCTUnwrap(env["COMPANION_MOONSHINE_WAV"], "Supply a 16-kHz mono PCM16 fixture WAV")
        let wav = try Data(contentsOf: URL(fileURLWithPath: input))
        guard wav.count >= 44 else { return XCTFail("Fixture WAV header is incomplete") }
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .utf8), "RIFF")
        XCTAssertEqual(String(data: wav[8..<12], encoding: .utf8), "WAVE")
        // This harness deliberately accepts canonical WAVEncoding output only.
        XCTAssertEqual(Array(wav[20..<24]), [1, 0, 1, 0])
        XCTAssertEqual(Array(wav[24..<28]), [128, 62, 0, 0])
        XCTAssertEqual(Array(wav[34..<36]), [16, 0])
        XCTAssertEqual(String(data: wav[36..<40], encoding: .utf8), "data")
        let pcm = Data(wav.dropFirst(44))
        let runtime = MoonshineRuntime(configuration: configuration)
        defer { runtime.shutdown() }
        reportMemory("baseline")
        for index in 0..<3 {
            let observation = MoonshineLiveObservations()
            let start = ProcessInfo.processInfo.systemUptime
            let channel = try await runtime.connect(id: UUID(), onEvent: observation.receive)
            let ready = ProcessInfo.processInfo.systemUptime
            reportMemory("ready_\(index)")
            for offset in stride(from: 0, to: pcm.count, by: 6_400) {
                try await channel.sendPCM(Data(pcm[offset..<min(offset + 6_400, pcm.count)]))
            }
            let preFinish = observation.snapshot
            XCTAssertGreaterThan(preFinish.count, 0, "Must emit live text before finish")
            let finish = ProcessInfo.processInfo.systemUptime
            let result = try await channel.finish()
            guard case .transcript(let text) = result else { return XCTFail("Expected real speech") }
            XCTAssertTrue(text.lowercased().contains("cache"), "Expected fixture word missing")
            XCTAssertTrue(text.lowercased().contains("request"), "Expected fixture word missing")
            print("MOONSHINE_SAMPLE index=\(index) prepare_ms=\((ready-start)*1000) first_received_ms=\(((preFinish.first ?? ready)-start)*1000) finish_ms=\((ProcessInfo.processInfo.systemUptime-finish)*1000) inference_ms=\((ProcessInfo.processInfo.systemUptime-ready)*1000) audio_seconds=\(Double(pcm.count)/32000) snapshots=\(preFinish.count) words=\(text.split(separator: " ").count)")
            await channel.cancel()
        }
        let quiet = try await runtime.connect(id: UUID()) { _ in }
        for _ in 0..<10 { try await quiet.sendPCM(Data(repeating: 0, count: 6_400)) }
        let quietResult = try await quiet.finish()
        XCTAssertEqual(quietResult, .noSpeech)
        // Observe the real idle timer with a shortened test configuration. Unit
        // tests separately assert the production duration is exactly 30 seconds.
        try await Task.sleep(for: .milliseconds(1_200))
        await runtime.waitForCleanup(); reportMemory("after_idle")
        let next = try await runtime.connect(id: UUID()) { _ in }
        await next.cancel(); runtime.shutdown(); await runtime.waitForCleanup()
        reportMemory("after_shutdown")
    }
    private func reportMemory(_ stage: String) {
        var usage = rusage_info_v0()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
            }
        }
        if status == 0 {
            print("MOONSHINE_MEMORY stage=\(stage) resident_bytes=\(usage.ri_resident_size) physical_footprint_bytes=\(usage.ri_phys_footprint)")
        } else { print("MOONSHINE_MEMORY stage=\(stage) unavailable=true") }
    }
}
