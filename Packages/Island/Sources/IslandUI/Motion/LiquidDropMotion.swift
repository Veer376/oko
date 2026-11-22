import SwiftUI

/// Configuration describing where a liquid drop originates, how far it rests
/// below its anchor, and how its silhouette transitions from droplet to settled shape.
struct LiquidDropProfile: Equatable {
    /// Vertical anchor coordinate inside the canvas where the drop emerges from.
    var anchorY: CGFloat = 34
    /// Resting gap below `anchorY` once settled.
    var airGap: CGFloat = 7
    /// Explicit corner radius, or `nil` for a full capsule (`height / 2`).
    var cornerRadius: CGFloat? = nil
    /// Draws the metaball bulge + pinch-off bridge while emerging/swallowing.
    var useMetaballBridge: Bool = true
    /// Width of the anchor silhouette participating in the metaball kiss.
    var anchorWidth: CGFloat = 96
    /// Height of the anchor silhouette above `anchorY`.
    /// For a physical notch, this extends above the top edge (`notchHeight + 10`).
    /// For a floating agent pill, this equals the pill's own height so nothing bleeds to the top edge.
    var anchorHeight: CGFloat = 34
    /// Corner radius of the anchor silhouette in the metaball layer.
    var anchorCornerRadius: CGFloat = 12
    /// Starting offset above `anchorY` before the drop springs downward.
    var tuckedOffset: CGFloat = -22
    /// Peak blur radius applied to foreground content during emergence/retraction.
    var contentBlurAmount: CGFloat = 5.0
    /// Optional compact droplet size before blooming into a large panel (e.g. expanded conversation card).
    /// When `nil`, uses compact pill proportions.
    var dropletSize: CGSize? = nil
    /// When true, the anchor silhouette is drawn behind the canvas only during metaball blend
    /// (for a floating agent pill anchor that already renders its own crisp body).
    var clipAnchorAboveTop: Bool = false
}

/// Single shared coupled spring-damper physics engine for Oko's drop surfaces:
/// 1. Floating agent pill emerging from the top edge (notchless)
/// 2. Quick-answer pill detaching from the physical notch OR from the bottom of the floating agent pill
/// 3. Expanded conversation card dropping from the top edge on Control+Space
///
/// Tuning one set of spring constants updates the physical feel across all three.
@MainActor
final class LiquidDropPhysics: ObservableObject {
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

    // Shared spring constants — single source of truth for all drop surfaces.
    static let stiffness: CGFloat = 205
    static let damping: CGFloat = 18.0
    static let openBulgeDuration: CGFloat = 0.12
    static let openDetachDuration: CGFloat = 0.21
    static let closeSqueezeDuration: CGFloat = 0.13
    static let closeSwallowDuration: CGFloat = 0.25

    @Published private(set) var mode: Mode = .closed
    @Published private(set) var isAnimating = false
    @Published private(set) var isVisible = false
    @Published private(set) var profile = LiquidDropProfile()

    var y = Spring(x: 10, t: 10)
    var width = Spring(x: 44, t: 44)
    var height = Spring(x: 24, t: 24)
    var bridgeY = Spring(x: 28, t: 28)
    var bridgeRx = Spring(x: 0, t: 0)
    var bridgeRy = Spring(x: 0, t: 0)
    var nubY = Spring(x: 20, t: 20)
    var nubRy = Spring(x: 0, t: 0)
    var gooBlur = Spring(x: 0, t: 0)
    var contentOpacity = Spring(x: 0, t: 0)
    var contentBlur = Spring(x: 5, t: 5)
    var rimOpacity = Spring(x: 0, t: 0)

    var onClosed: (() -> Void)?

    private var elapsed: CGFloat = 0
    private var lastDate: Date?
    private var targetSize = CGSize(width: 60, height: 28)

    func sync(isOpen: Bool, targetSize nextSize: CGSize, profile nextProfile: LiquidDropProfile, reduceMotion: Bool) {
        let clamped = CGSize(width: max(20, nextSize.width), height: max(16, nextSize.height))
        profile = nextProfile

        if isOpen {
            let wasClosed = mode == .closed || mode == .closing
            targetSize = clamped
            isVisible = true

            if reduceMotion {
                mode = .opening
                elapsed = 1.0
                let restY = nextProfile.anchorY + nextProfile.airGap
                y = Spring(x: restY, t: restY)
                width = Spring(x: clamped.width, t: clamped.width)
                height = Spring(x: clamped.height, t: clamped.height)
                bridgeRx = Spring(x: 0, t: 0); bridgeRy = Spring(x: 0, t: 0)
                nubRy = Spring(x: 0, t: 0); gooBlur = Spring(x: 0, t: 0)
                contentOpacity = Spring(x: 1, t: 1); contentBlur = Spring(x: 0, t: 0)
                rimOpacity = Spring(x: 1, t: 1)
                isAnimating = false
                objectWillChange.send()
                return
            }

            if wasClosed {
                mode = .opening
                elapsed = 0
                lastDate = nil
                let drop = nextProfile.dropletSize ?? CGSize(width: min(44, clamped.width * 0.65), height: min(24, clamped.height))
                let startY = nextProfile.anchorY + nextProfile.tuckedOffset
                y = Spring(x: startY, t: startY)
                width = Spring(x: drop.width, t: drop.width)
                height = Spring(x: drop.height, t: drop.height)
                bridgeY = Spring(x: nextProfile.anchorY, t: nextProfile.anchorY)
                bridgeRx = Spring(x: 0, t: 0); bridgeRy = Spring(x: 0, t: 0)
                nubY = Spring(x: nextProfile.anchorY, t: nextProfile.anchorY)
                nubRy = Spring(x: 0, t: 0)
                gooBlur = Spring(x: nextProfile.useMetaballBridge ? 5.5 : 0, t: nextProfile.useMetaballBridge ? 5.5 : 0)
                contentOpacity = Spring(x: 0, t: 0)
                contentBlur = Spring(x: nextProfile.contentBlurAmount, t: nextProfile.contentBlurAmount)
                rimOpacity = Spring(x: 0, t: 0)
                isAnimating = true
            } else {
                // Live resize while already open (e.g. new answer line or growing reader/composer).
                let restY = nextProfile.anchorY + nextProfile.airGap
                if abs(width.t - clamped.width) > 0.5 || abs(height.t - clamped.height) > 0.5 || abs(y.t - restY) > 0.5 {
                    width.t = clamped.width
                    height.t = clamped.height
                    y.t = restY
                    isAnimating = true
                }
            }
        } else if mode != .closed {
            if reduceMotion {
                mode = .closed
                isVisible = false
                isAnimating = false
                objectWillChange.send()
                onClosed?()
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

    func tick(at date: Date) {
        guard isAnimating else { return }
        let rawDt: CGFloat
        if let lastDate {
            rawDt = min(0.032, max(0.001, CGFloat(date.timeIntervalSince(lastDate))))
        } else {
            rawDt = 1.0 / 60.0
        }
        lastDate = date
        advance(by: rawDt)
    }

    /// Deterministic fixed-step advance used both by `tick(at:)` and slow-motion visual verification.
    func advance(by rawDt: CGFloat) {
        guard isAnimating else { return }
        let substeps = 2
        let dt = rawDt / CGFloat(substeps)
        for _ in 0..<substeps {
            stepSimulation(dt: dt)
        }
        objectWillChange.send()
    }

    private func stepSimulation(dt: CGFloat) {
        elapsed += dt
        let k = Self.stiffness
        let d = Self.damping
        let baseY = profile.anchorY
        let targetW = targetSize.width
        let targetH = targetSize.height
        let drop = profile.dropletSize
        let isExpandingCard = drop != nil
        let blurPeak: CGFloat = profile.useMetaballBridge ? 5.5 : 0

        switch mode {
        case .opening:
            if elapsed < Self.openBulgeDuration {
                // Phase 1: Bulge downward out of the anchor as a compact liquid droplet.
                gooBlur.t = blurPeak
                y.t = baseY + (isExpandingCard ? 4 : 1)
                width.t = drop?.width ?? min(38, targetW * 0.65)
                height.t = drop?.height ?? max(29, targetH)
                nubY.t = baseY
                nubRy.t = profile.useMetaballBridge ? 7.5 : 0
                bridgeY.t = baseY + 1
                bridgeRx.t = profile.useMetaballBridge ? (isExpandingCard ? 16 : 11) : 0
                bridgeRy.t = profile.useMetaballBridge ? 10 : 0
                contentOpacity.t = 0
                contentBlur.t = profile.contentBlurAmount
                rimOpacity.t = 0
            } else if elapsed < Self.openDetachDuration {
                // Phase 2: Pinch off from anchor and begin spreading toward target dimensions.
                gooBlur.t = isExpandingCard ? 0 : blurPeak
                y.t = baseY + profile.airGap + (isExpandingCard ? 2 : 3)
                width.t = isExpandingCard ? targetW : min(targetW, max(48, targetW * 0.45))
                height.t = isExpandingCard ? targetH : targetH
                bridgeY.t = baseY + 3
                bridgeRx.t = 0
                bridgeRy.t = 0
                nubY.t = baseY - 14
                nubRy.t = 0
                if isExpandingCard {
                    contentOpacity.t = 0.35
                    contentBlur.t = profile.contentBlurAmount * 0.5
                }
            } else {
                // Phase 3: Relax metaball blur to 0 -> 100% crisp edges and clear content.
                gooBlur.t = 0
                y.t = baseY + profile.airGap
                width.t = targetW
                height.t = targetH
                bridgeRx.t = 0
                bridgeRy.t = 0
                nubY.t = baseY - 14
                nubRy.t = 0
                contentOpacity.t = 1
                contentBlur.t = 0
                rimOpacity.t = 1
            }

        case .closing:
            if elapsed < Self.closeSqueezeDuration {
                // Phase 1: Fade/blur content out and squeeze smoothly into a compact droplet below the anchor.
                contentOpacity.t = 0
                contentBlur.t = profile.contentBlurAmount
                rimOpacity.t = 0
                gooBlur.t = blurPeak
                width.t = isExpandingCard ? 54 : min(46, targetW * 0.72)
                height.t = isExpandingCard ? 30 : max(31, targetH + 3)
                y.t = baseY + (isExpandingCard ? 6 : 4)
                nubY.t = baseY - 2
                nubRy.t = profile.useMetaballBridge ? 6 : 0
                bridgeRx.t = 0
                bridgeRy.t = 0
            } else if elapsed < Self.closeSwallowDuration {
                // Phase 2: Metaball kiss and swallow smoothly back into the anchor.
                gooBlur.t = blurPeak
                width.t = 34
                height.t = min(26, targetH)
                y.t = baseY - 16
                bridgeY.t = baseY
                bridgeRx.t = profile.useMetaballBridge ? 13 : 0
                bridgeRy.t = profile.useMetaballBridge ? 9 : 0
                nubY.t = baseY - 4
                nubRy.t = profile.useMetaballBridge ? 7 : 0
            } else {
                // Phase 3: Fully tucked behind anchor with zero residual pixels.
                gooBlur.t = 0
                width.t = 32
                height.t = 18
                y.t = baseY + profile.tuckedOffset
                bridgeRx.t = 0
                bridgeRy.t = 0
                nubY.t = baseY - 14
                nubRy.t = 0
            }

        case .closed:
            isAnimating = false
            return
        }

        y.step(dt: dt, k: k * 1.18, d: d * 0.94)
        width.step(dt: dt, k: k * 1.18, d: d * 0.96)
        height.step(dt: dt, k: k * 1.32, d: d)
        bridgeY.step(dt: dt, k: 340, d: 24)
        bridgeRx.step(dt: dt, k: 420, d: 28)
        bridgeRy.step(dt: dt, k: 420, d: 28)
        nubY.step(dt: dt, k: 360, d: 18)
        nubRy.step(dt: dt, k: 380, d: 24)
        gooBlur.step(dt: dt, k: 300, d: 28)
        contentOpacity.step(dt: dt, k: 250, d: 26)
        contentBlur.step(dt: dt, k: 230, d: 24)
        rimOpacity.step(dt: dt, k: 190, d: 24)

        let settled = y.isSettled && width.isSettled && height.isSettled && gooBlur.isSettled && contentOpacity.isSettled
        let fullyTucked = y.x <= baseY - 12 && gooBlur.x < 0.35 && contentOpacity.x < 0.02
        if mode == .opening && elapsed > 0.35 && settled {
            isAnimating = false
        } else if mode == .closing && ((elapsed > 0.36 && (settled || fullyTucked)) || elapsed > 0.48) {
            mode = .closed
            isAnimating = false
            isVisible = false
            onClosed?()
        }
    }
}

/// Shared silhouette renderer for `LiquidDropPhysics`.
/// Draws the metaball bridge during active detach/swallow and switches to a pure
/// geometric capsule/rounded-rect once settled so edges stay 100% crisp.
struct LiquidDropSilhouette: View {
    @ObservedObject var physics: LiquidDropPhysics
    let canvasSize: CGSize

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let pW = max(20, physics.width.x)
            let pH = max(16, physics.height.x)
            let pY = physics.y.x
            let radius = min(pH / 2, physics.profile.cornerRadius ?? (pH / 2))
            let rect = CGRect(x: cx - pW / 2, y: pY, width: pW, height: pH)
            let blur = max(0, physics.gooBlur.x)

            if physics.profile.clipAnchorAboveTop {
                ctx.clip(to: Path(CGRect(origin: .zero, size: size)))
            }

            if physics.profile.useMetaballBridge && blur >= 0.35 {
                ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
                ctx.addFilter(.blur(radius: blur))
                ctx.drawLayer { layer in
                    let anchorW = physics.profile.anchorWidth
                    let anchorH = physics.profile.anchorHeight
                    let anchorRect = CGRect(
                        x: cx - anchorW / 2,
                        y: physics.profile.anchorY - anchorH,
                        width: anchorW,
                        height: anchorH
                    )
                    layer.fill(
                        Path(roundedRect: anchorRect, cornerRadius: physics.profile.anchorCornerRadius),
                        with: .color(.black)
                    )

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

                    layer.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(.black))
                }
            } else {
                ctx.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(.black))
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }
}
