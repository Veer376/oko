import AppKit
import XCTest
import SwiftUI
import IslandCore
import IslandUI
@testable import Oko

func activityFixture(voice: VoiceDisplay, agent: AgentDisplay) -> IslandActivitySnapshot {
    IslandActivityProjection.snapshot(id: "fixture", revision: 1, voice: voice, voiceRelevant: true, agent: agent,
        speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: agent.answer)
}

private let preparingVoice = IslandLiveActivity(id: "voice-setup", title: "Preparing voice", symbol: "speaker.wave.2", kind: .voiceSetup)

@MainActor
final class IslandIntegrationTests: XCTestCase {
    func testSetupUsesOwnedHoverTimersAndRetiresThemOnStop() async throws {
        let source = IslandActivitySource()
        let controller = IslandController(eventSource: source,
            timing: .init(hoverDwell: .milliseconds(10), hoverExitGrace: .milliseconds(10), setupTuck: .milliseconds(30))) { _ in }
        controller.start(observeDesktop: false)
        defer { controller.stop() }
        controller.presentOnboarding(AnyView(Text("Setup")))
        controller.updateOnboarding(download: .init(phase: .downloading, fraction: 0.2, detail: "Downloading"), waiting: preparingVoice)
        let deadline = controller.state.setupToken
        controller.dispatch(.interaction(.pointerEntered))
        controller.updateOnboarding(download: .init(phase: .downloading, fraction: 0.4, detail: "Downloading"), waiting: preparingVoice)
        XCTAssertEqual(controller.state.setupToken, deadline)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(controller.state.setupToken)
        XCTAssertEqual(controller.state.presentation, .details)
        controller.dispatch(.interaction(.pointerExited))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.state.presentation, .compact)
        controller.dispatch(.interaction(.pointerEntered))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.state.presentation, .details)
        controller.updateOnboarding(download: .init(phase: .ready, fraction: 1, detail: "Ready"), waiting: nil)
        controller.dispatch(.interaction(.pointerExited))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.state.presentation, .details)
        controller.updateOnboarding(download: .init(phase: .downloading, fraction: 0.5, detail: "Downloading"), waiting: preparingVoice)
        XCTAssertGreaterThan(controller.pendingTimerCount, 0)
        controller.stop()
        XCTAssertEqual(controller.pendingTimerCount, 0)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(controller.state.setupMode, .none)
    }
    func testSetupHandOffFoldsIntoTheNotchAndReopensWhenTheWaitEnds() async throws {
        let controller = IslandController(eventSource: IslandActivitySource(),
            timing: .init(hoverDwell: .milliseconds(10), hoverExitGrace: .milliseconds(10), setupTuck: .milliseconds(30))) { _ in }
        controller.start(observeDesktop: false)
        defer { controller.stop() }
        controller.presentOnboarding(AnyView(Text("Setup")))
        XCTAssertEqual(controller.state.setupMode, .required)
        XCTAssertEqual(controller.state.presentation, .details)
        let signIn = IslandLiveActivity(id: "setup:think", title: "Finish signing in", symbol: "wait.cursor", kind: .waitingForUser)
        controller.updateOnboarding(download: nil, waiting: signIn)
        XCTAssertEqual(controller.state.presentation, .details, "The card explains the hand-off first")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.state.presentation, .compact)
        XCTAssertEqual(controller.state.liveActivity, signIn)
        controller.updateOnboarding(download: nil, waiting: nil)
        XCTAssertEqual(controller.state.setupMode, .required)
        XCTAssertEqual(controller.state.presentation, .details, "The wait is over: the card opens with its question")
    }
    func testTheSetupCrossFoldsTheCardAndTheHostBringsItBack() async throws {
        let controller = IslandController(eventSource: IslandActivitySource(),
            timing: .init(hoverDwell: .milliseconds(10), hoverExitGrace: .milliseconds(10), setupTuck: .milliseconds(30))) { _ in }
        controller.start(observeDesktop: false)
        defer { controller.stop() }
        controller.presentOnboarding(AnyView(Text("Setup")), later: { controller.putSetupAway() })
        controller.putSetupAway() // what the host's Later ends with
        XCTAssertEqual(controller.state.presentation, .compact)
        XCTAssertEqual(controller.state.liveActivity, .finishSetup)
        controller.openSetupCard() // ⌃Space, or a shortcut setup refuses
        XCTAssertEqual(controller.state.presentation, .details)
        XCTAssertFalse(controller.state.setupPutAway)
        controller.openSetupCard()
        XCTAssertEqual(controller.state.presentation, .details, "An open card stays as it is")
        controller.presentOnboarding(nil)
        XCTAssertEqual(controller.state.setupMode, .none)
        controller.putSetupAway()
        XCTAssertFalse(controller.state.setupPutAway, "Without setup there is nothing to put away")
    }
    func testNotchConversationRetainsAllMessagesAndVoiceInvocationIdentity() {
        let invocation = UUID()
        let rows: [AgentTimelineItem] = [
            .init(id: "u1", itemID: "u1", kind: .user, text: "First question"),
            .init(id: "a1", itemID: "a1", kind: .assistant, text: "First answer"),
            .init(id: "submission", itemID: "submission", kind: .user, text: "Follow-up", origin: .voice(invocation)),
            .init(id: "tool", itemID: "tool", kind: .tool, text: "Internal output"),
            .init(id: "a2", itemID: "a2", kind: .assistant, text: "Partial answer", status: "inProgress"),
            .init(id: "notice", itemID: "notice", kind: .notice, text: "Connection interrupted", status: "failed")]
        let messages = IslandConversationProjection.conversation(rows)
        let activityID = "activity:\(invocation.uuidString)"
        XCTAssertEqual(messages.map(\.id), ["u1", "a1", invocation.uuidString, activityID, "a2", "notice"])
        XCTAssertEqual(messages[1].text, "First answer")
        XCTAssertTrue(messages[1].canSpeak)
        XCTAssertEqual(messages[3].kind, .activity)
        XCTAssertEqual(messages[3].activity?.status, .completed)
        XCTAssertFalse(messages[4].canSpeak)
    }

    func testAFollowUpSettlesTheStepsBeforeItWhileTheTurnRuns() {
        let turn = AgentTurnInfo(id: "t1", status: "inProgress")
        func tool(_ id: String, _ title: String, _ status: String) -> AgentTimelineItem {
            .init(id: id, turnID: "t1", itemID: id, kind: .tool, title: "raw", text: "", status: status,
                  tool: .init(family: "commandExecution", presentation: .init(kind: .command, title: title)))
        }
        let user = AgentTimelineItem(id: "u1", turnID: "t1", itemID: "u1", kind: .user, text: "Send the installer")
        let followUp = AgentTimelineItem(id: "u2", turnID: "t1", itemID: "u2", kind: .user, text: "What's up?")
        let located = tool("tool1", "Locate the installer", "completed")
        // Every earlier step finished: the group is left behind, only the new one is live.
        let done = IslandConversationProjection.conversation(
            [user, located, tool("tool2", "Check Messages", "completed"), followUp, tool("tool3", "Read the chat", "inProgress")], turns: [turn])
        XCTAssertEqual(done.map(\.id), ["u1", "activity:u1", "u2", "activity:u2"])
        XCTAssertEqual(done[1].activity?.status, .completed)
        XCTAssertEqual(done[3].activity?.status, .working)
        // A step still running when the follow-up arrived keeps its group live until it ends.
        let running = IslandConversationProjection.conversation(
            [user, located, tool("tool2", "Check Messages", "inProgress"), followUp], turns: [turn])
        XCTAssertEqual(running[1].activity?.status, .working)
        // With no follow-up the group of a running turn stays live, as before.
        let plain = IslandConversationProjection.conversation([user, located], turns: [turn])
        XCTAssertEqual(plain[1].activity?.status, .working)
    }

    func testNotchActivityGroupsToolsSequentiallyAndCollapsesWhenAnswerStreams() {
        let turn = AgentTurnInfo(id: "t1", status: "inProgress")
        let user = AgentTimelineItem(id: "u1", turnID: "t1", itemID: "u1", kind: .user, text: "Run checks")
        // 1. Turn in progress with no tools yet -> live Thinking block
        let thinking = IslandConversationProjection.conversation([user], turns: [turn])
        XCTAssertEqual(thinking.map(\.id), ["u1", "activity:u1"])
        XCTAssertEqual(thinking[1].activity?.status, .working)
        XCTAssertEqual(thinking[1].activity?.items, [])

        // 2. First tool finishes while turn is still working -> stays in block without flickering away
        let cmd1 = AgentTimelineItem(id: "tool1", turnID: "t1", itemID: "tool1", kind: .tool,
            title: "raw command", text: "huge stdout output", status: "completed",
            tool: .init(family: "commandExecution", presentation: .init(kind: .command, title: "List project files")))
        let cmd2 = AgentTimelineItem(id: "tool2", turnID: "t1", itemID: "tool2", kind: .tool,
            title: "raw command 2", text: "", status: "inProgress",
            tool: .init(family: "commandExecution", presentation: .init(kind: .command, title: "Run unit tests")))
        let midTurn = IslandConversationProjection.conversation([user, cmd1, cmd2], turns: [turn])
        XCTAssertEqual(midTurn.map(\.id), ["u1", "activity:u1"])
        XCTAssertEqual(midTurn[1].activity?.status, .working)
        XCTAssertEqual(midTurn[1].activity?.items.map(\.title), ["List project files", "Run unit tests"])
        XCTAssertEqual(midTurn[1].activity?.items.map(\.status), ["completed", "inProgress"])

        // 3. Streaming answer begins -> same activity ID immediately transitions to .completed so it collapses smoothly
        let streamingAnswer = AgentTimelineItem(id: "a1", turnID: "t1", itemID: "a1", kind: .assistant, text: "All tests pass", status: "inProgress")
        let streaming = IslandConversationProjection.conversation([user, cmd1, cmd2, streamingAnswer], turns: [turn])
        XCTAssertEqual(streaming.map(\.id), ["u1", "activity:u1", "a1"])
        XCTAssertEqual(streaming[1].activity?.status, .completed)
        XCTAssertEqual(streaming[1].activity?.items.count, 2)

        // 4. Zero-tool turn once answer starts streaming -> hides empty Thinking block
        let zeroToolStreaming = IslandConversationProjection.conversation([user, streamingAnswer], turns: [turn])
        XCTAssertEqual(zeroToolStreaming.map(\.id), ["u1", "a1"])
    }
    func testOnlyMicrophonePreparationShowsCaptureLoaderAndSendingShowsWork() {
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = activityFixture(voice: .init(phase: .preparing), agent: .init())
        XCTAssertEqual(state.liveActivity?.kind, .preparingMicrophone)
        state.snapshot = activityFixture(voice: .init(phase: .preparing, microphoneActive: true), agent: .init())
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        state.snapshot = IslandActivityProjection.snapshot(id: "capture", revision: 3,
            voice: .init(phase: .ready), voiceRelevant: true, agent: .init(),
            speechPlaying: false, speechBusy: false, preparingSubmission: true, preview: "")
        XCTAssertEqual(state.liveActivity?.kind, .working)
    }

    func testLiveDictationIsNotARequestAndFinalizationHasNoOldForm() {
        let words = String(repeating: "A long spoken request. ", count: 40)
        let form = IslandInteractionRequest(id: "old-form", title: "Access requested", detail: "Files")
        for phase in [VoicePhase.listening, .finalizing] {
            let snapshot = IslandActivityProjection.snapshot(id: "recording", revision: 1,
                voice: .init(phase: phase, transcript: words, microphoneActive: phase == .listening), voiceRelevant: true,
                agent: .init(phase: .awaitingInput), speechPlaying: false, speechBusy: false,
                preparingSubmission: false, preview: "Old answer", requestPrompt: form,
                response: .init(id: "old-answer", requestID: "old-input", request: "Old prompt", text: "Old answer"))
            XCTAssertTrue(snapshot.request.isEmpty, "Live words belong to the editor, not the timeline")
            XCTAssertNil(snapshot.response); XCTAssertNil(snapshot.requestPrompt)
            var view = IslandViewState(displayKind: .physicalNotch); view.snapshot = snapshot
            XCTAssertNil(view.headerCue)
            XCTAssertEqual(view.liveActivity?.title, phase == .listening ? "Listening" : "Working")
            if phase == .finalizing { XCTAssertTrue(snapshot.title.isEmpty); XCTAssertTrue(VoiceDisplay(phase: phase).title.isEmpty) }
        }
    }
    func testFailedNewRequestRetainsPreviousAnswerWithOriginalPromptIdentity() {
        let oldUser = notchItem("old-user", turn: "old", kind: .user, text: "Same words")
        let oldAnswer = notchItem("old-answer", turn: "old", kind: .assistant, text: "Earlier answer")
        let newUser = notchItem("new-user", turn: "new", kind: .user, text: "Same words")
        let content = IslandConversationProjection(items: [newUser], turns: [], history: [oldUser, oldAnswer, newUser], currentRequestID: newUser.id)
        XCTAssertNil(content.response)
        XCTAssertEqual(content.requestID, newUser.id)
        XCTAssertEqual(content.previousResponse?.id, oldAnswer.id)
        XCTAssertEqual(content.previousResponse?.requestID, oldUser.id)
        let snapshot = IslandActivityProjection.snapshot(id: "new", revision: 1, voice: .init(), voiceRelevant: false,
            agent: .init(phase: .failed), speechPlaying: false, speechBusy: false, preparingSubmission: false,
            preview: "", request: content.request, requestID: content.requestID, response: content.previousResponse)
        XCTAssertEqual(snapshot.response?.id, oldAnswer.id)
        XCTAssertNotEqual(snapshot.response?.requestID, snapshot.requestID)
    }
    func testVoiceFailureBeforeSubmissionRetainsTheMostRecentActualExchange() {
        let user = notchItem("latest-user", turn: "latest", kind: .user, text: "Last request")
        let answer = notchItem("latest-answer", turn: "latest", kind: .assistant, text: "Last answer")
        // Voice focus has no accepted user row yet; no old agent input ID is
        // allowed to turn that answer into the new recording's own response.
        let content = IslandConversationProjection(items: [], turns: [], history: [user, answer])
        XCTAssertNil(content.response); XCTAssertEqual(content.previousResponse?.id, answer.id)
        let snapshot = IslandActivityProjection.snapshot(id: "new-voice", revision: 1,
            voice: .init(phase: .failed, transcript: "New spoken request", warning: "Input unavailable"), voiceRelevant: true,
            agent: .init(phase: .completed), speechPlaying: false, speechBusy: false, preparingSubmission: false,
            preview: "", response: content.previousResponse)
        XCTAssertTrue(snapshot.request.isEmpty)
        XCTAssertEqual(snapshot.response?.request, "Last request")
        XCTAssertEqual(snapshot.id, "new-voice")
    }
    func testSteeringDoesNotRelabelOldAnswerAndNewOutputKeepsInputIdentity() {
        let first = notchItem("first", turn: "turn", kind: .user, text: "Initial request")
        let old = notchItem("old", turn: "turn", kind: .assistant, text: "Before steering")
        let steer = notchItem("steer", turn: "turn", kind: .user, text: "New direction")
        let new = notchItem("new", turn: "turn", kind: .assistant, text: "After steering", status: "inProgress")
        let before = IslandConversationProjection(items: [first, old, steer], turns: [], history: [first, old, steer], currentRequestID: steer.id)
        XCTAssertNil(before.response); XCTAssertEqual(before.previousResponse?.requestID, first.id)
        let after = IslandConversationProjection(items: [first, old, steer, new], turns: [], history: [first, old, steer, new], currentRequestID: steer.id)
        XCTAssertEqual(after.response?.id, new.id); XCTAssertEqual(after.response?.requestID, steer.id)
        XCTAssertFalse(after.response?.canSpeak ?? true, "Partial output preserves existing completed-message speech policy")
    }
    func testComputerUseHasPointerIdentityWithoutMislabelingOtherTools() {
        for (family, symbol) in [("cua_repl · js", "cursorarrow"), ("companion_js", "cursorarrow"), ("files · read", "gearshape")] {
            let item = AgentTimelineItem(id: "tool", turnID: "t", itemID: "tool", kind: .tool,
                status: "inProgress", tool: .init(family: family))
            XCTAssertEqual(IslandConversationProjection(items: [item], turns: [.init(id: "t")]).work.first?.symbol, symbol)
        }
    }
    func testDeclinedToolsNeverRemainTheCurrentNotchAction() {
        for family in ["commandExecution", "fileChange"] {
            let declined = AgentTimelineItem(id: "denied", turnID: "t", itemID: "denied", kind: .tool,
                status: "declined", tool: .init(family: family))
            XCTAssertTrue(IslandConversationProjection(items: [declined], turns: [.init(id: "t")]).work.isEmpty)
        }
    }
    func testOnlyCurrentRealActionRemainsAndFinishedTurnCannotLeakToolRows() {
        let command = AgentTimelineItem(id: "command", turnID: "t", itemID: "command", kind: .tool,
            title: "TOKEN=private swift test", status: "inProgress",
            tool: .init(family: "commandExecution", arguments: .object(["command": .string("TOKEN=private swift test")])))
        let image = AgentTimelineItem(id: "image", turnID: "t", itemID: "image", kind: .tool,
            status: "inProgress", tool: .init(family: "imageGeneration"))
        let current = IslandConversationProjection(items: [command, image], turns: [.init(id: "t")])
        XCTAssertEqual(current.work.count, 1); XCTAssertEqual(current.work.first?.title, "Generating image")
        XCTAssertEqual(current.work.first?.symbol, "photo")
        let safe = IslandConversationProjection(items: [command], turns: [.init(id: "t")])
        XCTAssertFalse(safe.work[0].title.contains("private"))
        XCTAssertTrue(IslandConversationProjection(items: [command], turns: [.init(id: "t", status: "failed")]).work.isEmpty)
    }
    func testToolChangesRemainLiveAndInterruptionBurstsUnderHover() async {
        let source = IslandActivitySource()
        let controller = IslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }; await settle()
        let identity = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        func publish(_ phase: AgentPhase, tool: String = "photo") {
            source.publish(id: "fallback", voice: .init(), voiceRelevant: false,
                agent: .init(phase: phase, submissionIdentity: identity), speechPlaying: false, speechBusy: false,
                preparingSubmission: false, preview: "", captureActive: false, speechWarning: nil,
                work: phase == .working ? [.init(id: tool, title: "Current action", symbol: tool)] : [])
        }
        publish(.working); await settle()
        XCTAssertNil(controller.state.attention)
        XCTAssertEqual(controller.state.liveActivity?.symbol, "photo")
        let generation = controller.state.generation
        for symbol in ["terminal", "magnifyingglass", "photo"] {
            publish(.working, tool: symbol); await settle()
            XCTAssertEqual(controller.state.liveActivity?.symbol, symbol)
            XCTAssertNil(controller.state.attentionToken)
            XCTAssertEqual(controller.state.generation, generation, "Tool changes cannot allocate burst deadlines")
        }
        controller.dispatch(.interaction(.pointerEntered))
        controller.dispatch(.interaction(.hoverDwellDeadlineReached(token: controller.state.dwellToken!)))
        publish(.interrupted); await settle()
        XCTAssertEqual(controller.state.headerCue?.title, "Interrupted")
        XCTAssertEqual(controller.state.presentation, .details)
        XCTAssertNil(controller.state.liveActivity)
        controller.dispatch(.interaction(.attentionDeadlineReached(token: controller.state.attentionToken!)))
        XCTAssertEqual(controller.state.presentation, .details)
        XCTAssertNil(controller.state.headerCue)
    }
    func testExplicitVoiceCancellationAnnouncesWithoutInventingAnAgentPhase() async {
        let source = IslandActivitySource()
        let controller = IslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }; await settle()
        source.publish(id: "invocation", voice: .init(phase: .listening, microphoneActive: true), voiceRelevant: true,
            agent: .init(), speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "",
            captureActive: false, speechWarning: nil)
        await settle(); source.announceVoiceCancellation("invocation"); await settle()
        XCTAssertNil(controller.state.attention, "The microphone must actually stop first")
        source.publish(id: "invocation", voice: .init(), voiceRelevant: false, agent: .init(), speechPlaying: false,
            speechBusy: false, preparingSubmission: false, preview: "", captureActive: false, speechWarning: nil)
        source.announceVoiceCancellation("invocation"); await settle()
        XCTAssertEqual(controller.state.snapshot.phase, .idle)
        XCTAssertEqual(controller.state.headerCue?.title, "Interrupted")
        let token = controller.state.attentionToken
        source.announceVoiceCancellation("invocation"); await settle()
        XCTAssertEqual(controller.state.attentionToken, token)
    }
    private func notchItem(_ id: String, turn: String, kind: AgentTimelineItem.Kind, text: String, status: String = "completed") -> AgentTimelineItem {
        .init(id: id, turnID: turn, itemID: id, kind: kind, text: text, status: status)
    }
    func testNewCaptureDoesNotBorrowPriorTurnWorkOrSpeechFailure() {
        let snapshot = IslandActivityProjection.snapshot(id: "capture", revision: 1, voice: .init(phase: .listening), voiceRelevant: true,
            agent: .init(phase: .working), speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "Old answer",
            request: "Old request", work: [.init(id: "old", title: "Old command")], worked: "Worked · 5s", speechFailure: "Old audio failed")
        XCTAssertTrue(snapshot.responseText.isEmpty); XCTAssertTrue(snapshot.work.isEmpty)
        XCTAssertTrue(snapshot.request.isEmpty); XCTAssertNil(snapshot.worked); XCTAssertNil(snapshot.speechFailure)
    }
    func testVoiceCompletionAndNonfatalSpeechLimitsDoNotCreateBursts() async {
        let source = IslandActivitySource(), invocation = UUID(), submission = UUID()
        let controller = IslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }; await settle()
        for phase in [AgentPhase.working, .completed] {
            source.publish(id: invocation.uuidString, voice: .init(), voiceRelevant: false,
                agent: .init(phase: phase, submissionIdentity: .init(id: submission, origin: .voice(invocation))),
                speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "Answer", captureActive: false,
                speechWarning: "Speech length limited")
            await settle()
        }
        XCTAssertNil(controller.state.attention)
        XCTAssertEqual(controller.state.snapshot.speechNote, "Speech length limited")
    }
    func testActualPlaybackIsDistinctFromSynthesisAndTextGeneration() {
        func phase(agent: AgentDisplay, playing: Bool, busy: Bool) -> AgentActivityPhase {
            IslandActivityProjection.snapshot(id: "request", revision: 1, voice: .init(), voiceRelevant: false,
                agent: agent, speechPlaying: playing, speechBusy: busy, preparingSubmission: false, preview: "").phase
        }
        XCTAssertEqual(phase(agent: .init(phase: .working), playing: false, busy: true), .working)
        XCTAssertEqual(phase(agent: .init(phase: .completed), playing: false, busy: true), .preparingSpeech)
        XCTAssertEqual(phase(agent: .init(phase: .completed), playing: true, busy: true), .speaking)
        XCTAssertEqual(phase(agent: .init(phase: .completed), playing: false, busy: false), .completed)
    }
    func testPermissionWaitingTakesPriorityOverSpeechAndRemainsStoppable() {
        let request = IslandInteractionRequest(id: "access", title: "Downloads", detail: "Read files")
        let snapshot = IslandActivityProjection.snapshot(id: "request", revision: 1, voice: .init(), voiceRelevant: false,
            agent: .init(phase: .awaitingInput), speechPlaying: true, speechBusy: true, preparingSubmission: false,
            preview: "Earlier response", requestPrompt: request)
        XCTAssertEqual(snapshot.phase, .awaitingInput)
        XCTAssertEqual(snapshot.requestPrompt, request)
        XCTAssertTrue(snapshot.canStop)
        let stopping = IslandActivityProjection.snapshot(id: "request", revision: 2, voice: .init(), voiceRelevant: false,
            agent: .init(phase: .stopping), speechPlaying: false, speechBusy: false, preparingSubmission: false,
            preview: "", requestPrompt: request)
        XCTAssertEqual(stopping.phase, .stopping)
    }
    func testPermissionRepaintsDoNotRestartAttentionBurst() async {
        let source = IslandActivitySource()
        let controller = IslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }
        await settle()
        let request = IslandInteractionRequest(id: "access", title: "Access", detail: "Downloads")
        func publish(_ request: IslandInteractionRequest) {
            source.publish(id: "request", voice: .init(), voiceRelevant: false, agent: .init(phase: .awaitingInput),
                speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "", captureActive: false,
                speechWarning: nil, requestPrompt: request)
        }
        publish(request); await settle()
        XCTAssertEqual(controller.state.attention?.title, request.title)
        XCTAssertEqual(controller.state.headerCue?.indicator, .symbol("lock.shield"))
        XCTAssertEqual(controller.state.presentation, .attention)
        let token = controller.state.attentionToken
        for _ in 0..<5 { publish(request) }
        await settle()
        XCTAssertEqual(controller.state.attentionToken, token)
        XCTAssertEqual(controller.state.snapshot.requestPrompt, request)
        XCTAssertTrue(controller.state.headerCue?.requiresAttention == true)
        controller.dispatch(.interaction(.attentionDeadlineReached(token: token!)))
        XCTAssertNil(controller.state.headerCue)
        XCTAssertEqual(controller.state.liveActivity?.kind, .attention)
        for _ in 0..<5 { publish(request) }
        await settle()
        XCTAssertNil(controller.state.attentionToken, "Unresolved request remains compact without repeating its arrival burst")
        let question = IslandInteractionRequest(id: "question", title: "Question", detail: "Where?", kind: .question)
        publish(question); await settle()
        XCTAssertEqual(controller.state.headerCue?.title, "Question")
        XCTAssertEqual(controller.state.headerCue?.indicator, .symbol("questionmark.bubble"))
    }

    func testInsertBurstsCarryTheDestinationAndDoNotAnnounceIntoAnotherTurn() async throws {
        let source = IslandActivitySource()
        let controller = IslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }; await settle()
        let submission = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        let target = WindowContextSource(application: "Editor", bundleID: "example.editor", processID: 42, launchedAt: .init(timeIntervalSince1970: 10))
        func publish(_ submission: AgentSubmissionIdentity) {
            source.publish(id: "fallback", voice: .init(), voiceRelevant: false,
                agent: .init(phase: .working, submissionIdentity: submission), speechPlaying: false, speechBusy: false,
                preparingSubmission: false, preview: "", captureActive: false, speechWarning: nil)
        }
        publish(submission)
        let cases: [(HostActionOutcome, String, IslandCueIndicator, IslandNotificationSeverity)] = [
            (.init(kind: .insertHere, state: .done, message: "Inserted in Editor", application: .init(target)), "Inserted",
             .application(bundleID: target.bundleID, processID: target.processID, launchedAt: target.processLaunchedAt), .completion),
            (.init(kind: .insertHere, state: .done, message: "Inserted"), "Inserted", .symbol("arrow.down.to.line"), .completion),
            (.init(kind: .insertHere, state: .unconfirmed, message: "Inserted in Editor, please check"), "Check insertion",
             .symbol("exclamationmark.triangle"), .completion),
            (.couldNotInsert, "Couldn’t insert", .symbol("exclamationmark.circle"), .failure),
            (.init(kind: .open, state: .done, message: "Opened Report.pdf in Editor", application: .init(target)), "Opened",
             .application(bundleID: target.bundleID, processID: target.processID, launchedAt: target.processLaunchedAt), .completion),
            (.init(kind: .open, state: .failed, message: "Couldn't find it"), "Couldn’t open", .symbol("exclamationmark.circle"), .failure),
            (.init(kind: .copy, state: .done, message: "Copied Report.pdf"), "Copied", .symbol("doc.on.clipboard"), .completion),
        ]
        for (outcome, label, indicator, severity) in cases {
            source.announce(outcome, for: submission)
            await settle()
            let cue = try XCTUnwrap(controller.state.headerCue)
            XCTAssertEqual(cue.title, label)
            XCTAssertEqual(cue.indicator, indicator)
            XCTAssertEqual(cue.severity, severity)
            XCTAssertEqual(cue.warns, outcome.state == .unconfirmed)
            XCTAssertFalse(cue.requiresAttention, "An insertion warning does not block the turn")
            controller.dispatch(.interaction(.attentionDeadlineReached(token: try XCTUnwrap(controller.state.attentionToken))))
        }
        publish(.init(id: UUID(), origin: .composer))
        source.announce(cases[0].0, for: submission)
        await settle()
        XCTAssertNil(controller.state.headerCue)
    }
    func testAgentIdentitySurvivesQueuedRequestsAndVoiceHandoff() {
        let active = UUID(), queued = UUID(), invocation = UUID()
        let working = AgentDisplay(phase: .working, queuedQuestions: ["Next"], submissionIdentity: .init(id: active, origin: .composer))
        let snapshot = IslandActivityProjection.snapshot(id: queued.uuidString, revision: 1, voice: .init(), voiceRelevant: false,
            agent: working, speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "")
        XCTAssertEqual(snapshot.id, active.uuidString)
        let capture = IslandActivityProjection.snapshot(id: invocation.uuidString, revision: 2, voice: .init(phase: .listening), voiceRelevant: true,
            agent: working, speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "Previous turn's answer")
        XCTAssertEqual(capture.id, invocation.uuidString)
        XCTAssertEqual(capture.responsePreview, "", "Current capture cannot borrow another turn's answer")
        let voiceAgent = AgentDisplay(phase: .working, submissionIdentity: .init(id: active, origin: .voice(invocation)))
        let handoff = IslandActivityProjection.snapshot(id: "fallback", revision: 3, voice: .init(phase: .ready), voiceRelevant: false,
            agent: voiceAgent, speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "")
        XCTAssertEqual(handoff.id, invocation.uuidString, "Agent handoff keeps the invocation identity")
    }
    func testCurrentMicrophoneStateOverridesPreviousAgentFailure() {
        let display = activityFixture(voice: .init(phase: .listening, signalLevel: 0.4, microphoneActive: true), agent: .init(phase: .failed))
        XCTAssertEqual(display.phase, .listening); XCTAssertTrue(display.microphoneActive); XCTAssertTrue(display.canStop)
        let finalizing = activityFixture(voice: .init(phase: .finalizing), agent: .init(phase: .working))
        XCTAssertEqual(finalizing.phase, .transcribing); XCTAssertFalse(finalizing.microphoneActive)
    }
    func testVoiceFailureCannotReplaceAnUnrelatedTypedRequest() {
        let value = IslandActivityProjection.snapshot(id: "typed", revision: 1, voice: .init(phase: .failed, warning: "Old microphone failure"),
            voiceRelevant: false, agent: .init(phase: .completed), speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "Typed answer")
        XCTAssertEqual(value.phase, .completed)
        XCTAssertEqual(value.responsePreview, "Typed answer")
    }
    func testRelevantVoiceFailureIsVisibleWhilePriorAgentWorkContinues() {
        let prior = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        let value = IslandActivityProjection.snapshot(id: "new-voice", revision: 1,
            voice: .init(phase: .failed, transcript: "New request", warning: "No input frames"), voiceRelevant: true,
            agent: .init(phase: .working, submissionIdentity: prior), speechPlaying: false, speechBusy: false,
            preparingSubmission: false, preview: "", work: [.init(id: "old-tool", title: "Old action")])
        XCTAssertEqual(value.id, "new-voice"); XCTAssertEqual(value.phase, .failed)
        XCTAssertTrue(value.canStop, "Existing active agent owner still needs Stop")
        XCTAssertTrue(value.work.isEmpty)
        XCTAssertTrue(value.request.isEmpty)
    }
    func testCompletionIsNotInventedByHistoryOrManualSpeech() async {
        let source = IslandActivitySource()
        let controller = IslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }
        func publish(_ phase: AgentPhase, speaking: Bool = false) {
            source.publish(id: "request", voice: .init(), voiceRelevant: false, agent: .init(phase: phase, submissionIdentity: .init(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, origin: .composer)), speechPlaying: speaking,
                speechBusy: speaking, preparingSubmission: false, preview: "Answer", captureActive: false, speechWarning: nil)
        }
        await Task.yield()
        publish(.completed); await settle()
        XCTAssertNil(controller.state.answerLine)
        publish(.completed, speaking: true); await settle()
        XCTAssertNil(controller.state.answerLine, "Replaying history aloud is not a new answer")
        publish(.completed); await settle()
        XCTAssertNil(controller.state.answerLine)
        publish(.working); await settle()
        XCTAssertNil(controller.state.answerLine, "A first line that can still grow is not shown")
        publish(.completed); await settle()
        XCTAssertNil(controller.state.attention, "The answer line replaces the Answer ready cue")
        XCTAssertEqual(controller.state.answerLine, "Answer")
        XCTAssertEqual(controller.pendingTimerCount, 1)
        let generation = controller.state.generation
        for _ in 0..<20 { publish(.completed) }
        await settle()
        XCTAssertEqual(controller.state.generation, generation, "Repaints cannot restart the linger")
    }
    func testAnswerLineIsWithheldWhileThePanelIsOpenOrARecordingOwnsTheNotch() {
        let source = IslandActivitySource()
        let submission = AgentSubmissionIdentity(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, origin: .composer)
        func line(_ phase: AgentPhase, preview: String, panel: Bool = false, voice: VoiceDisplay = .init()) -> String {
            source.publish(id: "request", voice: voice, voiceRelevant: false, agent: .init(phase: phase, submissionIdentity: submission),
                speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: preview, captureActive: false,
                speechWarning: nil, panelVisible: panel).answerLine
        }
        XCTAssertEqual(line(.working, preview: "**Done.** Opened Chrome\n\nMore detail"), "Done. Opened Chrome")
        XCTAssertEqual(line(.working, preview: "Still writing this"), "")
        XCTAssertEqual(line(.completed, preview: "Still writing this"), "Still writing this")
        XCTAssertEqual(line(.completed, preview: "Done.", panel: true), "", "The open panel already shows the answer")
        XCTAssertEqual(line(.completed, preview: "Done.", voice: .init(phase: .preparing)), "", "A recording owns the notch")
    }
    func testSnapshotReplayAndStopStartDoNotLeaveDeadSubscriptions() async {
        let source = IslandActivitySource()
        let controller = IslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); await settle()
        source.publish(id: "first", voice: .init(), voiceRelevant: false, agent: .init(phase: .working), speechPlaying: false,
            speechBusy: false, preparingSubmission: false, preview: "", captureActive: false, speechWarning: nil)
        await settle(); XCTAssertEqual(controller.state.snapshot.phase, .working)
        controller.stop(); XCTAssertEqual(controller.pendingTimerCount, 0); XCTAssertNil(controller.visibleFrame)
        controller.start(observeDesktop: false); await settle()
        XCTAssertEqual(controller.state.snapshot.id, "first")
        source.publish(id: "second", voice: .init(phase: .listening, microphoneActive: true), voiceRelevant: true,
            agent: .init(), speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "", captureActive: false, speechWarning: nil)
        await settle(); XCTAssertEqual(controller.state.snapshot.id, "second"); XCTAssertEqual(controller.state.snapshot.phase, .listening)
        controller.stop()
    }
    func testStopDuringCaptureAndFinalizationCancelsTheActualVoiceOwner() {
        for phase in [VoicePhase.preparing, .listening, .finalizing] {
            let voice = StopVoiceFixture()
            let coordinator = AppCoordinator(voiceHandler: voice, display: .init(phase: phase, microphoneActive: phase == .listening), setup: .completedFixture())
            XCTAssertTrue(coordinator.canStopCurrentInteraction)
            XCTAssertEqual(voice.cancellations, 0)
            coordinator.stopAnswer()
            XCTAssertEqual(voice.cancellations, 1)
            XCTAssertFalse(coordinator.isRecordingHeld)
        }
    }
    private func settle() async { for _ in 0..<8 { await Task.yield() }; try? await Task.sleep(for: .milliseconds(15)) }
}

@MainActor
private final class StopVoiceFixture: VoiceInteractionHandling {
    var recordingID: UUID? = UUID()
    var cancellations = 0
    func setTrace(_ trace: InteractionTraceSession?) {}
    func press() {}
    func release() {}
    func cancel() { cancellations += 1; recordingID = nil }
}
