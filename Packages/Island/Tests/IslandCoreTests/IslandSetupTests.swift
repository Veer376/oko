import XCTest
@testable import IslandCore

final class IslandSetupTests: XCTestCase {
    func testDownloadTuckCannotCloseUnderPointerAndProgressDoesNotResetDeadline() throws {
        for display in [IslandDisplayKind.physicalNotch, .notchless] {
            var state = reduce(state: .init(displayKind: display), input: .interaction(.setupChanged(.background))).state
            let deadline = try XCTUnwrap(state.setupToken)
            XCTAssertEqual(state.presentation, .details)
            let update = reduce(state: state, input: .interaction(.setupChanged(.background)))
            XCTAssertEqual(update.state.setupToken, deadline)
            XCTAssertTrue(update.effects.isEmpty)
            state = reduce(state: state, input: .interaction(.pointerEntered)).state
            state = reduce(state: state, input: .interaction(.setupTuckDeadlineReached(token: deadline))).state
            XCTAssertEqual(state.presentation, .details, "A scheduled tuck must not close under the pointer")
            state = reduce(state: state, input: .interaction(.pointerExited)).state
            let exit = try XCTUnwrap(state.exitToken)
            state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: exit))).state
            XCTAssertEqual(state.presentation, .compact)
            XCTAssertEqual(state.liveActivity?.kind, .voiceSetup)
            XCTAssertFalse(state.snapshot.playbackActive, "Preparing voice must never imply playback")
            let selected = reduce(state: state, input: .interaction(.compactSelected))
            XCTAssertEqual(selected.state.presentation, .details)
            XCTAssertFalse(selected.effects.contains(.hostAction(.openConversation)), "Setup cannot open normal interaction")
            state = reduce(state: state, input: .interaction(.pointerEntered)).state
            let dwell = try XCTUnwrap(state.dwellToken)
            state = reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: dwell))).state
            XCTAssertEqual(state.presentation, .details)
        }
    }

    func testInitialTuckWaitsItsDeadlineAndReadyOrErrorReopensWithoutStaleCollapse() throws {
        var state = reduce(state: .init(displayKind: .notchless), input: .interaction(.setupChanged(.background))).state
        let obsolete = try XCTUnwrap(state.setupToken)
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        state = reduce(state: state, input: .interaction(.pointerExited)).state
        state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: try XCTUnwrap(state.exitToken)))).state
        XCTAssertEqual(state.presentation, .details, "Leaving early must not skip the initial explanation")
        state = reduce(state: state, input: .interaction(.setupTuckDeadlineReached(token: obsolete))).state
        XCTAssertEqual(state.presentation, .compact)
        state = reduce(state: state, input: .interaction(.setupChanged(.required))).state
        XCTAssertEqual(state.presentation, .details)
        state = reduce(state: state, input: .interaction(.setupTuckDeadlineReached(token: obsolete))).state
        XCTAssertEqual(state.presentation, .details)
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        state = reduce(state: state, input: .interaction(.pointerExited)).state
        state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: try XCTUnwrap(state.exitToken)))).state
        XCTAssertEqual(state.presentation, .details, "A required setup action remains visible")
        state = reduce(state: state, input: .interaction(.setupChanged(.none))).state
        XCTAssertEqual(state.presentation, .hidden)
        XCTAssertNil(state.setupToken)
    }

    func testLeavingJustBeforeTuckHonorsTheExistingExitGrace() throws {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: .interaction(.setupChanged(.background))).state
        let tuck = try XCTUnwrap(state.setupToken)
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        state = reduce(state: state, input: .interaction(.pointerExited)).state
        let grace = try XCTUnwrap(state.exitToken)
        state = reduce(state: state, input: .interaction(.setupTuckDeadlineReached(token: tuck))).state
        XCTAssertEqual(state.presentation, .details)
        state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: grace))).state
        XCTAssertEqual(state.presentation, .compact)
    }

    func testLaunchGreetingUsesCustomDurationAndYieldsImmediatelyToSetupAndVoice() throws {
        var state = IslandViewState(displayKind: .physicalNotch)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "launch", revision: 1, phase: .idle)))).state
        let greeting = IslandNotification(
            id: "launch:launch-greeting",
            interactionID: "launch",
            title: "Hi! 👋",
            detail: "",
            severity: .progress,
            indicator: .wake,
            duration: .milliseconds(2800)
        )
        let greeted = reduce(state: state, input: .agent(.notificationReceived(greeting)))
        XCTAssertEqual(greeted.state.presentation, .attention)
        XCTAssertEqual(greeted.state.headerCue?.title, "Hi! 👋")
        XCTAssertEqual(greeted.state.headerCue?.indicator, .wake)
        let token = try XCTUnwrap(greeted.state.attentionToken)
        XCTAssertTrue(greeted.effects.contains(.attentionExpiry(token: token, after: .milliseconds(2800))))

        let requiredSetup = reduce(state: greeted.state, input: .interaction(.setupChanged(.required)))
        XCTAssertEqual(requiredSetup.state.presentation, .details)
        XCTAssertNil(requiredSetup.state.attention)
        XCTAssertNil(requiredSetup.state.attentionToken)
        XCTAssertNil(requiredSetup.state.headerCue)

        let backgroundSetup = reduce(state: greeted.state, input: .interaction(.setupChanged(.background)))
        XCTAssertEqual(backgroundSetup.state.presentation, .details)
        XCTAssertNil(backgroundSetup.state.attention)
        XCTAssertNil(backgroundSetup.state.attentionToken)

        let voicePressed = reduce(
            state: greeted.state,
            input: .agent(.snapshotChanged(.init(id: "voice-1", revision: 2, phase: .preparingMicrophone)))
        )
        XCTAssertNil(voicePressed.state.attention)
        XCTAssertNil(voicePressed.state.attentionToken)
        XCTAssertEqual(voicePressed.state.presentation, .compact)
    }
}
