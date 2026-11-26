import AppKit
import SwiftUI
import IslandCore
import XCTest
@testable import IslandUI

@MainActor
final class IslandListeningGlowTests: XCTestCase {
    func testGlowActivatesOnlyDuringActiveCompactCapture() {
        let preparing = IslandActivitySnapshot(id: "t1", revision: 1, phase: .preparingMicrophone, microphoneActive: false)
        XCTAssertFalse(HorizonGlowEngine.isListening(snapshot: preparing, presentation: .compact))

        let listening = IslandActivitySnapshot(id: "t1", revision: 2, phase: .listening, microphoneActive: true)
        XCTAssertTrue(HorizonGlowEngine.isListening(snapshot: listening, presentation: .compact))
        XCTAssertFalse(HorizonGlowEngine.isListening(snapshot: listening, presentation: .details))
        XCTAssertFalse(HorizonGlowEngine.isListening(snapshot: listening, presentation: .hidden))

        let sending = IslandActivitySnapshot(id: "t1", revision: 3, phase: .transcribing, microphoneActive: false)
        XCTAssertFalse(HorizonGlowEngine.isListening(snapshot: sending, presentation: .compact))

        let failed = IslandActivitySnapshot(id: "t1", revision: 4, phase: .failed, microphoneActive: false)
        XCTAssertFalse(HorizonGlowEngine.isListening(snapshot: failed, presentation: .compact))

        let attention = IslandActivitySnapshot(id: "t1", revision: 5, phase: .awaitingInput, microphoneActive: false)
        XCTAssertFalse(HorizonGlowEngine.isListening(snapshot: attention, presentation: .compact))
    }

    func testCancelBeforeMicrophoneOpensNeverShowsGlow() {
        var engine = HorizonGlowEngine()
        for _ in 0..<30 {
            engine.step(dt: 1.0 / 60.0, listening: false, inputLevel: 0.8, reducedMotion: false)
        }
        XCTAssertEqual(engine.presence, 0, accuracy: 0.0001)
        XCTAssertTrue(engine.isSettled)
    }

    func testEnterOvershootsAndExitCompletesWithinPointSevenSeconds() {
        var engine = HorizonGlowEngine()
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
        XCTAssertLessThan(engine.presence, 0.02, "Horizon exit must be essentially gone within 0.7 s")
        XCTAssertGreaterThanOrEqual(engine.presence, 0, "Exit is critically damped and never dips negative")
    }

    func testSilenceBreathingAndVoiceHeightScaling() {
        var engine = HorizonGlowEngine()
        var minFalloff = CGFloat.greatestFiniteMagnitude
        var maxFalloff: CGFloat = 0
        for _ in 0..<240 { // 4 s covers a full 3.4 s breath cycle
            engine.step(dt: 1.0 / 60.0, listening: true, inputLevel: 0, reducedMotion: false)
            minFalloff = min(minFalloff, engine.falloffHeight)
            maxFalloff = max(maxFalloff, engine.falloffHeight)
        }
        XCTAssertGreaterThanOrEqual(minFalloff, 9.9)
        XCTAssertLessThanOrEqual(maxFalloff, 14.1)
        XCTAssertGreaterThan(maxFalloff - minFalloff, 3.0, "Silence should breathe visibly")

        for _ in 0..<30 {
            engine.step(dt: 1.0 / 60.0, listening: true, inputLevel: 1.0, reducedMotion: false)
        }
        XCTAssertGreaterThan(engine.falloffHeight, 40.0, "Loud voice should extend falloff toward 44 pt")
    }

    func testReduceMotionFadesLinearlyWithoutOvershoot() {
        var engine = HorizonGlowEngine()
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

    func testHorizonCanvasDrawsUnderNotchAndDrawsNothingAtRest() throws {
        func litPixels(presence: Double, light: Bool) throws -> Int {
            let view = HorizonGlowCanvas(
                presence: presence,
                level: 0.65,
                breath: 0.5,
                shellWidth: 285,
                notchHeight: 32,
                isLightAppearance: light
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            var count = 0
            // Inspect band below notch underside (y = 32..60)
            for y in 32..<min(60, bitmap.pixelsHigh) {
                for x in 0..<bitmap.pixelsWide {
                    if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.05 {
                        count += 1
                    }
                }
            }
            return count
        }

        XCTAssertEqual(try litPixels(presence: 0, light: false), 0, "Zero glow pixels at rest")
        XCTAssertGreaterThan(try litPixels(presence: 1, light: false), 500, "Dark mode glow should illuminate under the notch")
        XCTAssertGreaterThan(try litPixels(presence: 1, light: true), 500, "Light mode glow should illuminate under the notch")
    }
}
