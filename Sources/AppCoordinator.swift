import AppKit
import Combine

/// Bridges the registered shortcut to the single voice session owner.
@MainActor
final class AppCoordinator: NSObject, ObservableObject {
    @Published private(set) var voiceDisplay = VoiceDisplay()
    @Published private(set) var agentDisplay = CodexAgentDisplay()
    @Published private(set) var shortcutStatus: ModifierHotkeyStatus = .unavailable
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
        onStatus: { [weak self] status in self?.shortcutStatus = status },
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
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.didWakeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    func keyDown() {
        guard !shortcutHeld else { return }
        shortcutHeld = true
        isRecordingHeld = true
        agent.interrupt()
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
        shortcutHeld = false
        isRecordingHeld = false
        holdLimitTask?.cancel()
        voice.release()
    }

    func preview() {
        holdLimitTask?.cancel()
        voice.previewUI()
    }

    func reset() {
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
        agent.submit(question)
    }

    func stopAnswer() {
        agent.interrupt()
        refreshOverlay()
    }

    func newConversation() {
        reset()
        agent.newConversation()
    }

    private func refreshOverlay() {
        if voiceDisplay.isVisible || agentDisplay.isVisible {
            pill.show(voiceDisplay, agent: agentDisplay)
        } else {
            pill.hide()
        }
    }

    @objc private func resetAfterSleep(_ notification: Notification) {
        reset()
        if notification.name == NSWorkspace.didWakeNotification { shortcut.start() }
    }
}
