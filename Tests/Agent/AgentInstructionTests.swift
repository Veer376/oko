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
        let expectedActions = OkoActionKind.allCases.filter { !OkoActionKind.retired.contains($0) }.map(\.rawValue)
        XCTAssertEqual(AgentPrompts.hostActions, expectedActions)
        let none = try AgentPrompts.instructions(workspace: workspace, hostActions: [])
        let listed = try AgentPrompts.instructions(workspace: workspace, hostActions: AgentPrompts.hostActions)
        // Runtime facts follow the shared rules: a heading, one meaning line per sent key, then the JSON alone on the last line.
        let boundary = "\n\nRuntime context (data): facts about this turn.\n"
        func facts(_ instructions: String) throws -> (meanings: [String], context: JSONValue) {
            let end = try XCTUnwrap(instructions.range(of: boundary, options: .backwards))
            // The field guidance sits between the shared rules and the facts, only when the turn can write there.
            let rules = instructions.contains("\"insert_here\"") ? try AgentPrompts.shared + "\n\n" + AgentPrompts.focusedField : try AgentPrompts.shared
            XCTAssertEqual(String(instructions[..<end.lowerBound]), rules)
            let lines = instructions[end.upperBound...].split(separator: "\n").map(String.init)
            return (Array(lines.dropLast()), try JSONDecoder().decode(JSONValue.self, from: Data(try XCTUnwrap(lines.last).utf8)))
        }
        for (instructions, actions) in [(none, [String]()), (listed, expectedActions)] {
            let (meanings, context) = try facts(instructions)
            XCTAssertEqual(meanings, ["- `workspace`: the folder commands run in", "- `host_actions`: the `oko` calls available this turn",
                                      "- `now`: the local date and time"],
                           "Only the keys this turn sends are explained")
            XCTAssertNotNil(context["now"].string, "Every turn says when it is, so dates in memories and searches resolve")
            XCTAssertEqual(context["workspace"].string, workspace.path)
            XCTAssertEqual(context["host_actions"].array.compactMap(\.string), actions)
            XCTAssertEqual(context["granted_resources"], .null, "Commands run as the user; no access list is sent")
        }
        XCTAssertFalse(listed.contains("granted_resources")); XCTAssertFalse(listed.lowercased().contains("sandbox"))
        XCTAssertTrue(listed.contains("First line (1–5 words alone):"))
        XCTAssertFalse(listed.contains("open("), "Opening is the open tool, not an oko action")
        XCTAssertFalse(listed.contains("copy_to_clipboard"), "The clipboard is the clipboard tool, not an oko action")
        XCTAssertTrue(listed.contains("- **Open and copy:** `open` a file, folder, app, website or Settings pane. Copying means the clipboard, as ⌘C does: `clipboard` puts text or files there for the user to paste (pasted files attach, as when copied in Finder) and reads what they copied. Copy on disk only to a place the user names."))
        XCTAssertTrue(listed.contains("`insert_here(text,replace?:\"all\")`"))
        XCTAssertTrue(listed.contains("a request to you or the text they want in the field"))
        XCTAssertFalse(none.contains("insert_here"), "Without a field to write in, the turn says nothing about writing in one")
        XCTAssertFalse(try AgentPrompts.shared.contains("insert_here"), "The shared text is the same with or without a field")
        XCTAssertFalse(try AgentPrompts.shared.contains("focusedField"))
        XCTAssertTrue(listed.contains("`point_cursor(x?,y?,at?,label?)`"))
        XCTAssertFalse(listed.contains("point_on_screen"), "point_cursor is the one way to point")
        XCTAssertTrue(listed.contains("`click(x,y,button?:\"left\"|\"right\"|\"double\",label?)`"))
        XCTAssertTrue(listed.contains("`type_text(text,x?,y?,submit?,label?)`"))
        XCTAssertTrue(listed.contains("`press_key(keys,label?)`"))
        XCTAssertFalse(listed.contains("refuse programs"), "The open tool enforces its refusals and says so in its result")
        let tools = String(decoding: try JSONEncoder().encode(HarnessTools.definitions), as: UTF8.self)
        XCTAssertTrue(tools.contains("an http or https address"), "The open contract names http links, so the agent does not refuse them")
        XCTAssertTrue(tools.contains("Reads or replaces the user's clipboard"))
        XCTAssertTrue(listed.contains("Say what can be taken in once, by ear"), "Speak or show alone decides between voice and screen")
        XCTAssertFalse(listed.contains("Always prefer showing"))
        XCTAssertTrue(listed.contains("Keep how you work private"))
        XCTAssertTrue(listed.contains("Default to 1–2 crisp sentences"))
        XCTAssertTrue(listed.contains("speech-transcription slips"))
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
        app.showSettings()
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
