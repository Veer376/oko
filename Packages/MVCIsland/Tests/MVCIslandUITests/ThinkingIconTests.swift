import XCTest
@testable import MVCIslandUI

final class ThinkingIconTests: XCTestCase {
    func testThinkingMotionHasDedicatedArtworkAndReducedMotionRests() {
        let parts = SignatureIcon.artwork(.thinking)
        XCTAssertEqual(parts.count, 3)
        for (index, part) in parts.enumerated() {
            XCTAssertEqual(SignatureIcon.motion(.thinking, part: index)?.duration, 2.05)
            XCTAssertEqual(SignatureIcon.pose(.thinking, part: part, index: index, time: 1,
                live: true, engaged: false, reduced: true), SignatureIcon.Pose())
            XCTAssertNotEqual(SignatureIcon.pose(.thinking, part: part, index: index, time: 1,
                live: true, engaged: false, reduced: false), SignatureIcon.Pose())
        }
    }
}
