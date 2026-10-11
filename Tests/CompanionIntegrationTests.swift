import AppKit
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CompanionIntegrationTests: XCTestCase {
    func testLiveModelPreservesIdentityAndOriginalStatusDuringCodexStreaming() {
        let model = CompanionLivePresentation()
        let owner = ObjectIdentifier(model)
        let motion = ObjectIdentifier(model.motion)
        model.update(
            voice: VoiceDisplay(phase: .listening, signalLevel: 0.4, microphoneActive: true),
            agent: CodexAgentDisplay())
        XCTAssertEqual(model.motion.phase, .listening)
        XCTAssertTrue(model.active)

        model.update(
            voice: VoiceDisplay(phase: .ready),
            agent: CodexAgentDisplay(phase: .working, answer: "First token"))
        model.update(
            voice: VoiceDisplay(phase: .ready),
            agent: CodexAgentDisplay(phase: .working, answer: "Second token"))
        XCTAssertEqual(ObjectIdentifier(model), owner)
        XCTAssertEqual(ObjectIdentifier(model.motion), motion)
        XCTAssertEqual(model.motion.phase, .idle) // Codex text is not TTS.
        XCTAssertTrue(model.active) // Legacy teal status continues.
        XCTAssertEqual(model.agent.answer, "Second token")
    }

    func testSpeechChannelRequiresActualOutputPlayback() {
        let model = CompanionLivePresentation()
        model.setSpeakingAudio(active: true, level: 0.7)
        XCTAssertEqual(model.motion.phase, .speaking)
        XCTAssertEqual(model.motion.signalLevel, 0.7, accuracy: 0.000001)
        model.setSpeakingAudio(active: false)
        XCTAssertEqual(model.motion.phase, .idle)
    }

    func testMicrophoneErrorAndRecoveredCaptureHavePriorityOverStaleAgent() {
        let model = CompanionLivePresentation()
        model.update(voice: VoiceDisplay(phase: .failed, warning: "Denied"),
                     agent: CodexAgentDisplay(phase: .completed))
        XCTAssertEqual(model.motion.phase, .error)
        model.update(voice: VoiceDisplay(phase: .listening, microphoneActive: true),
                     agent: CodexAgentDisplay(phase: .failed))
        XCTAssertEqual(model.motion.phase, .listening)
    }

    func testExactlyOneExpandedContentModeAtATime() {
        let current = VoiceDisplay(phase: .listening, transcript: "Current request")
        let stale = CodexAgentDisplay(phase: .working, answer: "Previous answer")
        let transcription = CompanionContentSelector.select(voice: current, agent: stale)
        XCTAssertEqual(transcription?.kind, .transcription)
        XCTAssertEqual(transcription?.text, "Current request")

        let response = CompanionContentSelector.select(
            voice: VoiceDisplay(phase: .ready, transcript: "Question"),
            agent: CodexAgentDisplay(phase: .working, answer: "The answer"))
        XCTAssertEqual(response?.kind, .response)
        XCTAssertEqual(response?.text, "The answer")

        let error = CompanionContentSelector.select(
            voice: VoiceDisplay(phase: .failed, warning: "No microphone"),
            agent: CodexAgentDisplay(phase: .completed, answer: "Old answer"))
        XCTAssertEqual(error?.kind, .error)
        XCTAssertEqual(error?.text, "No microphone")
    }

    func testLongCardIsHeightCappedButShortCardRemainsCompact() {
        let short = CompanionContentSnapshot(kind: .response, text: "Done", subtitle: "Ready")
        let long = CompanionContentSnapshot(kind: .response,
            text: String(repeating: "A response with many paragraphs. ", count: 400),
            subtitle: "Ready")
        XCTAssertEqual(CompanionContentMetrics.preferredHeight(for: short),
                       CompanionContentMetrics.minimumHeight)
        XCTAssertEqual(CompanionContentMetrics.preferredHeight(for: long),
                       CompanionContentMetrics.maximumHeight)
    }

    func testPointerPillRemainsClickThroughAndCardAcceptsScroll() {
        let controller = PillPanelController()
        let pill = controller.safetyProperties()
        let card = controller.contentSafetyProperties()
        XCTAssertTrue(pill.clickThrough)
        XCTAssertFalse(pill.canBecomeKey)
        XCTAssertFalse(pill.canBecomeMain)
        XCTAssertTrue(card.scrollEnabled)
        XCTAssertFalse(card.canBecomeKey)
        XCTAssertTrue(card.nonactivating)
    }

    func testIntegratedExpansionKeepsCharacterAndCardSeparate() throws {
        guard NSScreen.main != nil else { throw XCTSkip("No display available for panel smoke test") }
        let controller = PillPanelController()
        let answer = CodexAgentDisplay(
            phase: .working,
            answer: String(repeating: "This is a detailed, scrollable response. ", count: 100))
        controller.show(VoiceDisplay(phase: .ready), agent: answer)
        controller.toggleExpanded()
        XCTAssertTrue(controller.isExpanded)
        XCTAssertTrue(controller.safetyProperties().clickThrough)
        XCTAssertTrue(controller.contentSafetyProperties().scrollEnabled)
        controller.toggleExpanded()
        XCTAssertFalse(controller.isExpanded)
        controller.hide()
    }
}
