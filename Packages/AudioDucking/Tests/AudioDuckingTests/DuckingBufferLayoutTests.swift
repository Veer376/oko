import XCTest
@testable import AudioDucking

final class DuckingBufferLayoutTests: XCTestCase {
    func testObservedBuiltInTapLayoutIsStereoRegardlessOfLogicalChannelNumber() {
        XCTAssertTrue(DuckingBufferLayout.accepts(input: [2], output: [2], physicalChannels: 0))
        XCTAssertTrue(DuckingBufferLayout.accepts(input: [1, 1], output: [2], physicalChannels: 0))
    }
    func testDisabledPhysicalInputsPrecedeStereoTap() {
        XCTAssertTrue(DuckingBufferLayout.accepts(input: [1, 2], output: [1, 1], physicalChannels: 1))
        XCTAssertTrue(DuckingBufferLayout.accepts(input: [2, 1, 1], output: [2], physicalChannels: 2))
    }
    func testAmbiguousOrInconsistentLayoutFailsBeforeIO() {
        for input: [UInt32] in [[], [0, 2], [1], [3], [2, 2], [65, 2]] {
            XCTAssertFalse(DuckingBufferLayout.accepts(input: input, output: [2], physicalChannels: 0))
        }
        XCTAssertFalse(DuckingBufferLayout.accepts(input: [2, 2], output: [2], physicalChannels: 1))
        XCTAssertFalse(DuckingBufferLayout.accepts(input: [2], output: [1], physicalChannels: 0))
        XCTAssertFalse(DuckingBufferLayout.accepts(input: [2], output: [2, 2], physicalChannels: 0))
        XCTAssertFalse(DuckingBufferLayout.accepts(input: [2], output: [2], physicalChannels: 65))
    }
}
