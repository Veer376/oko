import AppKit
import CoreGraphics
import SwiftUI
import XCTest
@testable import Oko

@MainActor
final class StagePenRendererTests: XCTestCase {
    func testPenTuningMatchesLockedDesignValues() {
        XCTAssertEqual(PenTuning.width, 1.8, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.taperStart, 0.45, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.taperEnd, 0.55, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.halo, 2.6, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.haloOpacity, 1.0, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.headLength, 72, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.headGlow, 6, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.nibRadius, 3.0, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.coolDown, 0.55, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.overshoot, 34 * .pi / 180, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.grow, 0.08, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.lean, -3 * .pi / 180, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.squareness, 2.6, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.padding.width, 14, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.padding.height, 12, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.olderWidthScale, 0.65, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.olderOpacity, 0.55, accuracy: 1e-6)
        XCTAssertEqual(PenTuning.oldestOpacity, 0.25, accuracy: 1e-6)
    }

    func testQuietStyleAgesOpacityWeightAndTone() {
        let current = StageQuietStyle.forBeatAge(0)
        XCTAssertEqual(current.alpha, 1.0, accuracy: 1e-6)
        XCTAssertEqual(current.widthScale, 1.0, accuracy: 1e-6)
        XCTAssertFalse(current.isMuted)

        let oneBack = StageQuietStyle.forBeatAge(1)
        XCTAssertEqual(oneBack.alpha, 0.55, accuracy: 1e-6)
        XCTAssertEqual(oneBack.widthScale, 0.65, accuracy: 1e-6)
        XCTAssertTrue(oneBack.isMuted)

        let twoBack = StageQuietStyle.forBeatAge(2)
        XCTAssertEqual(twoBack.alpha, 0.25, accuracy: 1e-6)
        XCTAssertEqual(twoBack.widthScale, 0.65, accuracy: 1e-6)
        XCTAssertTrue(twoBack.isMuted)
    }

    func testGlowCoolsLinearlyAfterDrawDuration() {
        XCTAssertEqual(StagePenRenderer.glowFor(elapsed: 0.35, drawDuration: 0.70), 1.0, accuracy: 1e-6)
        XCTAssertEqual(StagePenRenderer.glowFor(elapsed: 0.70, drawDuration: 0.70), 1.0, accuracy: 1e-6)
        XCTAssertEqual(StagePenRenderer.glowFor(elapsed: 0.70 + 0.275, drawDuration: 0.70), 0.5, accuracy: 1e-3)
        XCTAssertEqual(StagePenRenderer.glowFor(elapsed: 0.70 + 0.55, drawDuration: 0.70), 0.0, accuracy: 1e-6)
    }

    func testBackdropSamplerPicksAdaptiveInkPerRegionHorizontallyAndVertically() throws {
        let splitImage = try makeSplitBackdropImage(width: 200, height: 100)
        // Left half is dark (#121317), right half is light (#F4F4F6)
        let leftTone = StageBackdropSampler.inkTone(
            forNormalizedRect: CGRect(x: 50, y: 200, width: 300, height: 400),
            image: splitImage
        )
        let rightTone = StageBackdropSampler.inkTone(
            forNormalizedRect: CGRect(x: 600, y: 200, width: 300, height: 400),
            image: splitImage
        )
        XCTAssertEqual(leftTone, .onDark)
        XCTAssertEqual(rightTone, .onLight)

        // Top half is dark (#121317), bottom half is light (#F4F4F6) — verifies no vertical inversion.
        let verticalImage = try makeVerticalSplitBackdropImage(width: 100, height: 200)
        let topTone = StageBackdropSampler.inkTone(
            forNormalizedRect: CGRect(x: 200, y: 50, width: 400, height: 200),
            image: verticalImage
        )
        let bottomTone = StageBackdropSampler.inkTone(
            forNormalizedRect: CGRect(x: 200, y: 700, width: 400, height: 200),
            image: verticalImage
        )
        XCTAssertEqual(topTone, .onDark)
        XCTAssertEqual(bottomTone, .onLight)
    }

    func testKeycapGlyphsAndSignedScrollSlipThreshold() {
        XCTAssertEqual(KeyComboParser.parse("cmd+shift+p")?.keycapGlyphs, ["⇧", "⌘", "P"])
        XCTAssertEqual(KeyComboParser.parse("return")?.keycapGlyphs, ["⏎"])
        XCTAssertEqual(KeyComboParser.parse("opt+tab")?.keycapGlyphs, ["⌥", "⇥"])
        XCTAssertEqual(KeyComboParser.parse("ctrl+escape")?.keycapGlyphs, ["⌃", "⎋"])

        let watch = ScreenPointerStaleWatch()
        var progress: [CGSize] = []
        var fired: [ScreenPointerStaleWatch.Reason] = []
        watch.start(timeout: 0, onScrollProgress: { progress.append($0) }) { fired.append($0) }

        // Signed deltas cancel out when scrolling back and forth
        watch.recordScrollDelta(dx: 0, dy: -12)
        watch.recordScrollDelta(dx: 0, dy: 6)
        XCTAssertEqual(progress.last, CGSize(width: 0, height: -6))
        XCTAssertTrue(fired.isEmpty)

        watch.recordScrollDelta(dx: 0, dy: -20)
        XCTAssertEqual(progress.last, CGSize(width: 0, height: -26))
        XCTAssertEqual(fired, [.scroll])
        watch.stop()
    }

    func testDeterministicVisualFramesRenderNonEmptyPNGs() throws {
        let outDir = URL(fileURLWithPath: "/tmp/oko-stroke-verify/native", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let canvasSize = CGSize(width: 520, height: 322)

        for (backdropName, isDark) in [("dark", true), ("light", false)] {
            let tone: StageInkTone = isDark ? .onDark : .onLight
            let bg = isDark
                ? Color(red: 0.09, green: 0.095, blue: 0.11)
                : Color(red: 0.95, green: 0.955, blue: 0.965)

            // Ring lifecycle: mid-draw, just-after-draw (light cooling), at-rest, one-beat-back, exit
            let ringMark = LiveOverlayMark(
                id: 1, beat: 0,
                mark: .ring(x: 340, y: 380, w: 320, h: 190, label: nil),
                drawDuration: 0.70, createdAt: 0, inkTone: tone
            )
            try renderFrame(
                marks: [ringMark], size: canvasSize, now: 0.42, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("ring-\(backdropName)-middraw.png")
            )
            try renderFrame(
                marks: [ringMark], size: canvasSize, now: 0.85, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("ring-\(backdropName)-cooling.png")
            )
            try renderFrame(
                marks: [ringMark], size: canvasSize, now: 1.50, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("ring-\(backdropName)-rest.png")
            )
            var olderRing = ringMark
            olderRing.beatAge = 1.0
            try renderFrame(
                marks: [olderRing], size: canvasSize, now: 1.50, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("ring-\(backdropName)-older.png")
            )
            try renderFrame(
                marks: [ringMark], size: canvasSize, now: 1.50, masterOpacity: 0.35,
                background: bg, to: outDir.appendingPathComponent("ring-\(backdropName)-exit.png")
            )

            // Frame + label
            let frameMark = LiveOverlayMark(
                id: 2, beat: 0,
                mark: .frame(x: 150, y: 220, w: 700, h: 420, label: "enqueueBeat()"),
                drawDuration: 0.70, createdAt: 0, inkTone: tone
            )
            try renderFrame(
                marks: [frameMark], size: canvasSize, now: 0.55, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("frame-\(backdropName)-middraw.png")
            )
            try renderFrame(
                marks: [frameMark], size: canvasSize, now: 1.60, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("frame-\(backdropName)-rest.png")
            )

            // Arrow (no resting bead)
            let arrowMark = LiveOverlayMark(
                id: 3, beat: 0,
                mark: .arrow(fromX: 200, fromY: 250, toX: 780, toY: 680, label: nil),
                drawDuration: 0.70, createdAt: 0, inkTone: tone
            )
            try renderFrame(
                marks: [arrowMark], size: canvasSize, now: 1.60, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("arrow-\(backdropName)-rest.png")
            )

            // Underline + dotted guide + highlight + pin + text plain & pill
            let gallery: [LiveOverlayMark] = [
                LiveOverlayMark(id: 10, beat: 0, mark: .line(fromX: 120, fromY: 200, toX: 500, toY: 200, style: .solid, label: nil), drawDuration: 0.5, createdAt: 0, inkTone: tone),
                LiveOverlayMark(id: 11, beat: 0, mark: .line(fromX: 120, fromY: 320, toX: 500, toY: 320, style: .dotted, label: nil), drawDuration: 0.5, createdAt: 0, inkTone: tone),
                LiveOverlayMark(id: 12, beat: 0, mark: .highlight(x: 120, y: 420, w: 380, h: 85, label: nil), drawDuration: 0.5, createdAt: 0, inkTone: tone),
                LiveOverlayMark(id: 13, beat: 0, mark: .point(x: 720, y: 240, label: "Pin"), drawDuration: 0.5, createdAt: 0, inkTone: tone),
                LiveOverlayMark(id: 14, beat: 0, mark: .text(x: 720, y: 500, text: "halo · gradient · core", style: .plain), drawDuration: 0.7, createdAt: 0, inkTone: tone),
                LiveOverlayMark(id: 15, beat: 0, mark: .text(x: 360, y: 740, text: "Light at the nib", style: .pill), drawDuration: 0.7, createdAt: 0, inkTone: tone),
            ]
            try renderFrame(
                marks: gallery, size: canvasSize, now: 0.42, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("gallery-\(backdropName)-middraw.png")
            )
            try renderFrame(
                marks: gallery, size: canvasSize, now: 1.60, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("gallery-\(backdropName)-rest.png")
            )

            // One-pen glide between two rings
            let firstRing = LiveOverlayMark(
                id: 20, beat: 0,
                mark: .ring(x: 100, y: 280, w: 260, h: 160, label: nil),
                drawDuration: 0.70, createdAt: 0, inkTone: tone
            )
            let startPt = StagePenRenderer.strokeEndpoints(for: firstRing.mark, in: canvasSize)?.end
            let secondRing = LiveOverlayMark(
                id: 21, beat: 0,
                mark: .ring(x: 620, y: 460, w: 240, h: 150, label: nil),
                drawDuration: 0.70, createdAt: 0.70, inkTone: tone, travelFrom: startPt
            )
            try renderFrame(
                marks: [firstRing, secondRing], size: canvasSize, now: 0.84, masterOpacity: 1.0,
                background: bg, to: outDir.appendingPathComponent("onepen-\(backdropName)-travel.png")
            )

            // Guided step: badge, pointer proximity, click check + "Done", Esc retract, timeout drain
            let waitRegion = CGRect(x: 340, y: 380, width: 320, height: 190)
            let stepRing = LiveOverlayMark(
                id: 30, beat: 0,
                mark: .ring(x: 340, y: 380, w: 320, h: 190, label: "Turn on Oko"),
                drawDuration: 0.70, createdAt: 0, inkTone: tone
            )
            let armedWait = StageActiveWait(id: "step_1", event: .click, region: waitRegion, armedAt: 0.70, inkTone: tone)
            try renderFrame(
                marks: [stepRing], size: canvasSize, now: 1.50, masterOpacity: 1.0,
                background: bg, activeWait: armedWait, pointerLocation: nil,
                to: outDir.appendingPathComponent("step-badge-\(backdropName).png")
            )

            let targetCenter = CGPoint(x: 0.50 * canvasSize.width, y: 0.475 * canvasSize.height)
            let nearPointer = CGPoint(x: targetCenter.x + 14, y: targetCenter.y + 8)
            try renderFrame(
                marks: [stepRing], size: canvasSize, now: 1.50, masterOpacity: 1.0,
                background: bg, activeWait: armedWait, pointerLocation: nearPointer,
                to: outDir.appendingPathComponent("pointer-near-\(backdropName).png")
            )

            let matchedWait = StageActiveWait(
                id: "step_1", event: .click, region: waitRegion, armedAt: 0.70, inkTone: tone,
                finishOutcome: .matched, finishedAt: 1.50
            )
            try renderFrame(
                marks: [stepRing], size: canvasSize, now: 1.92, masterOpacity: 1.0,
                background: bg, activeWait: matchedWait, pointerLocation: nil,
                to: outDir.appendingPathComponent("wait-matched-\(backdropName).png")
            )

            let cancelledWait = StageActiveWait(
                id: "step_1", event: .click, region: waitRegion, armedAt: 0.70, inkTone: tone,
                finishOutcome: .cancelled, finishedAt: 1.50
            )
            try renderFrame(
                marks: [stepRing], size: canvasSize, now: 1.68, masterOpacity: 1.0,
                background: bg, activeWait: cancelledWait, pointerLocation: nil,
                to: outDir.appendingPathComponent("wait-esc-retract-\(backdropName).png")
            )

            let timedOutWait = StageActiveWait(
                id: "step_1", event: .click, region: waitRegion, armedAt: 0.70, inkTone: tone,
                finishOutcome: .timedOut, finishedAt: 1.50
            )
            try renderFrame(
                marks: [stepRing], size: canvasSize, now: 1.92, masterOpacity: 1.0,
                background: bg, activeWait: timedOutWait, pointerLocation: nil,
                to: outDir.appendingPathComponent("wait-timeout-drain-\(backdropName).png")
            )

            // Exits that say why: retract, freeze mid-stroke, and signed scroll slip
            try renderFrame(
                marks: [ringMark], size: canvasSize, now: 1.68, masterOpacity: 1.0,
                background: bg, activeClear: StageActiveClear(reason: .retract, startedAt: 1.50),
                to: outDir.appendingPathComponent("exit-retract-\(backdropName).png")
            )
            try renderFrame(
                marks: [ringMark], size: canvasSize, now: 0.56, masterOpacity: 1.0,
                background: bg, activeClear: StageActiveClear(reason: .freeze, startedAt: 0.42),
                to: outDir.appendingPathComponent("exit-freeze-\(backdropName).png")
            )
            try renderFrame(
                marks: [ringMark], size: canvasSize, now: 1.50, masterOpacity: 1.0,
                background: bg, scrollSlip: CGSize(width: 0, height: -14),
                to: outDir.appendingPathComponent("exit-scroll-slip-\(backdropName).png")
            )

            // Keycaps: press_key row + pen light sweep + "Pressed …" pill
            let keyPress = StageKeyPressVisual(
                glyphs: ["⇧", "⌘", "P"],
                label: "Pressed ⇧⌘P",
                startedAt: 0.0,
                tone: tone
            )
            try renderFrame(
                marks: [], size: canvasSize, now: 0.44, masterOpacity: 1.0,
                background: bg, keyPress: keyPress,
                to: outDir.appendingPathComponent("keycaps-press-\(backdropName).png")
            )

            // Oko types: pen-drawn pill + ⏎ keycap + check
            let typingAction = StageActionVisual(
                from: CGPoint(x: 260, y: 42),
                to: CGPoint(x: 110, y: 170),
                label: nil,
                startedAt: 0.0,
                flightDuration: 0,
                tone: tone,
                phase: .typing(text: "quarterly forecast", submit: true, startedAt: 0.0)
            )
            try renderFrame(
                marks: [], size: canvasSize, now: 1.05, masterOpacity: 1.0,
                background: bg, actionVisual: typingAction,
                to: outDir.appendingPathComponent("oko-type-submit-\(backdropName).png")
            )
        }

        // Key wait (held ⌘ modifier lit, then matched check) & Oko click flight / ripple / cancel
        let darkBg = Color(red: 0.09, green: 0.095, blue: 0.11)
        let keyWaitHeld = StageActiveWait(
            id: "step_2", event: .key, region: nil, armedAt: 0.0,
            keys: "cmd+k", label: "Press ⌘K",
            heldModifiersRaw: NSEvent.ModifierFlags.command.rawValue,
            inkTone: .onDark
        )
        try renderFrame(
            marks: [], size: canvasSize, now: 0.60, masterOpacity: 1.0,
            background: darkBg, activeWait: keyWaitHeld,
            to: outDir.appendingPathComponent("keycaps-wait-held-dark.png")
        )
        let keyWaitMatched = StageActiveWait(
            id: "step_2", event: .key, region: nil, armedAt: 0.0,
            keys: "cmd+k", label: "Press ⌘K",
            heldModifiersRaw: 0, inkTone: .onDark,
            finishOutcome: .matched, finishedAt: 1.0
        )
        try renderFrame(
            marks: [], size: canvasSize, now: 1.35, masterOpacity: 1.0,
            background: darkBg, activeWait: keyWaitMatched,
            to: outDir.appendingPathComponent("keycaps-wait-matched-dark.png")
        )

        let clickFlying = StageActionVisual(
            from: CGPoint(x: 260, y: 42),
            to: CGPoint(x: 340, y: 210),
            label: "Save",
            startedAt: 0.0,
            flightDuration: 0.42,
            tone: .onDark,
            phase: .flying
        )
        try renderFrame(
            marks: [], size: canvasSize, now: 0.24, masterOpacity: 1.0,
            background: darkBg, actionVisual: clickFlying,
            to: outDir.appendingPathComponent("oko-click-flight-dark.png")
        )
        var clickRipple = clickFlying
        clickRipple.phase = .clicked(at: 0.42)
        try renderFrame(
            marks: [], size: canvasSize, now: 0.58, masterOpacity: 1.0,
            background: darkBg, actionVisual: clickRipple,
            to: outDir.appendingPathComponent("oko-click-ripple-dark.png")
        )
        var clickCancel = clickFlying
        clickCancel.phase = .cancelled(at: 0.24, stoppedPoint: CGPoint(x: 305, y: 128))
        try renderFrame(
            marks: [], size: canvasSize, now: 0.34, masterOpacity: 1.0,
            background: darkBg, actionVisual: clickCancel,
            to: outDir.appendingPathComponent("oko-click-cancel-dark.png")
        )
    }

    func testStepNumberParsingAndPointerProximityMath() {
        XCTAssertEqual(StageActiveWait.parseStepNumber(from: "step_1"), 1)
        XCTAssertEqual(StageActiveWait.parseStepNumber(from: "step12"), 12)
        XCTAssertEqual(StageActiveWait.parseStepNumber(from: "3"), 3)
        XCTAssertNil(StageActiveWait.parseStepNumber(from: "confirm"))
        XCTAssertNil(StageActiveWait.parseStepNumber(from: "step_0"))

        let target = CGRect(x: 100, y: 100, width: 80, height: 40) // mid = (140, 120)
        XCTAssertEqual(StagePenRenderer.pointerProximity(pointer: nil, targetRect: target), 0.0, accuracy: 1e-6)
        XCTAssertEqual(StagePenRenderer.pointerProximity(pointer: CGPoint(x: 140, y: 120), targetRect: target), 1.0, accuracy: 1e-6)
        XCTAssertEqual(StagePenRenderer.pointerProximity(pointer: CGPoint(x: 140 + 47.5, y: 120), targetRect: target, radius: 95), 0.5, accuracy: 1e-3)
        XCTAssertEqual(StagePenRenderer.pointerProximity(pointer: CGPoint(x: 400, y: 400), targetRect: target, radius: 95), 0.0, accuracy: 1e-6)
    }

    private func renderFrame(
        marks: [LiveOverlayMark],
        size: CGSize,
        now: TimeInterval,
        masterOpacity: Double,
        background: Color,
        activeWait: StageActiveWait? = nil,
        pointerLocation: CGPoint? = nil,
        activeClear: StageActiveClear? = nil,
        scrollSlip: CGSize = .zero,
        keyPress: StageKeyPressVisual? = nil,
        actionVisual: StageActionVisual? = nil,
        to url: URL
    ) throws {
        let view = ZStack {
            background
            StageMarksCanvasView(
                marks: marks,
                displaySize: size,
                now: now,
                masterOpacity: masterOpacity,
                reducedMotion: false,
                palette: .glacier,
                activeWait: activeWait,
                pointerLocation: pointerLocation,
                activeClear: activeClear,
                scrollSlip: scrollSlip,
                keyPress: keyPress,
                actionVisual: actionVisual
            )
        }
        .frame(width: size.width, height: size.height)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            XCTFail("ImageRenderer produced nil CGImage for \(url.lastPathComponent)")
            return
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to encode PNG for \(url.lastPathComponent)")
            return
        }
        try data.write(to: url)
        XCTAssertGreaterThan(data.count, 500)
    }

    private func makeSplitBackdropImage(width: Int, height: Int) throws -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: info
        ))
        ctx.setFillColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        ctx.setFillColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
        ctx.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func makeVerticalSplitBackdropImage(width: Int, height: Int) throws -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: info
        ))
        // CGContext uses bottom-left origin: bottom half (y: 0..<height/2) is light, top half (y: height/2..<height) is dark.
        ctx.setFillColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        ctx.setFillColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1)
        ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        return try XCTUnwrap(ctx.makeImage())
    }
}
