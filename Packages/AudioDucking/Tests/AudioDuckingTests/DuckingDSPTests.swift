import CoreAudio
import DuckingDSP
import XCTest

private final class Buffers {
    let list: UnsafeMutableAudioBufferListPointer
    let samples: [UnsafeMutablePointer<Float>]
    init(_ values: [[Float]], channels: [UInt32], nullFirst: Bool = false) {
        list = AudioBufferList.allocate(maximumBuffers: values.count)
        list.unsafeMutablePointer.pointee.mNumberBuffers = UInt32(values.count)
        samples = values.map { values in
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: max(1, values.count))
            pointer.initialize(from: values, count: values.count)
            return pointer
        }
        for index in values.indices {
            list[index] = AudioBuffer(mNumberChannels: channels[index],
                mDataByteSize: UInt32(values[index].count * MemoryLayout<Float>.size),
                mData: nullFirst && index == 0 ? nil : samples[index])
        }
    }
    deinit {
        samples.forEach { $0.deallocate() }
        list.unsafeMutablePointer.deallocate()
    }
}

final class DuckingDSPTests: XCTestCase {
    func testInterleavedAudioAttenuatesExactlyFifteenDB() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let gain = Float(pow(10.0, -15.0 / 20.0))
        DuckDSPSetGain(p, gain, 0)
        let input = Buffers([[0.8, -0.4, 0.2, -0.1]], channels: [2])
        let output = Buffers([[9, 9, 9, 9]], channels: [2])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(output.samples[0][0], 0.8 * gain, accuracy: 0.000001)
        XCTAssertEqual(output.samples[0][1], -0.4 * gain, accuracy: 0.000001)
        XCTAssertEqual(DuckDSPReadStats(p).frames, 2)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 0)
    }
    func testNoninterleavedAudioPreservesChannelOrder() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[0.1, 0.2], [-0.3, -0.4]], channels: [1, 1])
        let output = Buffers([[0, 0], [0, 0]], channels: [1, 1])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(output.samples[0][1], 0.2)
        XCTAssertEqual(output.samples[1][1], -0.4)
    }
    func testPhysicalInputMustBeDisabledAndIsNeverRead() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 1)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[.nan], [0.4, 0.2]], channels: [1, 2], nullFirst: true)
        let output = Buffers([[9, 9]], channels: [2])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(output.samples[0][0], 0.4)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 0)
    }
    func testUnexpectedPhysicalInputFailsClosedAndOutputsSilence() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 1)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[.nan], [0.4, 0.2]], channels: [1, 2])
        let output = Buffers([[9, 9]], channels: [2])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 2)
        XCTAssertEqual(output.samples[0][0], 0)
    }
    func testFadeUsesAudioFramesAndReversalStartsAtCurrentGain() throws {
        let p = try XCTUnwrap(DuckDSPCreate(8_000, 0)); defer { DuckDSPDestroy(p) }
        let input = Buffers([Array(repeating: 1, count: 800)], channels: [2])
        let output = Buffers([Array(repeating: 0, count: 800)], channels: [2])
        DuckDSPSetGain(p, 0.2, 0.1) // 800 frames; first buffer processes 400.
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(DuckDSPReadStats(p).gain, 0.6, accuracy: 0.0001)
        DuckDSPSetGain(p, 1, 0.05) // Reverse from 0.6, not a fresh baseline.
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(output.samples[0][0], 0.601, accuracy: 0.0001)
        XCTAssertEqual(DuckDSPReadStats(p).gain, 1, accuracy: 0.0001)
    }
    func testSilenceStillAdvancesCallbacksAndDoesNotIndicateFailure() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[0, 0]], channels: [2]), output = Buffers([[1, 1]], channels: [2])
        for _ in 0..<10 { DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer) }
        XCTAssertEqual(DuckDSPReadStats(p).callbacks, 10)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 0)
        XCTAssertEqual(output.samples[0][0], 0)
    }
    func testInvalidSamplesAreRejectedBeforeAnyOutput() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[1, 1, .nan, 1]], channels: [2]), output = Buffers([[9, 9, 9, 9]], channels: [2])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 3)
        XCTAssertEqual(output.samples[0][0], 0)
    }
    func testMismatchedFrameCountsAndMonoFailWithoutReadingPastBuffers() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[0.2, 0.3]], channels: [2]), output = Buffers([[9, 9, 9, 9]], channels: [2])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 1)
        XCTAssertEqual(output.samples[0][3], 0)
    }
    func testEmergencySilenceOverridesGainAndIsPermanentForSession() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[1, 1]], channels: [2]), output = Buffers([[9, 9]], channels: [2])
        DuckDSPSilence(p); DuckDSPSetGain(p, 1, 0)
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(output.samples[0][0], 0)
    }
    func testInterleavedToNoninterleavedPreservesBothChannels() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let input = Buffers([[0.1, -0.2, 0.3, -0.4]], channels: [2])
        let output = Buffers([[9, 9], [9, 9]], channels: [1, 1])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(output.samples[0][1], 0.3)
        XCTAssertEqual(output.samples[1][0], -0.2)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 0)
    }
    func testMonoAndOversizedBuffersAreRejected() throws {
        for count in [1, 16_386] {
            let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
            let input = Buffers([Array(repeating: 1, count: count)], channels: [count == 1 ? 1 : 2])
            let output = Buffers([[9, 9]], channels: [2])
            DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
            XCTAssertEqual(DuckDSPReadStats(p).fault, 1)
            XCTAssertEqual(output.samples[0][0], 0)
        }
    }
    func testFaultStaysLatchedUntilSessionIsDisposed() throws {
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        let invalid = Buffers([[.infinity, 1]], channels: [2])
        let valid = Buffers([[0.3, 0.4]], channels: [2]), output = Buffers([[9, 9]], channels: [2])
        DuckDSPProcess(p, invalid.list.unsafePointer, output.list.unsafeMutablePointer)
        DuckDSPProcess(p, valid.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(DuckDSPReadStats(p).fault, 3)
        XCTAssertEqual(output.samples[0][0], 0)
    }
    func testInvalidConfigurationAndCommandsAreRejected() throws {
        XCTAssertNil(DuckDSPCreate(.nan, 0)); XCTAssertNil(DuckDSPCreate(0, 0))
        XCTAssertNil(DuckDSPCreate(48_000, 65))
        let p = try XCTUnwrap(DuckDSPCreate(48_000, 0)); defer { DuckDSPDestroy(p) }
        DuckDSPSetGain(p, .nan, 0); DuckDSPSetGain(p, -1, 0); DuckDSPSetGain(p, 1, .infinity)
        let input = Buffers([[0.2, 0.3]], channels: [2]), output = Buffers([[0, 0]], channels: [2])
        DuckDSPProcess(p, input.list.unsafePointer, output.list.unsafeMutablePointer)
        XCTAssertEqual(output.samples[0][0], 0.2)
    }
}
