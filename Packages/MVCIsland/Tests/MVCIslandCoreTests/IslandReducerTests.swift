import XCTest
@testable import MVCIslandCore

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
    func testIdleAndNotchlessActivityPolicy() {
        XCTAssertEqual(IslandViewState(displayKind: .physicalNotch).presentation, .compact)
        let state = IslandViewState(displayKind: .notchless)
        XCTAssertEqual(state.presentation, .hidden)
        let active = reduce(state: state, input: snapshot()).state
        XCTAssertEqual(active.presentation, .compact)
        XCTAssertEqual(reduce(state: active, input: snapshot(2, phase: .idle, stop: false)).state.presentation, .hidden)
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
        state = reduce(state: state, input: snapshot(2, id: "new")).state
        XCTAssertNil(state.attention)
        XCTAssertEqual(reduce(state: state, input: .interaction(.attentionDeadlineReached(token: old))).state, state)
    }
    func testHoverHoldsExpiredAttentionAndCollapsesOnlyAfterExitGrace() {
        var state = reduce(state: .init(displayKind: .physicalNotch), input: snapshot()).state
        state = reduce(state: state, input: event("done", severity: .completion)).state
        let expiry = state.attentionToken!
        state = reduce(state: state, input: .interaction(.pointerEntered)).state
        state = reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: state.dwellToken!))).state
        state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
        XCTAssertEqual(state.presentation, .details)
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
        var state = reduce(state: .init(displayKind: .notchless), input: .agent(.snapshotChanged(.init(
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
                XCTAssertEqual(state.presentation, .compact, "Arrival never expands the form")
                state = reduce(state: state, input: event("question", context: "turn-a")).state
                XCTAssertEqual(state.presentation, .attention)
                XCTAssertEqual(state.snapshot.phase, phase)
                let expiry = state.attentionToken!
                state = reduce(state: state, input: .interaction(.attentionDeadlineReached(token: expiry))).state
                XCTAssertEqual(state.presentation, .compact)
                XCTAssertEqual(state.snapshot.requestPrompt, prompt, "Burst expiry cannot dismiss the pending question")
                state = reduce(state: state, input: .interaction(.pointerEntered)).state
                let expanded = reduce(state: state, input: .interaction(.hoverDwellDeadlineReached(token: state.dwellToken!)))
                XCTAssertEqual(expanded.state.presentation, .details)
                XCTAssertTrue(expanded.effects.isEmpty, "Hover cannot answer or approve")
                state = reduce(state: expanded.state, input: .interaction(.pointerExited)).state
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
}
