import XCTest
import IslandCore
@testable import IslandUI

@MainActor
final class IslandAnswerDropTests: XCTestCase {
    func testPillWidthFitsTextDynamicallyUpToMaximum() {
        let tiny = IslandAnswerDrop.pillWidth(for: "Hi!")
        XCTAssertGreaterThanOrEqual(tiny, IslandAnswerDrop.minimumPillWidth)
        XCTAssertLessThan(tiny, 120, "A short greeting hugs the text instead of stretching to the notch width")
        XCTAssertFalse(IslandAnswerDrop.overflows(line: "Hi!"))

        let medium = IslandAnswerDrop.pillWidth(for: "It’s 9:30 AM in San Francisco, 13 hours behind you.")
        XCTAssertGreaterThan(medium, tiny)
        XCTAssertLessThan(medium, IslandAnswerDrop.maximumPillWidth)
        XCTAssertFalse(IslandAnswerDrop.overflows(line: "It’s 9:30 AM in San Francisco, 13 hours behind you."))

        let longLine = String(repeating: "A long answer ", count: 12)
        XCTAssertEqual(IslandAnswerDrop.pillWidth(for: longLine), IslandAnswerDrop.maximumPillWidth,
                       "A longer line clamps cleanly at the maximum pill width")
        XCTAssertTrue(IslandAnswerDrop.overflows(line: longLine))
    }

    func testLineBelongsToCompactSurfacesOnly() {
        var state = reduce(state: .init(displayKind: .physicalNotch),
            input: .agent(.snapshotChanged(.init(id: "a", revision: 1, phase: .working, answerLine: "Done.")))).state
        XCTAssertEqual(IslandAnswerDrop.line(in: state), "Done.")
        guard case .activity? = CompactWingContent(state) else { return XCTFail("Work keeps the shoulders while the line shows") }
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 2, phase: .completed, answerLine: "Done.")))).state
        XCTAssertEqual(CompactWingContent(state), .line("Done."), "The eyes stay beside the line after work ends")
        state.presentation = .details
        XCTAssertNil(IslandAnswerDrop.line(in: state), "The open reader already shows the whole answer")
    }
}
