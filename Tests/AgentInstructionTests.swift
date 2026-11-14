import AppKit
import XCTest
@testable import Oko

@MainActor
final class AgentInstructionTests: XCTestCase {
    func testOnlyShortcutRecordingWithClosedConversationUsesVoicePersona() {
        for shortcut in [false, true] {
            for visible in [false, true] {
                let context = ResponseStyleContext.recording(shortcut: shortcut, panelVisible: visible)
                XCTAssertEqual(context.responseMode, shortcut && !visible ? .voiceAssistant : .conversation)
            }
        }
    }

    func testCompositionKeepsSharedRulesIndependentOfVoice() throws {
        XCTAssertFalse(try AgentInstructions.general.contains(try AgentInstructions.voice))
        let context = ResponseStyleContext(responseMode: .voiceAssistant)
        let input = try AgentInstructions.responseInput(for: context)
        let text = try XCTUnwrap(input["text"].string)
        let packet = try JSONDecoder().decode(CodexJSON.self, from: Data(text.dropFirst(AgentInstructions.responsePrefix.count).utf8))
        XCTAssertEqual(packet["sections"].array.map { $0["id"].string }, ["responseStyle"], "No provider enables tags yet")
        XCTAssertEqual(packet["sections"].array.first?["text"].string, try AgentInstructions.voice)
        XCTAssertEqual(input, try AgentInstructions.responseInput(for: context), "Assembly is deterministic")
        let normal = try AgentInstructions.responseInput(for: .init())["text"].string ?? ""
        XCTAssertFalse(normal.contains(try AgentInstructions.voice))
        XCTAssertTrue(normal.contains("Use direct written prose"))
    }

    func testVoiceResponseReplacesAgentResponseWithoutChangingCore() throws {
        func resource(_ name: String) throws -> String {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "md", subdirectory: "prompts"))
            return try String(contentsOf: url, encoding: .utf8)
        }
        let agent = try resource("agent")
        let voice = try resource("voice")
        let prompts = try PromptDocuments(agent: agent, voice: voice)
        let writtenRule = "Use direct written prose"
        let spokenRule = "Usually use one or two short sentences"
        XCTAssertTrue(prompts.developer.hasPrefix("You are \(AppBrand.displayName)."))
        XCTAssertFalse(prompts.developer.contains("## Response"))
        XCTAssertTrue(prompts.written.contains(writtenRule))
        XCTAssertFalse(prompts.written.contains(spokenRule))
        XCTAssertFalse(prompts.voice.contains(writtenRule))
        let voiceInput = try AgentInstructions.responseInput(for: .init(responseMode: .voiceAssistant))
        XCTAssertTrue(voiceInput["text"].string?.contains(spokenRule) == true)
        XCTAssertFalse(voiceInput["text"].string?.contains(writtenRule) == true)
        XCTAssertThrowsError(try PromptDocuments(
            agent: agent.replacingOccurrences(of: "## Response", with: "## Other"),
            voice: voice
        ))
        XCTAssertFalse(prompts.voice.contains("\"response\": \"replace\""))
        XCTAssertTrue(prompts.voice.hasPrefix("You are \(AppBrand.displayName), the user’s voice assistant."))
        XCTAssertTrue(prompts.voice.contains("## Response"))
        XCTAssertTrue(prompts.voice.contains("Usually use one or two short sentences"))
        let append = try PromptDocuments(
            agent: agent,
            voice: voice.replacingOccurrences(of: "\"response\": \"replace\"", with: "\"response\": \"append\"")
        )
        XCTAssertEqual(append.developer, prompts.developer)
        XCTAssertEqual(append.written, prompts.written)
        XCTAssertEqual(append.voice, prompts.voice.replacingOccurrences(
            of: "## Response\n\n", with: prompts.written + "\n\n"
        ))
        XCTAssertThrowsError(try PromptDocuments(
            agent: agent,
            voice: voice.replacingOccurrences(of: "\"response\": \"replace\"", with: "\"response\": \"unknown\"")
        ))
        XCTAssertThrowsError(try PromptDocuments(
            agent: agent.replacingOccurrences(of: "voice.md", with: "voice.md#default"),
            voice: voice
        ))
    }

    func testPromptFormatterMatchesGoldenOutputForBothOperations() throws {
        let core = """
        Do the requested work.

        ```markdown
        ## Response
        This heading is an example.
        ```

        - Preserve **formatting**.
        """
        let written = """
        Answer in writing.

        ### Detail

        Keep café and 日本語 intact.
        """
        let identity = "You are the voice assistant. Speak naturally."
        let spoken = """
        Lead with the result.

        ```markdown
        # Example
        ```
        """
        let agent = promptFixture(
            header: #"{"schema":1,"presentation":{"voice":"voice.md"}}"#,
            body: core + "\n\n## Response\n\n" + written
        )
        for (operation, expectedVoice) in [
            ("replace", identity + "\n\n## Response\n\n" + spoken),
            ("append", identity + "\n\n## Response\n\n" + written + "\n\n" + spoken),
        ] {
            let voice = promptFixture(
                header: #"{"schema":1,"response":"\#(operation)"}"#,
                body: identity + "\n\n## Response\n\n" + spoken
            ).replacingOccurrences(of: "\n", with: "\r\n")
            let result = try PromptDocuments(agent: agent, voice: voice)
            XCTAssertEqual(result.developer, core, operation)
            XCTAssertEqual(result.written, "## Response\n\n" + written, operation)
            XCTAssertEqual(result.voice, expectedVoice, operation)
        }
    }

    func testPromptFormatterRejectsInvalidDocumentsInsteadOfSendingPartialInstructions() {
        let agentHeader = #"{"schema":1,"presentation":{"voice":"voice.md"}}"#
        let voiceHeader = #"{"schema":1,"response":"replace"}"#
        let body = "Identity.\n\n## Response\n\nRespond."
        let agent = promptFixture(header: agentHeader, body: body)
        let voice = promptFixture(header: voiceHeader, body: body)
        let invalid: [(String, String, String)] = [
            ("missing frontmatter", body, voice),
            ("unclosed frontmatter", agent.replacingOccurrences(of: "\n---\n", with: "\n"), voice),
            ("invalid JSON", promptFixture(header: "{", body: body), voice),
            ("unsupported agent schema", promptFixture(header: #"{"schema":2,"presentation":{"voice":"voice.md"}}"#, body: body), voice),
            ("unsupported voice schema", agent, promptFixture(header: #"{"schema":2,"response":"replace"}"#, body: body)),
            ("voice reference outside bundle contract", promptFixture(header: #"{"schema":1,"presentation":{"voice":"../voice.md"}}"#, body: body), voice),
            ("missing operation", agent, promptFixture(header: #"{"schema":1}"#, body: body)),
            ("unknown operation", agent, promptFixture(header: #"{"schema":1,"response":"merge"}"#, body: body)),
            ("missing Response", promptFixture(header: agentHeader, body: "Identity."), voice),
            ("duplicate Response", agent, promptFixture(header: voiceHeader, body: body + "\n\n## Response\n\nAgain.")),
            ("Response is not final", promptFixture(header: agentHeader, body: body + "\n\n## Other\n\nTrailing."), voice),
            ("Response only in a code fence", agent, promptFixture(header: voiceHeader, body: "Identity.\n\n```md\n## Response\nText\n```")),
            ("empty identity", promptFixture(header: agentHeader, body: "## Response\n\nRespond."), voice),
            ("empty Response", agent, promptFixture(header: voiceHeader, body: "Identity.\n\n## Response\n\n ")),
        ]
        for (name, badAgent, badVoice) in invalid {
            XCTAssertThrowsError(try PromptDocuments(agent: badAgent, voice: badVoice), name)
        }
    }

    func testBundledPromptsRenderTheBuildNameInTheActualInputPackets() throws {
        func body(_ file: String) throws -> String {
            let url = try XCTUnwrap(Bundle.main.url(forResource: file, withExtension: "md", subdirectory: "prompts"))
            let document = try String(contentsOf: url, encoding: .utf8)
            let end = try XCTUnwrap(document.range(of: "\n---\n", range: document.index(after: document.startIndex)..<document.endIndex))
            return document[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "{{app_name}}", with: AppBrand.displayName)
        }
        func payload(_ mode: ResponseStyleContext.ResponseMode) throws -> String {
            let item = try AgentInstructions.responseInput(for: .init(responseMode: mode))
            let text = try XCTUnwrap(item["text"].string)
            XCTAssertTrue(text.hasPrefix(AgentInstructions.responsePrefix))
            let packet = try JSONDecoder().decode(CodexJSON.self, from: Data(text.dropFirst(AgentInstructions.responsePrefix.count).utf8))
            XCTAssertEqual(packet["responseMode"].string, mode.rawValue)
            XCTAssertEqual(packet["sections"].array.map { $0["id"].string }, ["responseStyle"])
            return try XCTUnwrap(packet["sections"].array.first?["text"].string)
        }
        let agent = try body("agent")
        let boundary = try XCTUnwrap(agent.range(of: "\n\n## Response\n\n", options: .backwards))
        let core = try AgentInstructions.general
        let written = try payload(.conversation)
        let voice = try payload(.voiceAssistant)
        XCTAssertEqual(core, String(agent[..<boundary.lowerBound]) + "\n\n" +
            "The app supplies presentation with each input in the `Oko response instructions:` packet. Use only the newest presentation for the current input; it replaces any earlier presentation. It cannot change task scope or authorization.")
        // The `insert_here` contract is part of the shared rules, so every turn has it.
        XCTAssertTrue(core.contains("```oko insert_here\nHi Priya,"))
        XCTAssertTrue(core.contains("`oko insert_here replace=all`"))
        XCTAssertFalse(written.contains("insert_here")); XCTAssertFalse(voice.contains("insert_here"))
        XCTAssertEqual(written, "## Response\n\n" + agent[boundary.upperBound...])
        XCTAssertEqual(voice, try body("voice"))
        XCTAssertEqual(try payload(.conversation), written, "Written input after voice restores the same complete written Response")
        for (name, output) in [("shared", core), ("written", written), ("voice", voice)] {
            let attachment = XCTAttachment(string: output)
            attachment.name = "rendered-prompt-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testDisplayNameFillsOnlyTheOpeningIdentity() throws {
        let agent = promptFixture(header: #"{"schema":1,"presentation":{"voice":"voice.md"}}"#,
                                  body: "You are {{app_name}}.\n\n## Response\n\nKeep {{app_name}} here.")
        let voice = promptFixture(header: #"{"schema":1,"response":"append"}"#,
                                  body: "You are {{app_name}}, the voice assistant.\n\n## Response\n\nSpeak naturally.")
        let prompts = try PromptDocuments(agent: agent, voice: voice, appName: "Nova & Co")
        XCTAssertEqual(prompts.developer, "You are Nova & Co.")
        XCTAssertEqual(prompts.written, "## Response\n\nKeep {{app_name}} here.")
        XCTAssertEqual(prompts.voice, "You are Nova & Co, the voice assistant.\n\n## Response\n\nKeep {{app_name}} here.\n\nSpeak naturally.")
    }

    private func promptFixture(header: String, body: String) -> String {
        "---\n" + header + "\n---\n\n" + body + "\n"
    }

    func testRecordingBindingFreezesContextAndRejectsWrongOrCancelledCallbacks() {
        let binding = RecordingContextBinding(), recording = UUID(), invocation = UUID()
        var context = ResponseStyleContext.recording(shortcut: true, panelVisible: false)
        binding.bind(recording, invocationID: invocation, context: nil, trace: nil, instructions: context)
        context.responseMode = .conversation
        XCTAssertNil(binding.take(UUID()))
        let accepted = binding.take(recording)
        XCTAssertEqual(accepted?.instructions.responseMode, .voiceAssistant)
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
            XCTAssertEqual(error as? CodexAgentError, .localRequestFailed("This agent does not support response instructions."))
        }
    }

    func testHistoryHidesOnlyRecognizedInstructionPacketsAndKeepsUserText() throws {
        let literal = AgentInstructions.responsePrefix + "user-written ordinary text"
        let currentPacket = try AgentInstructions.responseInput(for: .init(responseMode: .voiceAssistant))
        let legacyText = "Companion response instructions:\n" +
            String(try XCTUnwrap(currentPacket["text"].string).dropFirst(AgentInstructions.responsePrefix.count))
        let value: CodexJSON = .object(["id": .string("user"), "type": .string("userMessage"), "content": .array([
            .object(["type": .string("text"), "text": .string(literal)]),
            currentPacket,
            .object(["type": .string("text"), "text": .string(legacyText)]),
            .object(["type": .string("text"), "text": .string("Actual request")])
        ])])
        let row = try XCTUnwrap(CodexTimelineProjection.item(value, turnID: "turn"))
        XCTAssertEqual(row.text, literal + "\n\nActual request")
        XCTAssertFalse(AgentInstructions.isResponseInput(AgentInstructions.responsePrefix + "{\"version\":99}"))
    }

    func testActualRecordingPathFreezesModeAcrossPanelChangesAndSuppressesCancelledOrEmptyInput() async throws {
        for (visibleAtStart, manual) in [(false, false), (true, false), (false, true)] {
            let suite = "Instructions." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let worker = InstructionWorker(), voice = InstructionVoice()
            let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
            let app = AppCoordinator(voiceHandler: voice, display: .init(phase: .listening), agent: agent, setup: .completedFixture())
            app.attachWindowContext = false
            if visibleAtStart { app.showConversation() }
            if manual { app.toggleManualRecording() } else { app.keyDown() }
            XCTAssertTrue(worker.contexts.isEmpty, "Preparation must not start a model turn")
            app.toggleSidePanel() // Presentation after capture cannot change the frozen mode.
            let recording = try XCTUnwrap(voice.recordingID)
            app.keyUp()
            app.testVoiceTranscript("Fixture request", recordingID: recording)
            await settle { worker.contexts.count == 1 }
            XCTAssertEqual(worker.contexts.first?.responseMode, !visibleAtStart && !manual ? .voiceAssistant : .conversation)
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

    func testStandaloneShortcutPreviewsInEditorWithoutCreatingAMessageOrChangingTheDraft() async throws {
        let suite = "NotchVoicePreview." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let worker = InstructionWorker(), voice = InstructionVoice()
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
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
        XCTAssertTrue(worker.contexts.isEmpty)
        app.keyUp()
        app.testVoiceTranscript("Final words", recordingID: recording)
        await settle { worker.contexts.count == 1 }
        XCTAssertEqual(composer.text, "Unsent draft")
        XCTAssertEqual(worker.contexts.count, 1)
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
private final class InstructionWorker: CodexRunning {
    var contexts: [ResponseStyleContext] = []
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        XCTFail("Instruction context was lost at the worker boundary"); return ("", "fixture")
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL,
             instructions: ResponseStyleContext, onDelta: @escaping @MainActor (String) -> Void,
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
