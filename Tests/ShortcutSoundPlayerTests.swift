import AppKit
import XCTest
@testable import Oko

@MainActor
final class ShortcutSoundPlayerTests: XCTestCase {
    private func makeDummySound() -> NSSound? {
        // Load a real system sound copy so NSSound instance exists without playing audio.
        NSSound(named: NSSound.Name("Tink"))?.copy() as? NSSound
    }

    func testPacingThreeCanvasesAtOncePlaysOnce() {
        var now: TimeInterval = 10.0
        var played: [(ShortcutSoundPlayer.Cue, String, Float)] = []
        let player = ShortcutSoundPlayer(
            enabled: true,
            preload: false,
            loadBundledSound: { _ in self.makeDummySound() },
            now: { now },
            systemUISoundsEnabled: { true },
            okoSoundsEnabled: { true },
            isMicrophoneOpen: { false },
            playSoundInstance: { _ in true },
            onEvent: { cue, file, vol, didPlay, _ in
                if didPlay { played.append((cue, file, vol)) }
            }
        )

        XCTAssertTrue(player.play(.canvasOpen))
        now += 0.05
        XCTAssertFalse(player.play(.canvasOpen))
        now += 0.40
        XCTAssertFalse(player.play(.canvasOpen)) // within 1.5s per-cue cooldown
        XCTAssertEqual(played.count, 1)
        XCTAssertEqual(played[0].0, .canvasOpen)
        XCTAssertEqual(played[0].1, "Sounds/canvasOpen.wav")

        // After 1.5s per-cue cooldown, canvasOpen plays again.
        now += 1.20
        XCTAssertTrue(player.play(.canvasOpen))
        XCTAssertEqual(played.count, 2)
    }

    func testGlobal350msCooldownBetweenDifferentCues() {
        var now: TimeInterval = 20.0
        let player = ShortcutSoundPlayer(
            enabled: true,
            preload: false,
            loadBundledSound: { _ in self.makeDummySound() },
            now: { now },
            systemUISoundsEnabled: { true },
            okoSoundsEnabled: { true },
            isMicrophoneOpen: { false },
            playSoundInstance: { _ in true }
        )

        XCTAssertTrue(player.play(.canvasOpen))
        now += 0.20
        XCTAssertFalse(player.play(.markLand)) // < 350ms global cooldown
        now += 0.20
        XCTAssertTrue(player.play(.markLand))  // >= 350ms global cooldown
    }

    func testSettingsGateCanvasCues() {
        var systemOn = false
        var okoOn = true
        var now: TimeInterval = 30.0
        let player = ShortcutSoundPlayer(
            enabled: true,
            preload: false,
            loadBundledSound: { _ in self.makeDummySound() },
            now: { now },
            systemUISoundsEnabled: { systemOn },
            okoSoundsEnabled: { okoOn },
            isMicrophoneOpen: { false },
            playSoundInstance: { _ in true }
        )

        // System UI sound effects OFF -> nothing plays.
        XCTAssertFalse(player.play(.canvasOpen))
        XCTAssertFalse(player.play(.canvasClose))
        XCTAssertFalse(player.play(.markLand))

        // System ON, Oko Sounds OFF -> nothing plays.
        systemOn = true
        okoOn = false
        XCTAssertFalse(player.play(.canvasOpen))

        // Both ON -> plays.
        okoOn = true
        XCTAssertTrue(player.play(.canvasOpen))
        now += 0.5
        XCTAssertTrue(player.play(.canvasClose))
    }

    func testMicrophoneOpenSkipsCanvasCues() {
        var micOpen = true
        let player = ShortcutSoundPlayer(
            enabled: true,
            preload: false,
            loadBundledSound: { _ in self.makeDummySound() },
            now: { 50.0 },
            systemUISoundsEnabled: { true },
            okoSoundsEnabled: { true },
            isMicrophoneOpen: { micOpen },
            playSoundInstance: { _ in true }
        )

        XCTAssertFalse(player.play(.canvasOpen))
        micOpen = false
        XCTAssertTrue(player.play(.canvasOpen))
    }

    func testShortcutCuesKeepSystemSounds() {
        XCTAssertEqual(ShortcutSoundPlayer.Cue.press.systemSoundName, NSSound.Name("Tink"))
        XCTAssertEqual(ShortcutSoundPlayer.Cue.release.systemSoundName, NSSound.Name("Pop"))
        XCTAssertEqual(ShortcutSoundPlayer.Cue.cancel.systemSoundName, NSSound.Name("Bottle"))
        XCTAssertNil(ShortcutSoundPlayer.Cue.press.bundledFileName)
        XCTAssertEqual(ShortcutSoundPlayer.Cue.canvasOpen.bundledFileName, "canvasOpen.wav")
        XCTAssertEqual(ShortcutSoundPlayer.Cue.canvasClose.bundledFileName, "canvasClose.wav")
        XCTAssertEqual(ShortcutSoundPlayer.Cue.markLand.bundledFileName, "markLand.wav")
    }
}
