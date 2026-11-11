import AppKit
import XCTest
import MVCIslandCore
import MVCIslandUI
@testable import MacVoiceCompanion

func activityFixture(voice: VoiceDisplay, agent: CodexAgentDisplay) -> IslandActivitySnapshot {
    CompanionActivityProjection.snapshot(id: "fixture", revision: 1, voice: voice, voiceRelevant: true, agent: agent,
        speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: agent.answer)
}

@MainActor
final class CompanionIntegrationTests: XCTestCase {
    func testNotchConversationRetainsAllMessagesAndVoiceInvocationIdentity() {
        let invocation = UUID()
        let rows: [CodexTimelineItem] = [
            .init(id: "u1", itemID: "u1", kind: .user, text: "First question"),
            .init(id: "a1", itemID: "a1", kind: .assistant, text: "First answer"),
            .init(id: "submission", itemID: "submission", kind: .user, text: "Follow-up", origin: .voice(invocation)),
            .init(id: "tool", itemID: "tool", kind: .tool, text: "Internal output"),
            .init(id: "a2", itemID: "a2", kind: .assistant, text: "Partial answer", status: "inProgress"),
            .init(id: "notice", itemID: "notice", kind: .notice, text: "Connection interrupted", status: "failed")]
        let messages = CompanionNotchContent.conversation(rows)
        XCTAssertEqual(messages.map(\.id), ["u1", "a1", invocation.uuidString, "a2", "notice"])
        XCTAssertEqual(messages[1].text, "First answer")
        XCTAssertTrue(messages[1].canSpeak)
        XCTAssertFalse(messages[3].canSpeak)
    }
    func testOnlyMicrophonePreparationShowsCaptureLoader() {
        var state = IslandViewState(displayKind: .physicalNotch)
        state.snapshot = activityFixture(voice: .init(phase: .preparing), agent: .init())
        XCTAssertEqual(state.liveActivity?.kind, .preparingMicrophone)
        state.snapshot = activityFixture(voice: .init(phase: .preparing, microphoneActive: true), agent: .init())
        XCTAssertEqual(state.liveActivity?.kind, .listening)
        state.snapshot = CompanionActivityProjection.snapshot(id: "capture", revision: 3,
            voice: .init(phase: .ready), voiceRelevant: true, agent: .init(),
            speechPlaying: false, speechBusy: false, preparingSubmission: true, preview: "")
        XCTAssertNil(state.liveActivity)
    }

    func testLiveRequestIsCompleteAndFinalizationHasNoVisibleCueOrOldForm() {
        let words = String(repeating: "A long spoken request. ", count: 40)
        let form = IslandInteractionRequest(id: "old-form", title: "Access requested", detail: "Files")
        for phase in [VoicePhase.listening, .finalizing] {
            let snapshot = CompanionActivityProjection.snapshot(id: "recording", revision: 1,
                voice: .init(phase: phase, transcript: words, microphoneActive: phase == .listening), voiceRelevant: true,
                agent: .init(phase: .awaitingInput), speechPlaying: false, speechBusy: false,
                preparingSubmission: false, preview: "Old answer", requestPrompt: form,
                response: .init(id: "old-answer", requestID: "old-input", request: "Old prompt", text: "Old answer"))
            XCTAssertEqual(snapshot.request, words)
            XCTAssertNil(snapshot.response); XCTAssertNil(snapshot.requestPrompt)
            var view = IslandViewState(displayKind: .physicalNotch); view.snapshot = snapshot
            XCTAssertNil(view.headerCue)
            XCTAssertEqual(view.liveActivity?.title, phase == .listening ? "Listening" : nil)
            if phase == .finalizing { XCTAssertTrue(snapshot.title.isEmpty); XCTAssertTrue(VoiceDisplay(phase: phase).title.isEmpty) }
        }
    }
    func testFailedNewRequestRetainsPreviousAnswerWithOriginalPromptIdentity() {
        let oldUser = notchItem("old-user", turn: "old", kind: .user, text: "Same words")
        let oldAnswer = notchItem("old-answer", turn: "old", kind: .assistant, text: "Earlier answer")
        let newUser = notchItem("new-user", turn: "new", kind: .user, text: "Same words")
        let content = CompanionNotchContent(items: [newUser], turns: [], history: [oldUser, oldAnswer, newUser], currentRequestID: newUser.id)
        XCTAssertNil(content.response)
        XCTAssertEqual(content.requestID, newUser.id)
        XCTAssertEqual(content.previousResponse?.id, oldAnswer.id)
        XCTAssertEqual(content.previousResponse?.requestID, oldUser.id)
        let snapshot = CompanionActivityProjection.snapshot(id: "new", revision: 1, voice: .init(), voiceRelevant: false,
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
        let content = CompanionNotchContent(items: [], turns: [], history: [user, answer])
        XCTAssertNil(content.response); XCTAssertEqual(content.previousResponse?.id, answer.id)
        let snapshot = CompanionActivityProjection.snapshot(id: "new-voice", revision: 1,
            voice: .init(phase: .failed, transcript: "New spoken request", warning: "Input unavailable"), voiceRelevant: true,
            agent: .init(phase: .completed), speechPlaying: false, speechBusy: false, preparingSubmission: false,
            preview: "", response: content.previousResponse)
        XCTAssertEqual(snapshot.request, "New spoken request")
        XCTAssertEqual(snapshot.response?.request, "Last request")
        XCTAssertEqual(snapshot.id, "new-voice")
    }
    func testSteeringDoesNotRelabelOldAnswerAndNewOutputKeepsInputIdentity() {
        let first = notchItem("first", turn: "turn", kind: .user, text: "Initial request")
        let old = notchItem("old", turn: "turn", kind: .assistant, text: "Before steering")
        let steer = notchItem("steer", turn: "turn", kind: .user, text: "New direction")
        let new = notchItem("new", turn: "turn", kind: .assistant, text: "After steering", status: "inProgress")
        let before = CompanionNotchContent(items: [first, old, steer], turns: [], history: [first, old, steer], currentRequestID: steer.id)
        XCTAssertNil(before.response); XCTAssertEqual(before.previousResponse?.requestID, first.id)
        let after = CompanionNotchContent(items: [first, old, steer, new], turns: [], history: [first, old, steer, new], currentRequestID: steer.id)
        XCTAssertEqual(after.response?.id, new.id); XCTAssertEqual(after.response?.requestID, steer.id)
        XCTAssertFalse(after.response?.canSpeak ?? true, "Partial output preserves existing completed-message speech policy")
    }
    func testComputerUseHasPointerIdentityWithoutMislabelingOtherTools() {
        for (family, symbol) in [("cua_repl · js", "cursorarrow"), ("companion_js", "cursorarrow"), ("files · read", "gearshape")] {
            let item = CodexTimelineItem(id: "tool", turnID: "t", itemID: "tool", kind: .tool,
                status: "inProgress", tool: .init(family: family))
            XCTAssertEqual(CompanionNotchContent(items: [item], turns: [.init(id: "t")]).work.first?.symbol, symbol)
        }
    }
    func testDeclinedToolsNeverRemainTheCurrentNotchAction() {
        for family in ["commandExecution", "fileChange"] {
            let declined = CodexTimelineItem(id: "denied", turnID: "t", itemID: "denied", kind: .tool,
                status: "declined", tool: .init(family: family))
            XCTAssertTrue(CompanionNotchContent(items: [declined], turns: [.init(id: "t")]).work.isEmpty)
        }
    }
    func testOnlyCurrentRealActionRemainsAndFinishedTurnCannotLeakToolRows() {
        let command = CodexTimelineItem(id: "command", turnID: "t", itemID: "command", kind: .tool,
            title: "TOKEN=private swift test", status: "inProgress",
            tool: .init(family: "commandExecution", arguments: .object(["command": .string("TOKEN=private swift test")])))
        let image = CodexTimelineItem(id: "image", turnID: "t", itemID: "image", kind: .tool,
            status: "inProgress", tool: .init(family: "imageGeneration"))
        let current = CompanionNotchContent(items: [command, image], turns: [.init(id: "t")])
        XCTAssertEqual(current.work.count, 1); XCTAssertEqual(current.work.first?.title, "Generating image")
        XCTAssertEqual(current.work.first?.symbol, "photo")
        let safe = CompanionNotchContent(items: [command], turns: [.init(id: "t")])
        XCTAssertFalse(safe.work[0].title.contains("private"))
        XCTAssertTrue(CompanionNotchContent(items: [command], turns: [.init(id: "t", status: "failed")]).work.isEmpty)
    }
    func testToolChangesRemainLiveAndInterruptionBurstsUnderHover() async {
        let source = CompanionIslandModel()
        let controller = MVCIslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }; await settle()
        let identity = CodexSubmissionIdentity(id: UUID(), origin: .composer)
        func publish(_ phase: CodexAgentPhase, tool: String = "photo") {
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
        let source = CompanionIslandModel()
        let controller = MVCIslandController(eventSource: source) { _ in }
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
    private func notchItem(_ id: String, turn: String, kind: CodexTimelineItem.Kind, text: String, status: String = "completed") -> CodexTimelineItem {
        .init(id: id, turnID: turn, itemID: id, kind: kind, text: text, status: status)
    }
    func testNewCaptureDoesNotBorrowPriorTurnWorkOrSpeechFailure() {
        let snapshot = CompanionActivityProjection.snapshot(id: "capture", revision: 1, voice: .init(phase: .listening), voiceRelevant: true,
            agent: .init(phase: .working), speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "Old answer",
            request: "Old request", work: [.init(id: "old", title: "Old command")], worked: "Worked · 5s", speechFailure: "Old audio failed")
        XCTAssertTrue(snapshot.responseText.isEmpty); XCTAssertTrue(snapshot.work.isEmpty)
        XCTAssertTrue(snapshot.request.isEmpty); XCTAssertNil(snapshot.worked); XCTAssertNil(snapshot.speechFailure)
    }
    func testVoiceCompletionAndNonfatalSpeechLimitsDoNotCreateBursts() async {
        let source = CompanionIslandModel(), invocation = UUID(), submission = UUID()
        let controller = MVCIslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }; await settle()
        for phase in [CodexAgentPhase.working, .completed] {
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
        func phase(agent: CodexAgentDisplay, playing: Bool, busy: Bool) -> AgentActivityPhase {
            CompanionActivityProjection.snapshot(id: "request", revision: 1, voice: .init(), voiceRelevant: false,
                agent: agent, speechPlaying: playing, speechBusy: busy, preparingSubmission: false, preview: "").phase
        }
        XCTAssertEqual(phase(agent: .init(phase: .working), playing: false, busy: true), .working)
        XCTAssertEqual(phase(agent: .init(phase: .completed), playing: false, busy: true), .preparingSpeech)
        XCTAssertEqual(phase(agent: .init(phase: .completed), playing: true, busy: true), .speaking)
        XCTAssertEqual(phase(agent: .init(phase: .completed), playing: false, busy: false), .completed)
    }
    func testPermissionWaitingTakesPriorityOverSpeechAndRemainsStoppable() {
        let request = IslandInteractionRequest(id: "access", title: "Downloads", detail: "Read files")
        let snapshot = CompanionActivityProjection.snapshot(id: "request", revision: 1, voice: .init(), voiceRelevant: false,
            agent: .init(phase: .awaitingInput), speechPlaying: true, speechBusy: true, preparingSubmission: false,
            preview: "Earlier response", requestPrompt: request)
        XCTAssertEqual(snapshot.phase, .awaitingInput)
        XCTAssertEqual(snapshot.requestPrompt, request)
        XCTAssertTrue(snapshot.canStop)
        let stopping = CompanionActivityProjection.snapshot(id: "request", revision: 2, voice: .init(), voiceRelevant: false,
            agent: .init(phase: .stopping), speechPlaying: false, speechBusy: false, preparingSubmission: false,
            preview: "", requestPrompt: request)
        XCTAssertEqual(stopping.phase, .stopping)
    }
    func testPermissionRepaintsDoNotRestartAttentionBurst() async {
        let source = CompanionIslandModel()
        let controller = MVCIslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }
        await settle()
        let request = IslandInteractionRequest(id: "access", title: "Downloads", detail: "Read files")
        func publish() {
            source.publish(id: "request", voice: .init(), voiceRelevant: false, agent: .init(phase: .awaitingInput),
                speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "", captureActive: false,
                speechWarning: nil, requestPrompt: request)
        }
        publish(); await settle()
        XCTAssertEqual(controller.state.attention?.title, request.title)
        XCTAssertEqual(controller.state.presentation, .attention)
        let token = controller.state.attentionToken
        for _ in 0..<5 { publish() }
        await settle()
        XCTAssertEqual(controller.state.attentionToken, token)
        XCTAssertEqual(controller.state.snapshot.requestPrompt, request)
        XCTAssertTrue(controller.state.headerCue?.requiresAttention == true)
        controller.dispatch(.interaction(.attentionDeadlineReached(token: token!)))
        XCTAssertNil(controller.state.headerCue)
        XCTAssertEqual(controller.state.liveActivity?.kind, .attention)
        for _ in 0..<5 { publish() }
        await settle()
        XCTAssertNil(controller.state.attentionToken, "Unresolved request remains compact without repeating its arrival burst")
    }
    func testAgentIdentitySurvivesQueuedRequestsAndVoiceHandoff() {
        let active = UUID(), queued = UUID(), invocation = UUID()
        let working = CodexAgentDisplay(phase: .working, queuedQuestions: ["Next"], submissionIdentity: .init(id: active, origin: .composer))
        let snapshot = CompanionActivityProjection.snapshot(id: queued.uuidString, revision: 1, voice: .init(), voiceRelevant: false,
            agent: working, speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "")
        XCTAssertEqual(snapshot.id, active.uuidString)
        let capture = CompanionActivityProjection.snapshot(id: invocation.uuidString, revision: 2, voice: .init(phase: .listening), voiceRelevant: true,
            agent: working, speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "Previous turn's answer")
        XCTAssertEqual(capture.id, invocation.uuidString)
        XCTAssertEqual(capture.responsePreview, "", "Current capture cannot borrow another turn's answer")
        let voiceAgent = CodexAgentDisplay(phase: .working, submissionIdentity: .init(id: active, origin: .voice(invocation)))
        let handoff = CompanionActivityProjection.snapshot(id: "fallback", revision: 3, voice: .init(phase: .ready), voiceRelevant: false,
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
        let value = CompanionActivityProjection.snapshot(id: "typed", revision: 1, voice: .init(phase: .failed, warning: "Old microphone failure"),
            voiceRelevant: false, agent: .init(phase: .completed), speechPlaying: false, speechBusy: false, preparingSubmission: false, preview: "Typed answer")
        XCTAssertEqual(value.phase, .completed)
        XCTAssertEqual(value.responsePreview, "Typed answer")
    }
    func testRelevantVoiceFailureIsVisibleWhilePriorAgentWorkContinues() {
        let prior = CodexSubmissionIdentity(id: UUID(), origin: .composer)
        let value = CompanionActivityProjection.snapshot(id: "new-voice", revision: 1,
            voice: .init(phase: .failed, transcript: "New request", warning: "No input frames"), voiceRelevant: true,
            agent: .init(phase: .working, submissionIdentity: prior), speechPlaying: false, speechBusy: false,
            preparingSubmission: false, preview: "", work: [.init(id: "old-tool", title: "Old action")])
        XCTAssertEqual(value.id, "new-voice"); XCTAssertEqual(value.phase, .failed)
        XCTAssertTrue(value.canStop, "Existing active agent owner still needs Stop")
        XCTAssertTrue(value.work.isEmpty)
        XCTAssertEqual(value.request, "New request")
    }
    func testCompletionIsNotInventedByHistoryOrManualSpeech() async {
        let source = CompanionIslandModel()
        let controller = MVCIslandController(eventSource: source) { _ in }
        controller.start(observeDesktop: false); defer { controller.stop() }
        func publish(_ phase: CodexAgentPhase, speaking: Bool = false) {
            source.publish(id: "request", voice: .init(), voiceRelevant: false, agent: .init(phase: phase, submissionIdentity: .init(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, origin: .composer)), speechPlaying: speaking,
                speechBusy: speaking, preparingSubmission: false, preview: "Answer", captureActive: false, speechWarning: nil)
        }
        await Task.yield()
        publish(.completed); await settle()
        XCTAssertNil(controller.state.attention)
        publish(.completed, speaking: true); await settle()
        publish(.completed); await settle()
        XCTAssertNil(controller.state.attention)
        publish(.working); await settle()
        publish(.completed); await settle()
        XCTAssertEqual(controller.state.attention?.severity, .completion)
        let generation = controller.state.generation
        for _ in 0..<20 { publish(.completed) }
        await settle()
        XCTAssertEqual(controller.state.generation, generation, "Repaints cannot restart the burst")
    }
    func testSnapshotReplayAndStopStartDoNotLeaveDeadSubscriptions() async {
        let source = CompanionIslandModel()
        let controller = MVCIslandController(eventSource: source) { _ in }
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
            let coordinator = AppCoordinator(voiceHandler: voice, display: .init(phase: phase, microphoneActive: phase == .listening))
            XCTAssertTrue(coordinator.canStopCurrentInteraction)
            let selected = coordinator.selectedProvider
            coordinator.selectTranscriptionProvider(selected == .groq ? .gemini : .groq)
            XCTAssertEqual(coordinator.selectedProvider, selected, "Provider changes cannot reset an active recording")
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
