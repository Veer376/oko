import XCTest
@testable import IslandCore

final class IslandAnswerLineTests: XCTestCase {
    private func answer(_ revision: UInt64, _ phase: AgentActivityPhase, line: String = "It’s 9:30 AM.", id: String = "a",
                        request: IslandInteractionRequest? = nil) -> IslandInput {
        .agent(.snapshotChanged(.init(id: id, revision: revision, phase: phase, requestPrompt: request, answerLine: line)))
    }
    private func run(_ state: IslandViewState, _ input: IslandInput) -> IslandTransition { reduce(state: state, input: input) }
    private func expiries(_ transition: IslandTransition) -> [UInt64] {
        transition.effects.compactMap {
            guard case .answerLineExpiry(let token, let after) = $0 else { return nil }
            XCTAssertEqual(after, .seconds(4))
            return token
        }
    }

    func testLeadIsTheFirstLineOnceItCanNoLongerChange() {
        XCTAssertEqual(IslandAnswerLine.lead(from: "It’s 9:30 AM in San Francisco.", complete: true), "It’s 9:30 AM in San Francisco.")
        XCTAssertEqual(IslandAnswerLine.lead(from: "It’s 9:30 AM in San", complete: false), "", "A line still being written is not shown")
        XCTAssertEqual(IslandAnswerLine.lead(from: "Three options.\n\nThe first is", complete: false), "Three options.")
        XCTAssertEqual(IslandAnswerLine.lead(from: "\n\n  Done.\nMore", complete: false), "Done.")
        XCTAssertEqual(IslandAnswerLine.lead(from: "  \n ", complete: true), "")
    }

    func testLeadIsPlainText() {
        XCTAssertEqual(IslandAnswerLine.lead(from: "**Done.** Opened `Chrome` and *one* tab", complete: true), "Done. Opened Chrome and one tab")
        XCTAssertEqual(IslandAnswerLine.lead(from: "## Summary\nBody", complete: true), "Summary")
        XCTAssertEqual(IslandAnswerLine.lead(from: "- First item\n- Second", complete: true), "First item")
        XCTAssertEqual(IslandAnswerLine.lead(from: "1. Open Settings\n2. Next", complete: true), "Open Settings")
        XCTAssertEqual(IslandAnswerLine.lead(from: "See [the docs](https://example.com/a) first", complete: true), "See the docs first")
        XCTAssertEqual(IslandAnswerLine.lead(from: "2 * 3 * 4 = 24", complete: true), "2 * 3 * 4 = 24", "Arithmetic is not emphasis")
        XCTAssertEqual(IslandAnswerLine.lead(from: "```swift\nlet a = 1\n```", complete: true), "", "A fence is not a sentence")
        XCTAssertEqual(IslandAnswerLine.lead(from: "| a | b |\n| - | - |", complete: true), "")
        let long = IslandAnswerLine.lead(from: String(repeating: "word ", count: 80), complete: true)
        XCTAssertEqual(long.count, IslandAnswerLine.maximumLength)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func testLineLastsThroughTheResponseAndSpeechThenLingersOnce() {
        var state = IslandViewState(displayKind: .physicalNotch)
        var step = run(state, answer(1, .working, line: "")); state = step.state
        XCTAssertNil(state.answerLine)
        step = run(state, answer(2, .working)); state = step.state
        XCTAssertEqual(state.compactAnswerLine, "It’s 9:30 AM.")
        XCTAssertTrue(expiries(step).isEmpty, "The response is still arriving")
        step = run(state, answer(3, .speaking)); state = step.state
        XCTAssertEqual(state.answerLine, "It’s 9:30 AM.")
        XCTAssertTrue(expiries(step).isEmpty, "Speech holds the line")
        step = run(state, answer(4, .completed)); state = step.state
        let token = expiries(step)
        XCTAssertEqual(token.count, 1)
        XCTAssertEqual(state.answerLineToken, token.first)
        step = run(state, answer(5, .completed)); state = step.state
        XCTAssertTrue(expiries(step).isEmpty, "A repaint cannot restart the linger")
        XCTAssertEqual(state.answerLineToken, token.first)
        state = run(state, .interaction(.answerLineDeadlineReached(token: 999))).state
        XCTAssertNotNil(state.answerLine, "A stale deadline is ignored")
        state = run(state, .interaction(.answerLineDeadlineReached(token: token[0]))).state
        XCTAssertNil(state.answerLine); XCTAssertNil(state.answerLineToken)
        state = run(state, answer(6, .completed)).state
        XCTAssertNil(state.answerLine, "A spent line does not return")
        state = run(state, answer(7, .speaking)).state
        XCTAssertNil(state.answerLine, "Replaying the answer aloud does not bring it back")
    }

    func testHistoryAndReplayDoNotInventALine() {
        var state = IslandViewState(displayKind: .physicalNotch)
        state = run(state, answer(1, .completed)).state
        XCTAssertNil(state.answerLine, "An answer already finished at launch is history")
        state = run(state, answer(2, .speaking)).state
        XCTAssertNil(state.answerLine, "Only an interaction seen at work may show a line")
    }

    func testRecordingRequestStopAndFailureTakeTheShellBack() {
        var state = run(IslandViewState(displayKind: .physicalNotch), answer(1, .working)).state
        XCTAssertNotNil(state.answerLine)
        let request = IslandInteractionRequest(id: "r", title: "Access", detail: "Files")
        state = run(state, answer(2, .working, request: request)).state
        XCTAssertNil(state.answerLine, "A request owns the notch while it waits")
        state = run(state, answer(3, .working)).state
        XCTAssertNotNil(state.answerLine, "The line returns when the request is resolved mid-response")
        let recording = run(state, .agent(.snapshotChanged(.init(id: "b", revision: 4, phase: .preparingMicrophone))))
        XCTAssertNil(recording.state.answerLine, "A new recording clears it at once")
        XCTAssertNil(recording.state.answerLineToken)
        for phase in [AgentActivityPhase.stopping, .interrupted, .failed] {
            XCTAssertNil(run(state, answer(4, phase)).state.answerLine, "\(phase)")
        }
        var interrupted = run(state, answer(4, .interrupted)).state
        interrupted = run(interrupted, answer(5, .completed)).state
        XCTAssertNil(interrupted.answerLine, "An interrupted answer is not shown afterwards")
    }

    func testAnswerReadInTheOpenPanelIsNotShownWhenThePanelCloses() {
        var state = run(IslandViewState(displayKind: .physicalNotch), answer(1, .working, line: "")).state
        state = run(state, answer(2, .completed, line: "")).state
        let closed = run(state, answer(3, .completed))
        XCTAssertNil(closed.state.answerLine)
        XCTAssertTrue(expiries(closed).isEmpty)
    }

    func testNotchlessDisplayStaysOutForTheLingerAndSetupOwnsItsShell() {
        var state = run(IslandViewState(displayKind: .notchless), answer(1, .working)).state
        let done = run(state, answer(2, .completed)); state = done.state
        XCTAssertEqual(state.presentation, .compact, "The line keeps the floating surface out")
        state = run(state, .interaction(.answerLineDeadlineReached(token: expiries(done)[0]))).state
        XCTAssertEqual(state.presentation, .hidden)

        var setup = run(IslandViewState(displayKind: .physicalNotch), answer(1, .working)).state
        setup = run(setup, .interaction(.setupChanged(.waiting(.init(id: "voice-setup", title: "Preparing voice", symbol: "speaker.wave.2", kind: .voiceSetup))))).state
        XCTAssertNotNil(setup.answerLine)
        XCTAssertNil(setup.compactAnswerLine, "Voice setup keeps its own shell line")
    }
}
