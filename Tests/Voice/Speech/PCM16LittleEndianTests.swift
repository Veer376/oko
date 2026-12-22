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

    func testAPlayerHeldBeforeItsFirstWordStaysSilentAndThenStartsAtFullLevel() async throws {
        let speech = try OfflineSpeech()
        speech.player.hold()
        try await speech.append((1..<4_801).map { Int16($0) })
        XCTAssertEqual(try speech.render(512), Array(repeating: 0, count: 512))
        XCTAssertEqual(speech.states, [], "Speech that waits is not playing")
        speech.player.resume()
        XCTAssertEqual(speech.states, [true])
        XCTAssertEqual(try speech.render(512).map { Int(($0 * 32_768).rounded()) }, Array(1...512))
        speech.player.stop()
        XCTAssertEqual(speech.states, [true, false])
    }

    func testAHeldVoiceFallsEvenlyToSilenceInHalfASecond() async throws {
        for gain: Float in [0.5, 1, 1.7] {
            let speech = try OfflineSpeech(gain: gain)
            try await speech.append([Int16](repeating: 3_277, count: 48_000)) // A steady 0.1, so the output is the level.
            let full = try XCTUnwrap(speech.render(4_800).last)
            XCTAssertEqual(full, 0.1 * gain, accuracy: 0.001)
            speech.player.hold()
            let fall = try speech.render(14_400).map { Double($0 / full) }
            func level(at seconds: Double) -> Double { 20 * log10(fall[Int(seconds * 24_000)]) }
            XCTAssertEqual(level(at: 0.1), -8, accuracy: 0.3, "Clearly softer at once")
            XCTAssertEqual(level(at: 0.2), -16, accuracy: 0.6)
            XCTAssertEqual(level(at: 0.3), -24, accuracy: 1.5)
            for (before, after) in zip(fall, fall.dropFirst()) {
                XCTAssertLessThanOrEqual(after, before + 1e-6, "It never gets louder again")
                XCTAssertLessThan(before - after, 0.0005, "and never drops in a step")
            }
            let steps = stride(from: 0, to: 12_000, by: 240).map { fall[$0] - fall[$0 + 240] }
            XCTAssertLessThan(try XCTUnwrap(steps.max()), 0.1, "No 10 ms take away more than a tenth of the voice")
            XCTAssertGreaterThan(fall[11_900], 0)
            XCTAssertTrue(fall[12_000...].allSatisfy { $0 == 0 }, "Silent after 0.5 s")
            XCTAssertEqual(speech.states, [true], "A held voice is not the end of the speech")
            speech.player.stop()
        }
    }

    /// The same speech is rendered without a hold. Taking the silence out of the held one has to
    /// give exactly that, wherever the voice is fully up.
    func testAHeldVoiceComesBackAtItsOldLevelAndLosesNoSample() async throws {
        let sweep = (0..<96_000).map { Int16(3_000 * sin(Double($0) * (0.02 + Double($0) * 1e-6))) }
        for gain: Float in [0.5, 1.7] {
            for quantum in [512, 471] {
                let whole = try OfflineSpeech(gain: gain, quantum: quantum), held = try OfflineSpeech(gain: gain, quantum: quantum)
                try await whole.append(sweep); try await held.append(sweep)
                let expected = try whole.render(72_000)
                var heard = try held.render(6_000)
                func assertUp(_ stretch: ArraySlice<Float>, from frame: Int, _ message: String) {
                    let off = zip(stretch, expected[frame...]).map { abs($0 - $1) }.max() ?? 1
                    XCTAssertLessThan(off, 1e-5, "\(message), gain \(gain), \(quantum) frames at a time")
                }
                assertUp(heard[...], from: 0, "Before")

                // It was nobody, 0.2 s into the fall: nothing was left out.
                held.player.hold()
                heard += try held.render(4_800)
                XCTAssertLessThan(abs(heard[10_799]), abs(expected[10_799]) + 1e-6)
                held.player.resume()
                heard += try held.render(3_600)
                heard += try held.render(3_600)
                assertUp(heard[14_400..<18_000], from: 14_400, "After a short fall")

                // Decided long after the fall: it goes on with the sample after the last one heard.
                // Twice, because the silences add up.
                var waited = 0
                for _ in 0..<2 {
                    let start = heard.count
                    held.player.hold()
                    heard += try held.render(36_000)
                    XCTAssertTrue(heard[(start + 12_000)...].allSatisfy { $0 == 0 })
                    waited += 36_000 - 12_000
                    held.player.resume()
                    let back = try held.render(3_600)
                    XCTAssertGreaterThan(back.prefix(1_200).map(abs).max() ?? 0, 0, "It comes back at once")
                    heard += back
                    let up = heard.count
                    heard += try held.render(2_400)
                    assertUp(heard[up...], from: up - waited, "After a silence")
                }
                whole.player.stop(); held.player.stop()
            }
        }
    }

    func testAVoiceHeardTwiceInARowNeverMakesTheLevelJump() async throws {
        let speech = try OfflineSpeech()
        try await speech.append([Int16](repeating: 3_277, count: 48_000))
        var heard = try speech.render(1_024)
        for frames in [4_096, 1_024, 2_048, 512, 6_144, 2_048] {
            if speech.isHeld { speech.player.resume() } else { speech.player.hold() }
            speech.isHeld.toggle()
            heard += try speech.render(frames)
        }
        for (before, after) in zip(heard, heard.dropFirst()) { XCTAssertLessThan(abs(after - before), 0.0002) }
        speech.player.stop()
    }

    func testAVoiceHeardBetweenTwoPhrasesFadesThereAndTheNextPhraseWaits() async throws {
        let speech = try OfflineSpeech()
        try await speech.append([Int16](repeating: 3_277, count: 2_400))
        _ = try speech.render(4_800)
        for _ in 0..<200 where speech.states.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(speech.states, [true, false], "The first phrase is over and the next has not arrived")
        speech.player.hold()
        _ = try speech.render(14_400)
        try await speech.append((1..<9_601).map { Int16($0) })
        XCTAssertTrue(try speech.render(2_400).allSatisfy { $0 == 0 })
        speech.player.resume()
        XCTAssertEqual(speech.states, [true, false, true])
        _ = try speech.render(4_096)
        XCTAssertEqual(try speech.render(512).map { Int(($0 * 32_768).rounded()) }, Array(4_097...4_608), "From its first sample on")
        speech.player.stop()
    }

    func testStopInTheMiddleOfAFadeIsImmediateAndTheNextAnswerIsAtFullLevel() async throws {
        let speech = try OfflineSpeech()
        try await speech.append([Int16](repeating: 3_277, count: 24_000))
        _ = try speech.render(512)
        speech.player.hold()
        _ = try speech.render(2_048)
        speech.player.stop()
        XCTAssertFalse(speech.engine.isRunning)
        XCTAssertEqual(speech.states, [true, false])
        speech.player.resume()
        XCTAssertEqual(speech.states, [true, false], "Nothing begins again")
        let next = try OfflineSpeech()
        try await next.append((1..<2_401).map { Int16($0) })
        XCTAssertEqual(try next.render(512).map { Int(($0 * 32_768).rounded()) }, Array(1...512))
        next.player.stop()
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

/// The production player on an engine that renders into memory, so nothing is heard.
@MainActor
private final class OfflineSpeech {
    let engine = AVAudioEngine()
    private(set) var player: StreamingPCMPlayer!
    private(set) var states = [Bool]()
    var isHeld = false
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    private let quantum: Int

    /// `quantum` is how many frames are asked for at a time, as a device would.
    init(gain: Float = 1, quantum: Int = 512) throws {
        self.quantum = quantum
        player = StreamingPCMPlayer(gain: gain, engine: engine, onPlaying: { [weak self] in self?.states.append($0) },
                                    onFailure: { XCTFail("\($0)") })
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
    }

    func append(_ samples: [Int16]) async throws {
        try await player.appendPCM(samples.map(\.littleEndian).withUnsafeBytes { Data($0) })
    }

    func render(_ frames: Int) throws -> [Float] {
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        var result = [Float]()
        while result.count < frames {
            let status = try engine.renderOffline(AVAudioFrameCount(min(quantum, frames - result.count)), to: output)
            guard status == .success, output.frameLength > 0 else { throw SpeechFailure.playback }
            result += UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
        }
        return result
    }
}
