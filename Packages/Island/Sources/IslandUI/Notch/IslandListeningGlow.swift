import SwiftUI
import IslandCore

/// Horizon listening glow rendered behind the compact notch shell while the
/// microphone is actively capturing. Draws out from the camera to both corners
/// and closes back to center faster than it arrives.
///
///   phase      rest ── preparingMicrophone ── listening ───────────────── transcribing ── rest
///   presence   0       0                      springs to 1 (ω=9, ζ=0.72)  springs to 0 (ω=12.5, ζ=1)
///   level      0       0                      smoothed inputLevel         0
struct HorizonGlowEngine: Sendable, Equatable {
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

    var reveal: Double {
        min(1, max(0, presence))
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

    /// Falloff height in points below the notch underside (10–14 pt breathing in
    /// silence, rising up to 44 pt at peak voice level).
    var falloffHeight: CGFloat {
        CGFloat(10.0 + 34.0 * level + 4.0 * breath * (1.0 - level))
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

/// Pure renderer for the Horizon listening glow, separated from `TimelineView`
/// so both production and visual unit tests draw identical geometry.
struct HorizonGlowCanvas: View {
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

    private static let falloffBlurRadius: CGFloat = 5
    private static let maxFalloffHeight: CGFloat = 48
    private static let bottomCornerRadius: CGFloat = 16

    private var gradient: Gradient {
        let colors = isLightAppearance ? Self.lightColors : Self.darkColors
        return Gradient(stops: zip(colors, Self.stopLocations).map { .init(color: $0, location: $1) })
    }

    var body: some View {
        let falloffWidth = shellWidth * 1.2
        let canvasWidth = ceil(falloffWidth + Self.falloffBlurRadius * 4)
        let canvasHeight = ceil(notchHeight + Self.maxFalloffHeight + Self.falloffBlurRadius * 4)

        Canvas { context, size in
            let reveal = min(1, max(0, presence))
            guard reveal > 0.001, shellWidth > 0, notchHeight > 0 else { return }

            let midX = size.width / 2
            let halfReveal = (size.width / 2) * reveal
            context.clip(to: Path(CGRect(x: midX - halfReveal, y: 0, width: halfReveal * 2, height: size.height)))

            let g = gradient
            drawFalloff(in: context, midX: midX, gradient: g, reveal: reveal)
            drawRim(in: context, midX: midX, gradient: g, reveal: reveal)
        }
        .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawRim(in context: GraphicsContext, midX: CGFloat, gradient: Gradient, reveal: Double) {
        let rimWidth = shellWidth + 4
        let rimHeight = notchHeight + 2
        let rimRect = CGRect(x: midX - rimWidth / 2, y: 0, width: rimWidth, height: rimHeight)
        let rimPath = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: Self.bottomCornerRadius,
            bottomTrailingRadius: Self.bottomCornerRadius,
            topTrailingRadius: 0,
            style: .continuous
        ).path(in: rimRect)

        let opacity = reveal * (0.72 + 0.28 * level)
        var layer = context
        layer.opacity = opacity
        layer.drawLayer { ctx in
            ctx.fill(
                rimPath,
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: rimRect.minX, y: rimRect.midY),
                    endPoint: CGPoint(x: rimRect.maxX, y: rimRect.midY)
                )
            )
            // Keep the rim strictly along the underside and bottom corners.
            let fadeStart = notchHeight * 0.5
            let fadeEnd = max(fadeStart + 1, notchHeight - 2)
            ctx.blendMode = .destinationIn
            ctx.fill(
                Path(rimRect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: fadeStart / rimHeight),
                        .init(color: .black, location: fadeEnd / rimHeight),
                        .init(color: .black, location: 1),
                    ]),
                    startPoint: CGPoint(x: midX, y: rimRect.minY),
                    endPoint: CGPoint(x: midX, y: rimRect.maxY)
                )
            )
        }
    }

    private func drawFalloff(in context: GraphicsContext, midX: CGFloat, gradient: Gradient, reveal: Double) {
        let width = shellWidth * 1.2
        let height = CGFloat(10.0 + 34.0 * level + 4.0 * breath * (1.0 - level))
        let rect = CGRect(x: midX - width / 2, y: notchHeight - 1, width: width, height: height)
        let opacity = reveal * (isLightAppearance ? (0.50 + 0.35 * level) : (0.42 + 0.40 * level))

        var layer = context
        layer.opacity = opacity
        layer.addFilter(.blur(radius: Self.falloffBlurRadius))
        layer.drawLayer { ctx in
            ctx.fill(
                Path(rect),
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: rect.minX, y: rect.midY),
                    endPoint: CGPoint(x: rect.maxX, y: rect.midY)
                )
            )
            ctx.blendMode = .destinationIn
            ctx.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(colors: [.black, .clear]),
                    startPoint: CGPoint(x: midX, y: rect.minY),
                    endPoint: CGPoint(x: midX, y: rect.maxY)
                )
            )
            ctx.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.16),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1),
                    ]),
                    startPoint: CGPoint(x: rect.minX, y: rect.midY),
                    endPoint: CGPoint(x: rect.maxX, y: rect.midY)
                )
            )
        }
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
        HorizonGlowEngine.isListening(snapshot: controller.state.snapshot, presentation: controller.state.presentation)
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
                    HorizonGlowCanvas(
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
        private(set) var engine = HorizonGlowEngine()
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
