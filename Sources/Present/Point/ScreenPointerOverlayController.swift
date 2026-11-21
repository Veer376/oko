import AppKit
import IslandCore
import IslandUI
import SwiftUI

/// Model driving the live animated overlay inside `ScreenPointerPanel`.
@MainActor
final class ScreenPointerViewModel: ObservableObject {
    @Published var displaySize: CGSize = .zero
    @Published var currentPoint: CGPoint = .zero
    @Published var tiltDegrees: Double = 0
    @Published var gestureOffset: CGFloat = 0
    @Published var visible = false
    @Published var phase = 1.0
    @Published var showPill = false
    @Published var label: String = ""
    @Published var reducedMotion = false
    @Published var showTapRipple = false
    @Published var clickPressScale: CGFloat = 1.0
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

/// Measure the actual label, then flip it independently on each axis and clamp it to the display.
private struct PointerLabelLayout: Layout {
    let point: CGPoint

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let label = subviews.first else { return }
        let size = label.sizeThatFits(ProposedViewSize(width: min(230, bounds.width - 10), height: 28))
        let x = point.x + 26 + size.width <= bounds.width - 5 ? point.x + 26 : point.x - size.width - (point.x > bounds.width - 33 ? 26 : 8)
        let y = point.y + 28 + size.height <= bounds.height - 5 ? point.y + 28 : point.y - size.height - (point.y > bounds.height - 33 ? 28 : 8)
        label.place(at: CGPoint(x: bounds.minX + max(5, min(x, bounds.width - size.width - 5)),
                                y: bounds.minY + max(5, min(y, bounds.height - size.height - 5))),
                    anchor: .topLeading, proposal: ProposedViewSize(size))
    }
}

private struct ScreenPointerOverlayView: View {
    @ObservedObject var model: ScreenPointerViewModel
    @AppStorage(PointerFinish.key) private var finish = PointerFinish.initial
    @AppStorage(PointerPalette.key) private var palette = PointerPalette.initial

    var body: some View {
        let point = model.currentPoint
        ZStack(alignment: .topLeading) {
            Color.clear
            if model.visible {
                if model.showTapRipple {
                    Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                        .offset(x: point.x - 12, y: point.y - 12)
                        .transition(.scale(scale: 0.35).combined(with: .opacity))
                }
                ScreenPointerArrow(finish: finish, palette: palette, phase: model.phase)
                    .scaleEffect(model.clickPressScale, anchor: .topLeading)
                    .rotationEffect(.degrees(model.tiltDegrees), anchor: .topLeading)
                    .offset(x: model.gestureOffset * 0.61, y: model.gestureOffset * 0.79)
                    .scaleEffect(x: point.x > model.displaySize.width - 33 ? -1 : 1,
                                 y: point.y > model.displaySize.height - 33 ? -1 : 1, anchor: .topLeading)
                    .offset(x: point.x, y: point.y)
                    .transition(.opacity)
                if model.showPill && !model.label.isEmpty {
                    PointerLabelLayout(point: point) {
                        Text(model.label)
                            .font(SignatureTypography.font(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background { Capsule().fill(.black.opacity(0.76)).background(.ultraThinMaterial, in: Capsule()) }
                            .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 1) }
                            .environment(\.colorScheme, .dark)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    }
                }
            }
        }
        .frame(width: model.displaySize.width, height: model.displaySize.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

enum ScreenPointerActionMode: Equatable, Sendable {
    case clickTap
}

/// Presenting protocol so `PointOnScreenHandler` and quick-action handlers
/// can be unit-tested without creating real AppKit windows.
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

/// Owns the click-through `ScreenPointerPanel`, arc flight, selected pointing gesture,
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

        let hadVisible = viewModel.visible && activeDisplayID == signature.displayID
        let startPoint = hadVisible
            ? viewModel.currentPoint
            : CGPoint(x: max(16, point.localPoint.x - 56), y: max(16, point.localPoint.y - 42))

        ensurePanel(displayID: signature.displayID, frameAppKit: signature.displayFrameAppKit, displaySize: displaySize)

        viewModel.label = cleanLabel
        viewModel.showPill = false
        viewModel.showTapRipple = false
        viewModel.clickPressScale = 1.0
        viewModel.phase = 1
        viewModel.gestureOffset = 0
        viewModel.tiltDegrees = 0
        viewModel.visible = true

        staleWatch.start(timeout: ScreenPointerStaleWatch.defaultTimeout) { [weak self] reason in
            self?.dismiss(reason: reason)
        }

        if reduced {
            viewModel.currentPoint = point.localPoint
            viewModel.showPill = !cleanLabel.isEmpty
            return
        }

        let target = point.localPoint
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runFlightAndPointingGesture(from: startPoint, to: target, hasLabel: !cleanLabel.isEmpty)
        }
    }

    /// Places Oko's overlay cursor directly at `point` (no glide-in), plays a quick
    /// smooth double-nudge pointing cue, and performs a smooth click press before
    /// returning `true` for `CGEvent` injection. Returns `false` and dismisses
    /// immediately if the user moves the physical mouse (>10pt) or presses a key.
    func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                             label: String?,
                             signature: DisplaySignature,
                             mode: ScreenPointerActionMode) async -> Bool {
        animationTask?.cancel()
        animationTask = nil
        staleWatch.stop()

        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.reducedMotion = reduced

        let cleanLabel = String((label ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        let displaySize = signature.displayBoundsCG.size

        ensurePanel(displayID: signature.displayID, frameAppKit: signature.displayFrameAppKit, displaySize: displaySize)

        viewModel.currentPoint = point.localPoint
        viewModel.label = cleanLabel
        viewModel.showPill = !cleanLabel.isEmpty
        viewModel.showTapRipple = false
        viewModel.clickPressScale = 1.0
        viewModel.phase = 0
        viewModel.gestureOffset = 0
        viewModel.tiltDegrees = 0
        withAnimation(.easeOut(duration: 0.08)) {
            viewModel.visible = true
        }

        if reduced {
            viewModel.phase = 1
            schedulePostActionDismiss()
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

        // 1. Quick, smooth double-nudge right at the target (no glide-in).
        let nudgeDuration = 0.28
        let nudgeStart = ContinuousClock.now
        while !Task.isCancelled {
            let currentMouse = NSEvent.mouseLocation
            if userInterrupted || hypot(currentMouse.x - startMouse.x, currentMouse.y - startMouse.y) > 10.0 {
                dismiss(reason: .superseded)
                return false
            }
            let phase = min(1.0, Self.seconds(since: nudgeStart) / nudgeDuration)
            let pose = PointerGesture.double.pose(at: phase)
            viewModel.phase = phase
            viewModel.gestureOffset = pose.travel
            viewModel.tiltDegrees = pose.tilt
            if phase >= 1.0 { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard !Task.isCancelled, !userInterrupted else {
            dismiss(reason: .superseded)
            return false
        }

        viewModel.gestureOffset = 0
        viewModel.tiltDegrees = 0
        viewModel.phase = 1.0

        // 2. Smooth click press + tap ripple right on the target beat.
        if mode == .clickTap {
            withAnimation(.easeInOut(duration: 0.07)) {
                viewModel.clickPressScale = 0.86
                viewModel.showTapRipple = true
            }
            try? await Task.sleep(for: .milliseconds(75))
            guard !Task.isCancelled, !userInterrupted else {
                dismiss(reason: .superseded)
                return false
            }
            withAnimation(.spring(response: 0.16, dampingFraction: 0.72)) {
                viewModel.clickPressScale = 1.0
            }
        }
        guard !Task.isCancelled, !userInterrupted else {
            dismiss(reason: .superseded)
            return false
        }
        schedulePostActionDismiss()
        return true
    }

    private func schedulePostActionDismiss() {
        animationTask?.cancel()
        animationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled else { return }
            self.dismiss(reason: .timeout)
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
            viewModel.showTapRipple = false
            viewModel.clickPressScale = 1.0
            viewModel.showPill = false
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

        viewModel.showPill = hasLabel
        let gesture = UserDefaults.standard.string(forKey: PointerGesture.key)
            .flatMap(PointerGesture.init(rawValue:)) ?? .initial
        let gestureStart = ContinuousClock.now
        while !Task.isCancelled {
            let phase = min(1, Self.seconds(since: gestureStart) / gesture.duration)
            let pose = gesture.pose(at: phase)
            viewModel.phase = phase
            viewModel.gestureOffset = pose.travel
            viewModel.tiltDegrees = pose.tilt
            if phase >= 1 { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: .now).components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }
}
