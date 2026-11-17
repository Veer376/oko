import XCTest
import IslandCore
@testable import IslandUI

@MainActor
final class IslandAnswerDropTests: XCTestCase {
    func testShellWidensOnlyAsFarAsTheLineNeeds() {
        let base = CompactWingMotion.liveWidth
        XCTAssertEqual(IslandAnswerDrop.shoulderWidth(for: "Yes.", notchWidth: 185, base: base), base,
                       "A short line fits under the resting shoulders")
        let medium = IslandAnswerDrop.shoulderWidth(for: "It’s 9:30 AM in San Francisco, 13 hours behind you.", notchWidth: 185, base: base)
        XCTAssertGreaterThan(medium, base); XCTAssertLessThan(medium, CompactWingMotion.maximumShoulderWidth)
        let long = IslandAnswerDrop.shoulderWidth(for: String(repeating: "A long answer ", count: 12), notchWidth: 185, base: base)
        XCTAssertEqual(long, CompactWingMotion.maximumShoulderWidth, "A longer line is cut, never wider than a cue may be")
        XCTAssertEqual(IslandAnswerDrop.shoulderWidth(for: "Yes.", notchWidth: 185, base: 120), 120, "A cue keeps its own width")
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
