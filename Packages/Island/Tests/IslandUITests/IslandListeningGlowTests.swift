import AppKit
import SwiftUI
import IslandCore
import XCTest
@testable import IslandUI

@MainActor
final class IslandListeningGlowTests: XCTestCase {
    func testGlowActivatesOnlyDuringActiveCompactCapture() {
        let preparing = IslandActivitySnapshot(id: "t1", revision: 1, phase: .preparingMicrophone, microphoneActive: false)
        XCTAssertFalse(ListeningGlowEngine.isListening(snapshot: preparing, presentation: .compact))

        let listening = IslandActivitySnapshot(id: "t1", revision: 2, phase: .listening, microphoneActive: true)
        XCTAssertTrue(ListeningGlowEngine.isListening(snapshot: listening, presentation: .compact))
        XCTAssertFalse(ListeningGlowEngine.isListening(snapshot: listening, presentation: .details))
        XCTAssertFalse(ListeningGlowEngine.isListening(snapshot: listening, presentation: .hidden))

        let sending = IslandActivitySnapshot(id: "t1", revision: 3, phase: .transcribing, microphoneActive: false)
        XCTAssertFalse(ListeningGlowEngine.isListening(snapshot: sending, presentation: .compact))

        let failed = IslandActivitySnapshot(id: "t1", revision: 4, phase: .failed, microphoneActive: false)
        XCTAssertFalse(ListeningGlowEngine.isListening(snapshot: failed, presentation: .compact))

        let attention = IslandActivitySnapshot(id: "t1", revision: 5, phase: .awaitingInput, microphoneActive: false)
        XCTAssertFalse(ListeningGlowEngine.isListening(snapshot: attention, presentation: .compact))
    }

    func testCancelBeforeMicrophoneOpensNeverShowsGlow() {
        var engine = ListeningGlowEngine()
        for _ in 0..<30 {
            engine.step(dt: 1.0 / 60.0, listening: false, inputLevel: 0.8, reducedMotion: false)
        }
        XCTAssertEqual(engine.presence, 0, accuracy: 0.0001)
        XCTAssertTrue(engine.isSettled)
    }

    func testEnterOvershootsAndExitCompletesWithinPointSevenSeconds() {
        var engine = ListeningGlowEngine()
        var peakPresence = 0.0
        for _ in 0..<60 {
            engine.step(dt: 1.0 / 60.0, listening: true, inputLevel: 0.6, reducedMotion: false)
            peakPresence = max(peakPresence, engine.presence)
        }
        XCTAssertGreaterThan(peakPresence, 1.0, "Entering spring (zeta 0.72) should overshoot slightly")
        XCTAssertGreaterThan(engine.level, 0.5)

        // Exit for 0.7 seconds (42 frames at 60 Hz)
        for _ in 0..<42 {
            engine.step(dt: 1.0 / 60.0, listening: false, inputLevel: 0, reducedMotion: false)
        }
        XCTAssertLessThan(engine.presence, 0.02, "Bloom exit must be essentially gone within 0.7 s")
        XCTAssertGreaterThanOrEqual(engine.presence, 0, "Exit is critically damped and never dips negative")
    }

    func testSilenceBreathingAndVoicePoolExpansion() {
        var engine = ListeningGlowEngine()
        var minScale = Double.greatestFiniteMagnitude
        var maxScale: Double = 0
        for _ in 0..<240 { // 4 s covers a full 3.4 s breath cycle
            engine.step(dt: 1.0 / 60.0, listening: true, inputLevel: 0, reducedMotion: false)
            if engine.clock > 1.0 {
                minScale = min(minScale, engine.poolScaleY)
                maxScale = max(maxScale, engine.poolScaleY)
            }
        }
        XCTAssertGreaterThanOrEqual(minScale, 0.48)
        XCTAssertLessThanOrEqual(maxScale, 0.62)
        XCTAssertGreaterThan(maxScale - minScale, 0.06, "Silence should breathe visibly")

        for _ in 0..<30 {
            engine.step(dt: 1.0 / 60.0, listening: true, inputLevel: 1.0, reducedMotion: false)
        }
        XCTAssertGreaterThan(engine.poolScaleY, 0.9, "Loud voice should swell pool height toward 1.0x")
        XCTAssertGreaterThan(engine.coreScaleY, 1.1, "Loud voice should extend core toward 1.2x")
    }

    func testReduceMotionFadesLinearlyWithoutOvershoot() {
        var engine = ListeningGlowEngine()
        for _ in 0..<20 {
            engine.step(dt: 1.0 / 60.0, listening: true, inputLevel: 0.9, reducedMotion: true)
            XCTAssertLessThanOrEqual(engine.presence, 1.0001)
        }
        XCTAssertEqual(engine.presence, 1.0, accuracy: 0.001)
        XCTAssertEqual(engine.level, 0.3, accuracy: 0.001)
        XCTAssertEqual(engine.breath, 0.5, accuracy: 0.001)

        for _ in 0..<20 {
            engine.step(dt: 1.0 / 60.0, listening: false, inputLevel: 0, reducedMotion: true)
        }
        XCTAssertEqual(engine.presence, 0.0, accuracy: 0.001)
        XCTAssertTrue(engine.isSettled)
    }

    func testBloomCanvasPoursUnderNotchAndDrawsNothingAtRest() throws {
        func litPixels(presence: Double, light: Bool) throws -> Int {
            let view = BloomGlowCanvas(
                presence: presence,
                level: 0.72,
                breath: 0.5,
                shellWidth: 273,
                notchHeight: 32,
                isLightAppearance: light
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            var count = 0
            // Inspect deep bloom pool band below notch underside (y = 32..140)
            for y in 32..<min(140, bitmap.pixelsHigh) {
                for x in 0..<bitmap.pixelsWide {
                    if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.05 {
                        count += 1
                    }
                }
            }
            return count
        }

        XCTAssertEqual(try litPixels(presence: 0, light: false), 0, "Zero glow pixels at rest")
        XCTAssertGreaterThan(try litPixels(presence: 1, light: false), 8000, "Dark mode Bloom pool should illuminate broadly under the notch")
        XCTAssertGreaterThan(try litPixels(presence: 1, light: true), 8000, "Light mode Bloom pool should illuminate broadly under the notch")
    }
}
