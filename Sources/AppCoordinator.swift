import AppKit
import Combine

/// Bridges the registered shortcut to the single voice session owner.
@MainActor
final class AppCoordinator: NSObject, ObservableObject {
    private var conversationTraceID = UUID()
    private var activeTrace: InteractionTraceSession?
    private var shortcutMonitorTrace: InteractionTraceSession?
    @Published private(set) var voiceDisplay = VoiceDisplay()
    @Published private(set) var agentDisplay = CodexAgentDisplay()
    @Published private(set) var speechWarning: String?
    @Published private(set) var codexAccountMessage: String?
    @Published var speakResponses: Bool = (
        UserDefaults.standard.object(forKey: "speakResponses") as? Bool ?? true
    ) {
        didSet {
            guard oldValue != speakResponses else { return }
            UserDefaults.standard.set(speakResponses, forKey: "speakResponses")
            if !speakResponses { speech.cancel() }
            speechWarning = nil
            refreshOverlay()
        }
    }
    @Published private(set) var shortcutStatus: ModifierHotkeyStatus = .unavailable
    @Published private(set) var responseShortcutRegistered = false
    @Published private(set) var shortcutDiagnostics = ModifierHotkeyDiagnostics()
    @Published private(set) var isRecordingHeld = false
    @Published var keepCompanionVisible = UserDefaults.standard.bool(forKey: "keepCompanionVisible") {
        didSet {
            guard oldValue != keepCompanionVisible else { return }
            UserDefaults.standard.set(keepCompanionVisible, forKey: "keepCompanionVisible")
            pillLifetime.setKeepVisible(keepCompanionVisible, isBusy: isInteractionActive)
            refreshOverlay()
        }
    }
    @Published var selectedProvider: VoiceProviderChoice = VoiceProviderChoice(
        rawValue: UserDefaults.standard.string(forKey: "transcriptionProvider") ?? ""
    ) ?? .gemini {
        didSet {
            guard oldValue != selectedProvider else { return }
            reset()
            voiceController = nil
            UserDefaults.standard.set(selectedProvider.rawValue, forKey: "transcriptionProvider")
        }
    }
    private let pill = PillPanelController()
    private var pillLifetime = PillVisibilityLifetime(
        keepVisible: UserDefaults.standard.bool(forKey: "keepCompanionVisible")
    )
    private var pillDismissTask: Task<Void, Never>?
    private lazy var responseHotkey = ResponseHotkeyMonitor { [weak self] in
        self?.onResponseShortcut()
    }
    private lazy var workspaceEvents = WorkspaceLifecycleMonitor(
        onReset: { [weak self] in self?.reset() },
        onWake: { [weak self] in self?.shortcut.start() }
    )
    private var holdLimitTask: Task<Void, Never>?
    private var shortcutHeld = false
    private var manualRecording = false
    private lazy var shortcut = ModifierHotkeyMonitor(
        onDown: { [weak self] in
            guard let self, !self.manualRecording else { return }
            self.keyDown()
        },
        onUp: { [weak self] in
            guard let self, !self.manualRecording else { return }
            self.keyUp()
        },
        onCancelled: { [weak self] in self?.reset() },
        onStatus: { [weak self] status in
            guard let self else { return }
            shortcutStatus = status
            shortcutMonitorTrace?.event(status == .ready
                ? .shortcutPollingStarted : .shortcutPollingUnavailable)
        },
        onDiagnostics: { [weak self] diagnostics in self?.shortcutDiagnostics = diagnostics }
    )
    private lazy var speech = SpeechCoordinator(
        onPlaying: { [weak self] active in
            guard let self else { return }
            pill.setSpeakingAudio(active: active)
            refreshOverlay()
        },
        onWarning: { [weak self] warning in self?.speechWarning = warning }
    )
    private lazy var agent: CodexAgentCoordinator = CodexAgentCoordinator(
        onRawDelta: { [weak self] delta in self?.speech.receive(delta: delta) },
        onCompleted: { [weak self] finalText in self?.speech.complete(finalText: finalText) },
        onFailed: { [weak self] in self?.speech.cancel() },
        onStarted: { [weak self] in
            guard let self else { return }
            if speakResponses { speech.begin() } else { speech.cancel() }
        },
        publish: { [weak self] next in
            guard let self else { return }
            agentDisplay = next
            refreshOverlay()
        }
    )

    private var voiceController: (any VoiceInteractionHandling)?
    private var voice: any VoiceInteractionHandling {
        if let voiceController { return voiceController }
        let publish: @MainActor (VoiceDisplay) -> Void = { [weak self] next in
            guard let self else { return }
            voiceDisplay = next
            refreshOverlay()
        }
        let transcriptReady: @MainActor (String) -> Void = { [weak self] text in
            self?.submitToCodex(text)
        }
        let controller: any VoiceInteractionHandling
        switch selectedProvider {
        case .gemini:
            controller = GeminiVoiceController(
                recorder: MicrophoneCapture(), provider: GeminiLiveProvider(),
                publish: publish, onFinalTranscript: transcriptReady
            )
        case .groq:
            controller = VoiceSessionController(
                recorder: MicrophoneCapture(), provider: GroqWhisperProvider(),
                publish: publish, onFinalTranscript: transcriptReady
            )
        }
        voiceController = controller
        return controller
    }

    override init() {
        super.init()
        _ = voice
        _ = agent
        shortcut.start()
        _ = responseHotkey
        responseShortcutRegistered = responseHotkey.isRegistered
        refreshOverlay()
        // A launch-level trace exists even when no shortcut is recognized;
        // pair it with the existing polling/chord counters in the menu.
        shortcutMonitorTrace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID,
            provider: "shortcut-monitor", trigger: .system
        )
        shortcutMonitorTrace?.event(shortcutStatus == .ready
            ? .shortcutPollingStarted : .shortcutPollingUnavailable)
        _ = workspaceEvents
    }

    func keyDown() {
        guard !shortcutHeld else { return }
        // Stop local audio at the very start of the shortcut callback: overlay
        // layout and other work must never delay audible interruption.
        speech.cancel()
        beginTemporaryPillPresentation()
        // One trace spans the shortcut, microphone, transcription and Codex.
        speechWarning = nil
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: selectedProvider.rawValue,
            trigger: manualRecording ? .menu : .shortcut
        )
        activeTrace = trace
        trace.event(manualRecording ? .manualStart : .shortcutPressed)
        voice.setTrace(trace)
        shortcutHeld = true
        isRecordingHeld = true
        agent.dismiss()
        voice.press()
        holdLimitTask?.cancel()
        holdLimitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(WAVEncoding.maxSeconds))
            guard !Task.isCancelled, let self else { return }
            if voiceDisplay.phase == .listening || voiceDisplay.phase == .preparing {
                voice.interruptForLimit()
            }
            // Lost key-up: prevent permanent lockout after the maximum hold.
            shortcutHeld = false
            manualRecording = false
            isRecordingHeld = false
            shortcut.resetHeldState()
            refreshOverlay()
        }
    }

    func keyUp() {
        guard shortcutHeld else { return }
        activeTrace?.event(manualRecording ? .manualStop : .shortcutReleased)
        shortcutHeld = false
        isRecordingHeld = false
        holdLimitTask?.cancel()
        voice.release()
    }

    func reset() {
        if shortcutHeld {
            activeTrace?.event(.interactionCancelled, failure: .shortcutReset)
        }
        holdLimitTask?.cancel()
        shortcutHeld = false
        manualRecording = false
        isRecordingHeld = false
        shortcut.resetHeldState()
        voice.cancel()
        speech.cancel()
        agent.resetRuntime()
        agent.dismiss()
        pillLifetime.resetTransient()
        refreshOverlay()
    }

    func toggleManualRecording() {
        if isRecordingHeld {
            keyUp()
            manualRecording = false
        } else {
            shortcut.resetHeldState()
            manualRecording = true
            keyDown()
        }
    }

    func retryShortcut() {
        shortcut.start()
    }

    func checkShortcutAccess() {
        shortcut.refreshAuthorization()
    }

    func submitToCodex(_ question: String) {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        beginTemporaryPillPresentation()
        agent.submit(question, trace: activeTrace)
    }

    func submitTypedToCodex(_ question: String) {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        beginTemporaryPillPresentation()
        activeTrace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID,
            provider: "codex", trigger: .typedQuestion
        )
        agent.submit(question, trace: activeTrace)
    }

    func copyInteractionTrace() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(InteractionTraceStore.shared.latestTimeline(), forType: .string)
    }

    func revealInteractionTrace() {
        NSWorkspace.shared.activateFileViewerSelecting([
            InteractionTraceStore.shared.directory
        ])
    }

    func stopAnswer() {
        speech.cancel()
        agent.interrupt()
        refreshOverlay()
    }

    func resumeCodexQueue() { agent.resumeQueue() }
    func clearCodexQueue() { agent.clearQueue() }
    func signInToCodex() {
        codexAccountMessage = "Opening Codex sign-in…"
        Task {
            do {
                let url = try await agent.signIn()
                NSWorkspace.shared.open(url)
                codexAccountMessage = "Finish sign-in in your browser, then submit your request."
            } catch {
                codexAccountMessage = (error as? CodexAgentError)?.userMessage ?? "Codex sign-in could not start."
            }
        }
    }
    func quit() {
        reset()
        Task { await agent.shutdown(); NSApplication.shared.terminate(nil) }
    }

    func toggleExpandedResponse() {
        onResponseShortcut()
    }

    private func onResponseShortcut() {
        // Separate from Command+Option PTT; opening a response must not cancel
        // or otherwise change the recording state.
        pill.toggleExpanded()
    }

    func newConversation() {
        reset()
        agent.newConversation()
        activeTrace?.event(.conversationRestarted)
        conversationTraceID = UUID()
        activeTrace = nil
    }

    private var isInteractionActive: Bool {
        if shortcutHeld || speech.isBusy { return true }
        switch voiceDisplay.phase {
        case .preparing, .listening, .finalizing: return true
        case .idle, .demo, .ready, .failed: break
        }
        switch agentDisplay.phase {
        case .connecting, .working, .stopping: return true
        case .idle, .completed, .interrupted, .failed: return false
        }
    }

    private func beginTemporaryPillPresentation() {
        pillLifetime.beginInteraction()
        refreshOverlay()
    }

    private func refreshOverlay() {
        if pillLifetime.isVisible {
            pill.show(voiceDisplay, agent: agentDisplay)
        } else {
            pill.hide()
        }

        // A finished reply or error stays visible briefly, but an active
        // recording or streaming answer is never hidden by the idle timer.
        guard pillLifetime.needsIdleDismissal(isBusy: isInteractionActive) else {
            pillDismissTask?.cancel()
            pillDismissTask = nil
            return
        }
        guard pillDismissTask == nil else { return }
        let generation = pillLifetime.generation
        pillDismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            pillDismissTask = nil
            pillLifetime.dismissIdleInteraction(
                expectedGeneration: generation, isBusy: isInteractionActive
            )
            refreshOverlay()
        }
    }
}
