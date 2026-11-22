import SwiftUI

// MARK: - 1. Thinking: Inference Trace (Fast + Dynamic Gradient Cycle / Plain)

public struct SignatureThinkingIcon: View {
    public enum Style: Equatable, Sendable {
        /// `nil` token dynamically cycles Citrus Tide -> Aurora -> Sodium as the filament moves.
        case gradient(IslandGradientToken? = nil)
        case plain
    }

    let live: Bool
    let engaged: Bool
    var style: Style = .gradient(nil)
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now

    private nonisolated static let walk = [(0,1),(1,0),(1,1),(2,0),(2,1),(1,2),(1,1),(0,2)]

    public init(live: Bool = false, engaged: Bool = false, style: Style = .gradient(nil)) {
        self.live = live
        self.engaged = engaged
        self.style = style
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !live)) { timeline in
            let t = live ? max(0, timeline.date.timeIntervalSince(start)) : 0
            Self.frame(time: t, live: live, engaged: engaged, reduced: reduced, style: style)
        }
        .onChange(of: live) { _, playing in if playing { start = .now } }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    static func frame(time: Double, live: Bool, engaged: Bool, reduced: Bool, style: Style = .gradient(nil)) -> some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 16.0
            let pitch: Double = engaged ? 4.75 : 4.5
            let (tail, head, bedA, inkA, boost): (Double, Double, Double, Double, Double) = {
                if live && !reduced {
                    // Fast-thinking cadence: 0.30 s per step with node detents.
                    let raw = time / 0.30, idx = floor(raw), f = raw - idx
                    let u = idx + f - 0.68 * sin(2 * .pi * f) / (2 * .pi)
                    return (u - 1.55, u, 0.18, 0.98, 0.14)
                } else if live && reduced {
                    let b = 0.5 + 0.5 * sin(time * 2 * .pi / 2.2)
                    return (0, 2, 0.18, 0.52 + 0.48 * b, 0.12 * b)
                } else if engaged {
                    return (0.28, 2.28, 0.30, 1.00, 0.15)
                } else {
                    return (0, 2, 0.18, 0.88, 0.00)
                }
            }()

            func gridPt(_ c: Int, _ r: Int) -> CGPoint {
                CGPoint(x: (8 + Double(c - 1) * pitch) * s, y: (8 + Double(r - 1) * pitch) * s)
            }
            func wrap8(_ v: Double) -> Double {
                let m = v.truncatingRemainder(dividingBy: 8); return m < 0 ? m + 8 : m
            }
            func walkPt(_ pos: Double) -> CGPoint {
                let p = wrap8(pos), i = Int(floor(p)) % 8, f = p - floor(p)
                let a = gridPt(Self.walk[i].0, Self.walk[i].1)
                let b = gridPt(Self.walk[(i + 1) % 8].0, Self.walk[(i + 1) % 8].1)
                return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
            }

            let shading: GraphicsContext.Shading = switch style {
            case .plain:
                .foreground
            case .gradient(let token):
                {
                    let colors = token?.colors ?? IslandGradientToken.dynamicColors(at: live && !reduced ? time : 0)
                    let deg = -45.0 + (live && !reduced ? (time * 48.0).truncatingRemainder(dividingBy: 360) : 0)
                    let rad = deg * .pi / 180.0
                    let dx = 7.0 * cos(rad) * s, dy = 7.0 * sin(rad) * s
                    let cx = 8.0 * s, cy = 8.0 * s
                    return .linearGradient(Gradient(colors: colors),
                                           startPoint: CGPoint(x: cx - dx, y: cy - dy),
                                           endPoint: CGPoint(x: cx + dx, y: cy + dy))
                }()
            }

            // 1. 3x3 precision pin bed
            ctx.opacity = bedA
            for r in 0..<3 {
                for c in 0..<3 {
                    let p = gridPt(c, r), rad = 0.72 * s
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)),
                             with: .foreground)
                }
            }

            // 2. Active inference filament
            var trace = Path()
            trace.move(to: walkPt(tail))
            let lo = Int(floor(tail)) + 1, hi = Int(floor(head))
            if lo <= hi { for k in lo...hi { trace.addLine(to: walkPt(Double(k))) } }
            trace.addLine(to: walkPt(head))
            ctx.opacity = inkA
            ctx.stroke(trace, with: shading, style: StrokeStyle(lineWidth: 1.5 * s, lineCap: .round, lineJoin: .round))

            // 3. Focal bloom & trailing afterglow nodes
            var cellEnergy = Array(repeating: 0.0, count: 9)
            for (k, node) in Self.walk.enumerated() {
                let behind = wrap8(head - Double(k)), ahead = 8 - behind
                let focal = max(0, 1 - min(behind, ahead) / 0.48)
                let trail = behind < 2.2 ? (1 - behind / 2.2) * 0.55 : 0
                let idx = node.1 * 3 + node.0
                cellEnergy[idx] = max(cellEnergy[idx], max(focal, trail))
            }
            for idx in 0..<9 where cellEnergy[idx] > 0.01 {
                let e = cellEnergy[idx], p = gridPt(idx % 3, idx / 3)
                let rad = (0.72 + (0.63 + boost) * e) * s
                ctx.opacity = e * inkA
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)),
                         with: shading)
            }
        }
        .frame(width: 16, height: 16)
    }
}

// MARK: - 2. Pointer: Reused Directly from Design/cursor/arrow.js

struct SignaturePointerIcon: View {
    let live: Bool
    let engaged: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now

    // Exact Design/cursor/arrow.js geometry (24-unit space, radius = 3.5 * 24 / 22)
    private static let arrowPath: Path = {
        let units = 24.0, arrowSize = 22.0, radius = 3.5
        let tip = (0.0, 0.0), shoulder = (24.0, 12.7), elbow = (11.8, 14.8), foot = (4.1, 24.0)
        func dir(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) {
            let dx = b.0 - a.0, dy = b.1 - a.1, len = hypot(dx, dy)
            return (dx / len, dy / len)
        }
        func centerOffset(_ before: (Double, Double), _ corner: (Double, Double), _ after: (Double, Double)) -> (Double, Double) {
            let a = dir(corner, before), b = dir(corner, after)
            let sine = abs(a.0 * b.1 - a.1 * b.0)
            return ((a.0 + b.0) / sine, (a.1 + b.1) / sine)
        }
        let shoulderLoss = -centerOffset(tip, shoulder, elbow).0 - 1
        let footLoss = -centerOffset(elbow, foot, tip).1 - 1
        let tipCenter = centerOffset(foot, tip, shoulder)
        let tipAxis = dir(tip, tipCenter)
        let r = radius * units / arrowSize
        let ax = (tipAxis.0 - tipCenter.0) * r
        let ay = (tipAxis.1 - tipCenter.1) * r
        let widthLoss = shoulderLoss + tipCenter.0 - 1
        let heightLoss = footLoss + tipCenter.1 - 1
        let exp = 1 + min(widthLoss, heightLoss) * r / units
        let b = CGPoint(x: shoulder.0 * exp + ax, y: shoulder.1 * exp + ay)
        let c = CGPoint(x: elbow.0 * exp + ax, y: elbow.1 * exp + ay)
        let d = CGPoint(x: foot.0 * exp + ax, y: foot.1 * exp + ay)
        let a = CGPoint(x: ax, y: ay)

        var p = Path()
        p.move(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
        p.addArc(tangent1End: b, tangent2End: c, radius: r)
        p.addArc(tangent1End: c, tangent2End: d, radius: r * 1.3)
        p.addArc(tangent1End: d, tangent2End: a, radius: r)
        p.addArc(tangent1End: a, tangent2End: b, radius: r)
        p.closeSubpath()
        return p
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !live || reduced)) { timeline in
            let t = live && !reduced ? max(0, timeline.date.timeIntervalSince(start)) : 0
            Self.frame(time: t, live: live, engaged: engaged, reduced: reduced)
        }
        .onChange(of: live) { _, playing in if playing { start = .now } }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    static func frame(time: Double, live: Bool, engaged: Bool, reduced: Bool) -> some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 16.0
            ctx.scaleBy(x: s, y: s)

            let cycle = 1.45
            let raw = live && !reduced ? time.truncatingRemainder(dividingBy: cycle) : 0
            let phase = (live && !reduced && raw < 0.44) ? raw / 0.44 : 0
            let smooth = { (x: Double) -> Double in let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
            let easeOut3 = { (x: Double) -> Double in let u = 1 - min(max(x, 0), 1); return 1 - u * u * u }
            let detent = phase > 0 ? (phase < 0.28 ? smooth(phase / 0.28) : 1 - easeOut3((phase - 0.28) / 0.72)) : 0

            let tip = CGPoint(x: 2.8, y: 2.6)
            var tx = 0.0, ty = 0.0, deg = 0.0, sc = 1.0, alpha = 0.92
            if reduced {
                alpha = (engaged || live) ? 1.0 : 0.88
            } else if phase > 0 {
                tx = 0.35 * detent; ty = 0.35 * detent; deg = 2.0 * detent; sc = 1.0 - 0.10 * detent; alpha = 1.0
            } else if engaged {
                tx = -0.35; ty = -0.35; deg = -3.0; sc = 1.04; alpha = 1.0
            }

            // Tip contact ring during click impulse (or static under Reduce Motion)
            if reduced && live {
                let r = 1.6
                ctx.opacity = 0.65
                ctx.stroke(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)),
                           with: .foreground, lineWidth: 0.75)
            } else if !reduced && phase > 0.18 {
                let u = (phase - 0.18) / 0.82
                let r = 0.45 + 1.65 * easeOut3(u)
                ctx.opacity = 0.72 * pow(1 - u, 1.6)
                ctx.stroke(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)),
                           with: .foreground, lineWidth: 0.85 - 0.40 * u)
            }

            // Sculpted arrow from Design/cursor/arrow.js scaled cleanly into 11.2 pt
            var arrowCtx = ctx
            arrowCtx.translateBy(x: tip.x + tx, y: tip.y + ty)
            arrowCtx.rotate(by: .degrees(deg))
            arrowCtx.scaleBy(x: sc * (11.2 / 24.0), y: sc * (11.2 / 24.0))
            arrowCtx.opacity = alpha
            arrowCtx.fill(Self.arrowPath, with: .foreground)
        }
        .frame(width: 16, height: 16)
    }
}

// MARK: - 3. Terminal: Live Teletype

struct SignatureTerminalIcon: View {
    let live: Bool
    let engaged: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now

    private static let widths: [CGFloat] = [10.5, 7.0, 12.0, 6.5]
    private static let period: Double = 1.10

    var body: some View {
        let paused = !live && (!engaged || reduced)
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { timeline in
            let t = max(0, timeline.date.timeIntervalSince(start))
            Self.frame(time: t, live: live, engaged: engaged, reduced: reduced)
        }
        .onChange(of: live) { _, playing in if playing { start = .now } }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    static func frame(time t: Double, live: Bool, engaged: Bool, reduced: Bool) -> some View {
        Canvas { ctx, size in
            let scale = min(size.width, size.height) / 16.0
            ctx.scaleBy(x: scale, y: scale)

            let cycle = live ? Int(floor(t / Self.period)) : 0
            let p = live ? (t / Self.period).truncatingRemainder(dividingBy: 1.0) : 0.0
            let w0 = Self.widths[(cycle + 3) % 4]
            let w1 = Self.widths[cycle % 4]
            let wNext = Self.widths[(cycle + 1) % 4]

            func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ a: Double) {
                guard w > 0.1, a > 0.01 else { return }
                let rect = CGRect(x: x, y: y, width: w, height: h)
                var layer = ctx; layer.opacity = a
                layer.fill(Path(roundedRect: rect, cornerRadius: min(w, h) * 0.5), with: .foreground)
            }

            var chevX: CGFloat = 2.75, chevAlpha = 0.90
            var curX: CGFloat = 7.0, curY: CGFloat = 9.5, curH: CGFloat = 4.0, curAlpha = 1.0

            if reduced {
                let breath = live ? 0.55 + 0.45 * (0.5 + 0.5 * sin(t * .pi / 1.1)) : 1.0
                pill(2.0, 2.5, 6.5, 1.5, (!live && !engaged) ? 0.28 : 0.36)
                pill(2.0, 6.0, 10.5, 1.5, (!live && !engaged) ? 0.56 : 0.68)
                if live {
                    pill(7.0, 10.75, 3.5, 1.5, breath)
                    curX = 11.75; curAlpha = breath
                }
                chevAlpha = (!live && !engaged) ? 0.90 : 1.0
            } else if live {
                curY = 9.75; curH = 3.5; chevAlpha = 1.0
                if p < 0.72 {
                    let u = min(p / 0.56, 1.0)
                    let idx = floor(u * 3.0)
                    let frac = min((u * 3.0 - idx) / 0.22, 1.0)
                    let stepped = min((idx + 1.0 - pow(1.0 - frac, 3.0)) / 3.0, 1.0)
                    curX = 7.0 + 5.0 * stepped
                    pill(2.0, 2.5, w0, 1.5, 0.28)
                    pill(2.0, 6.0, w1, 1.5, 0.56)
                    pill(7.0, 10.75, max(0, curX - 8.25), 1.5, 1.0)
                    if p >= 0.56 { chevX += 0.75 * sin(((p - 0.56) / 0.16) * .pi) }
                } else {
                    let e = 1.0 - pow(1.0 - (p - 0.72) / 0.28, 3.0)
                    pill(2.0, 2.5 - 2.5 * e, w0, 1.5, 0.28 * (1.0 - e))
                    pill(2.0, 6.0 - 3.5 * e, w1, 1.5, 0.56 - 0.28 * e)
                    pill(7.0 - 5.0 * e, 10.75 - 4.75 * e, 3.75 + (wNext - 3.75) * e, 1.5, 1.0 - 0.44 * e)
                    curX = 12.0 - 5.0 * e
                }
            } else {
                pill(2.0, 2.5, 6.5, 1.5, engaged ? 0.36 : 0.28)
                pill(2.0, 6.0, 10.5, 1.5, engaged ? 0.68 : 0.56)
                if engaged {
                    chevX = 3.5; chevAlpha = 1.0; curX = 7.75; curY = 9.25; curH = 4.5
                    curAlpha = t.truncatingRemainder(dividingBy: 1.0) < 0.65 ? 1.0 : 0.25
                }
            }

            var chevron = Path()
            chevron.move(to: CGPoint(x: chevX, y: 9.75))
            chevron.addLine(to: CGPoint(x: chevX + 2.0, y: 11.5))
            chevron.addLine(to: CGPoint(x: chevX, y: 13.25))
            var chCtx = ctx; chCtx.opacity = chevAlpha
            chCtx.stroke(chevron, with: .foreground,
                         style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            pill(curX, curY, 2.0, curH, curAlpha)
        }
        .frame(width: 16, height: 16)
    }
}

// MARK: - 4. File: Swiss Folio & Optical Head

struct SignatureFileIcon: View {
    let live: Bool
    let engaged: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now

    private static let marks: [(y: CGFloat, w: CGFloat, h: CGFloat, title: Bool)] = [
        (4.0, 3.0, 1.5, true), (7.5, 4.0, 1.0, false), (10.0, 2.5, 1.0, false)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !live)) { timeline in
            let t = live ? max(0, timeline.date.timeIntervalSince(start)) : 0
            Self.frame(time: t, live: live, engaged: engaged, reduced: reduced)
        }
        .onChange(of: live) { _, playing in if playing { start = .now } }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    static func frame(time t: Double, live: Bool, engaged: Bool, reduced: Bool) -> some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 16.0
            ctx.scaleBy(x: s, y: s)

            let dy: CGFloat = (engaged && !live && !reduced) ? -0.5 : 0.0
            let p = (t.truncatingRemainder(dividingBy: 2.0) + 2.0).truncatingRemainder(dividingBy: 2.0) / 2.0
            let sweeping = live && !reduced && p < 0.82
            let raw = sweeping ? p / 0.82 : 1.0
            let u = raw < 0.5 ? 4 * raw * raw * raw : 1 - pow(-2 * raw + 2, 3) / 2
            let scanY: CGFloat = 2.75 + CGFloat(u) * 10.5
            let env: CGFloat = sweeping ? CGFloat(pow(sin(.pi * raw), 0.6)) : 0
            let breath: CGFloat = 0.5 + 0.5 * CGFloat(sin(2 * .pi * t / 2.4))

            func prox(_ cy: CGFloat) -> CGFloat {
                exp(-pow(scanY - cy, 2) / (2 * 1.65 * 1.65)) * env
            }

            // 1. Outer ISO sheet
            let sheet = Path(roundedRect: CGRect(x: 3.5, y: 1.5 + dy, width: 9.0, height: 13.0), cornerRadius: 1.5)
            ctx.stroke(sheet, with: .foreground, lineWidth: 1.0)

            // 2. Interior clipped layer
            ctx.drawLayer { layer in
                let clip = Path(roundedRect: CGRect(x: 4.0, y: 2.0 + dy, width: 8.0, height: 12.0), cornerRadius: 1.0)
                layer.clip(to: clip)

                var rail = Path()
                rail.move(to: CGPoint(x: 5.75, y: 2.0 + dy))
                rail.addLine(to: CGPoint(x: 5.75, y: 14.0 + dy))
                var railCtx = layer
                railCtx.opacity = engaged ? 0.46 : (live ? 0.34 : 0.24)
                railCtx.stroke(rail, with: .foreground, lineWidth: 0.5)

                for m in Self.marks {
                    let g = prox(m.y + m.h * 0.5)
                    let op: Double = {
                        if !live && !engaged { return m.title ? 0.88 : 0.36 }
                        if engaged && !live { return m.title ? 1.00 : 0.66 }
                        if reduced { return m.title ? Double(0.72 + 0.28 * breath) : Double(0.32 + 0.48 * breath) }
                        return m.title ? Double(0.52 + 0.48 * g) : Double(0.26 + 0.72 * g)
                    }()
                    let w = (live && !reduced && !m.title) ? m.w - 0.35 * (1.0 - g) : m.w
                    var markCtx = layer; markCtx.opacity = op
                    markCtx.fill(Path(roundedRect: CGRect(x: 7.0, y: m.y + dy, width: w, height: m.h), cornerRadius: 0.5),
                                 with: .foreground)
                }

                if env > 0.001 {
                    let wake = CGRect(x: 6.0, y: scanY - 3.0 + dy, width: 6.0, height: 3.0)
                    let ink = Color(nsColor: IslandDesignTokens.signatureInk)
                    let grad = Gradient(colors: [ink.opacity(0), ink.opacity(0.20 * Double(env))])
                    layer.fill(Path(wake), with: .linearGradient(grad,
                        startPoint: CGPoint(x: 6.0, y: wake.minY), endPoint: CGPoint(x: 6.0, y: wake.maxY)))
                    var beamCtx = layer; beamCtx.opacity = 0.85 * Double(env)
                    beamCtx.fill(Path(CGRect(x: 6.0, y: scanY - 0.25 + dy, width: 6.0, height: 0.5)), with: .foreground)
                }
            }

            // 3. Margin rail Vernier pip
            let pip: (y: CGFloat, op: Double)? = {
                if engaged && !live { return (4.75, 0.85) }
                if live && reduced { return (4.75, Double(0.40 + 0.55 * breath)) }
                if live && env > 0.001 { return (scanY, Double(env)) }
                return nil
            }()
            if let pip {
                var pipCtx = ctx; pipCtx.opacity = pip.op
                pipCtx.fill(Path(roundedRect: CGRect(x: 5.25, y: pip.y - 0.75 + dy, width: 1.0, height: 1.5), cornerRadius: 0.5),
                            with: .foreground)
            }
        }
        .frame(width: 16, height: 16)
    }
}

// MARK: - 5. Tool: Ratcheting Spanner

struct SignatureToolIcon: View {
    let live: Bool
    let engaged: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !live)) { timeline in
            let t = live ? max(0, timeline.date.timeIntervalSince(start)) : 0
            Self.frame(time: t, live: live, engaged: engaged, reduced: reduced)
        }
        .onChange(of: live) { _, playing in if playing { start = .now } }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    static func frame(time t: Double, live: Bool, engaged: Bool, reduced: Bool) -> some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 16.0
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 10, y: 6)

            let (wDeg, bDeg, wAlpha, bAlpha): (Double, Double, Double, Double) = {
                if reduced {
                    if live { return (0, -45, 1.00, 0.69 + 0.31 * cos(2 * .pi * t / 1.4)) }
                    return engaged ? (0, -45, 1.00, 1.00) : (0, -45, 0.88, 0.72)
                }
                if !live {
                    return engaged ? (-10, -45, 1.00, 1.00) : (0, -45, 0.88, 0.72)
                }
                let period = 1.05
                let step = floor(t / period).truncatingRemainder(dividingBy: 5)
                let u = t.truncatingRemainder(dividingBy: period) / period
                let baseBolt = -45 + step * 36
                if u < 0.44 {
                    let e = 1 - pow(1 - u / 0.44, 3)
                    return (-14 + e * 36, baseBolt + e * 36, 1, 1)
                } else if u < 0.58 {
                    return (22, baseBolt + 36, 1, 1)
                } else if u < 0.88 {
                    let k = (u - 0.58) / 0.30
                    let e = k < 0.5 ? 4 * k * k * k : 1 - pow(-2 * k + 2, 3) / 2
                    return (22 - e * 36, baseBolt + 36, 1, 1)
                } else {
                    return (-14, baseBolt + 36, 1, 1)
                }
            }()

            var wrench = ctx
            wrench.opacity = wAlpha
            wrench.rotate(by: .degrees(wDeg))
            var jaw = Path()
            jaw.addArc(center: .zero, radius: 3.15, startAngle: .degrees(0), endAngle: .degrees(270), clockwise: false)
            wrench.stroke(jaw, with: .foreground, style: StrokeStyle(lineWidth: 1.45, lineCap: .butt))
            var shaft = Path()
            shaft.move(to: CGPoint(x: -2.369, y: 2.369))
            shaft.addLine(to: CGPoint(x: -5.940, y: 5.940))
            wrench.stroke(shaft, with: .foreground, style: StrokeStyle(lineWidth: 1.80, lineCap: .round))

            // Draw slotted fastener using destinationOut so the slot punches cleanly on any surface
            ctx.drawLayer { bolt in
                bolt.rotate(by: .degrees(bDeg))
                bolt.opacity = bAlpha
                bolt.fill(Path(ellipseIn: CGRect(x: -1.48, y: -1.48, width: 2.96, height: 2.96)), with: .foreground)
                bolt.blendMode = .destinationOut
                bolt.opacity = 1
                var slot = Path()
                slot.move(to: CGPoint(x: -1.58, y: 0))
                slot.addLine(to: CGPoint(x: 1.58, y: 0))
                bolt.stroke(slot, with: .color(.black), style: StrokeStyle(lineWidth: 0.72, lineCap: .butt))
            }
        }
        .frame(width: 16, height: 16)
    }
}

// MARK: - 6. Send: Chambered Capsule

public struct SignatureSendIcon: View {
    let engagedOverride: Bool?
    var launchTrigger: Int = 0
    @Environment(\.signatureControlEngaged) private var envEngaged
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var launchStart: Date?

    public init(engaged: Bool? = nil, launchTrigger: Int = 0) {
        self.engagedOverride = engaged
        self.launchTrigger = launchTrigger
    }

    private var isEngaged: Bool { engagedOverride ?? envEngaged }
    private var duration: Double { reduced ? 0.24 : 0.46 }

    public var body: some View {
        TimelineView(.animation(paused: launchStart == nil)) { timeline in
            let t = launchStart.map { min(1, max(0, timeline.date.timeIntervalSince($0) / duration)) } ?? 0
            SendCanvas(hover: isEngaged ? 1 : 0, launch: t, reduced: reduced)
                .animation(reduced ? .easeInOut(duration: 0.14) : .spring(response: 0.24, dampingFraction: 0.72), value: isEngaged)
        }
        .frame(width: 16, height: 16)
        .clipped()
        .onChange(of: launchTrigger) { _, _ in
            let now = Date.now
            launchStart = now
            Task {
                try? await Task.sleep(for: .seconds(duration + 0.02))
                if launchStart == now { launchStart = nil }
            }
        }
        .accessibilityHidden(true)
    }

    private struct SendCanvas: View, @preconcurrency Animatable {
        var hover: CGFloat
        var launch: Double
        var reduced: Bool
        nonisolated var animatableData: CGFloat { get { hover } set { hover = newValue } }

        var body: some View {
            Canvas { ctx, size in
                let s = min(size.width, size.height) / 16.0
                let (t, h) = (launch, hover)
                var (chevY, wingDX, chevStroke, chevAlpha): (CGFloat, CGFloat, CGFloat, Double) = (0, 0, 1.8, 1)
                var (capY, capW, capH, capAlpha): (CGFloat, CGFloat, CGFloat, Double) = (10.3, 2.4, 5.4, 1)

                if reduced {
                    chevStroke = 1.8 + 0.25 * h
                    if t > 0 && t < 1 {
                        let pulse = sin(.pi * t)
                        chevAlpha = 1 - 0.45 * pulse; capAlpha = 1 - 0.82 * pulse
                    }
                } else if t > 0 && t < 1 {
                    if t <= 0.34 {
                        let u = t / 0.34, stretch = sin(.pi * min(u * 1.4, 1))
                        capY = (10.3 + 0.5 * h) - 14.8 * pow(u, 3)
                        capW = 2.4 - 0.55 * stretch; capH = 5.4 + 2.8 * stretch
                        capAlpha = u < 0.45 ? 1 : max(0, 1 - (u - 0.45) / 0.55)
                        chevY = -0.8 * h * (1 - u) + 1.35 * sin(.pi * u)
                        wingDX = -0.4 * h * (1 - u) + 0.55 * sin(.pi * u)
                    } else {
                        let v = (t - 0.34) / 0.66
                        let sp = 1 - exp(-6.5 * v) * cos(2.2 * .pi * v)
                        let sc = 0.65 + 0.35 * min(1, v / 0.45)
                        let targetY = 10.3 + 0.5 * h
                        capY = 18.5 - (18.5 - targetY) * sp
                        capW = (2.4 + 0.2 * h * v) * sc; capH = (5.4 - 0.5 * h * v) * sc
                        capAlpha = min(1, v / 0.28)
                        chevY = -0.8 * h * v - 0.35 * exp(-5 * v) * sin(1.5 * .pi * v)
                        wingDX = -0.4 * h * v
                    }
                } else {
                    (chevY, wingDX) = (-0.8 * h, -0.4 * h)
                    (capY, capW, capH) = (10.3 + 0.5 * h, 2.4 + 0.2 * h, 5.4 - 0.5 * h)
                }

                let halfSpan = 4.2 + wingDX
                var chevron = Path()
                chevron.move(to: CGPoint(x: (8 - halfSpan) * s, y: (7.2 + chevY) * s))
                chevron.addLine(to: CGPoint(x: 8 * s, y: (3.2 + chevY) * s))
                chevron.addLine(to: CGPoint(x: (8 + halfSpan) * s, y: (7.2 + chevY) * s))
                var cCtx = ctx; cCtx.opacity = chevAlpha
                cCtx.stroke(chevron, with: .foreground,
                            style: StrokeStyle(lineWidth: chevStroke * s, lineCap: .round, lineJoin: .round))

                let pill = CGRect(x: (8 - capW / 2) * s, y: (capY - capH / 2) * s, width: capW * s, height: capH * s)
                var pCtx = ctx; pCtx.opacity = capAlpha
                pCtx.fill(Path(roundedRect: pill, cornerRadius: (capW / 2) * s), with: .foreground)
            }
        }
    }
}

// MARK: - 7. Copy -> Check: Capsule & Concentric Echo

public struct SignatureCopyIcon: View {
    let engagedOverride: Bool?
    let copied: Bool
    @Environment(\.signatureControlEngaged) private var envEngaged
    @Environment(\.accessibilityReduceMotion) private var reduced

    public init(engaged: Bool? = nil, copied: Bool = false) {
        self.engagedOverride = engaged
        self.copied = copied
    }

    private var isEngaged: Bool { engagedOverride ?? envEngaged }

    public var body: some View {
        CopyCanvas(hover: isEngaged && !copied ? 1 : 0, morph: copied ? 1 : 0, reduced: reduced)
            .frame(width: 16, height: 16)
            .animation(
                reduced ? .easeOut(duration: 0.15)
                    : copied ? .spring(response: 0.34, dampingFraction: 0.76)
                    : .spring(response: 0.38, dampingFraction: 0.88),
                value: copied
            )
            .animation(
                reduced ? .linear(duration: 0.12)
                    : .spring(response: 0.24, dampingFraction: 0.82),
                value: isEngaged
            )
            .accessibilityHidden(true)
    }

    private struct CopyCanvas: View, @preconcurrency Animatable {
        var hover: CGFloat
        var morph: CGFloat
        let reduced: Bool
        nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
            get { .init(hover, morph) }
            set { hover = newValue.first; morph = newValue.second }
        }

        var body: some View {
            Canvas { ctx, size in
                let s = min(size.width, size.height) / 16.0
                ctx.scaleBy(x: s, y: s)
                if reduced {
                    draw(in: &ctx, h: 0, m: 0, echoAlpha: 0.45 + 0.35 * hover, fade: 1 - morph)
                    draw(in: &ctx, h: 0, m: 1, echoAlpha: 1.0, fade: morph)
                } else {
                    let echoAlpha = min(1, max(0, lerp(0.45 + 0.33 * hover, 1.0, morph)))
                    draw(in: &ctx, h: hover, m: morph, echoAlpha: echoAlpha, fade: 1)
                }
            }
        }

        private func draw(in ctx: inout GraphicsContext, h: CGFloat, m: CGFloat, echoAlpha: CGFloat, fade: CGFloat) {
            guard fade > 0.001 else { return }
            var echoCtx = ctx
            echoCtx.translateBy(x: lerp(11.5 + 0.5 * h, 6.85, m), y: lerp(13.0 + 0.5 * h, 10.65, m))
            echoCtx.rotate(by: .radians(m * .pi / 4))
            var echo = Path()
            echo.move(to: CGPoint(x: -4.25, y: 0))
            echo.addArc(tangent1End: .zero, tangent2End: CGPoint(x: 0, y: -7.5), radius: max(0.45, lerp(2.25, 0.45, m)))
            echo.addLine(to: CGPoint(x: 0, y: -7.5))
            echoCtx.opacity = echoAlpha * fade
            echoCtx.stroke(echo, with: .foreground,
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))

            let capAlpha = min(1, max(0, 1 - (m - 0.75) / 0.25)) * fade
            guard capAlpha > 0.001 else { return }
            let w = max(1.5, lerp(5.0, 1.5, m)), hCap = max(1.5, lerp(8.0, 1.5, m))
            let cx = lerp(6.25 - 0.5 * h, 6.85, m), cy = lerp(6.25 - 0.5 * h, 10.65, m)
            var capCtx = ctx; capCtx.opacity = capAlpha
            capCtx.fill(Path(roundedRect: CGRect(x: cx - w / 2, y: cy - hCap / 2, width: w, height: hCap),
                             cornerRadius: min(w, hCap) / 2), with: .foreground)
        }

        private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    }
}

// MARK: - 8. Screenshot: Optical Caliper

struct SignatureScreenshotIcon: View {
    let live: Bool
    let engaged: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !live)) { timeline in
            let elapsed = live ? max(0, timeline.date.timeIntervalSince(start)) : 0
            let cyc = elapsed.truncatingRemainder(dividingBy: 2.5)
            let t: CGFloat = live ? (cyc < 0.38 ? CGFloat(cyc / 0.38) : 0) : 0
            CaliperCanvas(engage: engaged ? 1 : 0, t: t, reduced: reduced)
                .animation(reduced ? .easeOut(duration: 0.14) : .spring(duration: 0.24, bounce: 0.08), value: engaged)
        }
        .onChange(of: live) { _, playing in if playing { start = .now } }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    private struct CaliperCanvas: View, @preconcurrency Animatable {
        var engage: CGFloat
        var t: CGFloat
        var reduced: Bool
        nonisolated var animatableData: CGFloat { get { engage } set { engage = newValue } }

        var body: some View {
            Canvas { ctx, size in
                let s = min(size.width, size.height) / 16.0
                ctx.scaleBy(x: s, y: s)

                let blink: CGFloat = (reduced || t <= 0 || t >= 1) ? 0
                    : (t <= 0.20 ? 1 - pow(1 - t / 0.20, 3) : pow(1 - (t - 0.20) / 0.80, 2.4))
                let flash: CGFloat = (t > 0.14 && t <= 0.24) ? (t - 0.14) / 0.10
                    : (t > 0.24 && t < 0.82 ? pow(1 - (t - 0.24) / 0.58, 2.2) : 0)

                let dx: CGFloat = reduced ? 0 : (1.0 * engage + 0.75 * blink)
                let xL = 1.75 + dx, xR = 14.25 - dx, yT: CGFloat = 3.75, yB: CGFloat = 12.25
                let r: CGFloat = 1.75, lip: CGFloat = 2.5

                let fieldAlpha = max((reduced ? 0.12 : 0.10) * engage, (reduced ? 0.88 : 0.94) * flash)
                if fieldAlpha > 0.005 {
                    let field = CGRect(x: xL + 0.75, y: yT + 0.75, width: (xR - xL) - 1.5, height: (yB - yT) - 1.5)
                    var fCtx = ctx; fCtx.opacity = fieldAlpha
                    fCtx.fill(Path(roundedRect: field, cornerRadius: 1.0), with: .foreground)
                }

                let gates = Path { p in
                    p.move(to: CGPoint(x: xL + lip, y: yT))
                    p.addArc(tangent1End: CGPoint(x: xL, y: yT), tangent2End: CGPoint(x: xL, y: yB), radius: r)
                    p.addArc(tangent1End: CGPoint(x: xL, y: yB), tangent2End: CGPoint(x: xL + lip, y: yB), radius: r)
                    p.addLine(to: CGPoint(x: xL + lip, y: yB))

                    p.move(to: CGPoint(x: xR - lip, y: yT))
                    p.addArc(tangent1End: CGPoint(x: xR, y: yT), tangent2End: CGPoint(x: xR, y: yB), radius: r)
                    p.addArc(tangent1End: CGPoint(x: xR, y: yB), tangent2End: CGPoint(x: xR - lip, y: yB), radius: r)
                    p.addLine(to: CGPoint(x: xR - lip, y: yB))
                }
                let baseOp = (reduced ? 0.85 : 0.88) + (reduced ? 0.15 : 0.12) * engage
                var gCtx = ctx; gCtx.opacity = baseOp
                gCtx.stroke(gates, with: .foreground,
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))

                let sep: CGFloat = reduced ? 1.75 : (1.75 - 0.20 * engage)
                let cw: CGFloat = 1.5 + 0.4 * blink
                let ch: CGFloat = (3.5 + (reduced ? 0 : 0.8 * engage)) * (1 - 0.74 * blink)
                let inverted = flash > 0.35
                var eCtx = ctx
                eCtx.opacity = inverted ? 1 : baseOp
                for cx in [8.0 - sep, 8.0 + sep] {
                    let rect = CGRect(x: cx - cw / 2, y: 8.0 - ch / 2, width: cw, height: ch)
                    eCtx.fill(Path(roundedRect: rect, cornerRadius: min(cw, ch) / 2),
                              with: inverted ? .color(.black) : .foreground)
                }
            }
        }
    }
}
