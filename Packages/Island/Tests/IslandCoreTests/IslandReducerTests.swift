import XCTest
@testable import IslandCore

final class IslandReducerTests: XCTestCase {
    private func snapshot(_ revision: UInt64 = 1, id: String = "a", phase: AgentActivityPhase = .working, stop: Bool = true) -> IslandInput {
        .agent(.snapshotChanged(.init(id: id, revision: revision, phase: phase, title: phase.rawValue, canStop: stop)))
    }
    private func event(_ id: String, context: String = "a", severity: IslandNotificationSeverity = .progress) -> IslandInput {
        .agent(.notificationReceived(.init(id: id, interactionID: context, title: id, detail: "Detail", severity: severity)))
    }
    func testNewConversationRespectsHostNavigationGuardAndSettingsRemainsAvailable() {
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(revision: 1, phase: .working, canNavigate: false)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(.newConversation))).effects.isEmpty)
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(.settings))).effects, [.hostAction(.settings)])
        state.snapshot = .init(revision: 2, canNavigate: true)
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(.newConversation))).effects, [.hostAction(.newConversation)])
    }
    func testPreparationSuppressesProgressAndStreamReplayCannotReplaceNewerReadiness() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot(1, phase: .preparingMicrophone)).state
        state = reduce(state: state, input: event("background progress")).state
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .preparingMicrophone)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 2, phase: .listening, microphoneActive: true)))).state
        state = reduce(state: state, input: snapshot(1, phase: .preparingMicrophone)).state
        XCTAssertEqual(state.liveActivity?.kind, .listening)
    }

    func testIdleAndNotchlessCuePolicy() {
        XCTAssertEqual(IslandViewState(displayKind: .physicalNotch).presentation, .compact)
        let state = IslandViewState(displayKind: .notchless)
        XCTAssertEqual(state.presentation, .hidden)
        let active = reduce(state: state, input: snapshot()).state
        XCTAssertEqual(active.presentation, .compact, "Active work remains represented until its canonical phase ends")
        XCTAssertEqual(reduce(state: active, input: snapshot(2, phase: .idle, stop: false)).state.presentation, .hidden)
        let listening = reduce(state: active, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 2, phase: .listening, microphoneActive: true)))).state
        XCTAssertEqual(listening.presentation, .compact)
        let finalizing = reduce(state: listening, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 3, phase: .transcribing, microphoneActive: false)))).state
        XCTAssertEqual(finalizing.presentation, .compact, "Finalization bridges smoothly to working without collapsing the pill")
        XCTAssertEqual(finalizing.liveActivity?.kind, .working)
    }
    func testStaleSnapshotsAndWrongInteractionNotificationsAreRejected() {
        let state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot(10, id: "new")).state
        XCTAssertEqual(reduce(state: state, input: snapshot(9, id: "old")).state, state)
        XCTAssertEqual(reduce(state: state, input: event("old completion")).state, state)
    }
    func testNewInteractionClearsOldBurstsAndTimers() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("done", severity: .completion)).state
        let old = state.attentionToken!
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(
            id: "new", revision: 2, phase: .listening, microphoneActive: true)))).state
        XCTAssertNil(state.attention)
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        XCTAssertEqual(reduce(state: state, input: event("late old failure", severity: .failure)).state, state)
        XCTAssertEqual(reduce(state: state, input: .interaction(.attentionDeadlineReached(token: old))).state, state)
    }
    func testHoverReaderSurvivesCueExpiryAndClosesOnlyAfterExitGrace() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("done", severity: .completion)).state
        let expiry = state.attentionToken!
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        state = reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: state.dwellToken!))).state
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
        XCTAssertEqual(state.presentation, .details)
        XCTAssertNil(state.attention, "Cue expiry restores the normal expanded header even under the pointer")
        XCTAssertNil(state.headerCue)
        state = reduce(state: state, input: .interaction(.pointerExited)).state
        let oldExit = state.exitToken!
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        XCTAssertEqual(reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: oldExit))).state, state)
        state = reduce(state: state, input: .interaction(.pointerExited)).state
        state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: state.exitToken!))).state
        XCTAssertEqual(state.presentation, .compact); XCTAssertNil(state.attention)
    }
    func testStreamingDuringHoverDoesNotCollapseOrResetDwell() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        let token = state.dwellToken!
        for revision in 2...100 { state = reduce(state: state, input: snapshot(UInt64(revision))).state }
        XCTAssertEqual(state.dwellToken, token)
        state = reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: token))).state
        XCTAssertEqual(state.presentation, .details)
        state = reduce(state: state, input: snapshot(101)).state
        XCTAssertEqual(state.presentation, .details)
    }
    func testFailurePreemptsProgressAndQueueIsBounded() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("progress")).state
        state = reduce(state: state, input: event("failed", severity: .failure)).state
        XCTAssertEqual(state.attention?.id, "failed")
        for index in 0..<100 { state = reduce(state: state, input: event("done-\(index)", severity: .completion)).state }
        XCTAssertEqual(state.queuedNotifications.count, 8)
        let token = state.attentionToken
        state = reduce(state: state, input: event("failed", severity: .failure)).state
        XCTAssertEqual(state.attentionToken, token)
    }
    func testPointerTransitBeforeAttentionExpiryKeepsCurrentBurst() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("event")).state
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        state = reduce(state: state, input: .interaction(.pointerExited)).state
        state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: state.exitToken!))).state
        XCTAssertEqual(state.presentation, .attention)
    }
    func testActionsAreHostEffectsAndStopRequiresCapability() {
        let state = IslandViewState(displayKind: .physicalNotch)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(.stop))).effects.isEmpty)
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(.openConversation))).effects, [.hostAction(.openConversation)])
        let active = reduce(state: state, input: snapshot()).state
        XCTAssertEqual(reduce(state: active, input: .interaction(.actionSelected(.stop))).effects, [.hostAction(.stop)])
    }
    func testPermissionWaitingSurvivesBurstExpiryAndHoverNeverApproves() {
        let request = IslandInteractionRequest(id: "permission-a", title: "Downloads", detail: "Read files", count: 2)
        var state = reduce(state: .init(displayKind: .physicalNotch), input: .agent(.snapshotChanged(.init(
            id: "turn-a", revision: 1, phase: .awaitingInput, canStop: true, requestPrompt: request)))).state
        state = reduce(state: state, input: event("access", context: "turn-a")).state
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: state.attentionToken!))).state
        XCTAssertEqual(state.presentation, .compact)
        XCTAssertEqual(state.snapshot.requestPrompt, request)
        let entered = reduce(state: state, input: .interaction(.pointerEntered))
        XCTAssertFalse(entered.effects.contains { if case .hostAction = $0 { true } else { false } })
        let expanded = reduce(state: entered.state, input: .interaction(.hoverDwellDeadlineReached(token: entered.state.dwellToken!)))
        XCTAssertEqual(expanded.state.presentation, .details)
        XCTAssertTrue(expanded.effects.isEmpty)
    }
    func testPermissionDecisionsRequireCurrentRequestIdentity() {
        var state = IslandViewState(displayKind: .physicalNotch)
        let decision = IslandHostAction.permissionDecision(requestID: "permission-a", choice: .thisChat)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(decision))).effects.isEmpty)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(.permissionDetails))).effects.isEmpty)
        state.snapshot = .init(revision: 1, phase: .awaitingInput, requestPrompt: .init(id: "permission-a", title: "Downloads", detail: "Read"))
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(decision))).effects, [.hostAction(decision)])
        let stale = IslandHostAction.permissionDecision(requestID: "permission-old", choice: .always)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(stale))).effects.isEmpty)
        state.snapshot = .init(revision: 2, phase: .completed)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(decision))).effects.isEmpty)
    }
    func testQuestionsUseExistingBurstThenHoverForBothBlockingModes() {
        for blocking in [true, false] {
            for kind in [IslandDisplayKind.physicalNotch, .notchless] {
                let prompt = IslandInteractionRequest(id: "question", title: "Question", detail: "Where?", blocking: blocking)
                let phase: AgentActivityPhase = blocking ? .awaitingInput : .working
                var state = reduce(state: .init(displayKind: kind), input: .agent(.snapshotChanged(.init(
                    id: "turn-a", revision: 1, phase: phase, requestPrompt: prompt)))).state
                XCTAssertEqual(state.presentation, .compact, "A pending request has a persistent indicator, without expanding its form")
                state = reduce(state: state, input: event("question", context: "turn-a")).state
                XCTAssertEqual(state.presentation, .attention)
                XCTAssertEqual(state.snapshot.phase, phase)
                let expiry = state.attentionToken!
                state = reduce(state: state, input: .interaction(.pointerEntered)).state
                let expanded = reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: state.dwellToken!)))
                XCTAssertEqual(expanded.state.presentation, .details)
                XCTAssertTrue(expanded.effects.isEmpty, "Hover cannot answer or approve")
                state = reduce(state: expanded.state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
                XCTAssertEqual(state.presentation, .details)
                XCTAssertNil(state.attention)
                XCTAssertEqual(state.snapshot.requestPrompt, prompt, "Burst expiry cannot dismiss the pending question")
                state = reduce(state: state, input: .interaction(.pointerExited)).state
                state = reduce(state: state, input: .interaction(.hoverGraceDeadlineReached(token: state.exitToken!))).state
                XCTAssertEqual(state.presentation, .compact)
                XCTAssertEqual(state.snapshot.requestPrompt, prompt)
            }
        }
    }
    func testUntrustedDisplayValuesAreBounded() {
        let snapshot = IslandActivitySnapshot(title: String(repeating: "x", count: 1000), responsePreview: String(repeating: "y", count: 1000), inputLevel: .nan, queuedCount: -5)
        XCTAssertEqual(snapshot.title.count, 100); XCTAssertEqual(snapshot.responsePreview.count, 240)
        XCTAssertEqual(snapshot.inputLevel, 0); XCTAssertEqual(snapshot.queuedCount, 0)
    }

    func testTransientHeaderAndLiveAudioHaveIndependentLifetimes() {
        var state = IslandViewState(displayKind: .physicalNotch)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 1, phase: .listening, microphoneActive: true,
            playbackActive: true, elapsed: 68)))).state
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        XCTAssertEqual(state.liveActivity?.title, "Listening")
        state = reduce(state: state, input: event("problem", severity: .failure)).state
        let token = state.attentionToken!
        XCTAssertEqual(state.headerCue?.indicator, .symbol("exclamationmark.circle.fill"))
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 2, phase: .speaking, playbackActive: true)))).state
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: token))).state
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .speaking, "Expiry restores current playback, not the pre-cue microphone state")
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 3, phase: .working, playbackActive: false)))).state
        XCTAssertNil(state.headerCue)
    }

    func testNoPhaseCreatesATransientBurstWithoutAnEvent() {
        for phase in AgentActivityPhase.allCases {
            var state = IslandViewState(displayKind: .physicalNotch)
            state.snapshot = .init(phase: phase, microphoneActive: false,
                                   diagnosticCaptureActive: true, playbackActive: false)
            XCTAssertNil(state.headerCue, "\(phase) cannot create a transient notification")
        }
    }

    func testNotchlessCueExpiryInvalidatesUnfinishedHoverDwell() {
        var state = reduce(state: .init(displayKind: .notchless), input: snapshot(phase: .completed, stop: false)).state
        state = reduce(state: state, input: event("brief")).state
        let expiry = state.attentionToken!
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        let dwell = state.dwellToken!
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
        XCTAssertEqual(state.presentation, .hidden)
        XCTAssertFalse(state.hovered)
        XCTAssertNil(state.dwellToken)
        XCTAssertEqual(reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: dwell))).state, state)
    }

    func testExpiredNotificationsCannotReplayWithinTheSameInteraction() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("once", severity: .failure)).state
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: state.attentionToken!))).state
        let repeated = reduce(state: state, input: event("once", severity: .failure))
        XCTAssertEqual(repeated.state, state)
        XCTAssertTrue(repeated.effects.isEmpty)
        state = reduce(state: state, input: snapshot(2, id: "b")).state
        let next = reduce(state: state, input: event("once", context: "b", severity: .failure))
        XCTAssertEqual(next.state.attention?.id, "once", "Deduplication belongs to the interaction, not the process lifetime")
    }

    func testProgressCoalescesWithoutExtendingCurrentDeadlineOrFollowingFailure() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("first")).state
        let firstToken = state.attentionToken!
        for index in 0..<200 { state = reduce(state: state, input: event("tool-\(index)")).state }
        XCTAssertEqual(state.attentionToken, firstToken)
        XCTAssertEqual(state.queuedNotifications.map(\.id), ["tool-199"])
        XCTAssertEqual(state.seenNotificationIDs.count, 128)
        XCTAssertEqual(reduce(state: state, input: event("first")).state, state,
                       "The currently displayed ID remains protected after bounded history evicts it")
        state = reduce(state: state, input: event("failure", severity: .failure)).state
        state = reduce(state: state, input: event("late tool")).state
        XCTAssertEqual(state.attention?.id, "failure")
        XCTAssertTrue(state.queuedNotifications.isEmpty)
    }

    func testCommandsRemainAvailableWhileCueOwnsHeader() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("notice")).state
        for action in [IslandHostAction.settings, .newConversation] {
            XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(action))).effects, [.hostAction(action)])
        }
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(.stop))).effects, [.hostAction(.stop)])
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: state.attentionToken!))).state
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(.settings))).effects, [.hostAction(.settings)])
    }

    func testDraftCopyRequiresAShownMessageThatCarriesADraft() {
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(id: "a", revision: 1, phase: .completed, messages: [
            .init(id: "plain", kind: .assistant, text: "An answer"),
            .init(id: "drafted", kind: .assistant, text: "Here's a draft.", draft: .init(text: "Hi Priya,", status: "Inserted in Mail"))
        ])
        let copy = IslandHostAction.copyDraft(messageID: "drafted")
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(copy))).effects, [.hostAction(copy)])
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(.copyDraft(messageID: "plain")))).effects.isEmpty)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(.copyDraft(messageID: "gone")))).effects.isEmpty)
    }

    func testResponseActionsRequireTheDisplayedMessageAndCannotInterruptNewCapture() {
        let response = IslandResponse(id: "answer-a", requestID: "request-a", request: "Original question", text: "Original answer")
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(id: "b", revision: 1, phase: .failed, request: "New question", response: response)
        let copy = IslandHostAction.copyResponse(messageID: "answer-a")
        let speak = IslandHostAction.speakResponse(messageID: "answer-a")
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(copy))).effects, [.hostAction(copy)])
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(speak))).effects, [.hostAction(speak)])
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(.copyResponse(messageID: "stale")))).effects.isEmpty)
        state.snapshot = .init(id: "c", revision: 2, phase: .listening, microphoneActive: true, response: response)
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(copy))).effects, [.hostAction(copy)])
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(speak))).effects.isEmpty)
        state.snapshot = .init(id: "b", revision: 3, phase: .speaking, response: response)
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(speak))).effects.isEmpty)
        state.snapshot = .init(id: "b", revision: 4, phase: .interrupted,
                               response: .init(id: "answer-a", requestID: "request-a", request: "Original question", text: "Partial", canSpeak: false))
        XCTAssertEqual(reduce(state: state, input: .interaction(.actionSelected(copy))).effects, [.hostAction(copy)])
        XCTAssertTrue(reduce(state: state, input: .interaction(.actionSelected(speak))).effects.isEmpty)
    }

    func testFullRequestAndAnswerProvenanceSurviveProjection() {
        let request = String(repeating: "recognized words ", count: 100)
        let answer = IslandResponse(id: "message", requestID: "original", request: request, text: "Answer")
        let snapshot = IslandActivitySnapshot(id: "new", phase: .failed, request: "New request", response: answer)
        XCTAssertEqual(snapshot.requestID, "new")
        XCTAssertEqual(snapshot.response?.requestID, "original")
        XCTAssertEqual(snapshot.response?.request, request)
        XCTAssertEqual(IslandActivitySnapshot(request: request).request, request)
        let legacy = IslandActivitySnapshot(id: "legacy", responseText: "Legacy answer", request: "Question")
        XCTAssertEqual(legacy.response, .init(id: "legacy:response", requestID: "legacy", request: "Question", text: "Legacy answer"))
    }

    func testNewCaptureClearsAndRejectsProgressAnnouncementsFromOverlappingWork() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("tool")).state
        let old = state.attentionToken!
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 2, phase: .listening, microphoneActive: true)))).state
        XCTAssertNil(state.attention)
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        XCTAssertEqual(reduce(state: state, input: .interaction(.attentionDeadlineReached(token: old))).state, state)
        state = reduce(state: state, input: event("late tool")).state
        XCTAssertNil(state.attention)
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .listening)
    }

    func testNotchlessProgressThenCaptureThenFinalizationCannotLeaveBlankAttentionSurface() {
        var state = reduce(state: .init(displayKind: .notchless), input: snapshot()).state
        state = reduce(state: state, input: event("tool")).state
        XCTAssertEqual(state.presentation, .attention)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 2, phase: .listening, microphoneActive: true)))).state
        XCTAssertNil(state.attention)
        XCTAssertEqual(state.presentation, .compact)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(
            id: "a", revision: 3, phase: .transcribing, microphoneActive: false)))).state
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.presentation, .compact)
        XCTAssertEqual(state.liveActivity?.kind, .working)

        // Normalize any transient attention presentation whose event has been
        // invalidated without changing an already expanded reader.
        state.presentation = .attention
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 4)))).state
        XCTAssertEqual(state.presentation, .hidden)
        state.presentation = .details
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 5)))).state
        XCTAssertEqual(state.presentation, .details)
    }
    func testFiveMinuteWorkAndToolChangesRemainLiveWithoutNotificationTimers() {
        var state = IslandViewState(displayKind: .notchless)
        for revision in 1...300 {
            let tool = IslandWorkActivity(id: "tool-\(revision)", title: "Action \(revision)", symbol: "terminal")
            let transition = reduce(state: state, input: .agent(.snapshotChanged(.init(
                id: "run", revision: UInt64(revision), phase: .working, work: [tool], elapsed: Double(revision)))))
            state = transition.state
            XCTAssertEqual(state.presentation, .compact)
            XCTAssertEqual(state.liveActivity?.id, tool.id)
            XCTAssertEqual(state.liveActivity?.kind, .tool)
            XCTAssertNil(state.headerCue)
            XCTAssertNil(state.attentionToken)
            XCTAssertTrue(transition.effects.isEmpty, "Tool changes do not create burst or expiry effects")
        }
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "run", revision: 301, phase: .working)))).state
        XCTAssertEqual(state.liveActivity?.kind, .working, "A gap between tools remains truthful working activity")
        for phase in [AgentActivityPhase.completed, .failed, .interrupted, .idle] {
            var terminal = state
            terminal.snapshot = .init(id: "run", revision: 302, phase: phase,
                work: [.init(id: "stale", title: "Old command", symbol: "terminal")], playbackActive: false)
            XCTAssertNil(terminal.liveActivity, "\(phase) must not retain a stale tool")
            XCTAssertEqual(terminal.defaultPresentation, .hidden)
        }
    }

    func testBurstRestoresLatestToolAfterExpiryWithoutRestartingItsDeadline() {
        var state = reduce(state: .init(displayKind: .notchless), input: snapshot()).state
        state = reduce(state: state, input: event("notice", severity: .completion)).state
        let expiry = state.attentionToken!
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 2, phase: .working,
            work: [.init(id: "search", title: "Searching the web", symbol: "magnifyingglass")])))).state
        XCTAssertEqual(state.attentionToken, expiry)
        XCTAssertEqual(state.headerCue?.id, "notice")
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.id, "search")
        XCTAssertEqual(state.liveActivity?.symbol, "magnifyingglass")
        XCTAssertEqual(state.presentation, .compact)
    }

    func testPendingAttentionPersistsUntilCanonicalRequestClears() {
        let request = IslandInteractionRequest(id: "access", title: "Allow access to Safari?", detail: "Read page")
        var state = reduce(state: .init(displayKind: .notchless), input: .agent(.snapshotChanged(.init(
            id: "a", revision: 1, phase: .working, work: [.init(id: "command", title: "Run command", symbol: "terminal")],
            requestPrompt: request)))).state
        XCTAssertEqual(state.liveActivity?.kind, .attention)
        XCTAssertEqual(state.liveActivity?.symbol, "terminal")
        XCTAssertTrue(state.liveActivity!.requiresAttention)
        state = reduce(state: state, input: .agent(.notificationReceived(.init(id: "access-arrived", interactionID: "a",
            title: request.title, detail: request.detail, severity: .progress, requiresAttention: true)))).state
        XCTAssertTrue(state.headerCue!.requiresAttention)
        let expiry = state.attentionToken!
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .attention)
        XCTAssertEqual(state.presentation, .compact)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 2, phase: .working)))).state
        XCTAssertEqual(state.liveActivity?.kind, .working)
        XCTAssertFalse(state.liveActivity!.requiresAttention)
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 3, phase: .completed)))).state
        XCTAssertNil(state.liveActivity)
        XCTAssertEqual(state.presentation, .hidden)
    }

    func testLivePriorityUsesActualCaptureThenRequestThenPlaybackThenTool() {
        let request = IslandInteractionRequest(id: "input", title: "Input needed", detail: "Choose")
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = .init(phase: .working, microphoneActive: true,
            work: [.init(id: "tool", title: "Tool")], requestPrompt: request, playbackActive: true)
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        state.snapshot = .init(phase: .working, microphoneActive: false,
            work: [.init(id: "tool", title: "Tool")], requestPrompt: request, playbackActive: true)
        XCTAssertEqual(state.liveActivity?.kind, .attention)
        state.snapshot = .init(phase: .working, work: [.init(id: "tool", title: "Tool")], playbackActive: true)
        XCTAssertEqual(state.liveActivity?.kind, .speaking)
        state.snapshot = .init(phase: .working, work: [.init(id: "tool", title: "Tool")], playbackActive: false)
        XCTAssertEqual(state.liveActivity?.kind, .tool)
        state.snapshot = .init(phase: .stopping, requestPrompt: request, playbackActive: true)
        XCTAssertEqual(state.liveActivity?.kind, .stopping, "An explicit stop replaces an unresolved prompt while its owner cleans up")
        state.snapshot = .init(phase: .stopping, microphoneActive: true, requestPrompt: request)
        XCTAssertEqual(state.liveActivity?.kind, .listening, "Actual capture remains visible until hardware stops")
    }

    func testMeaningfulInputBurstSurvivesCaptureProgressSuppression() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: .agent(.notificationReceived(.init(id: "request", interactionID: "a",
            title: "Access requested", detail: "Safari", severity: .progress, requiresAttention: true)))).state
        let expiry = state.attentionToken!
        state = reduce(state: state, input: .agent(.snapshotChanged(.init(id: "a", revision: 2,
            phase: .listening, microphoneActive: true)))).state
        XCTAssertEqual(state.headerCue?.id, "request")
        XCTAssertEqual(state.attentionToken, expiry)
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
        XCTAssertNil(state.headerCue)
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        state = reduce(state: state, input: .agent(.notificationReceived(.init(id: "new-request", interactionID: "a",
            title: "Input needed", detail: "", severity: .progress, requiresAttention: true)))).state
        XCTAssertEqual(state.headerCue?.id, "new-request")
    }

}
