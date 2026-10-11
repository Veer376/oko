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
    @Published private(set) var shortcutStatus: ModifierHotkeyStatus = .unavailable
    @Published private(set) var responseShortcutRegistered = false
    @Published private(set) var shortcutDiagnostics = ModifierHotkeyDiagnostics()
    @Published private(set) var isRecordingHeld = false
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
    private lazy var responseHotkey = ResponseHotkeyMonitor { [weak self] in
        self?.onResponseShortcut()
    }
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
    private lazy var agent = CodexAgentCoordinator { [weak self] next in
        guard let self else { return }
        agentDisplay = next
        refreshOverlay()
    }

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
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.didWakeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    func keyDown() {
        guard !shortcutHeld else { return }
        // One trace spans the shortcut, microphone, transcription and Codex.
        agent.interrupt()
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
        agent.interrupt()
        agent.dismiss()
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
        agent.submit(question, trace: activeTrace)
    }

    func submitTypedToCodex(_ question: String) {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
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
        agent.interrupt()
        refreshOverlay()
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

    private func refreshOverlay() {
        pill.show(voiceDisplay, agent: agentDisplay)
    }

    @objc private func resetAfterSleep(_ notification: Notification) {
        reset()
        if notification.name == NSWorkspace.didWakeNotification { shortcut.start() }
    }
}
