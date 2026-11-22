import SwiftUI
import IslandCore

/// Mascot as Mic: Oko sits completely still inside a minimal squircle contour
/// until the user presses the voice shortcut, when its outline morphs into a
/// live Citrus Tide waveform reacting to microphone input level.
struct IslandIdleMascotView: View {
    @ObservedObject var controller: IslandController
    let greeting: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var waveRig = WaveRig()

    private var snapshot: IslandActivitySnapshot { controller.state.snapshot }
    private var isVisible: Bool { controller.state.presentation == .details }
    private var isListening: Bool { snapshot.microphoneActive || snapshot.phase == .listening }
    private var isPreparingOrFinalizing: Bool {
        snapshot.phase == .preparingMicrophone || snapshot.phase == .transcribing || snapshot.phase == .preparing
    }
    private var targetMorph: Double {
        if isListening { return 1.0 }
        if isPreparingOrFinalizing { return 0.32 }
        return 0.0
    }
    private var animatesOutline: Bool {
        isVisible && !reduceMotion && (targetMorph > 0 || waveRig.morph > 0.004)
    }

    private var cueText: String {
        if isListening { return "Listening…" }
        if isPreparingOrFinalizing { return "Thinking…" }
        return ""
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                outlineCanvas
                SignatureEyes(
                    state: .init(snapshot),
                    level: isListening ? Double(snapshot.inputLevel) : nil,
                    active: isVisible
                )
                .frame(width: 28, height: 19)
            }
            .frame(width: 82, height: 64)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(greeting)
                    .font(SignatureTypography.font(size: 17.5, weight: .medium))
                    .foregroundStyle(IslandNotchStyle.text.opacity(0.95))
                    .multilineTextAlignment(.center)

                if cueText.isEmpty {
                    HStack(spacing: 5) {
                        Text("Hold")
                        Text("⌘⌥")
                            .font(SignatureTypography.font(size: 10.5, weight: .medium, mono: true))
                            .foregroundStyle(IslandNotchStyle.text.opacity(0.72))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(IslandNotchStyle.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 4.5))
                        Text("to speak")
                    }
                    .font(SignatureTypography.font(size: 11.5))
                    .foregroundStyle(IslandNotchStyle.secondary.opacity(0.68))
                    .transition(.opacity)
                } else {
                    Text(cueText)
                        .font(SignatureTypography.font(size: 11.5, weight: .medium))
                        .foregroundStyle(isListening
                            ? AnyShapeStyle(LinearGradient(gradient: IslandSignal.listeningGradient, startPoint: .leading, endPoint: .trailing))
                            : AnyShapeStyle(IslandNotchStyle.secondary.opacity(0.78)))
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : SignatureMotion.arrive(0.22), value: cueText)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 18)
    }

    private var outlineCanvas: some View {
        let rig = waveRig
        let target = targetMorph
        let level = Double(snapshot.inputLevel)
        let reduced = reduceMotion
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animatesOutline)) { context in
            Canvas { graphics, size in
                let now = context.date.timeIntervalSinceReferenceDate
                let state = rig.step(now: now, targetMorph: target, level: level, reduced: reduced)
                Self.drawContour(in: &graphics, size: size, morph: state.morph, level: state.level, time: now, reduced: reduced)
            }
        }
        .allowsHitTesting(false)
    }

    private static func drawContour(in graphics: inout GraphicsContext, size: CGSize,
                                    morph: Double, level: Double, time: TimeInterval, reduced: Bool) {
        let box = CGSize(width: 64, height: 46)
        let corner: CGFloat = 17
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let displacement = reduced ? 0 : morph * (1.35 + 5.6 * level)
        let path = Self.contourPath(center: center, size: box, radius: corner,
                                    amplitude: displacement, time: time, sampleCount: 96)

        // Quiet ground fill inside the mascot contour.
        graphics.fill(path, with: .color(IslandNotchStyle.text.opacity(0.035 + 0.025 * morph)))

        let start = CGPoint(x: center.x - box.width / 2, y: center.y)
        let end = CGPoint(x: center.x + box.width / 2, y: center.y)
        let gradientShading = GraphicsContext.Shading.linearGradient(
            IslandSignal.listeningGradient, startPoint: start, endPoint: end)

        // Subtle Citrus Tide under-glow while listening.
        if morph > 0.01 {
            var glow = graphics
            glow.opacity = morph * (0.18 + 0.16 * level)
            glow.addFilter(.blur(radius: 5))
            glow.stroke(path, with: gradientShading, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
        }

        // Rest hairline cross-fades cleanly into the Citrus Tide waveform stroke.
        if morph < 0.99 {
            graphics.stroke(path, with: .color(IslandNotchStyle.text.opacity(0.16 * (1 - morph))),
                            style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round))
        }
        if morph > 0.01 {
            var active = graphics
            active.opacity = morph
            active.stroke(path, with: gradientShading,
                          style: StrokeStyle(lineWidth: 1.0 + 0.65 * morph, lineCap: .round, lineJoin: .round))
        }
    }

    /// Samples a rounded-rectangle perimeter uniformly and displaces each point
    /// along its outward unit normal with a C¹-smooth closed midpoint spline.
    private static func contourPath(center: CGPoint, size: CGSize, radius: CGFloat,
                                    amplitude: Double, time: TimeInterval, sampleCount: Int) -> Path {
        if amplitude < 0.02 {
            let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                              width: size.width, height: size.height)
            return Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        }
        let r = min(radius, min(size.width, size.height) / 2)
        let hw = size.width / 2 - r
        let hh = size.height / 2 - r
        let straightH = max(0, 2 * hw)
        let straightV = max(0, 2 * hh)
        let arcLen = CGFloat.pi * r / 2
        let perimeter = 2 * straightH + 2 * straightV + 4 * arcLen

        var points: [CGPoint] = []
        points.reserveCapacity(sampleCount)
        for i in 0..<sampleCount {
            let u = Double(i) / Double(sampleCount)
            let theta = u * .pi * 2
            var s = CGFloat(u) * perimeter
            let (base, normal) = perimeterSample(s: &s, hw: hw, hh: hh, r: r,
                                                 straightH: straightH, straightV: straightV, arcLen: arcLen)
            let wave = sin(theta * 5.0 + time * 5.4) * 0.55
                + sin(theta * 9.0 - time * 3.9) * 0.28
                + cos(theta * 3.0 + time * 2.2) * 0.17
            let offset = CGFloat(amplitude * wave)
            points.append(CGPoint(x: center.x + base.x + normal.x * offset,
                                  y: center.y + base.y + normal.y * offset))
        }
        return closedSmoothPath(points)
    }

    private static func perimeterSample(s: inout CGFloat, hw: CGFloat, hh: CGFloat, r: CGFloat,
                                        straightH: CGFloat, straightV: CGFloat, arcLen: CGFloat) -> (CGPoint, CGPoint) {
        if s <= straightH {
            return (CGPoint(x: -hw + s, y: -(hh + r)), CGPoint(x: 0, y: -1))
        }
        s -= straightH
        if s <= arcLen {
            let a = -CGFloat.pi / 2 + (s / arcLen) * (CGFloat.pi / 2)
            let n = CGPoint(x: cos(a), y: sin(a))
            return (CGPoint(x: hw + r * n.x, y: -hh + r * n.y), n)
        }
        s -= arcLen
        if s <= straightV {
            return (CGPoint(x: hw + r, y: -hh + s), CGPoint(x: 1, y: 0))
        }
        s -= straightV
        if s <= arcLen {
            let a = (s / arcLen) * (CGFloat.pi / 2)
            let n = CGPoint(x: cos(a), y: sin(a))
            return (CGPoint(x: hw + r * n.x, y: hh + r * n.y), n)
        }
        s -= arcLen
        if s <= straightH {
            return (CGPoint(x: hw - s, y: hh + r), CGPoint(x: 0, y: 1))
        }
        s -= straightH
        if s <= arcLen {
            let a = CGFloat.pi / 2 + (s / arcLen) * (CGFloat.pi / 2)
            let n = CGPoint(x: cos(a), y: sin(a))
            return (CGPoint(x: -hw + r * n.x, y: hh + r * n.y), n)
        }
        s -= arcLen
        if s <= straightV {
            return (CGPoint(x: -(hw + r), y: hh - s), CGPoint(x: -1, y: 0))
        }
        s -= straightV
        let a = CGFloat.pi + min(1, max(0, s / max(0.001, arcLen))) * (CGFloat.pi / 2)
        let n = CGPoint(x: cos(a), y: sin(a))
        return (CGPoint(x: -hw + r * n.x, y: -hh + r * n.y), n)
    }

    private static func closedSmoothPath(_ points: [CGPoint]) -> Path {
        guard points.count >= 3 else { return Path() }
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        var path = Path()
        path.move(to: mid(points[points.count - 1], points[0]))
        for i in points.indices {
            path.addQuadCurve(to: mid(points[i], points[(i + 1) % points.count]), control: points[i])
        }
        path.closeSubpath()
        return path
    }

    /// Lightweight exponential envelope for smooth morph & voice-level damping.
    final class WaveRig {
        var morph: Double = 0
        var level: Double = 0
        private var lastTime: TimeInterval?

        func step(now: TimeInterval, targetMorph: Double, level rawLevel: Double, reduced: Bool) -> (morph: Double, level: Double) {
            if reduced {
                morph = targetMorph
                level = rawLevel
                lastTime = now
                return (morph, level)
            }
            let dt = min(0.05, max(0.001, lastTime.map { now - $0 } ?? (1.0 / 60.0)))
            lastTime = now
            let morphRate = targetMorph > morph ? 12.0 : 8.0
            morph += (targetMorph - morph) * (1 - exp(-morphRate * dt))
            let clamped = min(1, max(0, rawLevel))
            let levelRate = clamped > level ? 22.0 : 9.0
            level += (clamped - level) * (1 - exp(-levelRate * dt))
            return (morph, level)
        }
    }
}
