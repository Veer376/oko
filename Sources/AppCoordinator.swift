import AppKit
import Combine
import KeyboardShortcuts

/// Bridges the registered shortcut to the single voice session owner.
@MainActor
final class AppCoordinator: NSObject, ObservableObject {
    @Published private(set) var voiceDisplay = VoiceDisplay()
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

    private var voiceController: (any VoiceInteractionHandling)?
    private var voice: any VoiceInteractionHandling {
        if let voiceController { return voiceController }
        let publish: @MainActor (VoiceDisplay) -> Void = { [weak self] next in
            guard let self else { return }
            voiceDisplay = next
            if next.isVisible { pill.show(next) } else { pill.hide() }
        }
        let controller: any VoiceInteractionHandling
        switch selectedProvider {
        case .gemini:
            controller = GeminiVoiceController(
                recorder: MicrophoneCapture(), provider: GeminiLiveProvider(), publish: publish
            )
        case .groq:
            controller = VoiceSessionController(
                recorder: MicrophoneCapture(), provider: GroqWhisperProvider(), publish: publish
            )
        }
        voiceController = controller
        return controller
    }

    override init() {
        super.init()
        _ = voice
        KeyboardShortcuts.onKeyDown(for: .pushToTalk) { [weak self] in
            self?.keyDown()
        }
        KeyboardShortcuts.onKeyUp(for: .pushToTalk) { [weak self] in
            self?.keyUp()
        }
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.didWakeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(resetAfterSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    func keyDown() {
        guard !shortcutHeld else { return }
        shortcutHeld = true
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
        }
    }

    func keyUp() {
        guard shortcutHeld else { return }
        shortcutHeld = false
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
        voice.cancel()
    }

    @objc private func resetAfterSleep() {
        reset()
    }
}
