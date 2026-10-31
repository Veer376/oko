import AppKit
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class CompanionInstructionTests: XCTestCase {
    func testOnlyShortcutRecordingWithClosedConversationUsesVoicePersona() {
        for shortcut in [false, true] {
            for visible in [false, true] {
                let context = CompanionInstructionContext.recording(shortcut: shortcut, panelVisible: visible, speechProvider: .elevenLabs)
                XCTAssertEqual(context.responseMode, shortcut && !visible ? .voiceAssistant : .conversation)
                XCTAssertEqual(context.speechProvider, .elevenLabs)
            }
        }
    }

    func testCompositionKeepsSharedRulesIndependentOfVoiceAndProvider() throws {
        XCTAssertFalse(CompanionInstructions.general.contains(CompanionInstructions.voice))
        for provider in SpeechProviderChoice.allCases {
            let context = CompanionInstructionContext(responseMode: .voiceAssistant, speechProvider: provider)
            let input = try CompanionInstructions.responseInput(for: context)
            let text = try XCTUnwrap(input["text"].string)
            let packet = try JSONDecoder().decode(CodexJSON.self, from: Data(text.dropFirst(CompanionInstructions.responsePrefix.count).utf8))
            XCTAssertEqual(packet["speechProvider"].string, provider.rawValue)
            XCTAssertEqual(packet["sections"].array.map { $0["id"].string }, ["responseStyle"], "No provider enables tags yet")
            XCTAssertEqual(packet["sections"].array.first?["text"].string, CompanionInstructions.voice)
            XCTAssertEqual(input, try CompanionInstructions.responseInput(for: context), "Assembly is deterministic")
        }
        let normal = try CompanionInstructions.responseInput(for: .init())["text"].string ?? ""
        XCTAssertFalse(normal.contains(CompanionInstructions.voice))
        XCTAssertTrue(normal.contains("replaces any earlier voice response style"))
    }

    func testRecordingBindingFreezesContextAndRejectsWrongOrCancelledCallbacks() {
        let binding = RecordingContextBinding(), recording = UUID(), invocation = UUID()
        var context = CompanionInstructionContext.recording(shortcut: true, panelVisible: false, speechProvider: .elevenLabs)
        binding.bind(recording, invocationID: invocation, context: nil, trace: nil, instructions: context)
        context.responseMode = .conversation; context.speechProvider = nil
        XCTAssertNil(binding.take(UUID()))
        let accepted = binding.take(recording)
        XCTAssertEqual(accepted?.instructions.responseMode, .voiceAssistant)
        XCTAssertEqual(accepted?.instructions.speechProvider, .elevenLabs)
        XCTAssertNil(binding.take(recording))
        binding.bind(recording, invocationID: invocation, context: nil, trace: nil, instructions: context)
        binding.cancel(); XCTAssertNil(binding.take(recording))
    }

    func testRecordingBindingFreezesComposerDestinationAndConsumesItOnce() {
        let binding = RecordingContextBinding(), recording = UUID(), invocation = UUID(), draft = UUID()
        binding.bind(recording, invocationID: invocation, context: nil, trace: nil, destination: .composerDraft(draft))
        XCTAssertNil(binding.take(UUID()))
        XCTAssertEqual(binding.take(recording)?.destination, .composerDraft(draft))
        XCTAssertNil(binding.take(recording))
        binding.bind(recording, invocationID: invocation, context: nil, trace: nil)
        XCTAssertEqual(binding.take(recording)?.destination, .submit, "Shortcut routing remains the default")
    }

    func testComposerMicrophoneFinishesIntoItsDraftAcrossSettingsWithoutStartingAgent() async throws {
        let suite = "ComposerVoice." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let worker = InstructionWorker(), voice = InstructionVoice()
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent)
        app.attachWindowContext = false
        app.testPanelComposer.text = "Existing question"
        let draftID = app.testPanelComposer.draftID
        app.toggleComposerVoiceInput()
        let recording = try XCTUnwrap(voice.recordingID)
        XCTAssertNotNil(app.testPanelComposer.voiceAppend)
        app.testPanelComposer.updateVoiceAppend(try XCTUnwrap(app.testPanelComposer.voiceAppend?.invocationID), display: "partial")
        XCTAssertEqual(app.testPanelComposer.displayText, "Existing question\npartial")
        app.testPanelPresentation.settingsPresented = true
        let focus = app.testPanelPresentation.focusRequest
        app.toggleComposerVoiceInput() // Finish capture, even if presentation changed.
        XCTAssertFalse(app.isRecordingHeld); XCTAssertEqual(voice.releases, 1)
        app.testVoiceTranscript("Final dictation", recordingID: recording)
        await settle { app.testPanelComposer.voiceAppend == nil }
        XCTAssertEqual(app.testPanelComposer.text, "Existing question\nFinal dictation")
        XCTAssertEqual(app.testPanelComposer.draftID, draftID)
        XCTAssertEqual(app.testPanelPresentation.focusRequest, focus, "Finalization must not focus the hidden composer")
        XCTAssertTrue(worker.contexts.isEmpty, "Composer dictation never dispatches an agent request")
        app.testVoiceTranscript("Duplicate", recordingID: recording)
        for _ in 0..<8 { await Task.yield() }
        XCTAssertEqual(app.testPanelComposer.text, "Existing question\nFinal dictation")
        XCTAssertTrue(worker.contexts.isEmpty)
        await agent.shutdown()
    }

    func testComposerMicrophoneRejectsFinalizingRepressAndCancelledLateTranscript() async throws {
        let suite = "ComposerCancel." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let worker = InstructionWorker(), voice = InstructionVoice()
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent)
        app.attachWindowContext = false; app.testPanelComposer.text = "Keep me"
        app.toggleComposerVoiceInput()
        let recording = try XCTUnwrap(voice.recordingID)
        app.toggleComposerVoiceInput(); app.testVoiceDisplay(.init(phase: .finalizing))
        app.toggleComposerVoiceInput()
        XCTAssertEqual(voice.presses, 1, "A finalizing capture cannot be replaced by another microphone click")
        app.stopAnswer()
        app.testVoiceTranscript("Late result", recordingID: recording)
        for _ in 0..<8 { await Task.yield() }
        XCTAssertEqual(app.testPanelComposer.text, "Keep me"); XCTAssertNil(app.testPanelComposer.voiceAppend)
        XCTAssertTrue(worker.contexts.isEmpty)
        await agent.shutdown()
    }

    func testLegacyAdapterRefusesToSilentlyDropResponseContext() async throws {
        let worker: any CodexRunning = LegacyInstructionWorker()
        do {
            _ = try await worker.run(prompt: "Fixture", threadID: nil, scene: nil, additionalScenes: [], attachments: [], skills: [],
                workspace: URL(fileURLWithPath: "/tmp"), instructions: .init(responseMode: .voiceAssistant), onDelta: { _ in }, onWorking: {})
            XCTFail("Unsupported response instructions were discarded")
        } catch {
            XCTAssertEqual(error as? CodexAgentError, .turnFailed("This agent does not support response instructions."))
        }
    }

    func testHistoryHidesOnlyRecognizedInstructionPacketsAndKeepsUserText() throws {
        let literal = CompanionInstructions.responsePrefix + "user-written ordinary text"
        let value: CodexJSON = .object(["id": .string("user"), "type": .string("userMessage"), "content": .array([
            .object(["type": .string("text"), "text": .string(literal)]),
            try CompanionInstructions.responseInput(for: .init(responseMode: .voiceAssistant)),
            .object(["type": .string("text"), "text": .string("Actual request")])
        ])])
        let row = try XCTUnwrap(CodexTimelineProjection.item(value, turnID: "turn"))
        XCTAssertEqual(row.text, literal + "\n\nActual request")
        XCTAssertFalse(CompanionInstructions.isResponseInput(CompanionInstructions.responsePrefix + "{\"version\":99}"))
    }

    func testActualRecordingPathFreezesModeAcrossPanelChangesAndSuppressesCancelledOrEmptyInput() async throws {
        for (visibleAtStart, manual) in [(false, false), (true, false), (false, true)] {
            let suite = "Instructions." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let worker = InstructionWorker(), voice = InstructionVoice()
            let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent)
            app.attachWindowContext = false
            let selectedSpeech = app.selectedSpeechProvider
            if visibleAtStart { app.showConversation() }
            if manual { app.toggleManualRecording() } else { app.keyDown() }
            XCTAssertTrue(worker.contexts.isEmpty, "Preparation must not start a model turn")
            app.toggleSidePanel() // Presentation after capture cannot change the frozen mode.
            let recording = try XCTUnwrap(voice.recordingID)
            app.keyUp()
            app.testVoiceTranscript("Fixture request", recordingID: recording)
            await settle { worker.contexts.count == 1 }
            XCTAssertEqual(worker.contexts.first?.responseMode, !visibleAtStart && !manual ? .voiceAssistant : .conversation)
            XCTAssertEqual(worker.contexts.first?.speechProvider, selectedSpeech)
            app.testVoiceTranscript("Duplicate", recordingID: recording)
            app.keyDown(); app.keyUp()
            app.testVoiceTranscript("   ", recordingID: try XCTUnwrap(voice.recordingID))
            app.keyDown()
            let cancelled = try XCTUnwrap(voice.recordingID)
            app.stopAnswer()
            app.testVoiceTranscript("Late transcript", recordingID: cancelled)
            for _ in 0..<8 { await Task.yield() }
            XCTAssertEqual(worker.contexts.count, 1)
            // The panel was toggled once during the first capture.
            if !visibleAtStart { app.toggleSidePanel() }
            await agent.shutdown()
        }
    }

    private func settle(_ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<200 { if condition() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTFail("Instruction handoff did not settle")
    }
}

@MainActor
private final class InstructionVoice: VoiceInteractionHandling {
    var recordingID: UUID?
    var presses = 0
    var releases = 0
    func setTrace(_ trace: InteractionTraceSession?) {}
    func press() { presses += 1; recordingID = UUID() }
    func release() { releases += 1 }
    func cancel() { recordingID = nil }
    func interruptForLimit() {}
}

@MainActor
private final class InstructionWorker: CodexRunning {
    var contexts: [CompanionInstructionContext] = []
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        XCTFail("Instruction context was lost at the worker boundary"); return ("", "fixture")
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             instructions: CompanionInstructionContext, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        contexts.append(instructions); onWorking(); return ("Fixture answer", "fixture")
    }
    func stop() {}
}

@MainActor
private final class LegacyInstructionWorker: CodexRunning {
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        XCTFail("Legacy adapter must reject before dispatch"); return ("", "fixture")
    }
    func stop() {}
}
