import AVFoundation
import Foundation
import Testing
@testable import STTEval

@Suite struct ClipTests {
    @Test func wavRoundTripsThroughAVAudioFile() throws {
        let samples: [Int16] = (0..<5_000).map { Int16(truncatingIfNeeded: $0 * 13) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stt-eval-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try PCMClip.wav(samples[...]).write(to: url)
        let clip = try PCMClip.load(url)
        #expect(clip.samples == samples)
        #expect(clip.duration == 0.3125)
    }

    @Test func chunksFollowOkosTwoHundredMillisecondCadence() {
        let clip = PCMClip(id: "c", samples: Array(repeating: 0, count: 7_000))
        #expect(clip.chunks().map(\.count) == [3_200, 3_200, 600])
    }

    @Test func quantizeMatchesOkosClampAndRounding() {
        #expect(PCMClip.quantize([1, -1, 2, 0.5, 0]) == [32_767, -32_767, 32_767, 16_384, 0])
    }
}

@Suite struct ParakeetScheduleTests {
    @Test func previewEveryFurtherTwoSecondsWhenIdle() {
        let two = ParakeetHelperTranscriber.previewFrames
        #expect(!ParakeetHelperTranscriber.previewDue(total: two - 1, lastPreview: 0, inFlight: false))
        #expect(ParakeetHelperTranscriber.previewDue(total: two, lastPreview: 0, inFlight: false))
        #expect(!ParakeetHelperTranscriber.previewDue(total: two, lastPreview: 0, inFlight: true))
        #expect(!ParakeetHelperTranscriber.previewDue(total: 2 * two - 1, lastPreview: two, inFlight: false))
        #expect(ParakeetHelperTranscriber.previewDue(total: 2 * two, lastPreview: two, inFlight: false))
    }
}

@Suite struct TranscriptAssemblyTests {
    @Test func volatileTextIsReplacedThenFinalSegmentsJoin() {
        var transcript = TranscriptAssembly()
        transcript.add("Open", isFinal: false)
        transcript.add("Open Xcode", isFinal: false)
        transcript.add("Open Xcode.", isFinal: true)
        transcript.add("Run", isFinal: false)
        #expect(transcript.text == "Open Xcode. Run")
        transcript.add(" Run the tests.", isFinal: true)
        #expect(transcript.text == "Open Xcode. Run the tests.")
    }

    @Test func shortFormResultNeverFlaggedFinalStillCompletes() {
        var transcript = TranscriptAssembly()
        transcript.add("Yes, send it", isFinal: false)
        #expect(transcript.text == "Yes, send it")
    }
}

@Suite struct RecorderConversionTests {
    @Test func fortyEightKilohertzStereoBecomesSixteenKilohertzMono() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffers: [AVAudioPCMBuffer] = try (0..<10).map { _ in
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
            buffer.frameLength = 4_800
            for channel in 0..<2 {
                let data = try #require(buffer.floatChannelData?[channel])
                for frame in 0..<4_800 { data[frame] = 0.25 * sinf(Float(frame) * 2 * .pi * 440 / 48_000) }
            }
            return buffer
        }
        let samples = try PushToTalkRecorder.convert(buffers, from: format)
        // One second in; the resampler may keep or trim a few frames at the edges.
        #expect(abs(samples.count - 16_000) <= 64)
        let peak = samples.map { abs(Int($0)) }.max() ?? 0
        #expect(peak > 7_000 && peak < 9_000)
    }
}
