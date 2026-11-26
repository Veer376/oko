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
    // Design/notch/listening-glow.js: mixWhite(c2, 0.55) on dark, c2 on light.
    private static let darkCoreColor = Color(.sRGB, red: 179 / 255, green: 248 / 255, blue: 207 / 255)
    private static let lightCoreColor = Color(.sRGB, red: 0x14 / 255, green: 0xc9 / 255, blue: 0x76 / 255)

    private static let poolBaseHeight: CGFloat = 146
    private static let poolBlurRadius: CGFloat = 16
    private static let coreBaseHeight: CGFloat = 40
    private static let coreBlurRadius: CGFloat = 7

    private var gradient: Gradient {
        let colors = isLightAppearance ? Self.lightColors : Self.darkColors
        return Gradient(stops: zip(colors, Self.stopLocations).map { .init(color: $0, location: $1) })
    }

    var body: some View {
        let p = max(0, presence)
        let maxPoolWidth = shellWidth * 1.65 * 1.2
        let canvasWidth = ceil(maxPoolWidth + Self.poolBlurRadius * 6)
        let canvasHeight = ceil(notchHeight + Self.poolBaseHeight * 1.15 + Self.poolBlurRadius * 4)

        Canvas { context, size in
            guard p > 0.001, shellWidth > 0, notchHeight > 0 else { return }
            let midX = size.width / 2
            drawPool(in: context, midX: midX, p: p)
            drawCore(in: context, midX: midX, p: p)
        }
        .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawPool(in context: GraphicsContext, midX: CGFloat, p: Double) {
        let baseW = shellWidth * 1.65
        let baseH = Self.poolBaseHeight
        let scaleX = CGFloat(0.55 + 0.45 * p + 0.12 * level)
        let scaleY = CGFloat(p * (0.5 + 0.08 * breath * (1.0 - level) + 0.5 * level))
        let w = baseW * scaleX
        let h = baseH * scaleY
        guard w > 1, h > 1 else { return }

        let top = notchHeight - 12
        let rect = CGRect(x: midX - w / 2, y: top, width: w, height: h)
        let baseOpacity = isLightAppearance ? (0.42 + 0.30 * level) : (0.40 + 0.30 * level)
        let opacity = min(1, p * 1.6) * baseOpacity

        var layer = context
        layer.opacity = opacity
        layer.addFilter(.blur(radius: Self.poolBlurRadius))
        layer.drawLayer { ctx in
            ctx.fill(
                Path(rect),
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: rect.minX, y: rect.midY),
                    endPoint: CGPoint(x: rect.maxX, y: rect.midY)
                )
            )
            // Elliptical radial mask centered at (50%, 0%) with rx = 50%, ry = 100%.
            ctx.blendMode = .destinationIn
            var maskCtx = ctx
            maskCtx.translateBy(x: midX, y: top)
            maskCtx.scaleBy(x: w / 2, y: h)
            let unitRect = CGRect(x: -1, y: 0, width: 2, height: 1)
            maskCtx.fill(
                Path(unitRect),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.5), location: 0.42),
                        .init(color: .clear, location: 1),
                    ]),
                    center: .zero,
                    startRadius: 0,
                    endRadius: 1
                )
            )
        }
    }

    private func drawCore(in context: GraphicsContext, midX: CGFloat, p: Double) {
        let w = shellWidth * 1.02
        let h = Self.coreBaseHeight * CGFloat(p * (0.7 + 0.5 * level))
        guard w > 1, h > 1 else { return }

        let top = notchHeight - 8
        let opacity = p * (isLightAppearance ? (0.20 + 0.30 * level) : (0.32 + 0.50 * level))
        let coreColor = isLightAppearance ? Self.lightCoreColor : Self.darkCoreColor

        var layer = context
        layer.opacity = opacity
        layer.addFilter(.blur(radius: Self.coreBlurRadius))
        layer.translateBy(x: midX, y: top)
        layer.scaleBy(x: w / 2, y: h)
        let unitRect = CGRect(x: -1, y: 0, width: 2, height: 1)
        layer.fill(
            Path(unitRect),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: coreColor, location: 0),
                    .init(color: coreColor.opacity(0), location: 1),
                ]),
                center: .zero,
                startRadius: 0,
                endRadius: 1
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
