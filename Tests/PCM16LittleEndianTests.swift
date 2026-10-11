import XCTest
@testable import MacVoiceCompanion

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
