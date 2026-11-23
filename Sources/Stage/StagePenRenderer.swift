// File: StagePenRenderer.swift
// Single owner of pen tuning, stroke geometry, nib light, adaptive ink, written text,
// pen-drawn pills, quiet older beats, one-pen travel, and guided-step wait feedback.
//
//   StageMark ──► polyline geometry ──► drawStroke():
//                                         1. counter halo pass
//                                         2. tapered ink pass
//                                         3. palette gradient head × cool-down glow
//                                         4. nib tip (while drawing)

import AppKit
import CoreText
import Foundation
import IslandUI
import SwiftUI

/// Locked pen settings for live stage marks, tuned in `Design/present/ideas/stroke.html`.
enum PenTuning {
    // Pen
    static let width: CGFloat = 1.8
    static let taperStart: CGFloat = 0.45
    static let taperEnd: CGFloat = 0.55
    static let halo: CGFloat = 2.6
    static let haloOpacity: Double = 1.0
    // Light at the nib
    static let headLength: CGFloat = 72
    static let headGlow: CGFloat = 6
    static let nibRadius: CGFloat = 3.0
    static let coolDown: TimeInterval = 0.55
    // Hand loop
    static let overshoot: Double = 34 * .pi / 180
    static let grow: Double = 0.08
    static let lean: Double = -3 * .pi / 180
    static let squareness: Double = 2.6
    static let padding = CGSize(width: 14, height: 12)
    // Timing
    static let drawDuration: TimeInterval = 0.7
    static let travelDuration: TimeInterval = 1.0
    // Older beats
    static let olderWidthScale: CGFloat = 0.65
    static let olderOpacity: Double = 0.55
    static let oldestOpacity: Double = 0.25
    // Ink: chosen per mark from the turn screenshot's brightness under the mark's box
    static let inkOnDark = Color(red: 0.957, green: 0.953, blue: 0.933)
    static let inkOnLight = Color(red: 0.067, green: 0.071, blue: 0.086)
    static let mutedOnDark = Color(red: 0.957, green: 0.953, blue: 0.933).opacity(0.42)
    static let mutedOnLight = Color(red: 0.067, green: 0.071, blue: 0.086).opacity(0.38)
    static let haloOnDark = Color(red: 0.000, green: 0.000, blue: 0.000).opacity(0.55)
    static let haloOnLight = Color(red: 1.000, green: 1.000, blue: 1.000).opacity(0.78)
    static let glassOnDark = Color(red: 0.071, green: 0.075, blue: 0.090).opacity(0.66)
    static let glassOnLight = Color(red: 1.000, green: 1.000, blue: 1.000).opacity(0.74)

    /// Scene-unit to point divisor matching the stroke lab's `PRODUCT_U = 1.3` scale.
    static let labUnitsPerPoint: CGFloat = 1.3
}

/// Visual exit reason for clearing stage marks so each dismissal reads differently on screen.
enum StageClearReason: Equatable, Sendable {
    case retract
    case freeze
    case fade(Double)

    var duration: TimeInterval {
        switch self {
        case .retract: return 0.38
        case .freeze: return 0.34
        case .fade(let seconds): return max(0.05, seconds)
        }
    }
}

/// Active clear transition tracked by `StageMarksViewModel`.
struct StageActiveClear: Equatable, Sendable {
    let reason: StageClearReason
    let startedAt: TimeInterval
}

/// Visual exit outcome passed from `StageCoordinator` when a guided `wait_for(...)` ends.
enum StageWaitFinishOutcome: Equatable, Sendable {
    case matched
    case cancelled
    case timedOut

    var animationDuration: TimeInterval {
        switch self {
        case .matched: return 0.96
        case .cancelled: return 0.38
        case .timedOut: return 0.92
        }
    }
}

/// Overlay state for an armed or finishing guided `wait_for(...)` step.
struct StageActiveWait: Equatable, Sendable {
    let id: String
    let event: StageWaitEventKind
    let stepNumber: Int?
    /// Normalized `0...1000` top-left target box for click waits.
    let region: CGRect?
    let keys: String?
    let label: String?
    let armedAt: TimeInterval
    var heldModifiersRaw: UInt
    var inkTone: StageInkTone
    var finishOutcome: StageWaitFinishOutcome?
    var finishedAt: TimeInterval?

    init(
        id: String,
        event: StageWaitEventKind,
        region: CGRect?,
        armedAt: TimeInterval,
        keys: String? = nil,
        label: String? = nil,
        heldModifiersRaw: UInt = 0,
        inkTone: StageInkTone = .onDark,
        finishOutcome: StageWaitFinishOutcome? = nil,
        finishedAt: TimeInterval? = nil
    ) {
        self.id = id
        self.event = event
        self.stepNumber = Self.parseStepNumber(from: id)
        self.region = region
        self.keys = keys
        self.label = label
        self.armedAt = armedAt
        self.heldModifiersRaw = heldModifiersRaw
        self.inkTone = inkTone
        self.finishOutcome = finishOutcome
        self.finishedAt = finishedAt
    }

    /// Extracts a positive step number from trailing digits in a wait ID (e.g. `"step_1"` → `1`).
    static func parseStepNumber(from id: String) -> Int? {
        let digits = id.reversed().prefix(while: { $0.isNumber }).reversed()
        guard !digits.isEmpty, let value = Int(String(digits)), value > 0 else { return nil }
        return value
    }
}

/// Visual state for a `press_key(...)` keycap row shown under the notch.
struct StageKeyPressVisual: Equatable, Sendable {
    let glyphs: [String]
    let label: String?
    let startedAt: TimeInterval
    let tone: StageInkTone

    static let totalDuration: TimeInterval = 1.50
}

/// Visual state for Oko's own desktop click flight, cancel-in-place, or typed-text pill.
struct StageActionVisual: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case flying
        case clicked(at: TimeInterval)
        case cancelled(at: TimeInterval, stoppedPoint: CGPoint)
        case typing(text: String, submit: Bool, startedAt: TimeInterval)
    }

    let from: CGPoint
    let to: CGPoint
    let label: String?
    let startedAt: TimeInterval
    let flightDuration: TimeInterval
    let tone: StageInkTone
    var phase: Phase
}

/// Visual rendering parameters derived from a mark's beat age (0 = current, 1 = one back, 2 = two back).
struct StageQuietStyle: Equatable, Sendable {
    let alpha: Double
    let widthScale: CGFloat
    let isMuted: Bool

    static func forBeatAge(_ age: Double) -> StageQuietStyle {
        let one = min(max(age, 0), 1)
        let two = max(0, min(age, 2) - 1)
        let alpha = 1.0
            - (1.0 - PenTuning.olderOpacity) * one
            - (PenTuning.olderOpacity - PenTuning.oldestOpacity) * two
        let widthScale = 1.0 - (1.0 - PenTuning.olderWidthScale) * CGFloat(one)
        return StageQuietStyle(alpha: alpha, widthScale: widthScale, isMuted: age > 0.5)
    }

    static func beatAge(fromBeatOpacity opacity: Double) -> Double {
        if opacity >= 0.95 { return 0 }
        if opacity >= 0.50 { return 1 }
        return 2
    }
}

/// Pure stroke geometry, color interpolation, and SwiftUI `Canvas` rendering for Oko's pen.
enum StagePenRenderer {
    struct StrokeOptions {
        var from: Double = 0
        var to: Double = 1
        var width: CGFloat = PenTuning.width
        var glow: Double = 0
        var taper: Bool = false
        var isMuted: Bool = false
        var dash: [CGFloat] = []
        var showTip: Bool = true
        var headLengthOverride: CGFloat? = nil
        var includeHalo: Bool = true
    }

    // MARK: - Math & Easing

    static func clamp01(_ value: Double) -> Double {
        max(0, min(1, value))
    }

    static func easeOutCubic(_ t: Double) -> Double {
        let u = clamp01(t)
        return 1 - pow(1 - u, 3)
    }

    static func easeInOutCubic(_ t: Double) -> Double {
        let u = clamp01(t)
        return u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
    }

    /// Glow stays 1.0 during `[0, drawDuration]`, then cools linearly to 0 over `coolDown`.
    static func glowFor(elapsed: TimeInterval, drawDuration: TimeInterval, coolDown: TimeInterval = PenTuning.coolDown) -> Double {
        guard elapsed >= 0 else { return 0 }
        if elapsed <= drawDuration { return 1 }
        guard coolDown > 0 else { return 0 }
        return 1 - clamp01((elapsed - drawDuration) / coolDown)
    }

    static func taperFactor(at f: Double) -> CGFloat {
        let lead = Double(PenTuning.taperStart) + (1.0 - Double(PenTuning.taperStart)) * clamp01(f / 0.10)
        let tail = 1.0 - (1.0 - Double(PenTuning.taperEnd)) * clamp01((f - 0.84) / 0.16)
        return CGFloat(min(lead, tail))
    }

    /// Proximity factor `0...1` as the user's pointer approaches a waiting target's center.
    static func pointerProximity(pointer: CGPoint?, targetRect: CGRect, radius: CGFloat = 95.0) -> Double {
        guard let pointer, radius > 1 else { return 0 }
        let dist = hypot(pointer.x - targetRect.midX, pointer.y - targetRect.midY)
        return clamp01(1.0 - Double(dist / radius))
    }

    /// Converts global AppKit mouse coordinates (bottom-left origin) into local overlay points (top-left origin).
    static func localOverlayPoint(forAppKitMouseLocation mouse: CGPoint, displayFrameAppKit: CGRect) -> CGPoint? {
        guard displayFrameAppKit.width > 1, displayFrameAppKit.height > 1,
              displayFrameAppKit.contains(mouse) else { return nil }
        return CGPoint(
            x: mouse.x - displayFrameAppKit.minX,
            y: displayFrameAppKit.maxY - mouse.y
        )
    }

    /// Samples a color along `PointerPalette` stops at `0...1`.
    static func paletteColor(_ palette: PointerPalette, at f: Double, alpha: Double = 1.0) -> Color {
        let hexStops = paletteHexStops(palette)
        guard hexStops.count >= 2 else {
            return (palette.colors.first ?? .blue).opacity(alpha)
        }
        let x = clamp01(f) * Double(hexStops.count - 1)
        let idx = min(hexStops.count - 2, Int(floor(x)))
        let k = x - Double(idx)
        let a = hexStops[idx]
        let b = hexStops[idx + 1]
        let r = a.r + (b.r - a.r) * k
        let g = a.g + (b.g - a.g) * k
        let bl = a.b + (b.b - a.b) * k
        return Color(red: r, green: g, blue: bl).opacity(alpha)
    }

    private struct RGB { let r: Double; let g: Double; let b: Double }

    private static func paletteHexStops(_ palette: PointerPalette) -> [RGB] {
        let values: [Int] = switch palette {
        case .daybreak: [0xffc423, 0xff532d, 0xff349d, 0x884bff]
        case .glacier: [0x5067ff, 0x1598ff, 0x00d9ff, 0x51ffdc, 0xbcfff5]
        case .citrus: [0xffe42a, 0xb9f522, 0x55f094, 0x21d9ef]
        case .orchid: [0x8050ff, 0xd449ff, 0xff6a9c]
        }
        return values.map {
            RGB(r: Double(($0 >> 16) & 0xff) / 255.0,
                g: Double(($0 >> 8) & 0xff) / 255.0,
                b: Double($0 & 0xff) / 255.0)
        }
    }

    // MARK: - Geometry

    /// Superellipse hand loop with overshoot, radial growth, and outward lean.
    static func handLoop(
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        start: Double = -2.55,
        sweep: Double = .pi * 2 + PenTuning.overshoot,
        grow: Double = PenTuning.grow,
        tilt: Double = PenTuning.lean,
        squareness: Double = PenTuning.squareness,
        steps: Int = 140
    ) -> [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        let cosT = cos(tilt)
        let sinT = sin(tilt)
        let exp = 2.0 / max(0.5, squareness)
        for i in 0...steps {
            let f = Double(i) / Double(steps)
            let a = start + sweep * f
            let scale = 1.0 - grow * 0.5 + grow * f
            let c = cos(a)
            let s = sin(a)
            let lx = Double(rx) * scale * (c >= 0 ? 1 : -1) * pow(abs(c), exp)
            let ly = Double(ry) * scale * (s >= 0 ? 1 : -1) * pow(abs(s), exp)
            pts.append(CGPoint(
                x: Double(center.x) + lx * cosT - ly * sinT,
                y: Double(center.y) + lx * sinT + ly * cosT
            ))
        }
        return pts
    }

    /// Hand loop around a target box using `PenTuning.padding`, optionally tightened for pointer proximity.
    static func handRing(
        around rect: CGRect,
        padX: CGFloat = PenTuning.padding.width,
        padY: CGFloat = PenTuning.padding.height,
        tightenScale: CGFloat = 1.0
    ) -> [CGPoint] {
        handLoop(
            center: CGPoint(x: rect.midX, y: rect.midY),
            rx: (rect.width * 0.5 + padX) * tightenScale,
            ry: (rect.height * 0.5 + padY) * tightenScale
        )
    }

    /// Hand-drawn check mark starting at `origin`, scaled in points.
    static func checkPath(at origin: CGPoint, scale: CGFloat = 1.0) -> [CGPoint] {
        [
            origin,
            CGPoint(x: origin.x + 4.8 * scale, y: origin.y + 5.4 * scale),
            CGPoint(x: origin.x + 14.4 * scale, y: origin.y - 6.6 * scale),
        ]
    }

    /// Rounded rectangle polyline starting clockwise just right of the top-left corner.
    static func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> [CGPoint] {
        let r = max(2, min(radius, min(rect.width, rect.height) * 0.5))
        var pts: [CGPoint] = []
        pts.reserveCapacity(40)

        func pushArc(cx: CGFloat, cy: CGFloat, a0: Double) {
            for i in 0...8 {
                let a = a0 + (.pi * 0.5) * (Double(i) / 8.0)
                pts.append(CGPoint(x: cx + CGFloat(cos(a)) * r, y: cy + CGFloat(sin(a)) * r))
            }
        }

        pts.append(CGPoint(x: rect.minX + r, y: rect.minY))
        pushArc(cx: rect.maxX - r, cy: rect.minY + r, a0: -.pi * 0.5)
        pushArc(cx: rect.maxX - r, cy: rect.maxY - r, a0: 0)
        pushArc(cx: rect.minX + r, cy: rect.maxY - r, a0: .pi * 0.5)
        pushArc(cx: rect.minX + r, cy: rect.minY + r, a0: .pi)
        return pts
    }

    /// Quadratic Bézier curve from `p0` to `p1`, bent left of travel by `bend` points.
    static func curvePath(from p0: CGPoint, to p1: CGPoint, bend: CGFloat = 0, steps: Int = 48) -> [CGPoint] {
        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let len = max(1, hypot(dx, dy))
        let cx = (p0.x + p1.x) * 0.5 - (dy / len) * bend
        let cy = (p0.y + p1.y) * 0.5 + (dx / len) * bend
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let m = 1 - t
            pts.append(CGPoint(
                x: m * m * p0.x + 2 * m * t * cx + t * t * p1.x,
                y: m * m * p0.y + 2 * m * t * cy + t * t * p1.y
            ))
        }
        return pts
    }

    /// Line path: near-horizontal solid strokes include a subtle lift-off flick.
    static func linePath(from p0: CGPoint, to p1: CGPoint, style: StageLineStyle) -> [CGPoint] {
        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let len = hypot(dx, dy)
        let isNearHorizontal = abs(dy) <= abs(dx) * 0.16 && len >= 24
        if style == .solid && isNearHorizontal {
            let dir: CGFloat = dx >= 0 ? 1 : -1
            var pts = curvePath(from: p0, to: CGPoint(x: p1.x, y: p1.y - 0.8), bend: -1.0, steps: 40)
            pts.append(CGPoint(x: p1.x + dir * 4.0, y: p1.y - 3.2))
            return pts
        }
        let bend: CGFloat = style == .dotted ? -1.6 : 0.7
        return curvePath(from: p0, to: p1, bend: bend, steps: 28)
    }

    /// Capsule traced clockwise from top-left with a hand-drawn closing overshoot.
    static func capsulePath(left: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, overshoot: CGFloat) -> [CGPoint] {
        let r = height * 0.5
        var pts: [CGPoint] = [
            CGPoint(x: left + r + overshoot * 0.35, y: top + 0.35),
            CGPoint(x: left + width - r, y: top),
        ]
        pts.reserveCapacity(46)
        for i in 1...20 {
            let a = -.pi * 0.5 + (.pi * Double(i)) / 20.0
            pts.append(CGPoint(x: left + width - r + r * CGFloat(cos(a)), y: top + r + r * CGFloat(sin(a))))
        }
        pts.append(CGPoint(x: left + r, y: top + height))
        for i in 1...20 {
            let a = .pi * 0.5 + (.pi * Double(i)) / 20.0
            pts.append(CGPoint(x: left + r + r * CGFloat(cos(a)), y: top + r + r * CGFloat(sin(a))))
        }
        pts.append(CGPoint(x: left + r + overshoot, y: top - overshoot * 0.03))
        return pts
    }

    static func densify(_ pts: [CGPoint], step: CGFloat = 3.0) -> [CGPoint] {
        guard let first = pts.first, pts.count >= 2 else { return pts }
        var out: [CGPoint] = [first]
        out.reserveCapacity(pts.count * 2)
        for i in 1..<pts.count {
            let p0 = pts[i - 1]
            let p1 = pts[i]
            let d = hypot(p1.x - p0.x, p1.y - p0.y)
            let count = max(1, Int(ceil(d / step)))
            for k in 1...count {
                let f = CGFloat(k) / CGFloat(count)
                out.append(CGPoint(x: p0.x + (p1.x - p0.x) * f, y: p0.y + (p1.y - p0.y) * f))
            }
        }
        return out
    }

    static func arcLengths(_ pts: [CGPoint]) -> [CGFloat] {
        guard !pts.isEmpty else { return [] }
        var cum: [CGFloat] = [0]
        cum.reserveCapacity(pts.count)
        for i in 1..<pts.count {
            let d = hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
            cum.append(cum[i - 1] + d)
        }
        return cum
    }

    static func pointAndAngle(on pts: [CGPoint], at fraction: Double) -> (point: CGPoint, angle: CGFloat) {
        guard pts.count >= 2 else { return (pts.first ?? .zero, 0) }
        let cum = arcLengths(pts)
        let total = cum.last ?? 1
        let target = CGFloat(clamp01(fraction)) * total
        for i in 1..<pts.count where cum[i] >= target {
            let segLen = max(1e-5, cum[i] - cum[i - 1])
            let k = (target - cum[i - 1]) / segLen
            let p = CGPoint(
                x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * k,
                y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * k
            )
            let angle = atan2(pts[i].y - pts[i - 1].y, pts[i].x - pts[i - 1].x)
            return (p, angle)
        }
        let last = pts[pts.count - 1]
        let prev = pts[pts.count - 2]
        return (last, atan2(last.y - prev.y, last.x - prev.x))
    }

    /// Returns the start and end points of a mark's stroke in display points for one-pen travel.
    static func strokeEndpoints(for mark: StageMark, in size: CGSize) -> (start: CGPoint, end: CGPoint)? {
        guard size.width > 1, size.height > 1 else { return nil }
        switch mark {
        case .ring(let nx, let ny, let nw, let nh, _):
            let rect = denormalizeRect(nx, ny, nw, nh, in: size)
            let pts = handRing(around: rect)
            guard let first = pts.first, let last = pts.last else { return nil }
            return (first, last)
        case .frame(let nx, let ny, let nw, let nh, _):
            let rect = denormalizeRect(nx, ny, nw, nh, in: size)
            let pts = roundedRectPath(rect.insetBy(dx: -6, dy: -4), radius: min(9, min(rect.width, rect.height) * 0.2))
            guard let first = pts.first, let last = pts.last else { return nil }
            return (first, last)
        case .arrow(let fx, let fy, let tx, let ty, _):
            return (denormalizePoint(fx, fy, in: size), denormalizePoint(tx, ty, in: size))
        case .line(let fx, let fy, let tx, let ty, let style, _):
            let pts = linePath(from: denormalizePoint(fx, fy, in: size), to: denormalizePoint(tx, ty, in: size), style: style)
            guard let first = pts.first, let last = pts.last else { return nil }
            return (first, last)
        case .point(let nx, let ny, _):
            let c = denormalizePoint(nx, ny, in: size)
            return (c, c)
        case .highlight(let nx, let ny, let nw, let nh, _):
            let r = denormalizeRect(nx, ny, nw, nh, in: size)
            return (CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY))
        case .cursor(let nx, let ny, _):
            let p = denormalizePoint(nx, ny, in: size)
            return (p, p)
        case .text(let nx, let ny, _, _):
            let p = denormalizePoint(nx, ny, in: size)
            return (p, p)
        case .waitFor, .clear:
            return nil
        }
    }

    static func denormalizePoint(_ nx: Double, _ ny: Double, in size: CGSize) -> CGPoint {
        CGPoint(x: (nx / 1000.0) * size.width, y: (ny / 1000.0) * size.height)
    }

    static func denormalizeRect(_ nx: Double, _ ny: Double, _ nw: Double, _ nh: Double, in size: CGSize) -> CGRect {
        CGRect(
            x: (nx / 1000.0) * size.width,
            y: (ny / 1000.0) * size.height,
            width: (nw / 1000.0) * size.width,
            height: (nh / 1000.0) * size.height
        )
    }

    // MARK: - Core Stroke Rendering

    private struct SliceSegment {
        let p0: CGPoint
        let p1: CGPoint
        let s: CGFloat
    }

    /// Shared tapered stroke renderer with counter halo, palette gradient head, and nib tip.
    static func drawStroke(
        into ctx: inout GraphicsContext,
        rawPoints: [CGPoint],
        tone: StageInkTone,
        palette: PointerPalette,
        options: StrokeOptions = StrokeOptions()
    ) {
        guard options.to > options.from, rawPoints.count >= 2 else { return }
        let pts = densify(rawPoints)
        let cum = arcLengths(pts)
        let total = max(1, cum.last ?? 1)
        let a = CGFloat(clamp01(options.from)) * total
        let b = CGFloat(clamp01(options.to)) * total

        var parts: [SliceSegment] = []
        parts.reserveCapacity(pts.count)
        for i in 1..<pts.count {
            if cum[i] <= a || cum[i - 1] >= b { continue }
            let segLen = max(1e-5, cum[i] - cum[i - 1])
            let f0 = max(0, (a - cum[i - 1]) / segLen)
            let f1 = min(1, (b - cum[i - 1]) / segLen)
            let p0 = CGPoint(
                x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * f0,
                y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * f0
            )
            let p1 = CGPoint(
                x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * f1,
                y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * f1
            )
            parts.append(SliceSegment(p0: p0, p1: p1, s: (cum[i - 1] + cum[i]) * 0.5))
        }
        guard !parts.isEmpty else { return }

        let baseWidth = options.width
        let inkColor = options.isMuted ? tone.muted : tone.ink
        let widthAt: (CGFloat) -> CGFloat = { s in
            options.taper ? baseWidth * taperFactor(at: Double(s / total)) : baseWidth
        }

        // 1. Halo + 2. Ink
        if !options.dash.isEmpty || !options.taper {
            var path = Path()
            path.move(to: parts[0].p0)
            for p in parts { path.addLine(to: p.p1) }

            if options.includeHalo && PenTuning.halo > 0 && PenTuning.haloOpacity > 0 {
                var haloCtx = ctx
                haloCtx.opacity *= PenTuning.haloOpacity
                haloCtx.stroke(
                    path,
                    with: .color(tone.halo),
                    style: StrokeStyle(lineWidth: baseWidth + PenTuning.halo, lineCap: .round, lineJoin: .round, dash: options.dash)
                )
            }
            ctx.stroke(
                path,
                with: .color(inkColor),
                style: StrokeStyle(lineWidth: baseWidth, lineCap: .round, lineJoin: .round, dash: options.dash)
            )
        } else {
            if options.includeHalo && PenTuning.halo > 0 && PenTuning.haloOpacity > 0 {
                var haloCtx = ctx
                haloCtx.opacity *= PenTuning.haloOpacity
                for p in parts {
                    var seg = Path()
                    seg.move(to: p.p0)
                    seg.addLine(to: p.p1)
                    haloCtx.stroke(
                        seg,
                        with: .color(tone.halo),
                        style: StrokeStyle(lineWidth: widthAt(p.s) + PenTuning.halo, lineCap: .round, lineJoin: .round)
                    )
                }
            }
            for p in parts {
                var seg = Path()
                seg.move(to: p.p0)
                seg.addLine(to: p.p1)
                ctx.stroke(
                    seg,
                    with: .color(inkColor),
                    style: StrokeStyle(lineWidth: widthAt(p.s), lineCap: .round, lineJoin: .round)
                )
            }
        }

        // 3. Gradient head (scaled from lab scene units to points)
        let scaledHeadLen = (options.headLengthOverride ?? PenTuning.headLength) / PenTuning.labUnitsPerPoint
        if options.glow > 0.01 && scaledHeadLen > 0 {
            let headLen = min(scaledHeadLen, (b - a) * (options.headLengthOverride == nil ? 0.6 : 1.0))
            let headStart = b - headLen
            let glowRadius = (PenTuning.headGlow / PenTuning.labUnitsPerPoint) * 0.55

            ctx.drawLayer { headLayer in
                headLayer.addFilter(.blur(radius: glowRadius))
                for p in parts where p.s >= headStart {
                    let k = Double((p.s - headStart) / max(1, headLen))
                    let color = paletteColor(palette, at: k, alpha: pow(k, 1.1) * options.glow * 0.85)
                    var seg = Path()
                    seg.move(to: p.p0)
                    seg.addLine(to: p.p1)
                    headLayer.stroke(
                        seg,
                        with: .color(color),
                        style: StrokeStyle(lineWidth: widthAt(p.s) + 1.0, lineCap: .round, lineJoin: .round)
                    )
                }
            }
            for p in parts where p.s >= headStart {
                let k = Double((p.s - headStart) / max(1, headLen))
                let color = paletteColor(palette, at: k, alpha: pow(k, 1.1) * options.glow)
                var seg = Path()
                seg.move(to: p.p0)
                seg.addLine(to: p.p1)
                ctx.stroke(
                    seg,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: widthAt(p.s) + 0.5, lineCap: .round, lineJoin: .round)
                )
            }
        }

        // 4. Nib tip while drawing
        if options.glow > 0.01 && options.showTip && options.to < 1.0, let end = parts.last?.p1 {
            drawPenTip(into: &ctx, at: end, palette: palette, strength: options.glow)
        }
    }

    /// Palette glow around a white core at the active pen tip.
    static func drawPenTip(into ctx: inout GraphicsContext, at point: CGPoint, palette: PointerPalette, strength: Double = 1.0) {
        let r = PenTuning.nibRadius
        guard r > 0.05, strength > 0.01 else { return }
        let haloColor = paletteColor(palette, at: 1.0, alpha: 0.9 * strength)
        let bodyColor = paletteColor(palette, at: 0.85, alpha: 0.9 * strength)

        ctx.drawLayer { glowLayer in
            glowLayer.addFilter(.shadow(color: haloColor, radius: r * 1.5))
            glowLayer.fill(
                Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                with: .color(bodyColor)
            )
        }
        let coreR = r * 0.42
        var coreCtx = ctx
        coreCtx.opacity *= strength
        coreCtx.fill(
            Path(ellipseIn: CGRect(x: point.x - coreR, y: point.y - coreR, width: coreR * 2, height: coreR * 2)),
            with: .color(.white)
        )
    }

    /// Numbered badge on a guided step's loop; turns into a small check once matched.
    static func drawStepBadge(
        into ctx: inout GraphicsContext,
        at center: CGPoint,
        stepNumber: Int,
        alpha: Double,
        isDone: Bool,
        doneProgress: Double,
        tone: StageInkTone,
        palette: PointerPalette
    ) {
        guard alpha > 0.01 else { return }
        let radius: CGFloat = 8.0
        let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))

        var bgCtx = ctx
        bgCtx.opacity *= alpha
        let doneFill = tone == .onDark
            ? Color(red: 58.0 / 255.0, green: 59.0 / 255.0, blue: 65.0 / 255.0)
            : Color(red: 201.0 / 255.0, green: 200.0 / 255.0, blue: 195.0 / 255.0)
        bgCtx.fill(circle, with: .color(isDone ? doneFill : tone.ink))

        if isDone {
            let pts = checkPath(at: CGPoint(x: center.x - 4.2, y: center.y + 0.2), scale: 0.56)
            var checkCtx = ctx
            checkCtx.opacity *= alpha
            drawStroke(
                into: &checkCtx,
                rawPoints: pts,
                tone: tone,
                palette: palette,
                options: StrokeOptions(
                    to: easeOutCubic(doneProgress),
                    width: 1.5,
                    glow: 0,
                    taper: false,
                    isMuted: false,
                    showTip: false,
                    includeHalo: false
                )
            )
            return
        }

        let numeralColor = tone == .onDark
            ? Color(red: 8.0 / 255.0, green: 9.0 / 255.0, blue: 10.0 / 255.0)
            : Color(red: 251.0 / 255.0, green: 250.0 / 255.0, blue: 247.0 / 255.0)
        let resolved = bgCtx.resolve(
            Text("\(stepNumber)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(numeralColor)
        )
        bgCtx.draw(resolved, at: center, anchor: .center)
    }

    /// One-pen travel wake: fading muted dashed trail with the nib gliding at its head.
    static func drawPenTravel(
        into ctx: inout GraphicsContext,
        from start: CGPoint,
        to end: CGPoint,
        travelProgress: Double,
        postArrivalElapsed: TimeInterval,
        tone: StageInkTone,
        palette: PointerPalette,
        isMuted: Bool
    ) {
        guard hypot(end.x - start.x, end.y - start.y) > 12 else { return }
        let k = easeInOutCubic(travelProgress)
        let wakeAlpha = 0.52 * (1.0 - clamp01(postArrivalElapsed / 0.7))
        let bend: CGFloat = end.x >= start.x ? -22 : 22
        let path = curvePath(from: start, to: end, bend: bend, steps: 40)

        if k > 0 && wakeAlpha > 0.01 {
            var wakeCtx = ctx
            wakeCtx.opacity *= wakeAlpha
            drawStroke(
                into: &wakeCtx,
                rawPoints: path,
                tone: tone,
                palette: palette,
                options: StrokeOptions(to: k, width: 1.0, glow: 0, taper: false, isMuted: true, dash: [1.5, 4.5], showTip: false)
            )
        }
        if k > 0 && k < 1 && !isMuted {
            let head = pointAndAngle(on: path, at: k)
            drawPenTip(into: &ctx, at: head.point, palette: palette, strength: 1.0)
        }
    }

    /// Pin mark (`point()`): tiny hand loop + ink center dot, color only while drawing.
    static func drawPin(
        into ctx: inout GraphicsContext,
        at center: CGPoint,
        progress: Double,
        glow: Double,
        width: CGFloat,
        tone: StageInkTone,
        palette: PointerPalette,
        isMuted: Bool
    ) {
        let loopPts = handLoop(center: center, rx: 6.5, ry: 6.5, squareness: 2.0, steps: 72)
        drawStroke(
            into: &ctx,
            rawPoints: loopPts,
            tone: tone,
            palette: palette,
            options: StrokeOptions(
                to: progress,
                width: width,
                glow: isMuted ? 0 : glow,
                taper: true,
                isMuted: isMuted,
                showTip: true,
                headLengthOverride: 18
            )
        )
        let dot = easeOutCubic(clamp01((progress - 0.85) / 0.15))
        guard dot > 0.01 else { return }
        var dotCtx = ctx
        dotCtx.opacity *= dot
        let haloR: CGFloat = 3.1
        dotCtx.fill(
            Path(ellipseIn: CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2)),
            with: .color(tone.halo)
        )
        let coreR: CGFloat = 2.0
        dotCtx.fill(
            Path(ellipseIn: CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2)),
            with: .color(isMuted ? tone.muted : tone.ink)
        )
    }

    /// Plain translucent highlight band sweeping left to right (no resting accent edge, no blend modes).
    static func drawHighlight(
        into ctx: inout GraphicsContext,
        rect: CGRect,
        progress: Double,
        tone: StageInkTone,
        palette: PointerPalette,
        isMuted: Bool
    ) {
        guard rect.width > 1, rect.height > 1, progress > 0 else { return }
        let padded = rect.insetBy(dx: -3, dy: -2)
        let w = max(2, padded.width * CGFloat(progress))
        let visible = CGRect(x: padded.minX, y: padded.minY, width: w, height: padded.height)
        let radius = min(4.0, padded.height * 0.25)
        let baseOpacity = (tone == .onDark ? 0.34 : 0.30) * (isMuted ? 0.6 : 1.0)

        var fillCtx = ctx
        fillCtx.opacity *= baseOpacity
        let gradient = Gradient(colors: palette.colors)
        fillCtx.fill(
            Path(roundedRect: visible, cornerRadius: radius),
            with: .linearGradient(
                gradient,
                startPoint: CGPoint(x: padded.minX, y: padded.midY),
                endPoint: CGPoint(x: padded.maxX, y: padded.midY)
            )
        )
        if progress < 1.0 && !isMuted {
            drawPenTip(into: &ctx, at: CGPoint(x: visible.maxX, y: visible.midY), palette: palette, strength: 1.0)
        }
    }

    // MARK: - Written Text & Pen-Drawn Pill

    enum TextAlignment {
        case left
        case center
        case right
    }

    struct GlyphLayout {
        let ch: String
        let x: CGFloat
        let width: CGFloat
    }

    /// Measures per-character x offsets using CoreText so each glyph lands individually.
    static func measureGlyphs(text: String, fontSize: CGFloat) -> (glyphs: [GlyphLayout], totalWidth: CGFloat) {
        let ctFont = CTFontCreateWithName("SF Pro Text" as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: ctFont]
        var list: [GlyphLayout] = []
        list.reserveCapacity(text.count)
        var cursor: CGFloat = 0
        for ch in text {
            let s = String(ch)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            list.append(GlyphLayout(ch: s, x: cursor, width: w))
            cursor += w
        }
        return (list, cursor)
    }

    /// Renders `text()` or a mark label pill in the same hand.
    static func drawInkText(
        into ctx: inout GraphicsContext,
        text: String,
        anchor: CGPoint,
        style: StageTextStyle,
        align: TextAlignment,
        fontSize: CGFloat,
        reveal: Double,
        glow: Double,
        tone: StageInkTone,
        palette: PointerPalette,
        isMuted: Bool,
        bounds: CGSize? = nil
    ) {
        guard !text.isEmpty, reveal > 0.001 else { return }
        let isPill = style == .pill
        let (glyphs, textWidth) = measureGlyphs(text: text, fontSize: fontSize)
        let padX: CGFloat = isPill ? fontSize * 0.95 : 0
        let boxW = textWidth + padX * 2
        let boxH = fontSize * 2.0

        var left: CGFloat = switch align {
        case .center: anchor.x - boxW * 0.5
        case .right: anchor.x - boxW
        case .left: anchor.x
        }
        var centerY = anchor.y

        if let bounds, bounds.width > 40, bounds.height > 80 {
            let margin: CGFloat = 12
            let topSafe: CGFloat = 44
            left = max(margin, min(bounds.width - boxW - margin, left))
            centerY = max(topSafe + boxH * 0.5, min(bounds.height - boxH * 0.5 - margin, centerY))
        }

        let textLeft = left + padX
        let feather = fontSize * 1.6
        let r = clamp01(reveal)
        var edge = textLeft + (textWidth + feather) * CGFloat(r)

        if isPill {
            let top = centerY - boxH * 0.5
            let overshoot = min(boxH * 0.9, boxW * 0.2)
            let path = capsulePath(left: left, top: top, width: boxW, height: boxH, overshoot: overshoot)
            let cum = arcLengths(path)
            let totalArc = cum.last ?? boxW
            edge = path[0].x + CGFloat(r) * totalArc

            let glassAlpha = easeOutCubic(clamp01(r / 0.40))
            var glassCtx = ctx
            glassCtx.opacity *= glassAlpha
            glassCtx.fill(
                Path(roundedRect: CGRect(x: left, y: top, width: boxW, height: boxH), cornerRadius: boxH * 0.5),
                with: .color(tone.glass)
            )
            drawStroke(
                into: &ctx,
                rawPoints: path,
                tone: tone,
                palette: palette,
                options: StrokeOptions(
                    to: r,
                    width: 0.8 * (PenTuning.width / 1.8),
                    glow: isMuted ? 0 : glow,
                    taper: true,
                    isMuted: isMuted,
                    showTip: true
                )
            )
        }

        let head = max(fontSize * 2.0, min(PenTuning.headLength / PenTuning.labUnitsPerPoint, textWidth * 0.9))
        let font = SignatureTypography.font(size: fontSize, weight: .medium)
        let inkColor = isMuted ? tone.muted : tone.ink
        let haloBlur = PenTuning.halo * 1.6 * 0.5
        let headBlur = (PenTuning.headGlow / PenTuning.labUnitsPerPoint) * 0.5

        if !isPill && PenTuning.halo > 0 && PenTuning.haloOpacity > 0 {
            ctx.drawLayer { shadowLayer in
                shadowLayer.opacity *= PenTuning.haloOpacity
                shadowLayer.addFilter(.shadow(color: tone.halo, radius: haloBlur))
                for g in glyphs {
                    let gx = textLeft + g.x
                    let k = clamp01(Double((edge - gx) / feather))
                    if k <= 0 { break }
                    if g.ch == " " { continue }
                    let landed = easeOutCubic(k)
                    let gy = centerY + CGFloat(1.0 - landed) * fontSize * 0.3
                    let resolved = shadowLayer.resolve(Text(g.ch).font(font).foregroundStyle(tone.halo))
                    var glyphCtx = shadowLayer
                    glyphCtx.opacity *= landed
                    glyphCtx.draw(resolved, at: CGPoint(x: gx, y: gy), anchor: .leading)
                }
            }
        }

        for g in glyphs {
            let gx = textLeft + g.x
            let k = clamp01(Double((edge - gx) / feather))
            if k <= 0 { break }
            if g.ch == " " { continue }
            let landed = easeOutCubic(k)
            let gy = centerY + CGFloat(1.0 - landed) * fontSize * 0.3
            let resolved = ctx.resolve(Text(g.ch).font(font).foregroundStyle(inkColor))
            var glyphCtx = ctx
            glyphCtx.opacity *= landed
            glyphCtx.draw(resolved, at: CGPoint(x: gx, y: gy), anchor: .leading)
        }

        if !isMuted && glow > 0.01 {
            ctx.drawLayer { lightLayer in
                lightLayer.addFilter(.blur(radius: headBlur * 0.6))
                for g in glyphs {
                    let gx = textLeft + g.x
                    let k = clamp01(Double((edge - gx) / feather))
                    if k <= 0 { break }
                    if g.ch == " " { continue }
                    let landed = easeOutCubic(k)
                    let lit = min(1.0, 1.0 - Double((edge - (gx + g.width * 0.5)) / max(1, head)))
                    guard lit > 0 else { continue }
                    let gy = centerY + CGFloat(1.0 - landed) * fontSize * 0.3
                    let color = paletteColor(palette, at: lit, alpha: pow(lit, 1.1) * glow * landed)
                    let resolved = lightLayer.resolve(Text(g.ch).font(font).foregroundStyle(color))
                    lightLayer.draw(resolved, at: CGPoint(x: gx, y: gy), anchor: .leading)
                }
            }
            for g in glyphs {
                let gx = textLeft + g.x
                let k = clamp01(Double((edge - gx) / feather))
                if k <= 0 { break }
                if g.ch == " " { continue }
                let landed = easeOutCubic(k)
                let lit = min(1.0, 1.0 - Double((edge - (gx + g.width * 0.5)) / max(1, head)))
                guard lit > 0 else { continue }
                let gy = centerY + CGFloat(1.0 - landed) * fontSize * 0.3
                let color = paletteColor(palette, at: lit, alpha: pow(lit, 1.1) * glow * landed)
                let resolved = ctx.resolve(Text(g.ch).font(font).foregroundStyle(color))
                ctx.draw(resolved, at: CGPoint(x: gx, y: gy), anchor: .leading)
            }
        }
    }

    // MARK: - Keycaps & Action Flight Helpers

    /// Width of one keycap in points, widening smoothly for multi-character labels (`Esc`, `F1`).
    static func keycapWidth(for glyph: String, size: CGFloat) -> CGFloat {
        glyph.count > 1 ? max(size * 1.15, CGFloat(glyph.count) * size * 0.42 + size * 0.45) : size
    }

    /// Single dark physical keycap matching Oko's stroke design (`hand.js:keycap`).
    static func drawKeycap(
        into ctx: inout GraphicsContext,
        glyph: String,
        center: CGPoint,
        size: CGFloat = 32,
        alpha: Double = 1.0,
        press: Double = 0.0,
        lit: Double = 0.0,
        palette: PointerPalette
    ) {
        guard alpha > 0.01 else { return }
        let w = keycapWidth(for: glyph, size: size)
        let sink = CGFloat(clamp01(press)) * size * 0.08
        let rect = CGRect(x: center.x - w * 0.5, y: center.y - size * 0.5 + sink, width: w, height: size)
        let radius = size * 0.23
        let rounded = Path(roundedRect: rect, cornerRadius: radius)

        ctx.drawLayer { capLayer in
            capLayer.opacity *= alpha
            capLayer.addFilter(.shadow(color: Color.black.opacity(0.45), radius: 5, x: 0, y: 2))
            capLayer.fill(rounded, with: .color(Color(red: 20.0 / 255.0, green: 21.0 / 255.0, blue: 25.0 / 255.0).opacity(0.94)))
        }

        var borderCtx = ctx
        borderCtx.opacity *= alpha
        if lit > 0.01 {
            borderCtx.stroke(
                rounded,
                with: .color(paletteColor(palette, at: 0.6, alpha: 0.35 + 0.65 * clamp01(lit))),
                style: StrokeStyle(lineWidth: 1.35)
            )
        } else {
            borderCtx.stroke(
                rounded,
                with: .color(Color.white.opacity(0.14)),
                style: StrokeStyle(lineWidth: 1.0)
            )
        }

        let fontSize = glyph.count > 1 ? size * 0.36 : size * 0.48
        let resolved = borderCtx.resolve(
            Text(glyph)
                .font(.system(size: fontSize, weight: .medium, design: .rounded))
                .foregroundStyle(PenTuning.inkOnDark)
        )
        borderCtx.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
    }

    /// Curved flight path for Oko's own click/type actions from notch or previous mark to target.
    static func actionFlightCurve(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        let dist = hypot(end.x - start.x, end.y - start.y)
        let bend = min(42, max(12, dist * 0.12)) * (end.x >= start.x ? -1 : 1)
        return curvePath(from: start, to: end, bend: bend, steps: 44)
    }

    /// Computes live pointer position, opacity, and greyscale state for an active `StageActionVisual`.
    static func actionPointerState(
        for visual: StageActionVisual,
        now: TimeInterval,
        reducedMotion: Bool
    ) -> (point: CGPoint, opacity: Double, isCancelled: Bool) {
        switch visual.phase {
        case .flying:
            let dt = max(0, now - visual.startedAt)
            let raw = visual.flightDuration > 0 ? clamp01(dt / visual.flightDuration) : 1.0
            let k = reducedMotion ? 1.0 : easeInOutCubic(raw)
            let pts = actionFlightCurve(from: visual.from, to: visual.to)
            let pos = pointAndAngle(on: pts, at: k).point
            return (pos, 1.0, false)
        case .clicked(let clickedAt):
            let dt = max(0, now - clickedAt)
            let nudge: CGFloat = (!reducedMotion && dt < 0.28)
                ? CGFloat(sin((dt / 0.28) * .pi * 2.0)) * 3.5
                : 0
            let fade = 1.0 - clamp01((dt - 0.32) / 0.22)
            return (CGPoint(x: visual.to.x, y: visual.to.y + nudge), fade, false)
        case .cancelled(let cancelledAt, let stoppedPoint):
            let dt = max(0, now - cancelledAt)
            let fade = 0.42 * (1.0 - clamp01(dt / 0.45))
            return (stoppedPoint, fade, true)
        case .typing(let text, let submit, let startedAt):
            let dt = max(0, now - startedAt)
            let typeDur = min(0.85, max(0.32, Double(text.count) * 0.032))
            let holdEnd = typeDur + (submit ? 0.95 : 0.65)
            let fade = 1.0 - clamp01((dt - holdEnd) / 0.28)
            return (visual.to, fade, false)
        }
    }

    private static func isModifierGlyphHeld(_ glyph: String, flagsRaw: UInt) -> Bool {
        let flags = NSEvent.ModifierFlags(rawValue: flagsRaw)
        switch glyph {
        case "⌃": return flags.contains(.control)
        case "⌥": return flags.contains(.option)
        case "⇧": return flags.contains(.shift)
        case "⌘": return flags.contains(.command)
        default: return false
        }
    }

    private static func drawKeyPressVisual(
        into ctx: inout GraphicsContext,
        visual: StageKeyPressVisual,
        size: CGSize,
        now: TimeInterval,
        masterOpacity: Double,
        reducedMotion: Bool,
        palette: PointerPalette
    ) {
        guard !visual.glyphs.isEmpty else { return }
        let dt = max(0, now - visual.startedAt)
        let entry = reducedMotion ? 1.0 : easeOutCubic(clamp01(dt / 0.20))
        let exitFade = 1.0 - clamp01((dt - 1.15) / 0.35)
        let alpha = entry * exitFade * masterOpacity
        guard alpha > 0.01 else { return }

        let capSize: CGFloat = 32
        let gap: CGFloat = 8
        let widths = visual.glyphs.map { keycapWidth(for: $0, size: capSize) }
        let totalW = widths.reduce(0, +) + gap * CGFloat(max(0, visual.glyphs.count - 1))
        let dropY: CGFloat = reducedMotion ? 0 : CGFloat(1.0 - entry) * -8
        let rowY: CGFloat = 60 + dropY
        let press = reducedMotion ? 0.0 : sin(clamp01((dt - 0.18) / 0.28) * .pi)
        let lit = reducedMotion ? 0.0 : clamp01(1.0 - max(0, dt - 0.45) / 0.35) * (dt >= 0.18 ? 1.0 : 0.0)

        var cursorX = size.width * 0.5 - totalW * 0.5
        for (idx, glyph) in visual.glyphs.enumerated() {
            let w = widths[idx]
            drawKeycap(
                into: &ctx,
                glyph: glyph,
                center: CGPoint(x: cursorX + w * 0.5, y: rowY),
                size: capSize,
                alpha: alpha,
                press: press,
                lit: lit,
                palette: palette
            )
            cursorX += w + gap
        }

        // Pen light sweep underneath the keycap row
        let sweepElapsed = max(0, dt - 0.22)
        let sweepDur: TimeInterval = 0.36
        if sweepElapsed > 0 || reducedMotion {
            let sweepProgress = reducedMotion ? 1.0 : easeInOutCubic(clamp01(sweepElapsed / sweepDur))
            let sweepGlow = reducedMotion ? 0.0 : glowFor(elapsed: sweepElapsed, drawDuration: sweepDur)
            let sweepY = rowY + capSize * 0.5 + 9
            let leftX = size.width * 0.5 - totalW * 0.5 - 4
            let rightX = size.width * 0.5 + totalW * 0.5 + 4
            var sweepCtx = ctx
            sweepCtx.opacity *= exitFade * masterOpacity
            drawStroke(
                into: &sweepCtx,
                rawPoints: linePath(from: CGPoint(x: leftX, y: sweepY), to: CGPoint(x: rightX, y: sweepY), style: .solid),
                tone: visual.tone,
                palette: palette,
                options: StrokeOptions(
                    to: sweepProgress,
                    width: 1.6 * (PenTuning.width / 1.8),
                    glow: sweepGlow,
                    taper: true,
                    isMuted: false
                )
            )
        }

        if let label = visual.label {
            let labelElapsed = max(0, dt - 0.24)
            let reveal = reducedMotion ? 1.0 : easeOutCubic(clamp01(labelElapsed / 0.25))
            if reveal > 0.01 {
                var labelCtx = ctx
                labelCtx.opacity *= exitFade * masterOpacity
                let labelGlow = reducedMotion ? 0.0 : glowFor(elapsed: labelElapsed, drawDuration: 0.25)
                drawInkText(
                    into: &labelCtx,
                    text: label,
                    anchor: CGPoint(x: size.width * 0.5, y: rowY + capSize * 0.5 + 30),
                    style: .pill,
                    align: .center,
                    fontSize: 12.0,
                    reveal: reveal,
                    glow: labelGlow,
                    tone: visual.tone,
                    palette: palette,
                    isMuted: false,
                    bounds: size
                )
            }
        }
    }

    private static func drawKeyWaitVisual(
        into ctx: inout GraphicsContext,
        wait: StageActiveWait,
        size: CGSize,
        now: TimeInterval,
        masterOpacity: Double,
        reducedMotion: Bool,
        palette: PointerPalette
    ) {
        guard wait.event == .key,
              let rawKeys = wait.keys,
              let combo = KeyComboParser.parse(rawKeys) else { return }
        let glyphs = combo.keycapGlyphs
        guard !glyphs.isEmpty else { return }

        let armedDT = max(0, now - wait.armedAt)
        let entry = reducedMotion ? 1.0 : easeOutCubic(clamp01(armedDT / 0.22))
        let finishDT = wait.finishedAt.map { max(0, now - $0) }
        let exitFade: Double = {
            guard let outcome = wait.finishOutcome, let dt = finishDT else { return 1.0 }
            switch outcome {
            case .matched: return 1.0 - clamp01((dt - 0.70) / 0.25)
            case .cancelled: return 1.0 - clamp01(dt / 0.25)
            case .timedOut: return 1.0 - clamp01((dt - 0.45) / 0.45)
            }
        }()
        let alpha = entry * exitFade * masterOpacity
        guard alpha > 0.01 else { return }

        let capSize: CGFloat = 32
        let gap: CGFloat = 8
        let widths = glyphs.map { keycapWidth(for: $0, size: capSize) }
        let totalW = widths.reduce(0, +) + gap * CGFloat(max(0, glyphs.count - 1))
        let rowY: CGFloat = 60 + (reducedMotion ? 0 : CGFloat(1.0 - entry) * -8)

        let matchedPress: Double = {
            guard wait.finishOutcome == .matched, let dt = finishDT, !reducedMotion else { return 0 }
            return sin(clamp01(dt / 0.22) * .pi)
        }()

        var cursorX = size.width * 0.5 - totalW * 0.5
        for (idx, glyph) in glyphs.enumerated() {
            let w = widths[idx]
            let held = wait.finishOutcome == nil && isModifierGlyphHeld(glyph, flagsRaw: wait.heldModifiersRaw)
            let isMatched = wait.finishOutcome == .matched
            let capLit = isMatched ? 1.0 : (held ? 1.0 : 0.0)
            let capPress = isMatched ? matchedPress : (held ? 0.35 : 0.0)
            drawKeycap(
                into: &ctx,
                glyph: glyph,
                center: CGPoint(x: cursorX + w * 0.5, y: rowY),
                size: capSize,
                alpha: alpha,
                press: capPress,
                lit: capLit,
                palette: palette
            )
            cursorX += w + gap
        }

        let isTimedOut = wait.finishOutcome == .timedOut
        if wait.finishOutcome == .matched, let dt = finishDT {
            let checkElapsed = max(0, dt - 0.08)
            let checkDur: TimeInterval = 0.32
            let checkProgress = reducedMotion ? 1.0 : easeOutCubic(clamp01(checkElapsed / checkDur))
            let checkGlow = reducedMotion ? 0.0 : glowFor(elapsed: checkElapsed, drawDuration: checkDur)
            var checkLayer = ctx
            checkLayer.opacity *= exitFade * masterOpacity
            let origin = CGPoint(x: size.width * 0.5 - 7, y: rowY + capSize * 0.5 + 22)
            drawStroke(
                into: &checkLayer,
                rawPoints: checkPath(at: origin, scale: 1.0),
                tone: wait.inkTone,
                palette: palette,
                options: StrokeOptions(
                    to: checkProgress,
                    width: 1.9 * (PenTuning.width / 1.8),
                    glow: checkGlow,
                    taper: true,
                    isMuted: false
                )
            )
        } else {
            let pillText = wait.label ?? "Press \(combo.displayLabel)"
            var labelCtx = ctx
            labelCtx.opacity *= exitFade * masterOpacity
            let labelReveal = reducedMotion ? 1.0 : easeOutCubic(clamp01((armedDT - 0.10) / 0.25))
            if labelReveal > 0.01 {
                let labelGlow = (reducedMotion || isTimedOut) ? 0.0 : glowFor(elapsed: max(0, armedDT - 0.10), drawDuration: 0.25)
                drawInkText(
                    into: &labelCtx,
                    text: pillText,
                    anchor: CGPoint(x: size.width * 0.5, y: rowY + capSize * 0.5 + 28),
                    style: .pill,
                    align: .center,
                    fontSize: 12.0,
                    reveal: labelReveal,
                    glow: labelGlow,
                    tone: wait.inkTone,
                    palette: palette,
                    isMuted: isTimedOut,
                    bounds: size
                )
            }
        }
    }

    private static func drawActionVisualCanvas(
        into ctx: inout GraphicsContext,
        visual: StageActionVisual,
        size: CGSize,
        now: TimeInterval,
        masterOpacity: Double,
        reducedMotion: Bool,
        palette: PointerPalette
    ) {
        switch visual.phase {
        case .flying:
            let dt = max(0, now - visual.startedAt)
            let raw = visual.flightDuration > 0 ? clamp01(dt / visual.flightDuration) : 1.0
            let k = reducedMotion ? 1.0 : easeInOutCubic(raw)
            let path = actionFlightCurve(from: visual.from, to: visual.to)
            if k > 0.01 && !reducedMotion {
                var wakeCtx = ctx
                wakeCtx.opacity *= 0.55 * masterOpacity
                drawStroke(
                    into: &wakeCtx,
                    rawPoints: path,
                    tone: visual.tone,
                    palette: palette,
                    options: StrokeOptions(
                        to: k,
                        width: 1.0,
                        glow: 0,
                        taper: false,
                        isMuted: true,
                        dash: [1.5, 4.5],
                        showTip: false
                    )
                )
            }

        case .clicked(let clickedAt):
            let dt = max(0, now - clickedAt)
            let rippleDur: TimeInterval = 0.45
            let k = clamp01(dt / rippleDur)
            let alpha = (1.0 - k) * masterOpacity
            if alpha > 0.01 {
                let r = CGFloat(9.0 + 3.0 * easeOutCubic(k))
                let loopPts = handLoop(center: visual.to, rx: r, ry: r, squareness: 2.0, steps: 64)
                let drawProgress = reducedMotion ? 1.0 : easeOutCubic(clamp01(dt / 0.22))
                let glow = reducedMotion ? 0.0 : glowFor(elapsed: dt, drawDuration: 0.22, coolDown: 0.23)
                var rippleCtx = ctx
                rippleCtx.opacity *= alpha
                drawStroke(
                    into: &rippleCtx,
                    rawPoints: loopPts,
                    tone: visual.tone,
                    palette: palette,
                    options: StrokeOptions(
                        to: drawProgress,
                        width: 1.3 * (PenTuning.width / 1.8),
                        glow: glow,
                        taper: true,
                        isMuted: false,
                        showTip: drawProgress < 1.0,
                        headLengthOverride: 20
                    )
                )
            }
            if let label = visual.label {
                let labelFade = (1.0 - clamp01((dt - 0.30) / 0.22)) * masterOpacity
                if labelFade > 0.01 {
                    var labelCtx = ctx
                    labelCtx.opacity *= labelFade
                    drawInkText(
                        into: &labelCtx,
                        text: label,
                        anchor: CGPoint(x: visual.to.x + 24, y: visual.to.y + 12),
                        style: .pill,
                        align: .left,
                        fontSize: 12.0,
                        reveal: 1.0,
                        glow: reducedMotion ? 0.0 : glowFor(elapsed: dt, drawDuration: 0.18, coolDown: 0.25),
                        tone: visual.tone,
                        palette: palette,
                        isMuted: false,
                        bounds: size
                    )
                }
            }

        case .cancelled:
            // Wake drops immediately when the user takes back the mouse or keyboard.
            break

        case .typing(let text, let submit, let startedAt):
            let dt = max(0, now - startedAt)
            let typeDur = min(0.85, max(0.32, Double(text.count) * 0.032))
            let holdEnd = typeDur + (submit ? 0.95 : 0.65)
            let exitFade = 1.0 - clamp01((dt - holdEnd) / 0.28)
            guard exitFade > 0.01 else { return }

            let reveal = reducedMotion ? 1.0 : easeOutCubic(clamp01(dt / typeDur))
            let glow = reducedMotion ? 0.0 : glowFor(elapsed: dt, drawDuration: typeDur)
            let displayText = text.count > 44 ? String(text.prefix(43)) + "…" : text
            let fontSize: CGFloat = 12.5
            let (_, measuredW) = measureGlyphs(text: displayText, fontSize: fontSize)
            let pillW = measuredW + fontSize * 1.9
            let pillAnchor = CGPoint(x: visual.to.x + 24, y: visual.to.y + 12)

            var typeCtx = ctx
            typeCtx.opacity *= exitFade * masterOpacity
            drawInkText(
                into: &typeCtx,
                text: displayText,
                anchor: pillAnchor,
                style: .pill,
                align: .left,
                fontSize: fontSize,
                reveal: reveal,
                glow: glow,
                tone: visual.tone,
                palette: palette,
                isMuted: false,
                bounds: size
            )

            if submit {
                let keyStart = typeDur + 0.05
                let keyDT = max(0, dt - keyStart)
                if keyDT > 0 || reducedMotion {
                    let capEntry = reducedMotion ? 1.0 : easeOutCubic(clamp01(keyDT / 0.16))
                    let capPress = reducedMotion ? 0.0 : sin(clamp01((keyDT - 0.12) / 0.22) * .pi)
                    let capX = min(size.width - 28, pillAnchor.x + pillW + 20)
                    let capY = max(56, min(size.height - 24, pillAnchor.y))
                    drawKeycap(
                        into: &typeCtx,
                        glyph: "⏎",
                        center: CGPoint(x: capX, y: capY),
                        size: 26,
                        alpha: capEntry * exitFade * masterOpacity,
                        press: capPress,
                        lit: capPress > 0.05 ? 1.0 : 0.0,
                        palette: palette
                    )

                    let checkElapsed = max(0, keyDT - 0.24)
                    if checkElapsed > 0 || reducedMotion {
                        let checkDur: TimeInterval = 0.28
                        let checkProgress = reducedMotion ? 1.0 : easeOutCubic(clamp01(checkElapsed / checkDur))
                        let checkGlow = reducedMotion ? 0.0 : glowFor(elapsed: checkElapsed, drawDuration: checkDur)
                        let checkOrigin = CGPoint(x: min(size.width - 20, capX + 18), y: capY)
                        drawStroke(
                            into: &typeCtx,
                            rawPoints: checkPath(at: checkOrigin, scale: 0.85),
                            tone: visual.tone,
                            palette: palette,
                            options: StrokeOptions(
                                to: checkProgress,
                                width: 1.7 * (PenTuning.width / 1.8),
                                glow: checkGlow,
                                taper: true,
                                isMuted: false
                            )
                        )
                    }
                }
            }
        }
    }

    // MARK: - Complete Mark & Guided-Wait Rendering

    /// Renders every live mark plus guided-wait feedback, exit animations, keycaps, and action flights.
    static func drawAllMarks(
        into ctx: inout GraphicsContext,
        marks: [LiveOverlayMark],
        size: CGSize,
        now: TimeInterval,
        masterOpacity: Double,
        reducedMotion: Bool,
        palette: PointerPalette,
        activeWait: StageActiveWait? = nil,
        pointerLocation: CGPoint? = nil,
        activeClear: StageActiveClear? = nil,
        scrollSlip: CGSize = .zero,
        keyPress: StageKeyPressVisual? = nil,
        actionVisual: StageActionVisual? = nil
    ) {
        guard size.width > 1, size.height > 1, masterOpacity > 0.005 else { return }

        let slipDistance = hypot(scrollSlip.width, scrollSlip.height)
        let scrollSlipAlpha = slipDistance > 0.1
            ? (1.0 - clamp01(Double(slipDistance / ScreenPointerStaleWatch.scrollThreshold)))
            : 1.0

        let waitRect: CGRect? = activeWait?.region.map {
            denormalizeRect(Double($0.minX), Double($0.minY), Double($0.width), Double($0.height), in: size)
        }
        let waitFinishDT: TimeInterval? = {
            guard let activeWait, activeWait.finishOutcome != nil, let finishedAt = activeWait.finishedAt else { return nil }
            return max(0, now - finishedAt)
        }()

        // Compute exit modifiers shared across marks from guided-wait endings or explicit clears.
        var markOpacityMultiplier = scrollSlipAlpha
        var labelOpacityMultiplier = scrollSlipAlpha
        var retractFactor = 0.0
        var timeoutDrain = 0.0
        var frozenAtTime: TimeInterval? = nil

        if let outcome = activeWait?.finishOutcome, let dt = waitFinishDT {
            switch outcome {
            case .matched:
                markOpacityMultiplier *= 1.0 - clamp01(dt / (reducedMotion ? 0.12 : 0.25))
                labelOpacityMultiplier *= 1.0 - clamp01(dt / (reducedMotion ? 0.10 : 0.20))
            case .cancelled:
                if reducedMotion {
                    let f = 1.0 - clamp01(dt / 0.12)
                    markOpacityMultiplier *= f
                    labelOpacityMultiplier *= f
                } else {
                    retractFactor = max(retractFactor, easeInOutCubic(clamp01(dt / 0.35)))
                    labelOpacityMultiplier *= 1.0 - clamp01(dt / 0.18)
                }
            case .timedOut:
                timeoutDrain = max(timeoutDrain, clamp01(dt / (reducedMotion ? 0.12 : 0.40)))
                markOpacityMultiplier *= 1.0 - clamp01((dt - 0.45) / 0.45)
                labelOpacityMultiplier *= 1.0 - clamp01(dt / 0.35)
            }
        } else if let activeClear {
            let dt = max(0, now - activeClear.startedAt)
            switch activeClear.reason {
            case .retract:
                if reducedMotion {
                    let f = 1.0 - clamp01(dt / 0.14)
                    markOpacityMultiplier *= f
                    labelOpacityMultiplier *= f
                } else {
                    retractFactor = max(retractFactor, easeInOutCubic(clamp01(dt / 0.35)))
                    labelOpacityMultiplier *= 1.0 - clamp01(dt / 0.18)
                }
            case .freeze:
                frozenAtTime = activeClear.startedAt
                timeoutDrain = 1.0
                let fade = 1.0 - clamp01(dt / (reducedMotion ? 0.14 : 0.32))
                markOpacityMultiplier *= fade
                labelOpacityMultiplier *= fade
            case .fade(let dur):
                let fade = 1.0 - clamp01(dt / max(0.05, dur))
                markOpacityMultiplier *= fade
                labelOpacityMultiplier *= fade
            }
        }

        // Apply scroll slip translation to screen-pinned marks.
        var marksCtx = ctx
        if slipDistance > 0.1 {
            marksCtx.translateBy(x: scrollSlip.width, y: scrollSlip.height)
        }

        // Track tone of the target mark for wait overlays (badge, check, "Done").
        var waitTone: StageInkTone = activeWait?.inkTone ?? marks.last?.inkTone ?? .onDark

        for item in marks {
            let effectiveNow = frozenAtTime ?? now
            let elapsed = max(0, effectiveNow - item.createdAt)
            let quiet = StageQuietStyle.forBeatAge(item.beatAge)
            let baseAlpha = quiet.alpha * masterOpacity * markOpacityMultiplier
            guard baseAlpha > 0.005 else { continue }

            let hasTravel = !reducedMotion && item.travelFrom != nil && retractFactor == 0 && frozenAtTime == nil
            let travelSpan: TimeInterval = hasTravel ? min(PenTuning.travelDuration, item.drawDuration * 0.32) : 0
            let strokeSpan: TimeInterval = max(0.08, item.drawDuration - travelSpan)

            if hasTravel, let travelFrom = item.travelFrom, let endpoints = strokeEndpoints(for: item.mark, in: size) {
                let travelProgress = travelSpan > 0 ? clamp01(elapsed / travelSpan) : 1.0
                let postArrival = max(0, elapsed - travelSpan)
                var travelLayer = marksCtx
                travelLayer.opacity = baseAlpha
                drawPenTravel(
                    into: &travelLayer,
                    from: travelFrom,
                    to: endpoints.start,
                    travelProgress: travelProgress,
                    postArrivalElapsed: postArrival,
                    tone: item.inkTone,
                    palette: palette,
                    isMuted: quiet.isMuted || timeoutDrain > 0.4
                )
            }

            let drawElapsed = max(0, elapsed - travelSpan)
            let rawDraw = strokeSpan > 0 ? clamp01(drawElapsed / strokeSpan) : 1.0
            let drawnProgress = reducedMotion ? 1.0 : easeInOutCubic(rawDraw)
            let progress = drawnProgress * (1.0 - retractFactor)
            let fadeIn = reducedMotion ? rawDraw : 1.0
            let isMuted = quiet.isMuted || timeoutDrain > 0.4
            let baseGlow = (reducedMotion || isMuted || frozenAtTime != nil) ? 0.0 : glowFor(elapsed: drawElapsed, drawDuration: strokeSpan)
            let retractGlow = (retractFactor > 0 && retractFactor < 1 && !reducedMotion) ? 0.8 : 0.0
            let glow = max(baseGlow * (1.0 - timeoutDrain), retractGlow)
            let timeoutWidthScale = CGFloat(1.0 - 0.33 * (frozenAtTime != nil ? 0.0 : timeoutDrain))
            let scaledWidth: (CGFloat) -> CGFloat = { base in
                base * (PenTuning.width / 1.8) * quiet.widthScale * timeoutWidthScale
            }

            guard drawElapsed > 0 || reducedMotion || !hasTravel else { continue }

            var layer = marksCtx
            layer.opacity = baseAlpha * fadeIn

            switch item.mark {
            case .ring(let nx, let ny, let nw, let nh, let label):
                let rect = denormalizeRect(nx, ny, nw, nh, in: size)
                let isWaitTarget = waitRect.map { $0.intersects(rect.insetBy(dx: -24, dy: -24)) } ?? false
                if isWaitTarget { waitTone = item.inkTone }
                let near: Double = (isWaitTarget && activeWait?.event == .click && activeWait?.finishOutcome == nil && activeClear == nil && !reducedMotion)
                    ? pointerProximity(pointer: pointerLocation, targetRect: rect)
                    : 0.0
                let tighten = CGFloat(1.0 - 0.08 * near)
                let pts = handRing(around: rect, tightenScale: tighten)
                let ringWidth = scaledWidth(1.9) + CGFloat(0.4 * near)
                let ringGlow = max(glow, 0.9 * near)
                let headOverride: CGFloat? = near > 0.05 ? 10_000 : nil

                drawStroke(
                    into: &layer,
                    rawPoints: pts,
                    tone: item.inkTone,
                    palette: palette,
                    options: StrokeOptions(
                        to: progress,
                        width: ringWidth,
                        glow: ringGlow,
                        taper: true,
                        isMuted: isMuted,
                        headLengthOverride: headOverride
                    )
                )
                if let label, labelOpacityMultiplier > 0.01 {
                    var labelLayer = layer
                    labelLayer.opacity *= labelOpacityMultiplier / max(0.001, markOpacityMultiplier)
                    let anchor = CGPoint(x: rect.midX, y: rect.minY - PenTuning.padding.height - 16)
                    drawMarkLabel(into: &labelLayer, text: label, anchor: anchor, align: .center,
                                  drawElapsed: drawElapsed, strokeSpan: strokeSpan, reducedMotion: reducedMotion,
                                  tone: item.inkTone, palette: palette, isMuted: isMuted, bounds: size)
                }

            case .frame(let nx, let ny, let nw, let nh, let label):
                let rect = denormalizeRect(nx, ny, nw, nh, in: size)
                let padded = rect.insetBy(dx: -6, dy: -4)
                let radius = min(9, min(padded.width, padded.height) * 0.2)
                let pts = roundedRectPath(padded, radius: radius)
                drawStroke(
                    into: &layer,
                    rawPoints: pts,
                    tone: item.inkTone,
                    palette: palette,
                    options: StrokeOptions(
                        to: progress,
                        width: scaledWidth(1.6),
                        glow: glow,
                        taper: false,
                        isMuted: isMuted
                    )
                )
                if let label, labelOpacityMultiplier > 0.01 {
                    var labelLayer = layer
                    labelLayer.opacity *= labelOpacityMultiplier / max(0.001, markOpacityMultiplier)
                    let belowY = padded.maxY + 16
                    let anchorY = belowY + 14 < size.height ? belowY : padded.minY - 16
                    drawMarkLabel(into: &labelLayer, text: label, anchor: CGPoint(x: padded.minX, y: anchorY), align: .left,
                                  drawElapsed: drawElapsed, strokeSpan: strokeSpan, reducedMotion: reducedMotion,
                                  tone: item.inkTone, palette: palette, isMuted: isMuted, bounds: size)
                }

            case .arrow(let fx, let fy, let tx, let ty, let label):
                let p0 = denormalizePoint(fx, fy, in: size)
                let p1 = denormalizePoint(tx, ty, in: size)
                let len = max(1, hypot(p1.x - p0.x, p1.y - p0.y))
                let bend = min(38, max(10, len * 0.14)) * (p1.y >= p0.y ? -1 : 1)
                let pts = curvePath(from: p0, to: p1, bend: bend, steps: 48)
                drawStroke(
                    into: &layer,
                    rawPoints: pts,
                    tone: item.inkTone,
                    palette: palette,
                    options: StrokeOptions(
                        to: progress,
                        width: scaledWidth(1.6),
                        glow: glow,
                        taper: false,
                        isMuted: isMuted
                    )
                )
                if progress > 0.85, let end = pts.last {
                    let head = pointAndAngle(on: pts, at: 0.97)
                    let armLen: CGFloat = 8.5
                    let left = CGPoint(x: end.x - cos(head.angle - 0.55) * armLen, y: end.y - sin(head.angle - 0.55) * armLen)
                    let right = CGPoint(x: end.x - cos(head.angle + 0.55) * armLen, y: end.y - sin(head.angle + 0.55) * armLen)
                    drawStroke(
                        into: &layer,
                        rawPoints: [left, end, right],
                        tone: item.inkTone,
                        palette: palette,
                        options: StrokeOptions(
                            to: 1.0,
                            width: scaledWidth(1.6),
                            glow: glow,
                            taper: false,
                            isMuted: isMuted,
                            showTip: false
                        )
                    )
                }
                if let label, labelOpacityMultiplier > 0.01 {
                    var labelLayer = layer
                    labelLayer.opacity *= labelOpacityMultiplier / max(0.001, markOpacityMultiplier)
                    let mid = pointAndAngle(on: pts, at: 0.5).point
                    drawMarkLabel(into: &labelLayer, text: label, anchor: CGPoint(x: mid.x, y: mid.y - 16), align: .center,
                                  drawElapsed: drawElapsed, strokeSpan: strokeSpan, reducedMotion: reducedMotion,
                                  tone: item.inkTone, palette: palette, isMuted: isMuted, bounds: size)
                }

            case .line(let fx, let fy, let tx, let ty, let style, let label):
                let p0 = denormalizePoint(fx, fy, in: size)
                let p1 = denormalizePoint(tx, ty, in: size)
                let pts = linePath(from: p0, to: p1, style: style)
                let isDotted = style == .dotted
                drawStroke(
                    into: &layer,
                    rawPoints: pts,
                    tone: item.inkTone,
                    palette: palette,
                    options: StrokeOptions(
                        to: progress,
                        width: scaledWidth(isDotted ? 1.2 : 1.9),
                        glow: glow,
                        taper: !isDotted,
                        isMuted: isMuted,
                        dash: isDotted ? [3.5, 3.0] : [],
                        headLengthOverride: isDotted ? 24 : nil
                    )
                )
                if let label, labelOpacityMultiplier > 0.01 {
                    var labelLayer = layer
                    labelLayer.opacity *= labelOpacityMultiplier / max(0.001, markOpacityMultiplier)
                    let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5 - 16)
                    drawMarkLabel(into: &labelLayer, text: label, anchor: mid, align: .center,
                                  drawElapsed: drawElapsed, strokeSpan: strokeSpan, reducedMotion: reducedMotion,
                                  tone: item.inkTone, palette: palette, isMuted: isMuted, bounds: size)
                }

            case .point(let nx, let ny, let label):
                let center = denormalizePoint(nx, ny, in: size)
                drawPin(
                    into: &layer,
                    at: center,
                    progress: progress,
                    glow: glow,
                    width: scaledWidth(1.5),
                    tone: item.inkTone,
                    palette: palette,
                    isMuted: isMuted
                )
                if let label, labelOpacityMultiplier > 0.01 {
                    var labelLayer = layer
                    labelLayer.opacity *= labelOpacityMultiplier / max(0.001, markOpacityMultiplier)
                    drawMarkLabel(into: &labelLayer, text: label, anchor: CGPoint(x: center.x, y: center.y - 20), align: .center,
                                  drawElapsed: drawElapsed, strokeSpan: strokeSpan, reducedMotion: reducedMotion,
                                  tone: item.inkTone, palette: palette, isMuted: isMuted, bounds: size)
                }

            case .highlight(let nx, let ny, let nw, let nh, let label):
                let rect = denormalizeRect(nx, ny, nw, nh, in: size)
                let sweep = (reducedMotion ? 1.0 : easeOutCubic(rawDraw)) * (1.0 - retractFactor)
                drawHighlight(
                    into: &layer,
                    rect: rect,
                    progress: sweep,
                    tone: item.inkTone,
                    palette: palette,
                    isMuted: isMuted
                )
                if let label, labelOpacityMultiplier > 0.01 {
                    var labelLayer = layer
                    labelLayer.opacity *= labelOpacityMultiplier / max(0.001, markOpacityMultiplier)
                    drawMarkLabel(into: &labelLayer, text: label, anchor: CGPoint(x: rect.midX, y: rect.minY - 16), align: .center,
                                  drawElapsed: drawElapsed, strokeSpan: strokeSpan, reducedMotion: reducedMotion,
                                  tone: item.inkTone, palette: palette, isMuted: isMuted, bounds: size)
                }

            case .text(let nx, let ny, let content, let style):
                let center = denormalizePoint(nx, ny, in: size)
                let fontSize: CGFloat = style == .pill ? 12.0 : 13.5
                drawInkText(
                    into: &layer,
                    text: content,
                    anchor: center,
                    style: style,
                    align: .center,
                    fontSize: fontSize,
                    reveal: progress,
                    glow: glow,
                    tone: item.inkTone,
                    palette: palette,
                    isMuted: isMuted,
                    bounds: size
                )

            case .cursor(let nx, let ny, let label):
                if let label, labelOpacityMultiplier > 0.01 {
                    var labelLayer = layer
                    labelLayer.opacity *= labelOpacityMultiplier / max(0.001, markOpacityMultiplier)
                    let curNX = item.fromX.map { $0 + (nx - $0) * progress } ?? nx
                    let curNY = item.fromY.map { $0 + (ny - $0) * progress } ?? ny
                    let px = (curNX / 1000.0) * size.width
                    let py = (curNY / 1000.0) * size.height
                    drawMarkLabel(into: &labelLayer, text: label, anchor: CGPoint(x: px + 26, y: py + 12), align: .left,
                                  drawElapsed: drawElapsed, strokeSpan: strokeSpan, reducedMotion: reducedMotion,
                                  tone: item.inkTone, palette: palette, isMuted: isMuted, bounds: size)
                }

            case .waitFor, .clear:
                break
            }
        }

        // Guided-step click wait: step badge + matched check + "Done" pill.
        if let activeWait, let targetRect = waitRect {
            let armedElapsed = max(0, now - activeWait.armedAt)
            let badgeEntry = reducedMotion ? 1.0 : easeOutCubic(clamp01(armedElapsed / 0.25))

            if let stepNumber = activeWait.stepNumber {
                let badgePos = CGPoint(
                    x: max(18, targetRect.minX - PenTuning.padding.width + 1),
                    y: max(54, targetRect.minY - PenTuning.padding.height + 1)
                )
                let isDone = activeWait.finishOutcome == .matched
                let doneProgress: Double = {
                    guard isDone, let dt = waitFinishDT else { return 0 }
                    return reducedMotion ? 1.0 : clamp01((dt - 0.05) / 0.30)
                }()
                let badgeExit: Double = {
                    guard let outcome = activeWait.finishOutcome, let dt = waitFinishDT else { return scrollSlipAlpha }
                    switch outcome {
                    case .matched: return 1.0 - clamp01((dt - 0.70) / 0.25)
                    case .cancelled: return 1.0 - clamp01(dt / 0.18)
                    case .timedOut: return 1.0 - clamp01(dt / 0.35)
                    }
                }()
                drawStepBadge(
                    into: &marksCtx,
                    at: badgePos,
                    stepNumber: stepNumber,
                    alpha: badgeEntry * badgeExit * masterOpacity,
                    isDone: isDone,
                    doneProgress: doneProgress,
                    tone: waitTone,
                    palette: palette
                )
            }

            if activeWait.finishOutcome == .matched, let dt = waitFinishDT {
                let exitFade = 1.0 - clamp01((dt - 0.70) / 0.25)
                let checkDur: TimeInterval = 0.35
                let checkElapsed = max(0, dt - 0.06)
                let checkProgress = reducedMotion ? 1.0 : easeOutCubic(clamp01(checkElapsed / checkDur))
                let checkGlow = reducedMotion ? 0.0 : glowFor(elapsed: checkElapsed, drawDuration: checkDur)

                var checkLayer = marksCtx
                checkLayer.opacity = exitFade * masterOpacity
                let checkOriginX = targetRect.minX - 28 > 14 ? targetRect.minX - 28 : targetRect.maxX + 12
                let checkPts = checkPath(at: CGPoint(x: checkOriginX, y: targetRect.midY), scale: 1.0)
                drawStroke(
                    into: &checkLayer,
                    rawPoints: checkPts,
                    tone: waitTone,
                    palette: palette,
                    options: StrokeOptions(
                        to: checkProgress,
                        width: 1.9 * (PenTuning.width / 1.8),
                        glow: checkGlow,
                        taper: true,
                        isMuted: false
                    )
                )

                let doneElapsed = max(0, dt - 0.18)
                let doneReveal = reducedMotion ? 1.0 : easeOutCubic(clamp01(doneElapsed / 0.25))
                if doneReveal > 0.01 {
                    let doneGlow = reducedMotion ? 0.0 : glowFor(elapsed: doneElapsed, drawDuration: 0.25)
                    drawInkText(
                        into: &checkLayer,
                        text: "Done",
                        anchor: CGPoint(x: targetRect.midX, y: targetRect.minY - PenTuning.padding.height - 16),
                        style: .pill,
                        align: .center,
                        fontSize: 12.0,
                        reveal: doneReveal,
                        glow: doneGlow,
                        tone: waitTone,
                        palette: palette,
                        isMuted: false,
                        bounds: size
                    )
                }
            }
        }

        // Guided-step key wait: keycap row under the notch with live modifier lighting.
        if let activeWait, activeWait.event == .key {
            drawKeyWaitVisual(
                into: &ctx,
                wait: activeWait,
                size: size,
                now: now,
                masterOpacity: masterOpacity,
                reducedMotion: reducedMotion,
                palette: palette
            )
        }

        // One-shot `press_key` keycap row under the notch.
        if let keyPress {
            drawKeyPressVisual(
                into: &ctx,
                visual: keyPress,
                size: size,
                now: now,
                masterOpacity: masterOpacity,
                reducedMotion: reducedMotion,
                palette: palette
            )
        }

        // Oko's own click flight wake, click ripple, and typed-text pill.
        if let actionVisual {
            drawActionVisualCanvas(
                into: &ctx,
                visual: actionVisual,
                size: size,
                now: now,
                masterOpacity: masterOpacity,
                reducedMotion: reducedMotion,
                palette: palette
            )
        }
    }

    private static func drawMarkLabel(
        into ctx: inout GraphicsContext,
        text: String,
        anchor: CGPoint,
        align: TextAlignment,
        drawElapsed: TimeInterval,
        strokeSpan: TimeInterval,
        reducedMotion: Bool,
        tone: StageInkTone,
        palette: PointerPalette,
        isMuted: Bool,
        bounds: CGSize
    ) {
        let labelDelay = strokeSpan * 0.72
        let labelDur: TimeInterval = 0.28
        let raw = reducedMotion ? 1.0 : clamp01((drawElapsed - labelDelay) / labelDur)
        guard raw > 0.001 else { return }
        let reveal = reducedMotion ? 1.0 : easeOutCubic(raw)
        let labelGlow = (reducedMotion || isMuted) ? 0.0 : glowFor(elapsed: max(0, drawElapsed - labelDelay), drawDuration: labelDur)
        drawInkText(
            into: &ctx,
            text: text,
            anchor: anchor,
            style: .pill,
            align: align,
            fontSize: 12.0,
            reveal: reveal,
            glow: labelGlow,
            tone: tone,
            palette: palette,
            isMuted: isMuted,
            bounds: bounds
        )
    }
}

/// Deterministic canvas view usable both in `StageOverlayController` and `ImageRenderer` tests.
struct StageMarksCanvasView: View {
    let marks: [LiveOverlayMark]
    let displaySize: CGSize
    let now: TimeInterval
    let masterOpacity: Double
    let reducedMotion: Bool
    let palette: PointerPalette
    var activeWait: StageActiveWait? = nil
    var pointerLocation: CGPoint? = nil
    var activeClear: StageActiveClear? = nil
    var scrollSlip: CGSize = .zero
    var keyPress: StageKeyPressVisual? = nil
    var actionVisual: StageActionVisual? = nil

    var body: some View {
        let slipDist = hypot(scrollSlip.width, scrollSlip.height)
        let slipAlpha = slipDist > 0.1
            ? (1.0 - StagePenRenderer.clamp01(Double(slipDist / ScreenPointerStaleWatch.scrollThreshold)))
            : 1.0

        ZStack(alignment: .topLeading) {
            Color.clear
            Canvas { ctx, size in
                StagePenRenderer.drawAllMarks(
                    into: &ctx,
                    marks: marks,
                    size: size,
                    now: now,
                    masterOpacity: masterOpacity,
                    reducedMotion: reducedMotion,
                    palette: palette,
                    activeWait: activeWait,
                    pointerLocation: pointerLocation,
                    activeClear: activeClear,
                    scrollSlip: scrollSlip,
                    keyPress: keyPress,
                    actionVisual: actionVisual
                )
            }
            .allowsHitTesting(false)

            // Gliding Oko pointer for stage `point_cursor(...)` marks
            ForEach(marks) { item in
                if case .cursor(let nx, let ny, _) = item.mark {
                    let elapsed = max(0, now - item.createdAt)
                    let rawProgress = item.drawDuration > 0 ? min(1, elapsed / item.drawDuration) : 1
                    let drawProgress = reducedMotion ? 1.0 : StagePenRenderer.easeOutCubic(rawProgress)
                    let quiet = StageQuietStyle.forBeatAge(item.beatAge)
                    let effectiveOpacity = quiet.alpha * masterOpacity * slipAlpha
                    let curNX = item.fromX.map { $0 + (nx - $0) * drawProgress } ?? nx
                    let curNY = item.fromY.map { $0 + (ny - $0) * drawProgress } ?? ny
                    let px = (curNX / 1000.0) * displaySize.width + scrollSlip.width
                    let py = (curNY / 1000.0) * displaySize.height + scrollSlip.height
                    let isGliding = item.fromX != nil && item.fromY != nil
                    let travel = (reducedMotion || isGliding) ? 0 : (1 - drawProgress) * 18
                    let scale = (reducedMotion || isGliding) ? 1.0 : 0.86 + 0.14 * drawProgress

                    ScreenPointerArrow(finish: .full, palette: palette, phase: 0)
                        .scaleEffect(
                            x: (px > displaySize.width - 33 ? -1 : 1) * scale,
                            y: (py > displaySize.height - 33 ? -1 : 1) * scale,
                            anchor: .topLeading
                        )
                        .offset(x: px + travel, y: py + travel)
                        .opacity(effectiveOpacity)
                }
            }

            // Oko's own action pointer during click flight, cancel-in-place, or typing
            if let actionVisual {
                let state = StagePenRenderer.actionPointerState(for: actionVisual, now: now, reducedMotion: reducedMotion)
                if state.opacity > 0.01 {
                    ScreenPointerArrow(finish: .full, palette: palette, phase: 0)
                        .saturation(state.isCancelled ? 0 : 1)
                        .scaleEffect(
                            x: state.point.x > displaySize.width - 33 ? -1 : 1,
                            y: state.point.y > displaySize.height - 33 ? -1 : 1,
                            anchor: .topLeading
                        )
                        .offset(x: state.point.x, y: state.point.y)
                        .opacity(state.opacity * masterOpacity)
                }
            }
        }
        .frame(width: displaySize.width, height: displaySize.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
