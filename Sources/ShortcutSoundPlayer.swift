import AppKit
import Foundation
import OSLog

/// Plays short, low-volume cues for global shortcut transitions and canvas/screen-mark events.
///
/// Shortcut cues keep macOS system sounds (`Tink`, `Pop`, `Bottle`). Canvas and screen-mark
/// cues play bundled 48 kHz mono WAV files from `Resources/Sounds/`, gated by:
/// - macOS "Play user interface sound effects" (`com.apple.sound.uiaudio.enabled`)
/// - Oko's "Sounds" preference (`Companion.soundsEnabled`, default on)
/// - Pacing: at most one cue every 350 ms globally, and the same cue skipped within 1.5 s
/// - Microphone capture: skipped while capture is active so cues never trigger speech detection
///
/// Inside a hands-free conversation every cue plays at `conversationLevel`: there the shortcut
/// cues come with every turn, not once per question.
@MainActor
final class ShortcutSoundPlayer {
    private static let logger = Logger(subsystem: "dev.macvoicecompanion.prototype", category: "SoundCues")
    static let globalCooldownSeconds: TimeInterval = 0.35
    static let perCueCooldownSeconds: TimeInterval = 1.5
    static let conversationLevel: Float = 0.5
    static let okoSoundsPreferenceKey = "Companion.soundsEnabled"

    enum Cue: String, CaseIterable, Equatable, Sendable {
        /// Command+Option engaged to start voice capture.
        case press
        /// Both Command and Option released to submit capture.
        case release
        /// Extra modifier or key invalidated capture, or a hands-free conversation was left.
        case cancel
        /// A new canvas appears (not on later parts or re-render).
        case canvasOpen
        /// The user closes a canvas, or Oko dismisses it.
        case canvasClose
        /// A screen mark (`ring`, `arrow`, `point_cursor`) lands on the screen.
        case markLand
        /// Audition-only replacements for shortcut cues (not wired to the shortcut).
        case listenStart
        case listenEnd
        case listenCancel

        var systemSoundName: NSSound.Name? {
            switch self {
            case .press: NSSound.Name("Tink")
            case .release: NSSound.Name("Pop")
            case .cancel: NSSound.Name("Bottle")
            case .canvasOpen, .canvasClose, .markLand, .listenStart, .listenEnd, .listenCancel: nil
            }
        }

        var bundledFileName: String? {
            switch self {
            case .press, .release, .cancel: nil
            case .canvasOpen: "canvasOpen.wav"
            case .canvasClose: "canvasClose.wav"
            case .markLand: "markLand.wav"
            case .listenStart: "listenStart.wav"
            case .listenEnd: "listenEnd.wav"
            case .listenCancel: "listenCancel.wav"
            }
        }

        /// True for canvas and screen-mark cues that obey pacing, settings, and mic-open rules.
        var isCanvasCue: Bool { bundledFileName != nil }

        var assetLabel: String {
            if let file = bundledFileName { return "Sounds/\(file)" }
            return systemSoundName ?? rawValue
        }

        var volume: Float {
            switch self {
            case .press: 0.30
            case .release: 0.35
            case .cancel: 0.30
            // Bundled WAV files are pre-mastered to their target dBFS (-22 / -24 / -26).
            case .canvasOpen, .canvasClose, .markLand, .listenStart, .listenEnd, .listenCancel: 1.0
            }
        }
    }

    private let isEnabled: Bool
    private let loadSound: (NSSound.Name) -> NSSound?
    private let loadBundledSound: (String) -> NSSound?
    private let now: () -> TimeInterval
    private let systemUISoundsEnabled: () -> Bool
    private let okoSoundsEnabled: () -> Bool
    private let isMicrophoneOpen: () -> Bool
    private let isInConversation: () -> Bool
    private let playSoundInstance: (NSSound) -> Bool
    private let onEvent: ((Cue, String, Float, Bool, String?) -> Void)?
    private var cache: [Cue: NSSound] = [:]
    private var lastGlobalCueTime: TimeInterval?
    private var lastCueTime: [Cue: TimeInterval] = [:]

    init(
        enabled: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
        preload: Bool = true,
        loadSound: @escaping (NSSound.Name) -> NSSound? = { NSSound(named: $0)?.copy() as? NSSound },
        loadBundledSound: @escaping (String) -> NSSound? = ShortcutSoundPlayer.defaultBundledSoundLoader,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        systemUISoundsEnabled: @escaping () -> Bool = ShortcutSoundPlayer.readSystemUISoundsEnabled,
        okoSoundsEnabled: @escaping () -> Bool = { true },
        isMicrophoneOpen: @escaping () -> Bool = { false },
        isInConversation: @escaping () -> Bool = { false },
        playSoundInstance: @escaping (NSSound) -> Bool = { sound in
            if sound.isPlaying { sound.stop() }
            sound.currentTime = 0
            return sound.play()
        },
        onEvent: ((Cue, String, Float, Bool, String?) -> Void)? = nil
    ) {
        self.isEnabled = enabled
        self.loadSound = loadSound
        self.loadBundledSound = loadBundledSound
        self.now = now
        self.systemUISoundsEnabled = systemUISoundsEnabled
        self.okoSoundsEnabled = okoSoundsEnabled
        self.isMicrophoneOpen = isMicrophoneOpen
        self.isInConversation = isInConversation
        self.playSoundInstance = playSoundInstance
        self.onEvent = onEvent
        if enabled, preload {
            for cue in Cue.allCases {
                _ = cachedSound(for: cue)
            }
        }
    }

    nonisolated static func readSystemUISoundsEnabled() -> Bool {
        if let value = CFPreferencesCopyAppValue(
            "com.apple.sound.uiaudio.enabled" as CFString,
            kCFPreferencesAnyApplication
        ) {
            if let boolVal = value as? Bool { return boolVal }
            if let numVal = value as? NSNumber { return numVal.intValue != 0 }
        }
        return true
    }

    nonisolated private static func defaultBundledSoundLoader(_ fileName: String) -> NSSound? {
        let stem = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        if let url = Bundle.main.url(forResource: stem, withExtension: ext, subdirectory: "Sounds") {
            return NSSound(contentsOf: url, byReference: false)
        }
        if let url = Bundle.main.url(forResource: stem, withExtension: ext) {
            return NSSound(contentsOf: url, byReference: false)
        }
        return nil
    }

    @discardableResult
    func play(_ cue: Cue) -> Bool {
        guard isEnabled else {
            record(cue, played: false, reason: "disabled")
            return false
        }
        if cue.isCanvasCue {
            guard systemUISoundsEnabled() else {
                record(cue, played: false, reason: "systemUISoundsOff")
                return false
            }
            guard okoSoundsEnabled() else {
                record(cue, played: false, reason: "okoSoundsOff")
                return false
            }
            guard !isMicrophoneOpen() else {
                record(cue, played: false, reason: "microphoneOpen")
                return false
            }
            let t = now()
            if let lastSame = lastCueTime[cue], (t - lastSame) < Self.perCueCooldownSeconds {
                record(cue, played: false, reason: "perCueCooldown")
                return false
            }
            if let lastAny = lastGlobalCueTime, (t - lastAny) < Self.globalCooldownSeconds {
                record(cue, played: false, reason: "globalCooldown")
                return false
            }
            guard let sound = cachedSound(for: cue) else {
                record(cue, played: false, reason: "missingAsset")
                return false
            }
            sound.volume = volume(of: cue)
            let started = playSoundInstance(sound)
            if started {
                lastGlobalCueTime = t
                lastCueTime[cue] = t
            }
            record(cue, played: started, reason: started ? nil : "playbackFailed")
            return started
        }
        guard let sound = cachedSound(for: cue) else {
            record(cue, played: false, reason: "missingAsset")
            return false
        }
        sound.volume = volume(of: cue)
        let started = playSoundInstance(sound)
        record(cue, played: started, reason: started ? nil : "playbackFailed")
        return started
    }

    private func volume(of cue: Cue) -> Float {
        cue.volume * (isInConversation() ? Self.conversationLevel : 1)
    }

    private func record(_ cue: Cue, played: Bool, reason: String?) {
        let volume = volume(of: cue)
        if played {
            Self.logger.notice("soundCue played cue=\(cue.rawValue, privacy: .public) file=\(cue.assetLabel, privacy: .public) volume=\(volume, format: .fixed(precision: 3))")
        } else if cue.isCanvasCue {
            Self.logger.notice("soundCue skipped cue=\(cue.rawValue, privacy: .public) file=\(cue.assetLabel, privacy: .public) volume=\(volume, format: .fixed(precision: 3)) reason=\(reason ?? "unknown", privacy: .public)")
        }
        onEvent?(cue, cue.assetLabel, volume, played, reason)
    }

    private func cachedSound(for cue: Cue) -> NSSound? {
        if let existing = cache[cue] { return existing }
        let loaded: NSSound?
        if let file = cue.bundledFileName {
            loaded = loadBundledSound(file)
        } else if let sys = cue.systemSoundName {
            loaded = loadSound(sys)
        } else {
            loaded = nil
        }
        guard let loaded else { return nil }
        loaded.volume = cue.volume
        cache[cue] = loaded
        return loaded
    }
}
