import AVFoundation
import XCTest
@testable import Oko

final class PCM16LittleEndianTests: XCTestCase {
    func testSignedLittleEndianSamplesConvertWithoutClipping() throws {
        // -32768, -1, zero, +1, +32767
        let pcm = Data([0, 128, 255, 255, 0, 0, 1, 0, 255, 127])
        let output = UnsafeMutablePointer<Float>.allocate(capacity: 5)
        defer { output.deallocate() }
        try PCM16LittleEndian.writeFloats(pcm, into: output)
        XCTAssertEqual(output[0], -1, accuracy: 0.000001)
        XCTAssertLessThan(output[1], 0)
        XCTAssertEqual(output[2], 0)
        XCTAssertGreaterThan(output[3], 0)
        XCTAssertEqual(output[4], Float(32_767) / 32_768, accuracy: 0.000001)
    }

    func testIncompleteSampleIsRejectedAtDecoderBoundary() {
        let output = UnsafeMutablePointer<Float>.allocate(capacity: 2)
        defer { output.deallocate() }
        XCTAssertThrowsError(try PCM16LittleEndian.writeFloats(Data([0, 1, 2]), into: output)) {
            XCTAssertEqual($0 as? SpeechFailure, .invalidAudio)
        }
    }
}

/// Exercises the same Apple Audio Unit graph used by StreamingPCMPlayer;
/// offline rendering opens neither speakers nor microphone.
@MainActor
final class SpeechPlaybackGainTests: XCTestCase {
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
        sampleRate: 24_000, channels: 1, interleaved: false)!

    private func render(_ samples: [Float], gain: Float, chunk: Int = 1_920) throws -> [Float] {
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        engine.attach(node)
        let processing = try SpeechPlaybackProcessing(engine: engine, player: node, format: format, gain: gain)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        let padded = samples + [Float](repeating: 0, count: processing.drainFrames + 512)
        for offset in stride(from: 0, to: padded.count, by: chunk) {
            let count = min(chunk, padded.count - offset)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count { buffer.floatChannelData![0][i] = padded[offset + i] }
            node.scheduleBuffer(buffer)
        }
        engine.prepare()
        try engine.start()
        node.play()
        defer { node.stop(); engine.stop() }
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        var result: [Float] = []
        while result.count < padded.count {
            let frames = AVAudioFrameCount(min(512, padded.count - result.count))
            XCTAssertEqual(try engine.renderOffline(frames, to: output), .success)
            guard output.frameLength > 0 else { throw SpeechFailure.playback }
            result += UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
        }
        return result
    }

    func testQuietSignalGetsExactlyOneGainAndUnityIsUnchanged() throws {
        let input = (0..<24_000).map { Float(sin(Double($0) * 2 * .pi * 300 / 24_000) * 0.1) }
        let unity = try render(input, gain: 1)
        let boosted = try render(input, gain: 1.7)
        for i in input.indices { XCTAssertEqual(unity[i], input[i], accuracy: 0.00001) }
        func rms(_ values: ArraySlice<Float>) -> Double {
            sqrt(values.reduce(0.0) { $0 + Double($1 * $1) } / Double(values.count))
        }
        let ratio = rms(boosted[4_800..<19_200]) / rms(unity[4_800..<19_200])
        XCTAssertEqual(20 * log10(ratio), 20 * log10(1.7), accuracy: 0.03)
    }

    func testLimiterBoundsLoudSignalAndRetainsStateAcrossPacketSplits() throws {
        let input = (0..<24_000).map { Float(sin(Double($0) * 2 * .pi * 437 / 24_000) * 0.95) }
        let whole = try render(input, gain: 1.7, chunk: 24_000)
        let split = try render(input, gain: 1.7, chunk: 173)
        XCTAssertLessThanOrEqual(whole.map { abs($0) }.max()!, 1.0001)
        XCTAssertTrue(whole.allSatisfy(\.isFinite))
        XCTAssertEqual(whole.count, split.count)
        for i in whole.indices { XCTAssertEqual(whole[i], split[i], accuracy: 0.00001) }
    }

    func testNaturalDrainKeepsFinalImpulseAndInvalidGainFailsClosed() throws {
        var input = [Float](repeating: 0, count: 2_400)
        input[2_399] = 0.1
        let output = try render(input, gain: 1.7)
        XCTAssertTrue(output.dropFirst(input.count - 1).contains { abs($0) > 0.16 },
                      "Lookahead must not swallow the final sample")
        for gain: Float in [.nan, .infinity, 0, -1] {
            XCTAssertThrowsError(try render([0.1], gain: gain))
        }
    }

    func testInvalidGainFailsBeforeStartingAudio() async {
        let engine = AVAudioEngine()
        var states: [Bool] = []
        let player = StreamingPCMPlayer(gain: .nan, engine: engine,
            onPlaying: { states.append($0) }, onFailure: { _ in })
        do {
            try await player.appendPCM(Data([0, 1]))
            XCTFail("Invalid gain must not fall back to unprotected playback")
        } catch {
            XCTAssertEqual(error as? SpeechFailure, .playback)
        }
        XCTAssertFalse(engine.isRunning)
        XCTAssertTrue(states.isEmpty)
        player.stop()
    }

    func testProductionPlayerFinishDrainsAndCancellationSuppressesLateCallbacks() async throws {
        for cancel in [false, true] {
            let engine = AVAudioEngine()
            var states: [Bool] = [], failures: [SpeechFailure] = []
            let player = StreamingPCMPlayer(gain: 1.7, engine: engine,
                onPlaying: { states.append($0) }, onFailure: { failures.append($0) })
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            let bytes = Data(repeating: 1, count: 4_800)
            try await player.appendPCM(bytes.prefix(1_501))
            try await player.appendPCM(bytes.dropFirst(1_501))
            if cancel {
                player.stop()
                try await player.appendPCM(bytes)
                try player.finish()
                XCTAssertFalse(engine.isRunning)
            } else {
                try player.finish()
                let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
                for _ in 0..<30 where engine.isRunning {
                    _ = try engine.renderOffline(512, to: output)
                    try await Task.sleep(for: .milliseconds(2))
                }
                for _ in 0..<50 where engine.isRunning { try await Task.sleep(for: .milliseconds(2)) }
                XCTAssertFalse(engine.isRunning)
            }
            XCTAssertEqual(states, [true, false])
            XCTAssertTrue(failures.isEmpty)
            // Two appends, plus the limiter's drain buffer when the input finishes.
            XCTAssertEqual(player.stats.buffers, cancel ? 2 : 3)
            XCTAssertEqual(player.stats.peakQueuedFrames, cancel ? 2_400 : player.stats.frames)
            XCTAssertGreaterThanOrEqual(player.stats.frames, 2_400)
            XCTAssertEqual(player.stats.backpressureWaits, 0)
            XCTAssertEqual(player.stats.gaps, 0)
        }
    }

    func testAHeldPlayerGoesQuietAndGoesOnFromTheSameSample() async throws {
        let engine = AVAudioEngine()
        var states: [Bool] = []
        let player = StreamingPCMPlayer(engine: engine, onPlaying: { states.append($0) }, onFailure: { XCTFail("\($0)") })
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        func ramp(_ range: Range<Int>) -> Data {
            range.map { Int16($0).littleEndian }.withUnsafeBytes { Data($0) }
        }
        func render(_ frames: AVAudioFrameCount = 512) throws -> [Int] {
            let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            _ = try engine.renderOffline(frames, to: output)
            return UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(frames)).map { Int(($0 * 32_768).rounded()) }
        }
        // Speech that arrives while it is held waits, and nothing says it is playing.
        player.hold()
        try await player.appendPCM(ramp(1..<4_801))
        XCTAssertEqual(try render(), Array(repeating: 0, count: 512))
        XCTAssertEqual(states, [])
        player.resume()
        XCTAssertEqual(states, [true])
        XCTAssertEqual(try render(), Array(1...512))
        player.hold()
        XCTAssertEqual(try render(), Array(repeating: 0, count: 512))
        try await player.appendPCM(ramp(4_801..<7_201))
        XCTAssertEqual(try render(), Array(repeating: 0, count: 512))
        XCTAssertEqual(states, [true], "A pause is not the end of the speech")
        player.resume()
        XCTAssertEqual(try render(), Array(513...1_024), "It goes on from the sample where it stopped")
        player.stop()
        XCTAssertEqual(states, [true, false])
    }

    func testJuniperComparisonWhenExplicitlyRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["COMPANION_GAIN_FIXTURE_ROOT"] else {
            throw XCTSkip("Set COMPANION_GAIN_FIXTURE_ROOT to regenerate the existing Juniper sample")
        }
        let root = URL(fileURLWithPath: directory)
        let file = try AVAudioFile(forReading: root.appendingPathComponent("phonon-normal.wav"))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let rendered = try render(samples, gain: 1.7)
        let destination = root.appendingPathComponent("phonon-plus-70-percent.wav")
        let output = try AVAudioFile(forWriting: destination, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        let result = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rendered.count)))
        result.frameLength = AVAudioFrameCount(rendered.count)
        for i in rendered.indices { result.floatChannelData![0][i] = rendered[i] }
        try output.write(from: result)
        let energy = rendered.reduce(0.0) { $0 + Double($1 * $1) } / Double(rendered.count)
        let report: [String: Any] = ["provider": "phonon31m", "voice": "en_us_Juniper", "gain": 1.7,
            "processing": "SpeechPlaybackProcessing / Apple AUPeakLimiter", "sampleRate": 24_000,
            "frames": rendered.count, "sourceFrames": samples.count,
            "peakDBFS": 20 * log10(Double(rendered.map { abs($0) }.max()!)),
            "rmsDBFS": 10 * log10(energy)]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: root.appendingPathComponent("measurements-1.70x.json"))
    }
}
