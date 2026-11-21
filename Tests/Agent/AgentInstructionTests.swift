import AppKit
import XCTest
@testable import Oko

@MainActor
final class AgentInstructionTests: XCTestCase {
    func testBothRuntimesLoadTheSameBundledInstructionsAndStyle() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "prompts", withExtension: "md", subdirectory: "Agent"))
        let document = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(try AgentPrompts.main, try AgentPrompts.render(document))
        let skillURL = try XCTUnwrap(Bundle.main.url(forResource: "prompts", withExtension: "md", subdirectory: "Agent/Skills"))
        let skillDocument = try String(contentsOf: skillURL, encoding: .utf8)
        XCTAssertEqual(try AgentPrompts.skills, try AgentPrompts.render(skillDocument))
        XCTAssertEqual(try AgentPrompts.shared, try AgentPrompts.main + "\n\n" + AgentPrompts.skills)
        let workspace = URL(fileURLWithPath: "/tmp/Project with spaces")
        XCTAssertEqual(AgentPrompts.hostActions, ["insert_here", "open", "copy_to_clipboard", "point_on_screen", "click", "type_text", "press_key"])
        let none = try AgentPrompts.instructions(workspace: workspace, hostActions: [])
        let listed = try AgentPrompts.instructions(workspace: workspace, hostActions: AgentPrompts.hostActions)
        let boundary = "\n\nRuntime context (data):\n"
        for (instructions, actions) in [(none, [String]()), (listed, ["insert_here", "open", "copy_to_clipboard", "point_on_screen", "click", "type_text", "press_key"])] {
            let end = try XCTUnwrap(instructions.range(of: boundary, options: .backwards))
            XCTAssertEqual(String(instructions[..<end.lowerBound]), try AgentPrompts.shared)
            let context = try JSONDecoder().decode(JSONValue.self, from: Data(instructions[end.upperBound...].utf8))
            XCTAssertEqual(context["workspace"].string, workspace.path)
            XCTAssertEqual(context["host_actions"].array.compactMap(\.string), actions)
            XCTAssertEqual(context["granted_resources"], .null, "Codex mode passes no grants, so none are claimed")
        }
        let projects = try ResourcePermissionResource.file(FileManager.default.temporaryDirectory, access: .write)
        let granted = try AgentPrompts.instructions(workspace: workspace, hostActions: [], granted: [projects, .network])
        let grantedEnd = try XCTUnwrap(granted.range(of: boundary, options: .backwards))
        let grants = try JSONDecoder().decode(JSONValue.self, from: Data(granted[grantedEnd.upperBound...].utf8))["granted_resources"]
        XCTAssertEqual(grants["write"].array.compactMap(\.string), [projects.path])
        XCTAssertEqual(grants["read"].array, [])
        XCTAssertEqual(grants["network"], .bool(true))
        XCTAssertTrue(listed.contains("including after a blocked command, request the smallest scope"))
        XCTAssertTrue(listed.contains("quick 3-5 words answer alone on the first line"))
        XCTAssertTrue(listed.contains("open(path: \"~/Downloads/Report.pdf\")"), "Every advertised action has its contract in the prompt")
        XCTAssertTrue(listed.contains("insert_here(text: \"Hi Priya, thanks for the notes.\")"))
        XCTAssertTrue(listed.contains("copy_to_clipboard(text: \"npm run build\")"))
        XCTAssertTrue(listed.contains("copy_to_clipboard(files: [\"~/Downloads/Report.pdf\"])"), "File copies use the files array parameter")
        XCTAssertTrue(listed.contains("point_on_screen(x: 420, y: 310"))
        XCTAssertTrue(listed.contains("click(x: 180, y: 229"))
        XCTAssertTrue(listed.contains("type_text(text: \"quarterly report\""))
        XCTAssertTrue(listed.contains("press_key(keys: \"cmd+k\")"))
        XCTAssertTrue(listed.contains("instead of working another app's attach or upload controls"))
        XCTAssertTrue(listed.contains("`http://localhost:3000`"), "The open contract names http links, so the agent does not refuse them")
        XCTAssertTrue(listed.contains("open at their original path"))
        XCTAssertTrue(listed.contains("/System/Library/CoreServices/Finder.app"))
        XCTAssertTrue(listed.contains("default plain-text editor"))
        XCTAssertTrue(listed.contains("with: \"/Applications/Antigravity IDE.app\""))
        XCTAssertTrue(listed.contains("with: \"/System/Applications/Utilities/Terminal.app\""))
        XCTAssertTrue(listed.contains("explain the refusal and omit the block"))
        XCTAssertTrue(listed.contains("never copy or create a page to get around a refusal"))
        XCTAssertTrue(listed.contains("Point proactively by default"))
        XCTAssertTrue(listed.contains("one or two short sentences"))
        XCTAssertTrue(listed.contains("transcription mistakes"))
        XCTAssertFalse(listed.contains("responseMode"))
    }

    func testPlainMarkdownRenderingAndInvalidResources() throws {
        let source = "You are {{app_name}}.\r\n\r\n## Response\r\nKeep café, 日本語 and **Markdown**.\r\n"
        XCTAssertEqual(try AgentPrompts.render(source, appName: "Nova & Co"),
            "You are Nova & Co.\n\n## Response\nKeep café, 日本語 and **Markdown**.")
        XCTAssertEqual(try AgentPrompts.render("You are {{app_name}}.\nKeep {{app_name}} literal.", appName: "Nova"),
            "You are Nova.\nKeep {{app_name}} literal.")
        XCTAssertThrowsError(try AgentPrompts.render("  \n "))
        XCTAssertThrowsError(try AgentPrompts.load(subdirectory: "missing-prompt-fixture"))
    }

    func testUserAndSelectedSkillInputContainNoSeparatePresentationPacket() async throws {
        let input = try await HarnessTurnInput.prepare(prompt: "Write a reply", scenes: [], attachments: [], skillInstructions: ["Selected skill body"])
        XCTAssertEqual(input.user["role"].string, "user")
        XCTAssertEqual(input.user["content"].array.compactMap { $0["text"].string }, ["Write a reply", "Selected skill body"])
        XCTAssertFalse(input.user["content"].array.contains { $0["text"].string?.contains("Oko response instructions:") == true })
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
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, setup: .completedFixture())
        app.attachWindowContext = false
        app.testPanelComposer.text = "Existing question"
        let draftID = app.testPanelComposer.draftID
        app.toggleComposerVoiceInput()
        let recording = try XCTUnwrap(voice.recordingID)
        XCTAssertNotNil(app.testPanelComposer.voiceAppend)
        app.testVoiceDisplay(.init(phase: .listening, transcript: "partial"))
        XCTAssertEqual(app.testPanelPresentation.composerText(for: app.testPanelComposer), "Existing question\npartial")
        app.testPanelPresentation.settingsPresented = true
        let focus = app.testPanelPresentation.focusRequest
        app.toggleComposerVoiceInput() // Finish capture, even if presentation changed.
        XCTAssertFalse(app.isRecordingHeld); XCTAssertEqual(voice.releases, 1)
        app.testVoiceTranscript("Final dictation", recordingID: recording)
        await settle { app.testPanelComposer.voiceAppend == nil }
        XCTAssertEqual(app.testPanelComposer.text, "Existing question\nFinal dictation")
        XCTAssertEqual(app.testPanelComposer.draftID, draftID)
        XCTAssertEqual(app.testPanelPresentation.focusRequest, focus, "Finalization must not focus the hidden composer")
        XCTAssertTrue(worker.prompts.isEmpty, "Composer dictation never dispatches an agent request")
        app.testVoiceTranscript("Duplicate", recordingID: recording)
        for _ in 0..<8 { await Task.yield() }
        XCTAssertEqual(app.testPanelComposer.text, "Existing question\nFinal dictation")
        XCTAssertTrue(worker.prompts.isEmpty)
        await agent.shutdown()
    }

    func testComposerMicrophoneRejectsFinalizingRepressAndCancelledLateTranscript() async throws {
        let suite = "ComposerCancel." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let worker = InstructionWorker(), voice = InstructionVoice()
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, setup: .completedFixture())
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
        XCTAssertTrue(worker.prompts.isEmpty)
        await agent.shutdown()
    }

    func testHistoryHidesOnlyRecognizedLegacyPresentationPackets() throws {
        let payload = #"{"version":1,"responseMode":"voiceAssistant","sections":[{"id":"responseStyle","text":"Old style"}]}"#
        let literal = "Oko response instructions:\nuser-written ordinary text"
        let content = [literal, "Oko response instructions:\n" + payload,
                       "Companion response instructions:\n" + payload, "Actual request"]
        let value: JSONValue = .object(["id": .string("user"), "type": .string("userMessage"),
            "content": .array(content.map { .object(["type": .string("text"), "text": .string($0)]) })])
        let row = try XCTUnwrap(AgentTimelineProjection.item(value, turnID: "turn"))
        XCTAssertEqual(row.text, literal + "\n\nActual request")
        XCTAssertFalse(AgentPrompts.isLegacyPresentation("Oko response instructions:\n{\"version\":99}"))
    }

    func testRecordingPathPreservesUserInputAcrossPanelChangesAndSuppressesCancelledOrEmptyInput() async throws {
        for (visibleAtStart, manual) in [(false, false), (true, false), (false, true)] {
            let suite = "Instructions." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let worker = InstructionWorker(), voice = InstructionVoice()
            let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, setup: .completedFixture())
            app.attachWindowContext = false
            if visibleAtStart { app.showConversation() }
            if manual { app.toggleManualRecording() } else { app.keyDown() }
            XCTAssertTrue(worker.prompts.isEmpty, "Preparation must not start a model turn")
            app.toggleSidePanel() // Presentation changes cannot change the accepted request.
            let recording = try XCTUnwrap(voice.recordingID)
            app.keyUp()
            app.testVoiceTranscript("Fixture request", recordingID: recording)
            await settle { worker.prompts.count == 1 }
            XCTAssertEqual(worker.prompts, ["Fixture request"])
            app.testVoiceTranscript("Duplicate", recordingID: recording)
            app.keyDown(); app.keyUp()
            app.testVoiceTranscript("   ", recordingID: try XCTUnwrap(voice.recordingID))
            app.keyDown()
            let cancelled = try XCTUnwrap(voice.recordingID)
            app.stopAnswer()
            app.testVoiceTranscript("Late transcript", recordingID: cancelled)
            for _ in 0..<8 { await Task.yield() }
            XCTAssertEqual(worker.prompts.count, 1)
            // The panel was toggled once during the first capture.
            if !visibleAtStart { app.toggleSidePanel() }
            await agent.shutdown()
        }
    }

    func testStandaloneShortcutPreviewsInEditorWithoutCreatingAMessageOrChangingTheDraft() async throws {
        let suite = "NotchVoicePreview." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let worker = InstructionWorker(), voice = InstructionVoice()
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, setup: .completedFixture())
        app.attachWindowContext = false
        let composer = app.testPanelComposer, presentation = app.testPanelPresentation
        composer.text = "Unsent draft"
        app.keyDown()
        let recording = try XCTUnwrap(voice.recordingID)
        app.testVoiceDisplay(.init(phase: .listening, transcript: "Spoken words"))
        XCTAssertEqual(presentation.composerText(for: composer), "Spoken words")
        XCTAssertEqual(composer.text, "Unsent draft")
        XCTAssertTrue(presentation.activity.messages.isEmpty)
        XCTAssertTrue(presentation.activity.request.isEmpty)
        XCTAssertTrue(worker.prompts.isEmpty)
        app.keyUp()
        app.testVoiceTranscript("Final words", recordingID: recording)
        await settle { worker.prompts.count == 1 }
        XCTAssertEqual(composer.text, "Unsent draft")
        XCTAssertEqual(worker.prompts.count, 1)
        await agent.shutdown()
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
}

@MainActor
private final class InstructionWorker: AgentRunning {
    var prompts: [String] = []
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        XCTFail("Instruction context was lost at the worker boundary"); return ("", "fixture")
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [AgentAttachment], skills: [AgentSkill], workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        prompts.append(prompt); onWorking(); return ("Fixture answer", "fixture")
    }
    func stop() {}
}
