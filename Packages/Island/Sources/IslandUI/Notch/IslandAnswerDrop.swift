import AppKit
import SwiftUI
import IslandCore

/// Detached compact answer pill below the physical notch.
///
/// Motion sequence (matched to `Design/quick-answer/`):
///   Open:  bulge & stretch (blur 6.5) -> pinch-off snap -> spread into straight pill (blur 0)
///   Close: text fade & lateral squeeze (blur 6.5) -> metaball kiss & swallow -> rest
///
/// Geometry and drawing only: IslandCore owns which line is shown and for how long.
enum IslandAnswerDrop {
    static let pillHeight: CGFloat = 28
    static let airGap: CGFloat = 7
    static let minimumPillWidth: CGFloat = 60
    static let maximumPillWidth: CGFloat = 380
    static let leadingInset: CGFloat = 12
    static let trailingInset: CGFloat = 5
    static let contentSpacing: CGFloat = 6
    static let arrowSlotSize: CGFloat = 18
    static let fontSize: CGFloat = 12

    /// Retained for notchless `FloatingEventSurface` layout.
    static let lineHeight: CGFloat = 18
    static let bottomInset: CGFloat = 9
    static let sideInset: CGFloat = 18

    /// Dynamic width fitting `line` plus the trailing open arrow, clamped to `[minimumPillWidth, maximumPillWidth]`.
    static func pillWidth(for line: String) -> CGFloat {
        let textWidth = measuredTextWidth(for: line)
        let needed = ceil(textWidth) + leadingInset + contentSpacing + arrowSlotSize + trailingInset
        return min(maximumPillWidth, max(minimumPillWidth, needed))
    }

    static func overflows(line: String) -> Bool {
        let needed = ceil(measuredTextWidth(for: line)) + leadingInset + contentSpacing + arrowSlotSize + trailingInset
        return needed > maximumPillWidth
    }

    private static func measuredTextWidth(for line: String) -> CGFloat {
        (line as NSString).size(withAttributes: [
            .font: SignatureTypography.native(size: fontSize, weight: .medium)
        ]).width
    }

    static func line(in state: IslandViewState) -> String? {
        state.presentation == .details || state.presentation == .hidden ? nil : state.compactAnswerLine
    }
}

/// Shared single-line answer text used on the notchless floating surface.
struct IslandAnswerLineText: View {
    let line: String
    var body: some View {
        Text(line).font(SignatureTypography.font(size: IslandAnswerDrop.fontSize, weight: .medium))
            .foregroundStyle(IslandNotchStyle.text)
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, IslandAnswerDrop.sideInset)
            .frame(height: IslandAnswerDrop.lineHeight)
            .accessibilityLabel("Answer").accessibilityValue(line)
            .accessibilityIdentifier("island.answer.line")
    }
}

/// 1.5 pt rounded downward arrow matching Oko's signature icon grammar.
private struct PillDownArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 12
        let sy = rect.height / 12
        var path = Path()
        path.move(to: CGPoint(x: 6 * sx, y: 2.5 * sy))
        path.addLine(to: CGPoint(x: 6 * sx, y: 9.25 * sy))
        path.move(to: CGPoint(x: 3.25 * sx, y: 6.5 * sy))
        path.addLine(to: CGPoint(x: 6 * sx, y: 9.25 * sy))
        path.addLine(to: CGPoint(x: 8.75 * sx, y: 6.5 * sy))
        return path
    }
}

/// Coupled spring-damper physics for the liquid detach and squeeze-in swallow.
@MainActor
private final class LiquidAnswerPillPhysics: ObservableObject {
    enum Mode { case closed, opening, closing }

    struct Spring {
        var x: CGFloat
        var v: CGFloat = 0
        var t: CGFloat

        mutating func step(dt: CGFloat, k: CGFloat, d: CGFloat) {
            let a = (t - x) * k - v * d
            v += a * dt
            x += v * dt
        }

        var isSettled: Bool { abs(t - x) < 0.08 && abs(v) < 0.35 }
    }

    @Published private(set) var mode: Mode = .closed
    @Published private(set) var isAnimating = false
    @Published private(set) var isVisible = false
    @Published private(set) var displayedLine: String?

    var pillY = Spring(x: 10, t: 10)
    var pillW = Spring(x: 44, t: 44)
    var pillH = Spring(x: 24, t: 24)
    var bridgeY = Spring(x: 28, t: 28)
    var bridgeRx = Spring(x: 0, t: 0)
    var bridgeRy = Spring(x: 0, t: 0)
    var nubY = Spring(x: 20, t: 20)
    var nubRy = Spring(x: 0, t: 0)
    var gooBlur = Spring(x: 0, t: 0)
    var textOpacity = Spring(x: 0, t: 0)
    var textBlur = Spring(x: 6, t: 6)
    var rimOpacity = Spring(x: 0, t: 0)

    private var elapsed: CGFloat = 0
    private var lastDate: Date?
    private var targetWidth: CGFloat = IslandAnswerDrop.minimumPillWidth

    func sync(line: String?, notchHeight: CGFloat, reduceMotion: Bool) {
        let baseY = max(28, notchHeight)
        if let line {
            let nextWidth = IslandAnswerDrop.pillWidth(for: line)
            let wasClosed = mode == .closed || mode == .closing
            displayedLine = line
            targetWidth = nextWidth
            isVisible = true

            if reduceMotion {
                mode = .opening
                elapsed = 1.0
                pillY = Spring(x: baseY + IslandAnswerDrop.airGap, t: baseY + IslandAnswerDrop.airGap)
                pillW = Spring(x: nextWidth, t: nextWidth)
                pillH = Spring(x: IslandAnswerDrop.pillHeight, t: IslandAnswerDrop.pillHeight)
                bridgeRx = Spring(x: 0, t: 0); bridgeRy = Spring(x: 0, t: 0)
                nubRy = Spring(x: 0, t: 0); gooBlur = Spring(x: 0, t: 0)
                textOpacity = Spring(x: 1, t: 1); textBlur = Spring(x: 0, t: 0)
                rimOpacity = Spring(x: 1, t: 1)
                isAnimating = false
                objectWillChange.send()
                return
            }

            if wasClosed {
                mode = .opening
                elapsed = 0
                lastDate = nil
                pillY = Spring(x: baseY - 22, t: baseY - 22)
                pillW = Spring(x: min(44, nextWidth * 0.65), t: min(44, nextWidth * 0.65))
                pillH = Spring(x: 24, t: 24)
                isAnimating = true
            } else {
                // Live line update while already open: smoothly resize pill width.
                pillW.t = nextWidth
                isAnimating = true
            }
        } else if mode != .closed {
            if reduceMotion {
                mode = .closed
                isVisible = false
                isAnimating = false
                displayedLine = nil
                objectWillChange.send()
                return
            }
            if mode != .closing {
                mode = .closing
                elapsed = 0
                lastDate = nil
                isAnimating = true
            }
        }
    }

    func tick(at date: Date, notchHeight: CGFloat) {
        guard isAnimating else { return }
        let rawDt: CGFloat
        if let lastDate {
            rawDt = min(0.032, max(0.001, CGFloat(date.timeIntervalSince(lastDate))))
        } else {
            rawDt = 1.0 / 60.0
        }
        lastDate = date

        let substeps = 2
        let dt = rawDt / CGFloat(substeps)
        let nH = max(28, notchHeight)
        for _ in 0..<substeps {
            stepSimulation(dt: dt, notchHeight: nH)
        }
        objectWillChange.send()
    }

    private func stepSimulation(dt: CGFloat, notchHeight nH: CGFloat) {
        elapsed += dt
        let k: CGFloat = 205
        let d: CGFloat = 18.0

        switch mode {
        case .opening:
            if elapsed < 0.13 {
                gooBlur.t = 5.5
                pillY.t = nH + 1
                pillW.t = min(38, targetWidth * 0.65)
                pillH.t = 29
                nubY.t = nH
                nubRy.t = 7.5
                bridgeY.t = nH + 1
                bridgeRx.t = 11
                bridgeRy.t = 10
                textOpacity.t = 0
                textBlur.t = 5
                rimOpacity.t = 0
            } else if elapsed < 0.23 {
                gooBlur.t = 5.5
                pillY.t = nH + 10
                pillW.t = min(targetWidth, max(48, targetWidth * 0.45))
                pillH.t = 28
                bridgeY.t = nH + 3
                bridgeRx.t = 0
                bridgeRy.t = 0
                nubY.t = nH - 14
                nubRy.t = 0
            } else {
                // Relax metaball blur to 0 once detached -> 100% straight edges, zero upper bump.
                gooBlur.t = 0
                pillY.t = nH + IslandAnswerDrop.airGap
                pillW.t = targetWidth
                pillH.t = IslandAnswerDrop.pillHeight
                bridgeRx.t = 0
                bridgeRy.t = 0
                nubY.t = nH - 14
                nubRy.t = 0
                textOpacity.t = 1
                textBlur.t = 0
                rimOpacity.t = 1
            }

        case .closing:
            if elapsed < 0.14 {
                textOpacity.t = 0
                textBlur.t = 5
                rimOpacity.t = 0
                gooBlur.t = 5.5
                pillW.t = min(46, targetWidth * 0.72)
                pillH.t = 31
                pillY.t = nH + 4
                nubY.t = nH - 2
                nubRy.t = 6
                bridgeRx.t = 0
                bridgeRy.t = 0
            } else if elapsed < 0.27 {
                gooBlur.t = 5.5
                pillW.t = 34
                pillH.t = 26
                pillY.t = nH - 16
                bridgeY.t = nH
                bridgeRx.t = 13
                bridgeRy.t = 10
                nubY.t = nH - 4
                nubRy.t = 7
            } else {
                gooBlur.t = 0
                pillW.t = 32
                pillH.t = 18
                pillY.t = nH - 22
                bridgeRx.t = 0
                bridgeRy.t = 0
                nubY.t = nH - 14
                nubRy.t = 0
            }

        case .closed:
            isAnimating = false
            return
        }

        pillY.step(dt: dt, k: k * 1.18, d: d * 0.94)
        pillW.step(dt: dt, k: k * 1.18, d: d * 0.96)
        pillH.step(dt: dt, k: k * 1.32, d: d)
        bridgeY.step(dt: dt, k: 340, d: 24)
        bridgeRx.step(dt: dt, k: 420, d: 28)
        bridgeRy.step(dt: dt, k: 420, d: 28)
        nubY.step(dt: dt, k: 360, d: 18)
        nubRy.step(dt: dt, k: 380, d: 24)
        gooBlur.step(dt: dt, k: 300, d: 28)
        textOpacity.step(dt: dt, k: 250, d: 26)
        textBlur.step(dt: dt, k: 230, d: 24)
        rimOpacity.step(dt: dt, k: 190, d: 24)

        let settled = pillY.isSettled && pillW.isSettled && pillH.isSettled && gooBlur.isSettled && textOpacity.isSettled
        if mode == .opening && elapsed > 0.35 && settled {
            isAnimating = false
        } else if mode == .closing && elapsed > 0.38 && settled {
            mode = .closed
            isAnimating = false
            isVisible = false
            displayedLine = nil
        }
    }
}

/// Detached liquid answer pill rendered outside the `NotchShape` mask in the same backing window.
/// Clicking anywhere on the pill opens the expanded conversation.
struct IslandAnswerDropView: View {
    @ObservedObject var controller: IslandController
    let notchSize: CGSize
    @StateObject private var physics = LiquidAnswerPillPhysics()
    @State private var isHoveringPill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var notchHeight: CGFloat {
        notchSize.height > 0 ? notchSize.height : 34
    }

    var body: some View {
        let activeLine = IslandAnswerDrop.line(in: controller.state)
        Group {
            if physics.isVisible || activeLine != nil {
                TimelineView(.animation(paused: !physics.isAnimating)) { timeline in
                    let canvasWidth = max(112, ceil(max(physics.pillW.x, IslandAnswerDrop.minimumPillWidth)) + 28)
                    let canvasHeight = notchHeight + IslandAnswerDrop.airGap + IslandAnswerDrop.pillHeight + 12

                    ZStack(alignment: .top) {
                        liquidSilhouette(width: canvasWidth, height: canvasHeight)
                            .allowsHitTesting(false)

                        if let line = physics.displayedLine ?? activeLine {
                            pillForeground(line: line)
                        }
                    }
                    .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
                    .onChange(of: timeline.date) { _, date in
                        physics.tick(at: date, notchHeight: notchHeight)
                    }
                }
            }
        }
        .onAppear {
            physics.sync(line: activeLine, notchHeight: notchHeight, reduceMotion: reduceMotion)
        }
        .onChange(of: activeLine) { _, next in
            physics.sync(line: next, notchHeight: notchHeight, reduceMotion: reduceMotion)
        }
    }

    private func liquidSilhouette(width: CGFloat, height: CGFloat) -> some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let pW = max(20, physics.pillW.x)
            let pH = max(16, physics.pillH.x)
            let pY = physics.pillY.x
            let pillRect = CGRect(x: cx - pW / 2, y: pY, width: pW, height: pH)
            let blur = max(0, physics.gooBlur.x)

            if blur >= 0.35 {
                ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
                ctx.addFilter(.blur(radius: blur))
                ctx.drawLayer { layer in
                    let anchorW: CGFloat = 96
                    let anchorRect = CGRect(x: cx - anchorW / 2, y: -10, width: anchorW, height: notchHeight + 10)
                    layer.fill(Path(roundedRect: anchorRect, cornerRadius: 12), with: .color(.black))

                    let nubRy = max(0, physics.nubRy.x)
                    if nubRy > 0.2 {
                        let nubRect = CGRect(x: cx - 16, y: physics.nubY.x - nubRy, width: 32, height: nubRy * 2)
                        layer.fill(Path(ellipseIn: nubRect), with: .color(.black))
                    }

                    let bRx = max(0, physics.bridgeRx.x)
                    let bRy = max(0, physics.bridgeRy.x)
                    if bRx > 0.2 && bRy > 0.2 {
                        let bridgeRect = CGRect(x: cx - bRx, y: physics.bridgeY.x - bRy, width: bRx * 2, height: bRy * 2)
                        layer.fill(Path(ellipseIn: bridgeRect), with: .color(.black))
                    }

                    layer.fill(Path(roundedRect: pillRect, cornerRadius: pH / 2), with: .color(.black))
                }
            } else {
                // Pure geometric Capsule once settled -> 100% straight top & bottom edges, zero bump.
                ctx.fill(Path(roundedRect: pillRect, cornerRadius: pH / 2), with: .color(.black))
            }
        }
        .frame(width: width, height: height)
    }

    private func pillForeground(line: String) -> some View {
        let pW = max(20, physics.pillW.x)
        let pH = max(16, physics.pillH.x)
        let opacity = max(0, min(1, Double(physics.textOpacity.x)))
        let textBlur = max(0, physics.textBlur.x)
        let rim = max(0, min(1, Double(physics.rimOpacity.x)))
        let overflows = IslandAnswerDrop.overflows(line: line)

        return HStack(spacing: IslandAnswerDrop.contentSpacing) {
            pillLabel(line: line, overflows: overflows)
            pillArrowButton
        }
        .padding(.leading, IslandAnswerDrop.leadingInset)
        .padding(.trailing, IslandAnswerDrop.trailingInset)
        .frame(width: pW, height: pH)
        .overlay(pillRim(opacity: rim))
        .contentShape(Capsule())
        .opacity(opacity)
        .blur(radius: textBlur)
        .offset(y: physics.pillY.x)
        .onHover { hovering in
            isHoveringPill = hovering
        }
        .onTapGesture {
            controller.openCompactSurface()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Answer")
        .accessibilityValue(line)
        .accessibilityHint("Open conversation")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("island.answer.line")
    }

    private func pillLabel(line: String, overflows: Bool) -> some View {
        Text(line)
            .font(SignatureTypography.font(size: IslandAnswerDrop.fontSize, weight: .medium))
            .foregroundStyle(IslandNotchStyle.text)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .mask(pillFadeMask(overflows: overflows))
    }

    @ViewBuilder
    private func pillFadeMask(overflows: Bool) -> some View {
        if overflows {
            LinearGradient(
                stops: [
                    Gradient.Stop(color: .black, location: 0),
                    Gradient.Stop(color: .black, location: 0.86),
                    Gradient.Stop(color: .clear, location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        } else {
            Color.black
        }
    }

    private var pillArrowButton: some View {
        ZStack {
            Circle()
                .fill(IslandNotchStyle.text.opacity(isHoveringPill ? 0.18 : 0.09))
            PillDownArrowShape()
                .stroke(
                    IslandNotchStyle.text.opacity(isHoveringPill ? 1.0 : 0.62),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 9.5, height: 9.5)
                .offset(y: isHoveringPill ? 0.65 : 0)
        }
        .frame(width: IslandAnswerDrop.arrowSlotSize, height: IslandAnswerDrop.arrowSlotSize)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHoveringPill)
    }

    private func pillRim(opacity: Double) -> some View {
        Capsule()
            .strokeBorder(
                LinearGradient(
                    colors: [
                        IslandNotchStyle.text.opacity(0.18 * opacity),
                        IslandNotchStyle.text.opacity(0.06 * opacity)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
    }
}
