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

    /// Pool reach as a fraction of `BloomGlowCanvas.poolReach`; matches `--reach` in
    /// Design/notch/listening-glow.css (.glow--bloom .pool).
    var poolScaleY: Double { Self.poolScaleY(presence: presence, level: level, breath: breath) }

    /// Pool width as a fraction of its widest; matches the study's pool width factor.
    var poolScaleX: Double { Self.poolScaleX(presence: presence, level: level) }

    /// Core depth as a fraction of `BloomGlowCanvas.coreDepth`; matches the study's core scale.
    var coreScaleY: Double { Self.coreScaleY(presence: presence, level: level) }

    static func poolScaleY(presence: Double, level: Double, breath: Double) -> Double {
        max(0, presence) * (0.5 + 0.08 * breath * (1.0 - level) + 0.5 * level)
    }

    static func poolScaleX(presence: Double, level: Double) -> Double {
        0.55 + 0.45 * max(0, presence) + 0.12 * level
    }

    static func coreScaleY(presence: Double, level: Double) -> Double {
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

/// Pure renderer for the Bloom listening glow, separated from `TimelineView` so
/// production and visual tests draw identical geometry. It ports `.glow--bloom` in
/// Design/notch/listening-glow.css:
///
///   y = 0 ─────────┬──────── notch shell ────────┬───────── top of the screen
///     beside the   │ source: an elliptical pool   │  beside the notch the light rises
///     notch: fade  │ centred `poolSourceInset`    │  from nothing at y = 0 to full at
///     0 → 1        │ above the shell's bottom     │  the shell's bottom (smootherstep)
///   notchHeight ───┴──────────────────────────────┴───
///                  core: a bright lip just under the shell
///                  pool: Citrus Tide across, falling off over `poolReach` × voice
///
/// The shell covers the source, so the visible light is the pool's lower half under
/// the notch plus a faint, fading spill beside it. Nothing has a hard edge.
struct BloomGlowCanvas: View {
    let presence: Double
    let level: Double
    let breath: Double
    let shellWidth: CGFloat
    let notchHeight: CGFloat
    let isLightAppearance: Bool

    /// Deepest pool reach below its source, in points (study: 128 px).
    static let poolReach: CGFloat = 128
    /// Widest pool, as a multiple of the shell width (study: 1.65).
    static let poolWidthFactor: CGFloat = 1.65
    /// Pool source height above the shell's bottom edge (study: 20 px of a 32 px notch).
    static let poolSourceInset: CGFloat = 12
    /// Core depth at full scale, and its top above the shell's bottom edge.
    static let coreDepth: CGFloat = 40
    static let coreSourceInset: CGFloat = 8
    private static let coreBlurRadius: CGFloat = 7

    private static let stopLocations: [CGFloat] = [0.0, 0.36, 0.64, 1.0]
    private static let darkColors: [Color] = IslandGradientToken.citrusTide.colors
    private static let lightColors: [Color] = [
        Color(.sRGB, red: 0xe2 / 255, green: 0xc4 / 255, blue: 0x00 / 255),
        Color(.sRGB, red: 0x86 / 255, green: 0xcc / 255, blue: 0x00 / 255),
        Color(.sRGB, red: 0x14 / 255, green: 0xc9 / 255, blue: 0x76 / 255),
        Color(.sRGB, red: 0x00 / 255, green: 0xae / 255, blue: 0xd6 / 255),
    ]
    /// Dark: the third Citrus Tide stop mixed 55% toward white. Light: the third light stop.
    private static let darkCoreColor = Color(.sRGB, red: 178 / 255, green: 248 / 255, blue: 207 / 255)
    private static let lightCoreColor = Color(.sRGB, red: 0x14 / 255, green: 0xc9 / 255, blue: 0x76 / 255)

    /// Pool alpha from its source outward (study mask: 1, 0.5 at 42%, 0 at the rim).
    private static let poolFalloff = Gradient(stops: [
        .init(color: .black, location: 0),
        .init(color: .black.opacity(0.5), location: 0.42),
        .init(color: .clear, location: 1),
    ])

    /// Smootherstep 0 → 1 from the top of the screen to the shell's bottom edge.
    private static let topFade = Gradient(stops: (0...12).map { i in
        let t = Double(i) / 12
        return .init(color: .black.opacity(t * t * t * (t * (6 * t - 15) + 10)), location: t)
    })

    /// Canvas size that holds the widest, deepest pool and the blurred core.
    static func canvasSize(shellWidth: CGFloat, notchHeight: CGFloat) -> CGSize {
        let widestPool = shellWidth * poolWidthFactor * CGFloat(ListeningGlowEngine.poolScaleX(presence: 1, level: 1))
        let deepestCore = notchHeight - coreSourceInset + coreDepth * 1.2 + coreBlurRadius * 3
        return CGSize(
            width: ceil(max(widestPool, shellWidth * 1.02 + coreBlurRadius * 6) + 8),
            height: ceil(max(notchHeight - poolSourceInset + poolReach, deepestCore) + 4)
        )
    }

    var body: some View {
        let p = max(0, presence)
        let frameSize = Self.canvasSize(shellWidth: shellWidth, notchHeight: notchHeight)

        Canvas { context, size in
            guard p > 0.001, shellWidth > 0, notchHeight > 0 else { return }
            let midX = size.width / 2
            context.drawLayer { layer in
                drawPool(in: layer, midX: midX, p: p)
                drawCore(in: layer, midX: midX, p: p)

                layer.blendMode = .destinationIn
                layer.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(
                        Self.topFade,
                        startPoint: CGPoint(x: midX, y: 0),
                        endPoint: CGPoint(x: midX, y: notchHeight)
                    )
                )
            }
        }
        .frame(width: frameSize.width, height: frameSize.height, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawPool(in context: GraphicsContext, midX: CGFloat, p: Double) {
        let reach = Self.poolReach * CGFloat(ListeningGlowEngine.poolScaleY(presence: p, level: level, breath: breath))
        guard reach > 0.5 else { return }
        let radiusX = shellWidth * Self.poolWidthFactor * CGFloat(ListeningGlowEngine.poolScaleX(presence: p, level: level)) / 2
        let sourceY = notchHeight - Self.poolSourceInset
        let bounds = CGRect(x: midX - radiusX, y: 0, width: radiusX * 2, height: sourceY + reach)
        let colors = isLightAppearance ? Self.lightColors : Self.darkColors
        let base = isLightAppearance ? 0.28 : 0.26

        var host = context
        host.opacity = min(1, p * 1.6) * (base + 0.2 * level)
        host.drawLayer { pool in
            pool.fill(
                Path(bounds),
                with: .linearGradient(
                    Gradient(stops: zip(colors, Self.stopLocations).map { .init(color: $0, location: $1) }),
                    startPoint: CGPoint(x: bounds.minX, y: 0),
                    endPoint: CGPoint(x: bounds.maxX, y: 0)
                )
            )
            // Elliptical falloff: a circle of radius `radiusX` squashed to `reach` tall.
            // It covers 2 pt beyond the colour so its anti-aliased edge leaves no seam.
            var falloff = pool
            falloff.blendMode = .destinationIn
            falloff.translateBy(x: midX, y: sourceY)
            falloff.scaleBy(x: 1, y: reach / radiusX)
            let unit = radiusX / reach
            let covered = bounds.insetBy(dx: -2, dy: -2)
            falloff.fill(
                Path(CGRect(
                    x: covered.minX - midX, y: (covered.minY - sourceY) * unit,
                    width: covered.width, height: covered.height * unit
                )),
                with: .radialGradient(Self.poolFalloff, center: .zero, startRadius: 0, endRadius: radiusX)
            )
        }
    }

    private func drawCore(in context: GraphicsContext, midX: CGFloat, p: Double) {
        let depth = Self.coreDepth * CGFloat(ListeningGlowEngine.coreScaleY(presence: p, level: level))
        guard depth > 0.5 else { return }
        let radiusX = shellWidth * 1.02 / 2
        let color = isLightAppearance ? Self.lightCoreColor : Self.darkCoreColor

        var host = context
        host.opacity = p * (isLightAppearance ? 0.13 + 0.2 * level : 0.2 + 0.32 * level)
        host.addFilter(.blur(radius: Self.coreBlurRadius))
        host.drawLayer { core in
            // Half-ellipse hanging from the core's top edge, fading to clear at its rim.
            core.translateBy(x: midX, y: notchHeight - Self.coreSourceInset)
            core.scaleBy(x: 1, y: depth / radiusX)
            core.fill(
                Path(CGRect(x: -radiusX, y: 0, width: radiusX * 2, height: radiusX)),
                with: .radialGradient(
                    Gradient(colors: [color, color.opacity(0)]),
                    center: .zero, startRadius: 0, endRadius: radiusX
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
