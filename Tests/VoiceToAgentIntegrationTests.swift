import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Crosses the real capture lifecycle, provider controller, Codex coordinator
/// and presentation selector. Only microphone, cloud and Codex transports are
/// simulated: no TCC prompts, network traffic or agent processes are started.
@MainActor
final class VoiceToAgentIntegrationTests: XCTestCase {
    func testRawCodexDeltasReachSpeechHookBeforeFinalAnswer() async {
        let worker = IntegrationCodexWorker(reply: "This answer can begin speaking now.")
        var raw = [String]()
        var finals = [String]()
        let agent = CodexAgentCoordinator(
            defaults: isolatedDefaults(), makeWorker: { worker },
            onRawDelta: { raw.append($0) },
            onCompleted: { finals.append($0) },
            publish: { _ in }
        )
        agent.submit("Explain this")
        await wait { agent.display.phase == .completed }
        XCTAssertEqual(raw, ["This answer can begin speaking now."])
        XCTAssertEqual(finals, ["This answer can begin speaking now."])
        agent.newConversation()
    }

    func testInterruptedCodexCannotDeliverLateSpeechText() async {
        let worker = IntegrationCodexWorker(reply: "Stale text", paused: true)
        var raw = [String]()
        var finals = [String]()
        let agent = CodexAgentCoordinator(
            defaults: isolatedDefaults(), makeWorker: { worker },
            onRawDelta: { raw.append($0) },
            onCompleted: { finals.append($0) },
            publish: { _ in }
        )
        agent.submit("A question")
        await wait { worker.hasStarted }
        agent.interrupt()
        worker.emitLate("Stale text")
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(worker.wasStopped)
        XCTAssertTrue(raw.isEmpty)
        XCTAssertTrue(finals.isEmpty)
        agent.newConversation()
    }

    func testGroqPressReleaseTranscriptionStartsCodexAndPublishesAnswer() async {
        let mic = IntegrationMicrophone()
        let worker = IntegrationCodexWorker(reply: "I can explain Swift actors.")
        let defaults = isolatedDefaults()
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        var submitted = [String]()
        let voice = VoiceSessionController(
            recorder: mic,
            provider: IntegrationGroqTranscriber(transcript: "Explain Swift actors"),
            publish: { _ in },
            onFinalTranscript: { text, recordingID in
                XCTAssertEqual(recordingID, mic.lastStartedID)
                submitted.append(text)
                agent.submit(text)
            }
        )

        voice.press()
        await wait { mic.started }
        mic.emit(.frames(duration: 1, rms: 0.2, hasSignal: true))
        XCTAssertEqual(voice.display.phase, .listening)
        XCTAssertTrue(activityFixture(voice: voice.display,
            agent: agent.display).phase == .listening)

        voice.release()
        XCTAssertTrue(mic.halted, "Release must stop hardware before provider/agent awaits")
        await wait { agent.display.phase == .completed }
        XCTAssertEqual(submitted, ["Explain Swift actors"])
        XCTAssertEqual(worker.seenPrompt, "Explain Swift actors")
        XCTAssertEqual(agent.display.answer, "I can explain Swift actors.")
        let content = activityFixture(voice: voice.display, agent: agent.display)
        XCTAssertEqual(content.phase, .completed)
        XCTAssertEqual(content.responsePreview, "I can explain Swift actors.")
        voice.cancel()
        agent.newConversation()
    }

    func testGeminiStreamingReleaseFinalizesIntoCodexWithoutDuplicateSubmission() async {
        let mic = IntegrationMicrophone()
        let channel = IntegrationLiveChannel(final: "Explain protocol witnesses")
        let worker = IntegrationCodexWorker(reply: "A protocol witness connects conformance to an implementation.")
        let defaults = isolatedDefaults()
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }) { _ in }
        var delivered = [String]()
        let voice = StreamingVoiceController(
            recorder: mic, provider: IntegrationGeminiProvider(channel: channel),
            publish: { _ in },
            onFinalTranscript: { text, recordingID in
                XCTAssertEqual(recordingID, mic.lastStartedID)
                delivered.append(text)
                agent.submit(text)
            }
        )

        voice.press()
        await wait { mic.started }
        mic.emit(.frames(duration: 0.2, rms: 0.3, hasSignal: true,
                         pcm: Data(repeating: 7, count: 6_400)))
        voice.release()
        XCTAssertTrue(mic.halted)
        await wait { agent.display.phase == .completed }
        XCTAssertEqual(delivered, ["Explain protocol witnesses"])
        XCTAssertEqual(worker.seenPrompt, delivered.first)
        let uploadedBytes = await channel.totalBytes
        XCTAssertEqual(uploadedBytes, mic.fixture.frameCount * 2,
                       "Live chunks plus resampler tail must reconstruct the complete clip")
        XCTAssertEqual(activityFixture(voice: voice.display,
            agent: agent.display).phase, .completed)
        voice.cancel()
        agent.newConversation()
    }

    func testRapidNewPressSteersWithoutInterruptingCodex() async {
        let mic = IntegrationMicrophone()
        let original = IntegrationCodexWorker(reply: "Obsolete answer", paused: true)
        let agent = CodexAgentCoordinator(defaults: isolatedDefaults(), makeWorker: { original }) { _ in }
        let voice = VoiceSessionController(
            recorder: mic,
            provider: IntegrationGroqTranscriber(transcript: "Question"),
            publish: { _ in },
            onFinalTranscript: { text, _ in agent.submit(text) }
        )

        voice.press()
        await wait { mic.started }
        guard let previousID = voice.currentSession else {
            return XCTFail("Recording must own a session ID")
        }
        mic.emit(.frames(duration: 1, rms: 0.2, hasSignal: true))
        voice.release()
        await wait { original.hasStarted && agent.display.phase == .working }

        // Recording alone does not mean Stop Codex.
        voice.press()
        await wait { mic.started && voice.currentSession != previousID }
        XCTAssertFalse(original.wasStopped)
        mic.emit(.failure(.interrupted), for: previousID)
        XCTAssertNotEqual(voice.display.phase, .failed,
                          "Late events from the preceding press must not fail the new session")
        mic.emit(.frames(duration: 1.1, rms: 0.2, hasSignal: true))
        voice.release()
        await wait { original.directions == ["Question"] }
        XCTAssertTrue(agent.display.queuedQuestions.isEmpty)
        XCTAssertEqual(agent.display.phase, .working)
        original.completeAndContinue()
        await wait { agent.display.phase == .completed }
        XCTAssertEqual(agent.display.answer, "Obsolete answer")
        XCTAssertEqual(agent.display.phase, .completed)
        XCTAssertFalse(agent.display.answer.contains("obsolete"))
        voice.cancel()
        agent.newConversation()
    }

    func testGeminiMicrophoneInterruptionNeverSubmitsAQuestion() async {
        let mic = IntegrationMicrophone()
        let channel = IntegrationLiveChannel(final: "Should not be submitted")
        var submissions = [String]()
        let voice = StreamingVoiceController(
            recorder: mic, provider: IntegrationGeminiProvider(channel: channel),
            publish: { _ in },
            onFinalTranscript: { text, _ in submissions.append(text) }
        )
        voice.press()
        await wait { mic.started }
        mic.emit(.failure(.interrupted))
        XCTAssertEqual(voice.display.phase, .failed)
        XCTAssertTrue(mic.halted)
        XCTAssertFalse(voice.display.microphoneActive)
        XCTAssertTrue(submissions.isEmpty)
        XCTAssertEqual(activityFixture(voice: voice.display,
            agent: CodexAgentDisplay(phase: .completed, answer: "Old answer")).phase, .failed)

        voice.press()
        await wait { mic.started }
        mic.emit(.frames(duration: 0.2, rms: 0.2, hasSignal: true,
                         pcm: Data(repeating: 1, count: 6_400)))
        voice.release()
        await wait { voice.display.phase == .ready }
        XCTAssertEqual(submissions, ["Should not be submitted"])
        voice.cancel()
    }

    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "companion-integration-\(UUID().uuidString)")!
    }

    private func wait(
        _ condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out waiting for cross-component pipeline", file: file, line: line)
    }
}

@MainActor
private final class IntegrationMicrophone: VoiceCapturing {
    private(set) var lastStartedID: UUID?
    var started: Bool { activeID != nil }
    private var activeID: UUID?
    private var callbacks: [UUID: @MainActor @Sendable (MicrophoneEvent) -> Void] = [:]
    private(set) var halted = false
    let fixture = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 16_000))

    func start(sessionID: UUID,
               onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        activeID = sessionID
        lastStartedID = sessionID
        halted = false
        callbacks[sessionID] = onEvent
    }
    func emit(_ event: MicrophoneEvent) {
        guard let activeID else { return }
        callbacks[activeID]?(event)
    }
    func emit(_ event: MicrophoneEvent, for id: UUID?) {
        guard let id else { return }
        callbacks[id]?(event)
    }
    func snapshot(lastSeconds: Double?) async -> AudioClip? { fixture }
    func halt(sessionID: UUID) {
        if activeID == sessionID { halted = true }
    }
    func stop(sessionID: UUID) async -> AudioClip? {
        guard activeID == sessionID else { return nil }
        halted = true
        activeID = nil
        return fixture
    }
    func abort(sessionID: UUID) {
        guard activeID == sessionID else { return }
        halted = true
        activeID = nil
    }
}

private struct IntegrationGroqTranscriber: TranscriptionProvider {
    let transcript: String
    var configurationIssue: TranscriptionError? { nil }
    func transcribe(_ clip: AudioClip, purpose: TranscriptPurpose,
                    language: String?) async throws -> String { transcript }
}

private struct IntegrationGeminiProvider: LiveTranscriptionProvider {
    let channel: IntegrationLiveChannel
    var configurationIssue: TranscriptionError? { nil }
    func connect(sessionID: UUID,
                 onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void)
        async throws -> any LiveTranscriptionChannel { channel }
}

private actor IntegrationLiveChannel: LiveTranscriptionChannel {
    private let finalText: String
    private var byteCount = 0
    var totalBytes: Int { byteCount }
    init(final: String) { self.finalText = final }
    func sendPCM(_ bytes: Data) async throws { byteCount += bytes.count }
    func finish() async throws -> LiveTranscriptionResult { .transcript(finalText) }
    func cancel() async {}
}

@MainActor
private final class IntegrationCodexWorker: CodexRunning {
    var directions: [String] = []
    private var content: (@MainActor (CodexClientEvent) -> Void)?
    func observeContent(_ handler: @escaping @MainActor (CodexClientEvent) -> Void) { content = handler }
    func steer(expectedTurnID: String, inputID: UUID, prompt: String, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment], skills: [CodexSkill], workspace: URL, instructions: CompanionInstructionContext, onDispatched: @escaping @MainActor () -> Void) async throws {
        directions.append(prompt); onDispatched()
    }

    let reply: String
    var paused: Bool
    private(set) var hasStarted = false
    private(set) var wasStopped = false
    private(set) var seenPrompt: String?
    private var callback: (@MainActor (String) -> Void)?
    private var pending: CheckedContinuation<(text: String, threadID: String), Error>?

    init(reply: String, paused: Bool = false) {
        self.reply = reply
        self.paused = paused
    }

    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL, onDelta: @escaping @MainActor (String) -> Void,
             onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        seenPrompt = prompt
        hasStarted = true
        callback = onDelta
        content?(.inputSent); content?(.turnStarted("integration-turn"))
        onWorking()
        if paused {
            return try await withCheckedThrowingContinuation { pending = $0 }
        }
        onDelta(reply)
        return (reply, "integration-thread")
    }

    func emitLate(_ value: String) { callback?(value) }
    func completeAndContinue() {
        paused = false
        let waiter = pending; pending = nil
        waiter?.resume(returning: (reply, "integration-thread"))
    }
    func stop() {
        wasStopped = true
        pending?.resume(throwing: CodexAgentError.interrupted)
        pending = nil
    }
}
