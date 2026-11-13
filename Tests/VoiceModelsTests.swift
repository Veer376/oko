import Foundation
import XCTest
@testable import Oko

final class VoiceModelsTests: XCTestCase {
    func testWAVHeaderMono16kAndAmplitude() {
        let clip = WAVEncoding.encode(ArraySlice(repeating: 0.25, count: 16_000))
        XCTAssertEqual(clip.wav.count, 32_044)
        XCTAssertEqual(String(decoding: clip.wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: clip.wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: clip.wav[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(clip.wav[22], 1) // channel count
        XCTAssertEqual(clip.wav[24], 0x80) // 16000 samples/sec, low byte
        XCTAssertEqual(clip.wav[25], 0x3e)
        XCTAssertEqual(clip.wav[34], 16) // bits/sample
        XCTAssertEqual(clip.frameCount, 16_000)
        XCTAssertEqual(clip.duration, 1, accuracy: 0.0001)
        XCTAssertEqual(clip.rms, 0.25, accuracy: 0.0001)
    }

    func testSilenceIsNotUsableAndShortClipIsRejected() {
        let silent = WAVEncoding.encode(ArraySlice(repeating: 0, count: 16_000))
        XCTAssertFalse(silent.isUsable)
        XCTAssertEqual(silent.rms, 0)
        let short = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 800))
        XCTAssertFalse(short.isUsable)
    }
}
