// File: StageOverlayController.swift
// Owns the transparent, click-through `NSPanel` and SwiftUI Canvas renderer for live
// screen-pinned marks (`frame`, `ring`, `arrow`, `point`, and smoked-glass label pills),
// matching the canonical finish in `Design/present/marks.js`.

import AppKit
import IslandCore
import IslandUI
import SwiftUI

/// Presenting boundary for live stage marks (`ring`, `frame`, `arrow`, `point`, `clear`).
/// Protocol-backed so `StageCoordinator` is unit-testable without AppKit windows.
@MainActor
protocol StageMarksPresenting: AnyObject {
    func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature)
    func updateBeatOpacity(beat: Int, opacity: Double)
    func clearMarks(fadeDuration: Double)
    func dismissImmediately()
}

/// One live mark tracked by `StageMarksViewModel`.
struct LiveOverlayMark: Identifiable {
    let id: Int
    var beat: Int
    var mark: StageMark
    var drawDuration: Double
    var createdAt: TimeInterval
    var beatOpacity: Double = 1.0
    /// Previous normalized `(x, y)` used by `cursor()` to glide smoothly from its last target.
    var fromX: Double? = nil
    var fromY: Double? = nil
}

@MainActor
final class StageMarksViewModel: ObservableObject {
    @Published var displaySize: CGSize = .zero
    @Published var marks: [LiveOverlayMark] = []
    @Published var masterOpacity: Double = 1.0
    @Published var reducedMotion = false
}

/// Transparent, borderless, non-activating, click-through overlay panel covering one `NSScreen`.
private final class ScreenMarksPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }
}

/// Canonical tuning constants matching `Design/present/marks.js` (`DEFAULT_TUNING`).
private enum MarkTuning {
    static let borderWidth: CGFloat = 0.70
    static let cornerWidth: CGFloat = 1.30
    static let radius: CGFloat = 14
    static let dotLen: CGFloat = 3.5
    static let dotGap: CGFloat = 3.0
    static let naturalness: Double = 0.52
    static let wash: Double = 0.04
}

/// Deterministic `mulberry32` PRNG matching `Design/present/marks.js` so organic strokes never jitter.
private struct Mulberry32 {
    private var state: UInt32

    init(seed: Int) {
        self.state = UInt32(truncatingIfNeeded: seed)
    }

    mutating func next() -> Double {
        state = state &+ 0x6D2B79F5
        var t = (state ^ (state >> 15)) &* (1 | state)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        let out = t ^ (t >> 14)
        return Double(out) / 4_294_967_296.0
    }
}

/// Native SwiftUI port of Oko's canonical Present finish (`Design/present/marks.js`):
/// - `frame`: 0.70pt organic rounded perimeter (14pt radius, 52% naturalness, 4% wash) + 1.30pt highlighted rounded corners
/// - `ring`:  clean organic ellipse (52% naturalness, 4% wash, no target ticks)
/// - `arrow`: 3.5pt/3pt dotted hairline + open chevron + post-draw light bead that glides once and rests at the tip
/// - `point`: Oko signature `ScreenPointerArrow` with sweep sheen (no landing ripple)
/// - pills:   clean text-only smoked-glass pills (no colored dot)
private struct StageOverlayView: View {
    @ObservedObject var model: StageMarksViewModel
    @AppStorage(PointerPalette.key) private var palette = PointerPalette.initial

    private var accentColor: Color {
        palette.colors.first ?? Color(red: 0.18, green: 0.55, blue: 1.0)
    }

    var body: some View {
        TimelineView(.animation(paused: model.marks.isEmpty)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .topLeading) {
                Color.clear
                Canvas { ctx, size in
                    drawMarks(into: &ctx, size: size, now: now)
                }
                .allowsHitTesting(false)

                // Gliding cursor arrow & clean text-only smoked-glass label pills
                ForEach(model.marks) { item in
                    let elapsed = max(0, now - item.createdAt)
                    let rawProgress = item.drawDuration > 0 ? min(1, elapsed / item.drawDuration) : 1
                    let drawProgress = model.reducedMotion ? 1.0 : easeOutCubic(rawProgress)
                    let effectiveOpacity = item.beatOpacity * model.masterOpacity
                    let labelProgress = model.reducedMotion ? rawProgress : max(0, min(1, (rawProgress - 0.35) / 0.45))
                    let isActive = item.beatOpacity >= 0.95

                    if case .cursor(let nx, let ny, _) = item.mark {
                        let curNX = item.fromX.map { $0 + (nx - $0) * drawProgress } ?? nx
                        let curNY = item.fromY.map { $0 + (ny - $0) * drawProgress } ?? ny
                        let px = (curNX / 1000.0) * model.displaySize.width
                        let py = (curNY / 1000.0) * model.displaySize.height
                        let isGliding = item.fromX != nil && item.fromY != nil
                        let travel = (model.reducedMotion || isGliding) ? 0 : (1 - drawProgress) * 18
                        let scale = (model.reducedMotion || isGliding) ? 1.0 : 0.86 + 0.14 * drawProgress
                        let sweepPhase = isActive ? (elapsed.truncatingRemainder(dividingBy: 2.4)) / 1.15 : 0
                        ScreenPointerArrow(finish: .sweep, palette: palette, phase: min(1, sweepPhase))
                            .scaleEffect(x: (px > model.displaySize.width - 33 ? -1 : 1) * scale,
                                         y: (py > model.displaySize.height - 33 ? -1 : 1) * scale,
                                         anchor: .topLeading)
                            .offset(x: px + travel, y: py + travel)
                            .opacity(effectiveOpacity)
                    }

                    if case .text(let nx, let ny, let content, let style) = item.mark {
                        let px = (nx / 1000.0) * model.displaySize.width
                        let py = (ny / 1000.0) * model.displaySize.height
                        let lift = model.reducedMotion ? 0 : (1 - drawProgress) * 5
                        let textScale = model.reducedMotion ? 1.0 : 0.95 + 0.05 * drawProgress
                        let textAlpha = (model.reducedMotion ? rawProgress : min(1, rawProgress * 2.5)) * effectiveOpacity
                        StageTextLayout(center: CGPoint(x: px, y: py)) {
                            switch style {
                            case .pill:
                                Text(content)
                                    .font(SignatureTypography.font(size: 13, weight: .medium))
                                    .foregroundStyle(Color(red: 0.96, green: 0.95, blue: 0.93))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(4)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 28)
                                    .background {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(.black.opacity(0.78))
                                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                                    }
                                    .environment(\.colorScheme, .dark)
                                    .shadow(color: .black.opacity(0.32), radius: 3, y: 1.5)
                                    .scaleEffect(textScale)
                                    .offset(y: lift)
                            case .plain:
                                Text(content)
                                    .font(SignatureTypography.font(size: 14, weight: .medium))
                                    .foregroundStyle(Color(red: 0.96, green: 0.95, blue: 0.93))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(4)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                                    .shadow(color: .black.opacity(0.85), radius: 2, y: 1)
                                    .shadow(color: .black.opacity(0.55), radius: 5, y: 0)
                                    .scaleEffect(textScale)
                                    .offset(y: lift)
                            }
                        }
                        .opacity(textAlpha)
                    }

                    if let label = markLabel(item.mark), let anchor = labelAnchor(for: item, drawProgress: drawProgress, in: model.displaySize) {
                        let lift = model.reducedMotion ? 0 : (1 - labelProgress) * 5
                        let pillScale = model.reducedMotion ? 1.0 : 0.95 + 0.05 * labelProgress
                        MarkLabelLayout(anchor: anchor) {
                            Text(label)
                                .font(SignatureTypography.font(size: 12, weight: .medium))
                                .foregroundStyle(Color(red: 0.96, green: 0.95, blue: 0.93))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background { Capsule().fill(.black.opacity(0.78)).background(.ultraThinMaterial, in: Capsule()) }
                                .overlay { Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 1) }
                                .environment(\.colorScheme, .dark)
                                .shadow(color: .black.opacity(0.32), radius: 3, y: 1.5)
                                .scaleEffect(pillScale)
                                .offset(y: lift)
                        }
                        .opacity(effectiveOpacity * labelProgress)
                    }
                }
            }
            .frame(width: model.displaySize.width, height: model.displaySize.height, alignment: .topLeading)
            .transaction { $0.animation = nil }
        }
        .allowsHitTesting(false)
    }

    private func drawMarks(into ctx: inout GraphicsContext, size: CGSize, now: TimeInterval) {
        guard size.width > 1, size.height > 1 else { return }
        let ink = Color(red: 244.0 / 255.0, green: 243.0 / 255.0, blue: 238.0 / 255.0)
        let inkMuted = ink.opacity(0.36)
        let counter = Color(red: 10.0 / 255.0, green: 11.0 / 255.0, blue: 14.0 / 255.0).opacity(0.74)

        for item in model.marks {
            let elapsed = max(0, now - item.createdAt)
            let raw = item.drawDuration > 0 ? min(1, elapsed / item.drawDuration) : 1
            let progress = model.reducedMotion ? 1.0 : easeOutCubic(raw)
            let alpha = (model.reducedMotion ? raw : min(1, raw * 3.5)) * item.beatOpacity * model.masterOpacity
            guard alpha > 0.005 else { continue }
            let isActive = item.beatOpacity >= 0.95

            var layer = ctx
            layer.opacity = alpha

            switch item.mark {
            case .frame(let nx, let ny, let nw, let nh, _):
                let rect = CGRect(
                    x: (nx / 1000.0) * size.width,
                    y: (ny / 1000.0) * size.height,
                    width: (nw / 1000.0) * size.width,
                    height: (nh / 1000.0) * size.height
                )
                drawFrame(&layer, rect: rect, seed: item.id, progress: raw, isActive: isActive,
                          ink: ink, inkMuted: inkMuted, counter: counter)

            case .ring(let nx, let ny, let nw, let nh, _):
                let rect = CGRect(
                    x: (nx / 1000.0) * size.width,
                    y: (ny / 1000.0) * size.height,
                    width: (nw / 1000.0) * size.width,
                    height: (nh / 1000.0) * size.height
                )
                drawRing(&layer, rect: rect, seed: item.id, progress: raw, isActive: isActive,
                         ink: ink, counter: counter)

            case .arrow(let fx, let fy, let tx, let ty, _):
                let p0 = CGPoint(x: (fx / 1000.0) * size.width, y: (fy / 1000.0) * size.height)
                let p1 = CGPoint(x: (tx / 1000.0) * size.width, y: (ty / 1000.0) * size.height)
                drawArrow(&layer, from: p0, to: p1, seed: item.id, progress: progress,
                          elapsed: elapsed, drawDuration: item.drawDuration,
                          ink: ink, counter: counter)

            case .point(let nx, let ny, _):
                let center = CGPoint(x: (nx / 1000.0) * size.width, y: (ny / 1000.0) * size.height)
                drawPoint(&layer, at: center, progress: raw, isActive: isActive, ink: ink, counter: counter)

            case .highlight(let nx, let ny, let nw, let nh, _):
                let rect = CGRect(
                    x: (nx / 1000.0) * size.width,
                    y: (ny / 1000.0) * size.height,
                    width: (nw / 1000.0) * size.width,
                    height: (nh / 1000.0) * size.height
                )
                drawHighlight(&layer, rect: rect, progress: progress, isActive: isActive, ink: ink)

            case .line(let fx, let fy, let tx, let ty, let style, _):
                let p0 = CGPoint(x: (fx / 1000.0) * size.width, y: (fy / 1000.0) * size.height)
                let p1 = CGPoint(x: (tx / 1000.0) * size.width, y: (ty / 1000.0) * size.height)
                drawLine(&layer, from: p0, to: p1, style: style, seed: item.id,
                         progress: progress, isActive: isActive, ink: ink, counter: counter)

            case .cursor, .text, .waitFor, .clear:
                break
            }
        }
    }

    private func strokeCrisp(_ ctx: inout GraphicsContext, path: Path, ink: Color, counter: Color, width: CGFloat, dash: [CGFloat] = []) {
        let baseStyle = StrokeStyle(lineWidth: width + 1.4, lineCap: .round, lineJoin: .round, dash: dash)
        let topStyle = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash)
        ctx.stroke(path, with: .color(counter), style: baseStyle)
        ctx.stroke(path, with: .color(ink), style: topStyle)
    }

    private func drawFrame(_ ctx: inout GraphicsContext, rect: CGRect, seed: Int, progress: Double,
                           isActive: Bool, ink: Color, inkMuted: Color, counter: Color) {
        let p = model.reducedMotion ? 1.0 : easeOutBack(progress)
        let snapOffset = (1.0 - min(1.05, p)) * 10.0
        let rRect = rect.insetBy(dx: -snapOffset, dy: -snapOffset)
        guard rRect.width > 1, rRect.height > 1 else { return }

        let radius = max(4, min(MarkTuning.radius, min(rRect.width, rRect.height) * 0.25))
        let arm = max(9, min(18, min(rRect.width, rRect.height) * 0.15))

        if MarkTuning.wash > 0.002 {
            let washOpacity = MarkTuning.wash * min(1.0, progress * 1.3)
            ctx.fill(Path(roundedRect: rRect, cornerRadius: radius), with: .color(ink.opacity(washOpacity)))
        }

        let perimeterPts = buildFramePoints(rect: rRect, radius: radius, seed: seed, naturalness: MarkTuning.naturalness)
        let perimeter = polylinePath(perimeterPts)
        ctx.stroke(perimeter, with: .color(counter.opacity(0.45)),
                   style: StrokeStyle(lineWidth: MarkTuning.borderWidth + 1.2, lineCap: .round, lineJoin: .round))
        ctx.stroke(perimeter, with: .color(inkMuted),
                   style: StrokeStyle(lineWidth: MarkTuning.borderWidth, lineCap: .round, lineJoin: .round))

        var brackets = Path()
        // Top-left
        brackets.move(to: CGPoint(x: rRect.minX, y: rRect.minY + radius + arm))
        brackets.addLine(to: CGPoint(x: rRect.minX, y: rRect.minY + radius))
        brackets.addQuadCurve(to: CGPoint(x: rRect.minX + radius, y: rRect.minY), control: CGPoint(x: rRect.minX, y: rRect.minY))
        brackets.addLine(to: CGPoint(x: rRect.minX + radius + arm, y: rRect.minY))
        // Top-right
        brackets.move(to: CGPoint(x: rRect.maxX - radius - arm, y: rRect.minY))
        brackets.addLine(to: CGPoint(x: rRect.maxX - radius, y: rRect.minY))
        brackets.addQuadCurve(to: CGPoint(x: rRect.maxX, y: rRect.minY + radius), control: CGPoint(x: rRect.maxX, y: rRect.minY))
        brackets.addLine(to: CGPoint(x: rRect.maxX, y: rRect.minY + radius + arm))
        // Bottom-right
        brackets.move(to: CGPoint(x: rRect.maxX, y: rRect.maxY - radius - arm))
        brackets.addLine(to: CGPoint(x: rRect.maxX, y: rRect.maxY - radius))
        brackets.addQuadCurve(to: CGPoint(x: rRect.maxX - radius, y: rRect.maxY), control: CGPoint(x: rRect.maxX, y: rRect.maxY))
        brackets.addLine(to: CGPoint(x: rRect.maxX - radius - arm, y: rRect.maxY))
        // Bottom-left
        brackets.move(to: CGPoint(x: rRect.minX + radius + arm, y: rRect.maxY))
        brackets.addLine(to: CGPoint(x: rRect.minX + radius, y: rRect.maxY))
        brackets.addQuadCurve(to: CGPoint(x: rRect.minX, y: rRect.maxY - radius), control: CGPoint(x: rRect.minX, y: rRect.maxY))
        brackets.addLine(to: CGPoint(x: rRect.minX, y: rRect.maxY - radius - arm))

        strokeCrisp(&ctx, path: brackets, ink: ink, counter: counter,
                    width: isActive ? MarkTuning.cornerWidth : MarkTuning.cornerWidth * 0.72)
    }

    private func drawRing(_ ctx: inout GraphicsContext, rect: CGRect, seed: Int, progress: Double,
                          isActive: Bool, ink: Color, counter: Color) {
        let p = model.reducedMotion ? 1.0 : easeOutCubic(progress)
        let cx = rect.midX, cy = rect.midY
        let rx = rect.width * 0.52, ry = rect.height * 0.54
        guard rx > 1, ry > 1 else { return }

        if MarkTuning.wash > 0.002 {
            let washRect = CGRect(x: cx - rx * 0.98, y: cy - ry * 0.98, width: rx * 1.96, height: ry * 1.96)
            ctx.fill(Path(ellipseIn: washRect), with: .color(ink.opacity(MarkTuning.wash * min(1.0, p * 1.3))))
        }

        let ringPts = buildRingPoints(cx: cx, cy: cy, rx: rx, ry: ry, seed: seed, naturalness: MarkTuning.naturalness)
        let vis = slicePolyline(ringPts, progress: p)
        guard vis.count >= 2 else { return }
        let width = isActive ? max(1.2, MarkTuning.cornerWidth * 0.85) : MarkTuning.borderWidth
        strokeCrisp(&ctx, path: polylinePath(vis), ink: ink, counter: counter, width: width)
    }

    private func drawArrow(_ ctx: inout GraphicsContext, from p0: CGPoint, to p1: CGPoint, seed: Int,
                           progress: Double, elapsed: TimeInterval, drawDuration: Double,
                           ink: Color, counter: Color) {
        let pts = buildArrowPoints(from: p0, to: p1, seed: seed, naturalness: MarkTuning.naturalness)
        let vis = slicePolyline(pts, progress: progress)
        guard vis.count >= 2 else { return }

        strokeCrisp(&ctx, path: polylinePath(vis), ink: ink, counter: counter,
                    width: max(0.85, MarkTuning.borderWidth * 1.25),
                    dash: [MarkTuning.dotLen, MarkTuning.dotGap])

        let tipSample = pointAndAngleAt(vis, frac: 1.0)
        let head = 8.5 * min(1.0, CGFloat(progress) * 2.0)
        var chevron = Path()
        chevron.move(to: CGPoint(x: tipSample.point.x - cos(tipSample.angle - 0.52) * head,
                                 y: tipSample.point.y - sin(tipSample.angle - 0.52) * head))
        chevron.addLine(to: tipSample.point)
        chevron.addLine(to: CGPoint(x: tipSample.point.x - cos(tipSample.angle + 0.52) * head,
                                    y: tipSample.point.y - sin(tipSample.angle + 0.52) * head))
        strokeCrisp(&ctx, path: chevron, ink: ink, counter: counter, width: max(1.1, MarkTuning.cornerWidth * 0.82))

        // Post-draw focus dot: waits until the arrow finishes drawing (progress >= 0.99),
        // glides once smoothly from origin to tip, and stays resting at the tip.
        if progress >= 0.99 {
            if model.reducedMotion, let end = pts.last {
                drawArrowDot(&ctx, at: end, alpha: 1.0)
            } else {
                let drawFinishTime = drawDuration > 0 ? drawDuration : 0.44
                let postDelay = 0.08
                let glideDur = 0.65
                let rawU = (elapsed - (drawFinishTime + postDelay)) / glideDur
                if rawU >= 0 {
                    let u = min(1.0, rawU)
                    let entryFade = min(1.0, rawU / 0.12)
                    let bead = pointAndAngleAt(pts, frac: easeOutCubic(u)).point
                    drawArrowDot(&ctx, at: bead, alpha: entryFade)
                }
            }
        }
    }

    private func drawArrowDot(_ ctx: inout GraphicsContext, at point: CGPoint, alpha: Double) {
        var glowCtx = ctx
        glowCtx.opacity *= alpha
        glowCtx.addFilter(.shadow(color: accentColor, radius: 3.5))
        glowCtx.fill(Path(ellipseIn: CGRect(x: point.x - 3.2, y: point.y - 3.2, width: 6.4, height: 6.4)),
                     with: .color(accentColor))

        var coreCtx = ctx
        coreCtx.opacity *= alpha
        coreCtx.fill(Path(ellipseIn: CGRect(x: point.x - 1.3, y: point.y - 1.3, width: 2.6, height: 2.6)),
                     with: .color(.white))
    }

    private func drawPoint(_ ctx: inout GraphicsContext, at center: CGPoint, progress: Double,
                           isActive: Bool, ink: Color, counter: Color) {
        let scale = model.reducedMotion ? 1.0 : max(0.25, easeOutBack(progress))
        let outerR = CGFloat(7.0 * scale)
        let innerR = CGFloat(2.8 * scale)

        if isActive {
            let haloR = CGFloat(12.5 * scale)
            let haloRect = CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2)
            ctx.fill(Path(ellipseIn: haloRect), with: .color(accentColor.opacity(0.18)))
        }

        let ringRect = CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)
        let ringPath = Path(ellipseIn: ringRect)
        ctx.fill(ringPath, with: .color(counter.opacity(0.55)))
        strokeCrisp(&ctx, path: ringPath, ink: ink, counter: counter, width: isActive ? 1.45 : 1.0)

        let dotRect = CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)
        ctx.fill(Path(ellipseIn: dotRect), with: .color(isActive ? accentColor : ink))
        if isActive {
            let coreR = CGFloat(1.15 * scale)
            let coreRect = CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2)
            ctx.fill(Path(ellipseIn: coreRect), with: .color(.white))
        }
    }

    private func drawHighlight(_ ctx: inout GraphicsContext, rect: CGRect, progress: Double,
                               isActive: Bool, ink: Color) {
        guard rect.width > 1, rect.height > 1 else { return }
        let padded = rect.insetBy(dx: -4, dy: -2.5)
        let sweepWidth = max(2, padded.width * CGFloat(progress))
        let visible = CGRect(x: padded.minX, y: padded.minY, width: sweepWidth, height: padded.height)
        let radius = max(3, min(5.5, padded.height * 0.28))
        let fillPath = Path(roundedRect: visible, cornerRadius: radius)

        ctx.fill(fillPath, with: .color(accentColor.opacity(isActive ? 0.26 : 0.14)))
        ctx.fill(fillPath, with: .color(ink.opacity(isActive ? 0.08 : 0.04)))

        var edge = Path()
        edge.move(to: CGPoint(x: visible.minX + radius * 0.5, y: visible.maxY - 0.5))
        edge.addLine(to: CGPoint(x: max(visible.minX + radius * 0.5, visible.maxX - radius * 0.5), y: visible.maxY - 0.5))
        ctx.stroke(edge, with: .color(accentColor.opacity(isActive ? 0.72 : 0.30)),
                   style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
    }

    private func drawLine(_ ctx: inout GraphicsContext, from p0: CGPoint, to p1: CGPoint,
                          style: StageLineStyle, seed: Int, progress: Double,
                          isActive: Bool, ink: Color, counter: Color) {
        guard hypot(p1.x - p0.x, p1.y - p0.y) > 1 else { return }
        let pts = buildLinePoints(from: p0, to: p1, seed: seed, naturalness: MarkTuning.naturalness)
        let vis = slicePolyline(pts, progress: progress)
        guard vis.count >= 2 else { return }

        let dash: [CGFloat] = style == .dotted ? [MarkTuning.dotLen, MarkTuning.dotGap] : []
        let width: CGFloat = switch style {
        case .solid: isActive ? 1.65 : 1.05
        case .dotted: isActive ? max(1.05, MarkTuning.borderWidth * 1.55) : MarkTuning.borderWidth
        }
        strokeCrisp(&ctx, path: polylinePath(vis), ink: ink, counter: counter, width: width, dash: dash)

        if !model.reducedMotion, progress > 0.02, progress < 0.99, let tip = vis.last {
            let fade = min(1.0, (1.0 - progress) / 0.18)
            drawArrowDot(&ctx, at: tip, alpha: fade)
        }
    }

    private func buildLinePoints(from p0: CGPoint, to p1: CGPoint,
                                 seed: Int, naturalness: Double, steps: Int = 36) -> [CGPoint] {
        let x0 = Double(p0.x), y0 = Double(p0.y)
        let x1 = Double(p1.x), y1 = Double(p1.y)
        let dx = x1 - x0, dy = y1 - y0
        let len = max(1.0, hypot(dx, dy))
        let nx = -dy / len, ny = dx / len
        var rand = Mulberry32(seed: seed)
        let phase = rand.next() * Double.pi * 2.0
        let arch = (rand.next() - 0.5) * 2.0 * naturalness
        let amp = 1.1 * naturalness
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let wave = sin(u * Double.pi) * (arch + amp * sin(u * Double.pi * 2.2 + phase))
            pts.append(CGPoint(
                x: x0 + dx * u + nx * wave,
                y: y0 + dy * u + ny * wave
            ))
        }
        return pts
    }

    private func buildRingPoints(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat,
                                 seed: Int, naturalness: Double, steps: Int = 104) -> [CGPoint] {
        var rand = Mulberry32(seed: seed)
        let startAngle = -Double.pi * 0.5 - naturalness * 0.6 + (rand.next() - 0.5) * 0.25 * naturalness
        let totalSweep = Double.pi * 2.0 + naturalness * 0.46
        let p1 = rand.next() * Double.pi * 2.0
        let p2 = rand.next() * Double.pi * 2.0
        let tilt = (rand.next() - 0.5) * 0.08 * naturalness
        let cosT = cos(tilt)
        let sinT = sin(tilt)

        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let angle = startAngle + u * totalSweep
            let wobble = 1.0 + naturalness * (0.032 * sin(2 * angle + p1) + 0.020 * cos(3 * angle + p2) + 0.022 * (u - 0.48))
            let lx = cos(angle) * Double(rx) * wobble
            let ly = sin(angle) * Double(ry) * wobble
            pts.append(CGPoint(
                x: Double(cx) + lx * cosT - ly * sinT,
                y: Double(cy) + lx * sinT + ly * cosT
            ))
        }
        return pts
    }

    private func buildFramePoints(rect: CGRect, radius: CGFloat, seed: Int,
                                  naturalness: Double, stepsPerSide: Int = 22) -> [CGPoint] {
        let x = Double(rect.minX), y = Double(rect.minY)
        let w = Double(rect.width), h = Double(rect.height)
        let r = min(Double(radius), w / 2.0, h / 2.0)
        var rand = Mulberry32(seed: seed)
        let p1 = rand.next() * Double.pi * 2.0
        let p2 = rand.next() * Double.pi * 2.0
        let bow = naturalness * 3.2

        var pts: [CGPoint] = []
        pts.reserveCapacity((stepsPerSide + 1) * 4 + 42)

        func pushEdge(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ nx: Double, _ ny: Double, _ phase: Double) {
            for i in 0...stepsPerSide {
                let u = Double(i) / Double(stepsPerSide)
                let arch = sin(u * Double.pi) * bow * sin(phase + u * 2.1)
                pts.append(CGPoint(
                    x: x0 + (x1 - x0) * u + nx * arch,
                    y: y0 + (y1 - y0) * u + ny * arch
                ))
            }
        }

        func pushArc(_ cx: Double, _ cy: Double, _ a0: Double, _ a1: Double) {
            let segs = 10
            for i in 1...segs {
                let a = a0 + (a1 - a0) * (Double(i) / Double(segs))
                let j = 1.0 + naturalness * 0.04 * sin(a * 3.0 + p1)
                pts.append(CGPoint(x: cx + cos(a) * r * j, y: cy + sin(a) * r * j))
            }
        }

        pushEdge(x + r, y, x + w - r, y, 0, -1, p1)
        pushArc(x + w - r, y + r, -Double.pi * 0.5, 0)
        pushEdge(x + w, y + r, x + w, y + h - r, 1, 0, p2)
        pushArc(x + w - r, y + h - r, 0, Double.pi * 0.5)
        pushEdge(x + w - r, y + h, x + r, y + h, 0, 1, p1 + 1.4)
        pushArc(x + r, y + h - r, Double.pi * 0.5, Double.pi)
        pushEdge(x, y + h - r, x, y + r, -1, 0, p2 + 1.7)
        pushArc(x + r, y + r, Double.pi, Double.pi * 1.5)

        if naturalness > 0.08 {
            let over = min(24.0, w * 0.08 * naturalness)
            pts.append(CGPoint(x: x + r + over, y: y + (rand.next() - 0.5) * 1.8 * naturalness))
        }
        return pts
    }

    private func buildArrowPoints(from p0: CGPoint, to p1: CGPoint, seed: Int,
                                  naturalness: Double, steps: Int = 56) -> [CGPoint] {
        let x0 = Double(p0.x), y0 = Double(p0.y)
        let x1 = Double(p1.x), y1 = Double(p1.y)
        let dx = x1 - x0, dy = y1 - y0
        let len = max(1.0, hypot(dx, dy))
        let nx = -dy / len, ny = dx / len
        var rand = Mulberry32(seed: seed)
        let curveScale = 0.07 + naturalness * 0.10
        let bend = min(44.0, max(8.0, len * curveScale)) * (rand.next() > 0.5 ? 1.0 : -1.0)
        let cx = (x0 + x1) * 0.5 + nx * bend
        let cy = (y0 + y1) * 0.5 + ny * bend
        let phase = rand.next() * Double.pi * 2.0

        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let mt = 1.0 - t
            let micro = naturalness * 1.6 * sin(t * Double.pi * 2.0 + phase) * sin(t * Double.pi)
            pts.append(CGPoint(
                x: mt * mt * x0 + 2 * mt * t * cx + t * t * x1 + nx * micro,
                y: mt * mt * y0 + 2 * mt * t * cy + t * t * y1 + ny * micro
            ))
        }
        return pts
    }

    private func slicePolyline(_ pts: [CGPoint], progress: Double) -> [CGPoint] {
        guard progress > 0, pts.count >= 2 else { return [] }
        if progress >= 1 { return pts }
        var cum: [Double] = [0]
        cum.reserveCapacity(pts.count)
        var total = 0.0
        for i in 1..<pts.count {
            total += hypot(Double(pts[i].x - pts[i - 1].x), Double(pts[i].y - pts[i - 1].y))
            cum.append(total)
        }
        let target = total * progress
        var out: [CGPoint] = [pts[0]]
        for i in 1..<pts.count {
            if cum[i] >= target {
                let segLen = max(1e-6, cum[i] - cum[i - 1])
                let f = CGFloat((target - cum[i - 1]) / segLen)
                out.append(CGPoint(
                    x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * f,
                    y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * f
                ))
                break
            }
            out.append(pts[i])
        }
        return out
    }

    private func pointAndAngleAt(_ pts: [CGPoint], frac: Double) -> (point: CGPoint, angle: CGFloat) {
        guard pts.count >= 2 else { return (.zero, 0) }
        let u = max(0, min(1, frac))
        let idx = u * Double(pts.count - 1)
        let i0 = Int(floor(idx))
        let i1 = min(pts.count - 1, i0 + 1)
        let f = CGFloat(idx - Double(i0))
        let x = pts[i0].x + (pts[i1].x - pts[i0].x) * f
        let y = pts[i0].y + (pts[i1].y - pts[i0].y) * f
        let pPrev = pts[max(0, i0 - 1)]
        let pNext = pts[min(pts.count - 1, i1 + 1)]
        let angle = atan2(pNext.y - pPrev.y, pNext.x - pPrev.x)
        return (CGPoint(x: x, y: y), angle)
    }

    private func polylinePath(_ pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first, pts.count >= 2 else { return path }
        path.move(to: first)
        for pt in pts.dropFirst() {
            path.addLine(to: pt)
        }
        return path
    }

    private func markLabel(_ mark: StageMark) -> String? {
        switch mark {
        case .cursor(_, _, let label), .point(_, _, let label),
             .ring(_, _, _, _, let label), .frame(_, _, _, _, let label),
             .arrow(_, _, _, _, let label), .highlight(_, _, _, _, let label),
             .line(_, _, _, _, _, let label):
            return label
        case .text, .waitFor, .clear:
            return nil
        }
    }

    private func labelAnchor(for item: LiveOverlayMark, drawProgress: Double, in size: CGSize) -> (point: CGPoint, altY: CGFloat, centered: Bool)? {
        guard size.width > 1, size.height > 1 else { return nil }
        switch item.mark {
        case .ring(let nx, let ny, let nw, let nh, _):
            let cx = ((nx + nw / 2) / 1000.0) * size.width
            let cy = ((ny + nh / 2) / 1000.0) * size.height
            let ry = (nh / 1000.0) * size.height * 0.54
            return (CGPoint(x: cx, y: cy - ry - 12), cy + ry + 12, true)
        case .frame(let nx, let ny, _, let nh, _):
            let x = (nx / 1000.0) * size.width
            let y = (ny / 1000.0) * size.height
            let h = (nh / 1000.0) * size.height
            return (CGPoint(x: x + 10, y: y - 12), y + h + 12, false)
        case .arrow(let fx, let fy, let tx, let ty, _),
             .line(let fx, let fy, let tx, let ty, _, _):
            let mx = ((fx + tx) * 0.5 / 1000.0) * size.width
            let my = ((fy + ty) * 0.5 / 1000.0) * size.height
            return (CGPoint(x: mx, y: my - 14), my + 18, true)
        case .cursor(let nx, let ny, _):
            let curNX = item.fromX.map { $0 + (nx - $0) * drawProgress } ?? nx
            let curNY = item.fromY.map { $0 + (ny - $0) * drawProgress } ?? ny
            let px = (curNX / 1000.0) * size.width
            let py = (curNY / 1000.0) * size.height
            return (CGPoint(x: px + 26, y: py + 24), py - 34, false)
        case .point(let nx, let ny, _):
            let px = (nx / 1000.0) * size.width
            let py = (ny / 1000.0) * size.height
            return (CGPoint(x: px, y: py - 14), py + 18, true)
        case .highlight(let nx, let ny, let nw, let nh, _):
            let cx = ((nx + nw * 0.5) / 1000.0) * size.width
            let y = (ny / 1000.0) * size.height
            let h = (nh / 1000.0) * size.height
            return (CGPoint(x: cx, y: y - 10), y + h + 10, true)
        case .text, .waitFor, .clear:
            return nil
        }
    }

    private func easeOutCubic(_ t: Double) -> Double {
        let u = max(0, min(1, t))
        return 1 - pow(1 - u, 3)
    }

    private func easeOutBack(_ t: Double) -> Double {
        let u = max(0, min(1, t))
        let c1 = 1.35, c3 = c1 + 1
        return 1 + c3 * pow(u - 1, 3) + c1 * pow(u - 1, 2)
    }
}

/// Clamps each smoked-glass label pill inside the visible display bounds away from edges & notch.
private struct MarkLabelLayout: Layout {
    let anchor: (point: CGPoint, altY: CGFloat, centered: Bool)

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let pill = subviews.first else { return }
        let size = pill.sizeThatFits(ProposedViewSize(width: min(240, bounds.width - 24), height: 28))
        let margin: CGFloat = 12
        let topSafe: CGFloat = 44 // keep clear of macOS menu bar / notch
        var x = anchor.centered ? anchor.point.x - size.width / 2 : anchor.point.x
        var y = anchor.point.y - size.height
        if y < topSafe { y = anchor.altY }
        x = max(margin, min(bounds.width - size.width - margin, x))
        y = max(topSafe, min(bounds.height - size.height - margin, y))
        pill.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                   anchor: .topLeading, proposal: ProposedViewSize(size))
    }
}

/// Centers standalone `text()` marks on `(x, y)` with width capping and display-edge clamping.
private struct StageTextLayout: Layout {
    let center: CGPoint

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let margin: CGFloat = 12
        let topSafe: CGFloat = 44 // keep clear of macOS menu bar / notch
        let maxWidth = max(80, min(320, bounds.width - margin * 2))
        let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        var x = center.x - size.width / 2
        var y = center.y - size.height / 2
        x = max(margin, min(bounds.width - size.width - margin, x))
        y = max(topSafe, min(bounds.height - size.height - margin, y))
        view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                   anchor: .topLeading, proposal: ProposedViewSize(size))
    }
}

/// Owns the click-through `ScreenMarksPanel` for live stage overlays.
@MainActor
final class StageOverlayController: StageMarksPresenting {
    private var panel: ScreenMarksPanel?
    private var activeDisplayID: UInt32?
    private let viewModel = StageMarksViewModel()
    private var fadeTask: Task<Void, Never>?
    private let staleWatch = ScreenPointerStaleWatch()
    private var pointerDismissTask: Task<Void, Never>?

    func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature) {
        fadeTask?.cancel()
        fadeTask = nil
        viewModel.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.masterOpacity = 1.0
        ensurePanel(displayID: displaySignature.displayID,
                    frameAppKit: displaySignature.displayFrameAppKit,
                    displaySize: displaySignature.displayBoundsCG.size)
        let now = Date().timeIntervalSinceReferenceDate
        if case .cursor = mark.mark,
           let existingIdx = viewModel.marks.firstIndex(where: { if case .cursor = $0.mark { return true }; return false }),
           case .cursor(let prevNX, let prevNY, _) = viewModel.marks[existingIdx].mark {
            let prev = viewModel.marks[existingIdx]
            let elapsed = max(0, now - prev.createdAt)
            let raw = prev.drawDuration > 0 ? min(1, elapsed / prev.drawDuration) : 1
            let eased = viewModel.reducedMotion ? 1.0 : 1 - pow(1 - max(0, min(1, raw)), 3)
            let curX = prev.fromX.map { $0 + (prevNX - $0) * eased } ?? prevNX
            let curY = prev.fromY.map { $0 + (prevNY - $0) * eased } ?? prevNY
            viewModel.marks[existingIdx].beat = mark.beat
            viewModel.marks[existingIdx].mark = mark.mark
            viewModel.marks[existingIdx].drawDuration = mark.drawDuration
            viewModel.marks[existingIdx].createdAt = now
            viewModel.marks[existingIdx].beatOpacity = 1.0
            viewModel.marks[existingIdx].fromX = curX
            viewModel.marks[existingIdx].fromY = curY
            return
        }
        viewModel.marks.append(LiveOverlayMark(
            id: mark.id,
            beat: mark.beat,
            mark: mark.mark,
            drawDuration: mark.drawDuration,
            createdAt: now
        ))
    }

    func updateBeatOpacity(beat: Int, opacity: Double) {
        if opacity <= 0.005 {
            viewModel.marks.removeAll { $0.beat == beat }
            if viewModel.marks.isEmpty { panel?.orderOut(nil) }
            return
        }
        for idx in viewModel.marks.indices where viewModel.marks[idx].beat == beat {
            viewModel.marks[idx].beatOpacity = opacity
        }
    }

    func clearMarks(fadeDuration: Double) {
        fadeTask?.cancel()
        guard !viewModel.marks.isEmpty else {
            panel?.orderOut(nil)
            return
        }
        let duration = max(0.05, fadeDuration)
        withAnimation(.easeOut(duration: duration)) {
            viewModel.masterOpacity = 0
        }
        fadeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((duration * 1000).rounded()) + 20))
            guard let self, !Task.isCancelled else { return }
            self.viewModel.marks.removeAll()
            self.viewModel.masterOpacity = 1.0
            self.panel?.orderOut(nil)
        }
    }

    func dismissImmediately() {
        fadeTask?.cancel()
        fadeTask = nil
        viewModel.marks.removeAll()
        viewModel.masterOpacity = 1.0
        panel?.orderOut(nil)
    }

    private func ensurePanel(displayID: UInt32, frameAppKit: CGRect, displaySize: CGSize) {
        viewModel.displaySize = displaySize
        if let existing = panel, activeDisplayID == displayID {
            if existing.frame != frameAppKit { existing.setFrame(frameAppKit, display: false) }
            existing.orderFrontRegardless()
            return
        }
        panel?.orderOut(nil)
        let newPanel = ScreenMarksPanel(frame: frameAppKit)
        newPanel.contentView = NSHostingView(rootView: StageOverlayView(model: viewModel))
        newPanel.orderFrontRegardless()
        panel = newPanel
        activeDisplayID = displayID
    }
}

enum ScreenPointerActionMode: Equatable, Sendable {
    case clickTap
}

/// Presenting protocol so `PointOnScreenHandler` and quick-action handlers
/// share `StageOverlayController` while remaining unit-testable without AppKit windows.
@MainActor
protocol ScreenPointerPresenting: AnyObject {
    func show(point: DisplayCoordinateMapper.MappedPoint,
              label: String?,
              signature: DisplaySignature)
    func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                             label: String?,
                             signature: DisplaySignature,
                             mode: ScreenPointerActionMode) async -> Bool
    func dismiss(reason: ScreenPointerStaleWatch.Reason)
}

extension ScreenPointerPresenting {
    func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                             label: String?,
                             signature: DisplaySignature,
                             mode: ScreenPointerActionMode) async -> Bool {
        true
    }
}

extension StageOverlayController: ScreenPointerPresenting {
    private static let pointerMarkID = -1

    func show(point: DisplayCoordinateMapper.MappedPoint,
              label: String?,
              signature: DisplaySignature) {
        let size = signature.displayBoundsCG.size
        guard size.width > 1, size.height > 1 else { return }
        let nx = Double(point.localPoint.x / size.width) * 1000.0
        let ny = Double(point.localPoint.y / size.height) * 1000.0
        let cleanLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mark = ReleasedStageMark(
            id: Self.pointerMarkID,
            beat: -1,
            mark: .cursor(x: nx, y: ny, label: cleanLabel?.isEmpty == true ? nil : cleanLabel.map { String($0.prefix(48)) }),
            drawDuration: 0.28
        )
        showMark(mark, displaySignature: signature)
        staleWatch.start(timeout: ScreenPointerStaleWatch.defaultTimeout) { [weak self] reason in
            self?.dismiss(reason: reason)
        }
    }

    func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                             label: String?,
                             signature: DisplaySignature,
                             mode: ScreenPointerActionMode) async -> Bool {
        staleWatch.stop()
        show(point: point, label: label, signature: signature)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            schedulePointerAutoDismiss()
            return true
        }
        let startMouse = NSEvent.mouseLocation
        var userInterrupted = false
        let keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { _ in
            userInterrupted = true
        }
        defer {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        }
        let start = ContinuousClock.now
        let flightDuration = 0.28
        while !Task.isCancelled {
            let currentMouse = NSEvent.mouseLocation
            if userInterrupted || hypot(currentMouse.x - startMouse.x, currentMouse.y - startMouse.y) > 10.0 {
                dismiss(reason: .superseded)
                return false
            }
            let d = start.duration(to: .now).components
            let elapsed = Double(d.seconds) + Double(d.attoseconds) / 1e18
            if elapsed >= flightDuration { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard !Task.isCancelled, !userInterrupted else {
            dismiss(reason: .superseded)
            return false
        }
        schedulePointerAutoDismiss()
        return true
    }

    func dismiss(reason: ScreenPointerStaleWatch.Reason) {
        staleWatch.stop()
        pointerDismissTask?.cancel()
        pointerDismissTask = nil
        viewModel.marks.removeAll { $0.id == Self.pointerMarkID }
        if viewModel.marks.isEmpty {
            panel?.orderOut(nil)
        }
    }

    private func schedulePointerAutoDismiss() {
        pointerDismissTask?.cancel()
        pointerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled else { return }
            self.dismiss(reason: .timeout)
        }
    }
}
