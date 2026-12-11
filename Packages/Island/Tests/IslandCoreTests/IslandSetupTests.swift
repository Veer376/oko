import XCTest
@testable import IslandCore

private let voice = IslandSetupMode.waiting(.init(id: "voice-setup", title: "Preparing voice", symbol: "speaker.wave.2", kind: .voiceSetup))
private let signIn = IslandSetupMode.waiting(.init(id: "setup:think", title: "Finish signing in", symbol: "wait.cursor", kind: .waitingForUser))
private let screen = IslandSetupMode.waiting(.init(id: "setup:see", title: "Turn on Screen Recording", symbol: "wait.cursor", kind: .waitingForUser))

final class IslandSetupTests: XCTestCase {
    func testDownloadTuckCannotCloseUnderPointerAndProgressDoesNotResetDeadline() throws {
        for display in [IslandDisplayKind.physicalNotch, .notchless] {
            var state = reduce(state: .init(displayKind: display), input: .interaction(.setupChanged(voice))).state
            let deadline = try XCTUnwrap(state.setupToken)
            XCTAssertEqual(state.presentation, .details)
            let update = reduce(state: state, input: .interaction(.setupChanged(voice)))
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
        var state = reduce(state: .init(displayKind: .notchless), input: .interaction(.setupChanged(voice))).state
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
        var state = reduce(state: .init(displayKind: .physicalNotch), input: .interaction(.setupChanged(voice))).state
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

        let waitingSetup = reduce(state: greeted.state, input: .interaction(.setupChanged(voice)))
        XCTAssertEqual(waitingSetup.state.presentation, .details)
        XCTAssertNil(waitingSetup.state.attention)
        XCTAssertNil(waitingSetup.state.attentionToken)

        let voicePressed = reduce(
            state: greeted.state,
            input: .agent(.snapshotChanged(.init(id: "voice-1", revision: 2, phase: .preparingMicrophone)))
        )
        XCTAssertNil(voicePressed.state.attention)
        XCTAssertNil(voicePressed.state.attentionToken)
        XCTAssertEqual(voicePressed.state.presentation, .compact)
    }

    func testHandOffWaitsLikeTheDownloadAndShowsWhatItWaitsFor() throws {
        let started = reduce(state: .init(displayKind: .physicalNotch), input: .interaction(.setupChanged(signIn)))
        var state = started.state
        let tuck = try XCTUnwrap(state.setupToken)
        XCTAssertEqual(state.presentation, .details, "The card explains the hand-off first")
        XCTAssertEqual(started.effects, [.setupTuck(token: tuck, after: IslandTiming().setupTuck)])
        state = reduce(state: state, input: .interaction(.setupTuckDeadlineReached(token: tuck))).state
        XCTAssertEqual(state.presentation, .compact)
        XCTAssertEqual(state.liveActivity?.kind, .waitingForUser)
        XCTAssertEqual(state.liveActivity?.title, "Finish signing in")
        let selected = reduce(state: state, input: .interaction(.compactSelected))
        XCTAssertEqual(selected.state.presentation, .details)
        XCTAssertFalse(selected.effects.contains(.hostAction(.openConversation)))
        // A press without the pointer (VoiceOver, Switch Control) has nothing to leave.
        XCTAssertTrue(selected.state.pinnedByShortcut)
        XCTAssertNil(selected.state.exitToken)
        var pressed = reduce(state: selected.state, input: .interaction(.setupTuckDeadlineReached(token: tuck))).state
        XCTAssertEqual(pressed.presentation, .details, "It stays open until it is put away")
        pressed = reduce(state: pressed, input: .interaction(.collapseDetails)).state
        XCTAssertEqual(pressed.presentation, .compact)
        XCTAssertFalse(pressed.pinnedByShortcut)
        XCTAssertTrue(reduce(state: selected.state, input: .interaction(.setupChanged(screen))).state.pinnedByShortcut,
                      "Another wait moves nothing")
        var arrived = reduce(state: selected.state, input: .interaction(.pointerEntered)).state
        XCTAssertFalse(arrived.pinnedByShortcut, "Once the pointer arrives, leaving folds it")
        arrived = reduce(state: arrived, input: .interaction(.pointerExited)).state
        XCTAssertNotNil(arrived.exitToken)
        var asked = reduce(state: selected.state, input: .interaction(.setupChanged(.required))).state
        XCTAssertFalse(asked.pinnedByShortcut)
        asked = reduce(state: asked, input: .interaction(.setupChanged(screen))).state
        XCTAssertNotNil(asked.setupToken, "The next wait explains itself and folds as usual")
        state = reduce(state: state, input: .interaction(.setupChanged(.required))).state
        XCTAssertEqual(state.presentation, .details, "The wait is over: setup asks in its card")
        XCTAssertNil(state.setupToken)
        XCTAssertNil(state.liveActivity)
        state = reduce(state: state, input: .interaction(.collapseDetails)).state
        XCTAssertEqual(state.presentation, .details, "A required card stays through close keys")
    }

    func testAnotherWaitMovesNothing() throws {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: .interaction(.setupChanged(voice))).state
        let tuck = try XCTUnwrap(state.setupToken)
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        let swapped = reduce(state: state, input: .interaction(.setupChanged(signIn)))
        XCTAssertTrue(swapped.effects.isEmpty)
        XCTAssertEqual(swapped.state.setupToken, tuck)
        XCTAssertEqual(swapped.state.presentation, .details)
        XCTAssertTrue(swapped.state.hovered)
        XCTAssertEqual(swapped.state.liveActivity?.kind, .waitingForUser)
        state = reduce(state: swapped.state, input: .interaction(.pointerExited)).state
        state = reduce(state: state, input: .interaction(.setupTuckDeadlineReached(token: tuck))).state
        state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: try XCTUnwrap(state.exitToken)))).state
        XCTAssertEqual(state.presentation, .compact)
        let folded = reduce(state: state, input: .interaction(.setupChanged(screen)))
        XCTAssertTrue(folded.effects.isEmpty)
        XCTAssertEqual(folded.state.presentation, .compact, "A folded wait stays folded")
        XCTAssertEqual(folded.state.liveActivity?.title, "Turn on Screen Recording")
    }

    func testHandOffUnderThePointerFoldsOnlyAfterItLeaves() throws {
        for display in [IslandDisplayKind.physicalNotch, .notchless] {
            var state = reduce(state: .init(displayKind: display), input: .interaction(.setupChanged(screen))).state
            let tuck = try XCTUnwrap(state.setupToken)
            state = reduce(state: state, input: .interaction(.pointerEntered)).state
            state = reduce(state: state, input: .interaction(.setupTuckDeadlineReached(token: tuck))).state
            XCTAssertEqual(state.presentation, .details, "The card the person just clicked stays under the pointer")
            state = reduce(state: state, input: .interaction(.pointerExited)).state
            state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: try XCTUnwrap(state.exitToken)))).state
            XCTAssertEqual(state.presentation, .compact)
            XCTAssertEqual(state.liveActivity?.kind, .waitingForUser)
        }
    }

    func testClosingUnderAStillPointerDoesNotReopen() throws {
        for close in [IslandInteraction.collapseDetails, .toggleDetails] {
            var state = reduce(state: .init(displayKind: .physicalNotch), input: .interaction(.pointerEntered)).state
            state = reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: try XCTUnwrap(state.dwellToken)))).state
            XCTAssertEqual(state.presentation, .details)
            state = reduce(state: state, input: .interaction(close)).state
            XCTAssertEqual(state.presentation, .compact)
            XCTAssertTrue(state.hovered, "The pointer has not left")
            // The controller checks the pointer again after closing; it is still there.
            let recheck = reduce(state: state, input: .interaction(.pointerEntered))
            XCTAssertTrue(recheck.effects.isEmpty, "A resting pointer is not a new arrival")
            XCTAssertNil(recheck.state.dwellToken)
            state = reduce(state: state, input: .interaction(.pointerExited)).state
            state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: try XCTUnwrap(state.exitToken)))).state
            let arrival = reduce(state: state, input: .interaction(.pointerEntered))
            XCTAssertNotNil(arrival.state.dwellToken, "Leaving and coming back opens it again")
        }
    }

    func testClosingToHiddenReleasesHover() {
        var state = reduce(state: .init(displayKind: .notchless), input: .interaction(.expandDetails)).state
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        XCTAssertTrue(state.hovered)
        state = reduce(state: state, input: .interaction(.collapseDetails)).state
        XCTAssertEqual(state.presentation, .hidden)
        XCTAssertFalse(state.hovered, "A hidden surface has nothing under the pointer")
    }

    // MARK: Putting a question away

    private func asking(_ display: IslandDisplayKind = .physicalNotch) -> IslandViewState {
        reduce(state: .init(displayKind: display), input: .interaction(.setupChanged(.required))).state
    }
    private func send(_ state: IslandViewState, _ inputs: IslandInteraction...) -> IslandViewState {
        inputs.reduce(state) { reduce(state: $0, input: .interaction($1)).state }
    }
    private func leave(_ state: IslandViewState) throws -> IslandViewState {
        let left = send(state, .pointerExited)
        return send(left, .hoverGraceDeadlineReached(token: try XCTUnwrap(left.exitToken)))
    }
    private func peek(_ state: IslandViewState) throws -> IslandViewState {
        let arrived = send(state, .pointerEntered)
        return send(arrived, .hoverDwellDeadlineReached(token: try XCTUnwrap(arrived.dwellToken)))
    }

    func testTheCrossFoldsAQuestionAtOnceAndAClickBringsItBack() throws {
        for display in [IslandDisplayKind.physicalNotch, .notchless] {
            let putAway = reduce(state: asking(display), input: .interaction(.setupPutAway))
            var state = putAway.state
            XCTAssertTrue(putAway.effects.isEmpty, "It folds now, without a timer")
            XCTAssertEqual(state.presentation, .compact, "A Mac without a notch keeps the capsule: nothing else opens setup")
            XCTAssertTrue(state.setupPutAway)
            XCTAssertEqual(state.liveActivity, .finishSetup)
            state = try peek(state)
            XCTAssertEqual(state.presentation, .details)
            state = try leave(state)
            XCTAssertEqual(state.presentation, .compact, "A peek folds again when the pointer leaves")
            let selected = reduce(state: try peek(state), input: .interaction(.compactSelected))
            XCTAssertFalse(selected.state.setupPutAway, "A click makes the question the person's again")
            XCTAssertFalse(selected.effects.contains(.hostAction(.openConversation)), "Setup cannot open normal interaction")
            XCTAssertEqual(try leave(selected.state).presentation, .details, "Brought back, the question stays")
        }
    }

    func testCollapseAndToggleLeaveAQuestionOpen() {
        // The host collapses the island on every setup change, so collapsing cannot mean put away.
        let state = send(asking(), .collapseDetails, .toggleDetails)
        XCTAssertEqual(state.presentation, .details)
        XCTAssertFalse(state.setupPutAway)
    }

    func testTheCrossUnderARestingPointerWaitsForTheNextArrival() throws {
        var state = send(asking(), .pointerEntered, .setupPutAway)
        XCTAssertEqual(state.presentation, .compact)
        XCTAssertTrue(state.hovered, "The pointer has not left")
        XCTAssertTrue(reduce(state: state, input: .interaction(.pointerEntered)).effects.isEmpty, "A resting pointer is not a new arrival")
        state = try peek(try leave(state))
        XCTAssertEqual(state.presentation, .details)
    }

    func testAPressWithoutThePointerBringsAPutAwayQuestionBackForGood() throws {
        var state = send(asking(), .setupPutAway, .compactSelected)
        XCTAssertEqual(state.presentation, .details)
        XCTAssertFalse(state.setupPutAway)
        state = send(state, .pointerEntered)
        XCTAssertEqual(try leave(state).presentation, .details)
    }

    func testTheCrossOnAWaitFoldsNowAndTheEndOfTheWaitAsksOpen() throws {
        var state = send(asking(), .setupChanged(screen))
        let tuck = try XCTUnwrap(state.setupToken)
        state = send(state, .setupPutAway)
        XCTAssertEqual(state.presentation, .compact, "The explanation does not hold it open")
        XCTAssertNil(state.setupToken)
        XCTAssertFalse(state.setupPutAway, "A wait is not a question")
        XCTAssertEqual(state.liveActivity?.title, "Turn on Screen Recording")
        state = send(state, .setupTuckDeadlineReached(token: tuck))
        XCTAssertEqual(state.presentation, .compact)
        state = send(state, .setupChanged(.required))
        XCTAssertEqual(state.presentation, .details)
    }

    func testSetupMovingOnStartsItsNewQuestionOpen() throws {
        var state = send(asking(), .setupPutAway, .setupChanged(signIn))
        XCTAssertFalse(state.setupPutAway)
        state = send(state, .setupTuckDeadlineReached(token: try XCTUnwrap(state.setupToken)), .setupChanged(.required))
        XCTAssertEqual(state.presentation, .details, "Sign-in ended: the card asks again")
        state = send(state, .setupPutAway, .setupChanged(.none))
        XCTAssertFalse(state.setupPutAway)
        XCTAssertNil(state.liveActivity)
    }

    func testALiveTurnReadsThroughAPutAwayQuestion() {
        var state = send(asking(), .setupPutAway)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "t", revision: 1, phase: .listening, microphoneActive: true)))).state
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "t", revision: 2)))).state
        XCTAssertEqual(state.liveActivity, .finishSetup)
    }

    func testPuttingAwayChangesNothingOutsideSetupOrOnAClosedCard() {
        let chat = send(.init(displayKind: .physicalNotch), .expandDetails, .setupPutAway)
        XCTAssertEqual(chat.presentation, .details)
        XCTAssertFalse(chat.setupPutAway)
        let folded = send(asking(), .setupPutAway)
        XCTAssertEqual(send(folded, .setupPutAway), folded)
    }
}
