import SwiftUI
import IslandCore

/// Bloom listening glow rendered behind the compact notch shell while the
/// microphone is actively capturing. A soft Citrus Tide pool with a bright core
/// pours down out of the notch's underside as voice rises, and pulls back up
/// into the notch faster when listening ends.
///
///   phase      rest ── preparingMicrophone ── listening ───────────────── transcribing ── rest
///   presence   0       0                      springs to 1 (ω=9, ζ=0.72)  springs to 0 (ω=12.5, ζ=1)
///   level      0       0                      smoothed inputLevel         0
struct ListeningGlowEngine: Sendable, Equatable {
    static let enterOmega: Double = 9.0
    static let enterZeta: Double = 0.72
    static let leaveOmega: Double = 12.5
    static let leaveZeta: Double = 1.0
    static let reducedFadeDuration: Double = 0.22
    static let levelRise: Double = 0.06
    static let levelFall: Double = 0.22
    static let breathPeriod: Double = 3.4

    private(set) var presence: Double = 0
    private(set) var velocity: Double = 0
    private(set) var target: Double = 0
    private(set) var level: Double = 0
    private(set) var breath: Double = 0.5
    private(set) var clock: Double = 0

    var isSettled: Bool {
        target == 0 && presence <= 0.001 && abs(velocity) <= 0.001
    }

    /// Light appears only while the microphone is actually capturing in a compact
    /// notch state; cancel before capture starts never illuminates, and failure or
    /// attention states never drive this glow.
    static func isListening(snapshot: IslandActivitySnapshot, presentation: IslandPresentation) -> Bool {
        snapshot.microphoneActive
            && snapshot.phase == .listening
            && presentation != .details
            && presentation != .hidden
    }

    /// Pool vertical scale matching Design/notch/listening-glow.css (.glow--bloom .pool).
    var poolScaleY: Double {
        max(0, presence) * (0.5 + 0.08 * breath * (1.0 - level) + 0.5 * level)
    }

    /// Pool horizontal scale matching Design/notch/listening-glow.css (.glow--bloom .pool).
    var poolScaleX: Double {
        0.55 + 0.45 * max(0, presence) + 0.12 * level
    }

    /// Core vertical scale matching Design/notch/listening-glow.css (.glow--bloom .core).
    var coreScaleY: Double {
        max(0, presence) * (0.7 + 0.5 * level)
    }

    mutating func step(dt rawDt: Double, listening: Bool, inputLevel: Double, reducedMotion: Bool) {
        let dt = min(0.05, max(0.0, rawDt))
        guard dt > 0 else { return }
        clock += dt
        target = listening ? 1 : 0

        if reducedMotion {
            let delta = target - presence
            let maxStep = dt / Self.reducedFadeDuration
            presence += max(-maxStep, min(maxStep, delta))
            velocity = 0
            level = listening ? 0.3 : 0
            breath = 0.5
            return
        }

        let omega = target > 0.5 ? Self.enterOmega : Self.leaveOmega
        let zeta = target > 0.5 ? Self.enterZeta : Self.leaveZeta
        velocity += (-omega * omega * (presence - target) - 2 * zeta * omega * velocity) * dt
        presence += velocity * dt
        if target == 0 && presence < 0 {
            presence = 0
            velocity = 0
        }

        let clampedLevel = listening ? min(1, max(0, inputLevel)) : 0
        let tau = clampedLevel > level ? Self.levelRise : Self.levelFall
        level += (clampedLevel - level) * (1 - exp(-dt / tau))
        breath = 0.5 + 0.5 * sin((clock / Self.breathPeriod) * .pi * 2)
    }
}

/// Pure renderer for the Bloom listening glow (`.pool` + `.core`), separated
/// from `TimelineView` so production and visual tests draw identical geometry.
struct BloomGlowCanvas: View {
    let presence: Double
    let level: Double
    let breath: Double
    let shellWidth: CGFloat
    let notchHeight: CGFloat
    let isLightAppearance: Bool

    private static let stopLocations: [CGFloat] = [0.0, 0.36, 0.64, 1.0]
    private static let darkColors: [Color] = IslandGradientToken.citrusTide.colors
    private static let lightColors: [Color] = [
        Color(.sRGB, red: 0xe2 / 255, green: 0xc4 / 255, blue: 0x00 / 255),
        Color(.sRGB, red: 0x86 / 255, green: 0xcc / 255, blue: 0x00 / 255),
        Color(.sRGB, red: 0x14 / 255, green: 0xc9 / 255, blue: 0x76 / 255),
        Color(.sRGB, red: 0x00 / 255, green: 0xae / 255, blue: 0xd6 / 255),
    ]
    // Brightened Citrus Tide stops (mixed ~40% toward white) for the inner dark-mode core rim.
    private static let darkCoreColors: [Color] = [
        Color(.sRGB, red: 1.00, green: 0.94, blue: 0.50),
        Color(.sRGB, red: 0.84, green: 0.98, blue: 0.48),
        Color(.sRGB, red: 0.60, green: 0.96, blue: 0.75),
        Color(.sRGB, red: 0.48, green: 0.91, blue: 0.96),
    ]

    private static let notchBottomCornerRadius: CGFloat = 12
    private static let poolBaseSpread: CGFloat = 28
    private static let poolBlurRadius: CGFloat = 14
    private static let coreBaseSpread: CGFloat = 11
    private static let coreBlurRadius: CGFloat = 6
    private static let intensityScale: Double = 0.70

    private var gradient: Gradient {
        let colors = isLightAppearance ? Self.lightColors : Self.darkColors
        return Gradient(stops: zip(colors, Self.stopLocations).map { .init(color: $0, location: $1) })
    }

    private var coreGradient: Gradient {
        let colors = isLightAppearance ? Self.lightColors : Self.darkCoreColors
        return Gradient(stops: zip(colors, Self.stopLocations).map { .init(color: $0, location: $1) })
    }

    var body: some View {
        let p = max(0, presence)
        let maxSpread = Self.poolBaseSpread * 1.2
        let margin = maxSpread + Self.poolBlurRadius * 3
        let canvasWidth = ceil(shellWidth + margin * 2)
        let canvasHeight = ceil(notchHeight + margin)

        Canvas { context, size in
            guard p > 0.001, shellWidth > 0, notchHeight > 0 else { return }
            let midX = size.width / 2
            context.drawLayer { layer in
                drawPool(in: layer, midX: midX, p: p)
                drawCore(in: layer, midX: midX, p: p)

                // C2-continuous Ken Perlin smootherstep fade across the upper ~72% of the notch height
                // so the glow climbs cleanly up both flanks and dissolves organically into y = 0 with no shelf.
                let fadeHeight = notchHeight * 0.72
                let fadeEnd = min(1.0, Double(fadeHeight / max(size.height, 1)))
                let steps = 12
                var stops: [Gradient.Stop] = (0...steps).map { i in
                    let t = Double(i) / Double(steps)
                    let eased = t * t * t * (t * (6 * t - 15) + 10)
                    return .init(color: .black.opacity(eased), location: t * fadeEnd)
                }
                if fadeEnd < 1.0 {
                    stops.append(.init(color: .black, location: 1.0))
                }
                layer.blendMode = .destinationIn
                layer.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(
                        Gradient(stops: stops),
                        startPoint: CGPoint(x: midX, y: 0),
                        endPoint: CGPoint(x: midX, y: size.height)
                    )
                )
            }
        }
        .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func notchHaloPath(midX: CGFloat, spread: CGFloat, cornerFactor: CGFloat) -> (Path, CGRect) {
        let halfShell = shellWidth / 2
        let leftOuter = midX - halfShell - spread
        let rightOuter = midX + halfShell + spread
        let bottomY = notchHeight + spread
        let r = min(Self.notchBottomCornerRadius + spread * cornerFactor, spread + notchHeight * 0.5, halfShell + spread)
        let flareY = max(notchHeight * 0.56, bottomY - r)

        var path = Path()
        // Start flush at the top-left notch corner and flare organically outward along the left edge.
        path.move(to: CGPoint(x: midX - halfShell, y: 0))
        path.addCurve(
            to: CGPoint(x: leftOuter, y: flareY),
            control1: CGPoint(x: midX - halfShell - spread * 0.20, y: flareY * 0.25),
            control2: CGPoint(x: leftOuter, y: flareY * 0.62)
        )
        path.addLine(to: CGPoint(x: leftOuter, y: bottomY - r))
        path.addQuadCurve(
            to: CGPoint(x: leftOuter + r, y: bottomY),
            control: CGPoint(x: leftOuter, y: bottomY)
        )
        path.addLine(to: CGPoint(x: rightOuter - r, y: bottomY))
        path.addQuadCurve(
            to: CGPoint(x: rightOuter, y: bottomY - r),
            control: CGPoint(x: rightOuter, y: bottomY)
        )
        path.addLine(to: CGPoint(x: rightOuter, y: flareY))
        // Mirror symmetrically back into the top-right notch corner.
        path.addCurve(
            to: CGPoint(x: midX + halfShell, y: 0),
            control1: CGPoint(x: rightOuter, y: flareY * 0.62),
            control2: CGPoint(x: midX + halfShell + spread * 0.20, y: flareY * 0.25)
        )
        path.closeSubpath()

        let rect = CGRect(x: leftOuter, y: 0, width: rightOuter - leftOuter, height: bottomY)
        return (path, rect)
    }

    private func drawPool(in context: GraphicsContext, midX: CGFloat, p: Double) {
        let spreadScale = p * (0.58 + 0.08 * breath * (1.0 - level) + 0.42 * level)
        let spread = Self.poolBaseSpread * CGFloat(spreadScale)
        guard spread > 0.5 else { return }

        let (path, rect) = notchHaloPath(midX: midX, spread: spread, cornerFactor: 0.75)
        let baseOpacity = isLightAppearance ? (0.58 + 0.30 * level) : (0.46 + 0.28 * level)
        let opacity = min(1, p * 1.6) * baseOpacity * Self.intensityScale

        var layer = context
        layer.opacity = opacity
        layer.addFilter(.blur(radius: Self.poolBlurRadius))
        layer.fill(
            path,
            with: .linearGradient(
                gradient,
                startPoint: CGPoint(x: rect.minX, y: rect.midY),
                endPoint: CGPoint(x: rect.maxX, y: rect.midY)
            )
        )
    }

    private func drawCore(in context: GraphicsContext, midX: CGFloat, p: Double) {
        let spread = Self.coreBaseSpread * CGFloat(p * (0.65 + 0.45 * level))
        guard spread > 0.5 else { return }

        let (path, rect) = notchHaloPath(midX: midX, spread: spread, cornerFactor: 0.65)
        let opacity = p * (isLightAppearance ? (0.32 + 0.36 * level) : (0.36 + 0.42 * level)) * Self.intensityScale

        var layer = context
        layer.opacity = opacity
        layer.addFilter(.blur(radius: Self.coreBlurRadius))
        layer.fill(
            path,
            with: .linearGradient(
                coreGradient,
                startPoint: CGPoint(x: rect.minX, y: rect.midY),
                endPoint: CGPoint(x: rect.maxX, y: rect.midY)
            )
        )
    }
}

/// Live compact-notch backdrop host driven by `IslandController` and
/// `CompactWingAnimationState`. Unmounts its animation loop when settled so
/// idle CPU and wakeups stay at zero.
struct IslandListeningGlowView: View {
    @ObservedObject var controller: IslandController
    @ObservedObject var motion: CompactWingAnimationState
    let notchSize: CGSize

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var rig = Rig()

    private var isListening: Bool {
        ListeningGlowEngine.isListening(snapshot: controller.state.snapshot, presentation: controller.state.presentation)
    }

    private var shellWidth: CGFloat {
        let base = notchSize.width > 0 ? notchSize.width : 185
        guard motion.expanded else { return base }
        // Matches NotchView compact width: notch + 2 * (wing + 10) + 2 * compactTopCornerRadius (6).
        return base + 2 * (motion.shoulderWidth + 10) + 12
    }

    private var notchHeight: CGFloat {
        notchSize.height > 0 ? notchSize.height : 32
    }

    var body: some View {
        let listening = isListening
        let active = listening || rig.isActive
        Group {
            if active {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                    BloomGlowCanvas(
                        presence: rig.engine.presence,
                        level: rig.engine.level,
                        breath: rig.engine.breath,
                        shellWidth: shellWidth,
                        notchHeight: notchHeight,
                        isLightAppearance: colorScheme == .light
                    )
                    .onChange(of: context.date) { _, date in
                        rig.tick(
                            at: date,
                            listening: listening,
                            inputLevel: Double(controller.state.snapshot.inputLevel),
                            reducedMotion: reduceMotion
                        )
                    }
                }
            }
        }
        .onChange(of: listening) { _, nowListening in
            if nowListening { rig.activate() }
        }
        .onAppear {
            if listening { rig.activate() }
        }
    }

    @MainActor
    private final class Rig: ObservableObject {
        @Published private(set) var isActive = false
        private(set) var engine = ListeningGlowEngine()
        private var lastTick: Date?

        func activate() {
            if !isActive {
                lastTick = nil
                isActive = true
            }
        }

        func tick(at date: Date, listening: Bool, inputLevel: Double, reducedMotion: Bool) {
            let dt = lastTick.map { date.timeIntervalSince($0) } ?? (1.0 / 60.0)
            lastTick = date
            engine.step(dt: dt, listening: listening, inputLevel: inputLevel, reducedMotion: reducedMotion)
            if !listening && engine.isSettled {
                isActive = false
                lastTick = nil
            }
        }
    }
}
