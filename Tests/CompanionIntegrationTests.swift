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
    func interruptForLimit() {}
}
