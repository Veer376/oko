import AppKit
import IslandCore
import IslandUI
import SwiftUI

/// Smooth-fillet tailless dart matching `Design/cursor/study.js` (`Sculpted Dart`),
/// with exact pointer hotspot at `(0, 0)` in a `24×24` unit space.
struct TaillessDartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        path.move(to: p(0.35, 1.85))
        path.addCurve(to: p(1.85, 0.35), control1: p(-0.05, 0.65), control2: p(0.65, -0.05))
        path.addLine(to: p(17.6, 6.85))
        path.addCurve(to: p(17.25, 11.45), control1: p(19.85, 7.8), control2: p(19.6, 10.95))
        path.addLine(to: p(14.35, 12.05))
        path.addCurve(to: p(12.05, 14.35), control1: p(12.65, 12.42), control2: p(12.42, 12.65))
        path.addLine(to: p(11.45, 17.25))
        path.addCurve(to: p(6.85, 17.6), control1: p(10.95, 19.6), control2: p(7.8, 19.85))
        path.closeSubpath()
        return path
    }
}

/// Model driving the live animated overlay inside `ScreenPointerPanel`.
@MainActor
final class ScreenPointerViewModel: ObservableObject {
    @Published var displaySize: CGSize = .zero
    @Published var currentPoint: CGPoint = .zero
    @Published var tiltDegrees: Double = 0
    @Published var gestureOffset: CGFloat = 0
    @Published var visible = false
    @Published var showOrb = false
    @Published var showPill = false
    @Published var label: String = ""
    @Published var quadrant: PointerQuadrant = .bottomRight
    @Published var reducedMotion = false
}

/// Transparent, borderless, non-activating, click-through overlay panel covering one `NSScreen`.
private final class ScreenPointerPanel: NSPanel {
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

/// Constrains a single child to at most `maxWidth` while hugging its intrinsic width
/// (unlike `.frame(maxWidth:)`, which expands greedily inside full-screen overlays).
private struct MaxWidthHuggingLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let cappedWidth = min(proposal.width ?? maxWidth, maxWidth)
        return child.sizeThatFits(ProposedViewSize(width: cappedWidth, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        child.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

private struct ScreenPointerOverlayView: View {
    @ObservedObject var model: ScreenPointerViewModel

    private static let obsidianTop = Color(red: 34.0 / 255.0, green: 34.0 / 255.0, blue: 38.0 / 255.0)
    private static let obsidianBot = Color(red: 9.0 / 255.0, green: 9.0 / 255.0, blue: 11.0 / 255.0)
    private static let alabaster = Color(red: 244.0 / 255.0, green: 243.0 / 255.0, blue: 238.0 / 255.0)
    private static let pillSurface = Color(red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 12.0 / 255.0).opacity(0.92)
    private static let pillBorder = Color(red: 244.0 / 255.0, green: 243.0 / 255.0, blue: 238.0 / 255.0).opacity(0.16)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if model.visible {
                ZStack(alignment: .topLeading) {
                    // Tailless dart anchored strictly at (0, 0) tip
                    TaillessDartShape()
                        .fill(LinearGradient(colors: [Self.obsidianTop, Self.obsidianBot],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(
                            TaillessDartShape()
                                .stroke(Self.alabaster, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        )
                        .frame(width: 22, height: 22)
                        .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 3)
                        .shadow(color: .black.opacity(0.35), radius: 1.5, x: 0, y: 1)
                        .rotationEffect(.degrees(model.tiltDegrees), anchor: .topLeading)
                        .offset(x: model.gestureOffset, y: model.gestureOffset)

                    // Separate circular Oko eye orb + clean text pill beside it
                    companionRow
                        .offset(x: companionOffset.x, y: companionOffset.y)
                }
                .offset(x: model.currentPoint.x, y: model.currentPoint.y)
                .transition(.opacity)
            }
        }
        .frame(width: model.displaySize.width, height: model.displaySize.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private var companionOffset: CGPoint {
        let companionH: CGFloat = 28
        let estPillW: CGFloat = model.label.isEmpty ? 0 : min(230, max(36, CGFloat(model.label.count) * 7.2 + 22))
        let totalW: CGFloat = 28 + (estPillW > 0 ? 6 + estPillW : 0)
        let x: CGFloat = model.quadrant.flipsHorizontally ? -(totalW + 8) : 16
        let y: CGFloat = model.quadrant.flipsVertically ? -(companionH + 8) : 17
        return CGPoint(x: x, y: y)
    }

    @ViewBuilder
    private var companionRow: some View {
        let orb = ZStack {
            Circle()
                .fill(Self.pillSurface)
                .overlay(Circle().stroke(Self.pillBorder, lineWidth: 1))
                .shadow(color: .black.opacity(0.42), radius: 10, x: 0, y: 4)
            SignatureEyes(state: .idle, color: Self.alabaster, active: model.showOrb)
                .frame(width: 19, height: 13)
        }
        .frame(width: 28, height: 28)
        .opacity(model.showOrb ? 1 : 0)
        .scaleEffect(model.showOrb ? 1 : 0.84)

        let pill = Group {
            if !model.label.isEmpty {
                MaxWidthHuggingLayout(maxWidth: 230) {
                    Text(model.label)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Self.alabaster)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(
                            Capsule()
                                .fill(Self.pillSurface)
                                .overlay(Capsule().stroke(Self.pillBorder, lineWidth: 1))
                                .shadow(color: .black.opacity(0.42), radius: 10, x: 0, y: 4)
                        )
                }
                .opacity(model.showPill ? 1 : 0)
                .scaleEffect(model.showPill ? 1 : 0.94, anchor: model.quadrant.flipsHorizontally ? .trailing : .leading)
            }
        }

        HStack(spacing: 6) {
            if model.quadrant.flipsHorizontally {
                pill
                orb
            } else {
                orb
                pill
            }
        }
    }
}

/// Presenting protocol so `PointOnScreenHandler` can be unit-tested without creating real AppKit windows.
@MainActor
protocol ScreenPointerPresenting: AnyObject {
    func show(point: DisplayCoordinateMapper.MappedPoint,
              label: String?,
              signature: DisplaySignature)
    func dismiss(reason: ScreenPointerStaleWatch.Reason)
}

/// Owns the click-through `ScreenPointerPanel`, arc flight + diagonal pointing gesture loop,
/// and stale-screen dismissal watcher.
@MainActor
final class ScreenPointerOverlayController: ScreenPointerPresenting {
    private var panel: ScreenPointerPanel?
    private var activeDisplayID: UInt32?
    private let viewModel = ScreenPointerViewModel()
    private let staleWatch = ScreenPointerStaleWatch()
    private var animationTask: Task<Void, Never>?

    func show(point: DisplayCoordinateMapper.MappedPoint,
              label: String?,
              signature: DisplaySignature) {
        animationTask?.cancel()
        staleWatch.stop()

        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.reducedMotion = reduced

        let cleanLabel = String((label ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        let displaySize = signature.displayBoundsCG.size
        let estPillW: CGFloat = cleanLabel.isEmpty ? 0 : min(230, max(36, CGFloat(cleanLabel.count) * 7.2 + 22))
        let companionW: CGFloat = 28 + (estPillW > 0 ? 6 + estPillW : 0)

        let hadVisible = viewModel.visible && activeDisplayID == signature.displayID
        let startPoint = hadVisible
            ? viewModel.currentPoint
            : CGPoint(x: max(16, point.localPoint.x - 56), y: max(16, point.localPoint.y - 42))

        ensurePanel(displayID: signature.displayID, frameAppKit: signature.displayFrameAppKit, displaySize: displaySize)

        viewModel.label = cleanLabel
        viewModel.quadrant = DisplayCoordinateMapper.quadrant(for: point.localPoint, in: displaySize, companionWidth: companionW)
        viewModel.showOrb = false
        viewModel.showPill = false
        viewModel.gestureOffset = 0
        viewModel.tiltDegrees = 0
        viewModel.visible = true

        staleWatch.start(timeout: ScreenPointerStaleWatch.defaultTimeout) { [weak self] reason in
            self?.dismiss(reason: reason)
        }

        if reduced {
            viewModel.currentPoint = point.localPoint
            viewModel.showOrb = true
            viewModel.showPill = !cleanLabel.isEmpty
            return
        }

        let target = point.localPoint
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runFlightAndPointingGesture(from: startPoint, to: target, hasLabel: !cleanLabel.isEmpty)
        }
    }

    func dismiss(reason: ScreenPointerStaleWatch.Reason) {
        animationTask?.cancel()
        animationTask = nil
        staleWatch.stop()
        guard viewModel.visible else {
            panel?.orderOut(nil)
            return
        }
        withAnimation(.easeOut(duration: 0.18)) {
            viewModel.showPill = false
            viewModel.showOrb = false
            viewModel.visible = false
        }
        let panelToHide = panel
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            if !self.viewModel.visible {
                panelToHide?.orderOut(nil)
            }
        }
    }

    private func ensurePanel(displayID: UInt32, frameAppKit: CGRect, displaySize: CGSize) {
        viewModel.displaySize = displaySize
        if let existing = panel, activeDisplayID == displayID {
            if existing.frame != frameAppKit { existing.setFrame(frameAppKit, display: false) }
            existing.orderFrontRegardless()
            return
        }
        panel?.orderOut(nil)
        let newPanel = ScreenPointerPanel(frame: frameAppKit)
        newPanel.contentView = NSHostingView(rootView: ScreenPointerOverlayView(model: viewModel))
        newPanel.orderFrontRegardless()
        panel = newPanel
        activeDisplayID = displayID
    }

    private func runFlightAndPointingGesture(from start: CGPoint, to target: CGPoint, hasLabel: Bool) async {
        let dx = target.x - start.x
        let dy = target.y - start.y
        let dist = hypot(dx, dy)
        let arcOffset = min(44.0, dist * 0.13) * (dx >= 0 ? -1.0 : 1.0)
        let nx = dist > 1 ? -dy / dist : 0
        let ny = dist > 1 ? dx / dist : 0
        let ctrl = CGPoint(x: (start.x + target.x) * 0.5 + nx * arcOffset,
                           y: (start.y + target.y) * 0.5 + ny * arcOffset)
        let flightSec = max(0.195, min(0.400, 0.165 + Double(dist) * 0.00038))

        // 1. Quadratic-Bézier arc flight with velocity-coupled banking
        let flightStart = ContinuousClock.now
        while !Task.isCancelled {
            let elapsed = Self.seconds(since: flightStart)
            let raw = min(1.0, elapsed / flightSec)
            let p = 1.0 - pow(1.0 - raw, 5.0)
            let inv = 1.0 - p
            let cx = inv * inv * start.x + 2 * inv * p * ctrl.x + p * p * target.x
            let cy = inv * inv * start.y + 2 * inv * p * ctrl.y + p * p * target.y
            let envelope = sin(raw * .pi)
            let tilt = max(-6.0, min(6.0, Double(dx / 130.0) * 4.2)) * envelope

            viewModel.currentPoint = CGPoint(x: cx, y: cy)
            viewModel.tiltDegrees = tilt
            if raw >= 1.0 { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard !Task.isCancelled else { return }

        viewModel.currentPoint = target
        viewModel.tiltDegrees = 0

        // Reveal separate circular eye orb, then pill slides out to its right
        withAnimation(.spring(response: 0.20, dampingFraction: 0.78)) {
            viewModel.showOrb = true
        }
        if hasLabel {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled, self.viewModel.visible else { return }
                withAnimation(.spring(response: 0.22, dampingFraction: 0.80)) {
                    self.viewModel.showPill = true
                }
            }
        }

        // 2. Instant double back-and-forth diagonal pointing gesture (340ms, zero click squish)
        let gestureStart = ContinuousClock.now
        let gestureSec = 0.340
        while !Task.isCancelled {
            let elapsed = Self.seconds(since: gestureStart)
            let u = min(1.0, elapsed / gestureSec)
            let offset: Double
            if u < 0.52 {
                offset = sin((u / 0.52) * .pi) * 6.2
            } else {
                offset = sin(((u - 0.52) / 0.48) * .pi) * 3.8
            }
            viewModel.gestureOffset = CGFloat(offset)
            if u >= 1.0 { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard !Task.isCancelled else { return }
        viewModel.gestureOffset = 0

        // 3. Gentle continuous diagonal back-and-forth pointing pulse while resting
        let idleStart = ContinuousClock.now
        let cycleSec = 1.28
        while !Task.isCancelled, viewModel.visible {
            let elapsed = Self.seconds(since: idleStart)
            let phase = (elapsed.truncatingRemainder(dividingBy: cycleSec)) / cycleSec
            let offset: Double
            if phase < 0.52 {
                offset = sin((phase / 0.52) * .pi) * 3.8
            } else {
                offset = sin(((phase - 0.52) / 0.48) * .pi) * 2.2
            }
            viewModel.gestureOffset = CGFloat(offset)
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: .now).components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }
}
