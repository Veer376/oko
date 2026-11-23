import AppKit
import Foundation

/// Plays short, low-volume macOS system cues for global shortcut transitions.
///
/// Each cue caches its own copied `NSSound` instance so rapid press -> release
/// transitions overlap cleanly without mutating AppKit's shared named sound,
/// while re-triggering the same cue restarts immediately from time zero.
@MainActor
final class ShortcutSoundPlayer {
    enum Cue: CaseIterable, Equatable {
        /// Command+Option engaged to start voice capture.
        case press
        /// Hold released (including accidental single-key drop) or latched capture stopped.
        case release
        /// Extra modifier invalidated capture or Control+Option stopped the interaction.
        case cancel

        var systemSoundName: NSSound.Name {
            switch self {
            case .press: NSSound.Name("Tink")
            case .release: NSSound.Name("Pop")
            case .cancel: NSSound.Name("Bottle")
            }
        }

        var volume: Float {
            switch self {
            case .press: 0.30
            case .release: 0.35
            case .cancel: 0.30
            }
        }
    }

    private let isEnabled: Bool
    private let loadSound: (NSSound.Name) -> NSSound?
    private var cache: [Cue: NSSound] = [:]

    init(
        enabled: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
        preload: Bool = true,
        loadSound: @escaping (NSSound.Name) -> NSSound? = { NSSound(named: $0)?.copy() as? NSSound }
    ) {
        self.isEnabled = enabled
        self.loadSound = loadSound
        if enabled, preload {
            for cue in Cue.allCases {
                _ = cachedSound(for: cue)
            }
        }
    }

    @discardableResult
    func play(_ cue: Cue) -> Bool {
        guard isEnabled, let sound = cachedSound(for: cue) else { return false }
        sound.volume = cue.volume
        if sound.isPlaying {
            sound.stop()
        }
        sound.currentTime = 0
        return sound.play()
    }

    private func cachedSound(for cue: Cue) -> NSSound? {
        if let existing = cache[cue] { return existing }
        guard let loaded = loadSound(cue.systemSoundName) else { return nil }
        loaded.volume = cue.volume
        cache[cue] = loaded
        return loaded
    }
}
