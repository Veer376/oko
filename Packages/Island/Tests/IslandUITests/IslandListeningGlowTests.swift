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
        struct BandCounts {
            let leftSide: Int
            let rightSide: Int
            let bottom: Int
            let topEdgeMaxAlpha: CGFloat
            let lowerSideMaxAlpha: CGFloat
        }

        func sampleBands(presence: Double, light: Bool) throws -> BandCounts {
            let shellWidth: CGFloat = 273
            let notchHeight: CGFloat = 32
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
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            let midX = bitmap.pixelsWide / 2
            let notchLeft = midX - Int(shellWidth / 2)
            let notchRight = midX + Int(shellWidth / 2)

            func countPixels(xRange: Range<Int>, yRange: Range<Int>) -> Int {
                var count = 0
                for y in max(0, yRange.lowerBound)..<min(bitmap.pixelsHigh, yRange.upperBound) {
                    for x in max(0, xRange.lowerBound)..<min(bitmap.pixelsWide, xRange.upperBound) {
                        if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.05 {
                            count += 1
                        }
                    }
                }
                return count
            }

            func maxAlpha(xRange: Range<Int>, y: Int) -> CGFloat {
                guard y >= 0, y < bitmap.pixelsHigh else { return 0 }
                var peak: CGFloat = 0
                for x in max(0, xRange.lowerBound)..<min(bitmap.pixelsWide, xRange.upperBound) {
                    if let color = bitmap.colorAt(x: x, y: y) {
                        peak = max(peak, color.alphaComponent)
                    }
                }
                return peak
            }

            return BandCounts(
                leftSide: countPixels(xRange: 0..<notchLeft, yRange: 2..<Int(notchHeight)),
                rightSide: countPixels(xRange: notchRight..<bitmap.pixelsWide, yRange: 2..<Int(notchHeight)),
                bottom: countPixels(xRange: notchLeft..<notchRight, yRange: Int(notchHeight)..<bitmap.pixelsHigh),
                topEdgeMaxAlpha: max(
                    maxAlpha(xRange: 0..<notchLeft, y: 0),
                    maxAlpha(xRange: notchRight..<bitmap.pixelsWide, y: 0)
                ),
                lowerSideMaxAlpha: max(
                    maxAlpha(xRange: 0..<notchLeft, y: Int(notchHeight) - 6),
                    maxAlpha(xRange: notchRight..<bitmap.pixelsWide, y: Int(notchHeight) - 6)
                )
            )
        }

        let rest = try sampleBands(presence: 0, light: false)
        XCTAssertEqual(rest.leftSide + rest.rightSide + rest.bottom, 0, "Zero glow pixels at rest")

        let dark = try sampleBands(presence: 1, light: false)
        XCTAssertGreaterThan(dark.leftSide, 500, "Dark mode Bloom should glow visibly along the left notch side")
        XCTAssertGreaterThan(dark.rightSide, 500, "Dark mode Bloom should glow visibly along the right notch side")
        XCTAssertGreaterThan(dark.bottom, 5000, "Dark mode Bloom should glow evenly along the bottom edge")
        XCTAssertLessThan(dark.topEdgeMaxAlpha, 0.08, "Top-left and top-right corners should fade cleanly at y = 0")
        XCTAssertGreaterThan(dark.lowerSideMaxAlpha, dark.topEdgeMaxAlpha * 3, "Lower side edges should hold full glow intensity")

        let light = try sampleBands(presence: 1, light: true)
        XCTAssertGreaterThan(light.leftSide, 500, "Light mode Bloom should glow visibly along the left notch side")
        XCTAssertGreaterThan(light.rightSide, 500, "Light mode Bloom should glow visibly along the right notch side")
        XCTAssertGreaterThan(light.bottom, 5000, "Light mode Bloom should glow evenly along the bottom edge")
        XCTAssertLessThan(light.topEdgeMaxAlpha, 0.08, "Light mode top corners should fade cleanly at y = 0")
        XCTAssertGreaterThan(light.lowerSideMaxAlpha, light.topEdgeMaxAlpha * 3, "Light mode lower side edges should hold full glow intensity")
    }
}
