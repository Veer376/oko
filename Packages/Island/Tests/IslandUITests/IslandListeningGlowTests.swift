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

    func testBloomCanvasPoursUnderNotchAndFadesAtTopCorners() throws {
        let shellWidth: CGFloat = 273
        let notchHeight: CGFloat = 32

        func render(presence: Double, light: Bool) throws -> NSBitmapImageRep {
            let view = BloomGlowCanvas(
                presence: presence,
                level: 0.72,
                breath: 0.5,
                shellWidth: shellWidth,
                notchHeight: notchHeight,
                isLightAppearance: light
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }

        func alpha(_ bitmap: NSBitmapImageRep, x: Int, y: Int) -> CGFloat {
            bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
        }

        let rest = try render(presence: 0, light: false)
        var restPixels = 0
        for y in 0..<rest.pixelsHigh {
            for x in 0..<rest.pixelsWide where alpha(rest, x: x, y: y) > 0.01 { restPixels += 1 }
        }
        XCTAssertEqual(restPixels, 0, "Zero glow pixels at rest")

        for light in [false, true] {
            let bitmap = try render(presence: 1, light: light)
            let midX = bitmap.pixelsWide / 2
            let shellEdges = [midX - Int(shellWidth / 2) - 2, midX + Int(shellWidth / 2) + 2]
            let label = light ? "light" : "dark"

            // The pool hangs under the notch: brightest just below the shell's centre.
            let underCentre = alpha(bitmap, x: midX, y: Int(notchHeight) + 4)
            XCTAssertGreaterThan(underCentre, 0.2, "\(label): visible light under the notch")
            XCTAssertGreaterThan(alpha(bitmap, x: midX, y: Int(notchHeight) + 40), 0.02, "\(label): pool reaches down")

            for edgeX in shellEdges {
                // Beside the notch the light rises from nothing at the top of the screen,
                // smoothly, and stays dimmer than the pool under the notch.
                XCTAssertLessThan(alpha(bitmap, x: edgeX, y: 0), 0.01, "\(label): no light at the top corner")
                var previous: CGFloat = 0
                for y in 0..<Int(notchHeight) {
                    let value = alpha(bitmap, x: edgeX, y: y)
                    XCTAssertGreaterThanOrEqual(value + 0.005, previous, "\(label): corner light only rises downward (y=\(y))")
                    XCTAssertLessThan(value - previous, 0.03, "\(label): no visible step at the corner (y=\(y))")
                    previous = value
                }
                XCTAssertLessThan(previous, underCentre, "\(label): sides stay dimmer than the pool")
            }
        }
    }
}
