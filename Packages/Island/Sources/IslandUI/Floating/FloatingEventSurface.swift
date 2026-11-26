import AppKit
import SwiftUI
import IslandCore

/// Non-notch floating surface powered by the same `LiquidDropPhysics` engine as
/// the notched answer drop:
/// - Agent pill drops from the top edge with metaball pinch-off
/// - Burst events expand strictly horizontally at the same 36 pt height as normal activity
/// - Quick-answer pill detaches strictly from the bottom of the agent pill
/// - Closing chains sequentially: quick-answer pill swallows into agent pill first,
///   then the agent pill swallows up into the top edge
/// - Expanded conversation card drops from the top edge as a liquid droplet and settles into
///   the same `IslandWindowGlass` (.darkAqua, 22 pt radius) used by the physical notch
@MainActor
final class FloatingEventSurface {
    private let panel: RequestFloatingPanel
    private let host: NSHostingView<FloatingEventView>
    private let bridge = FloatingSurfaceBridge()
    private var retired = false
    private var currentScreen: NSScreen?

    init(controller: IslandController) {
        panel = RequestFloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NSHostingView(rootView: FloatingEventView(controller: controller, bridge: bridge))
        panel.contentView = host
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.acceptsMouseMovedEvents = true
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false

        bridge.onVisibilityChanged = { [weak self] visible in
            guard let self, !self.retired else { return }
            if !visible { self.panel.orderOut(nil) }
        }
    }

    func display(_ presentation: IslandPresentation, on screen: NSScreen) {
        guard !retired else { return }
        currentScreen = screen
        if presentation == .hidden {
            if !bridge.hasActiveVisual { panel.orderOut(nil) }
            return
        }
        let maxWidth = min(screen.visibleFrame.width - 24, max(IslandLayout.width + 48, 496))
        let maxHeight = min(screen.visibleFrame.height - 24, max(560, screen.visibleFrame.height * IslandLayout.backingHeightFraction))
        let frame = CGRect(
            x: screen.visibleFrame.midX - maxWidth / 2,
            y: screen.visibleFrame.maxY - maxHeight,
            width: maxWidth,
            height: maxHeight
        )
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.orderFrontRegardless()
    }

    func setRequestKeyboardFocus(_ allowed: Bool) {
        guard !retired else { return }
        panel.allowsRequestKeyboardFocus = allowed
        if allowed { panel.makeKey() } else if panel.isKeyWindow { panel.resignKey() }
    }

    func hide() {
        if !bridge.hasActiveVisual { panel.orderOut(nil) }
    }

    func dismiss() {
        retired = true
        bridge.onVisibilityChanged = nil
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    var visibleFrame: CGRect? {
        guard panel.isVisible else { return nil }
        guard let rect = bridge.activeContentRect, rect.width > 1, rect.height > 1 else {
            return panel.frame
        }
        let panelFrame = panel.frame
        return CGRect(
            x: panelFrame.minX + rect.minX,
            y: panelFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    var hoverFrame: CGRect? {
        guard panel.isVisible else { return nil }
        guard let rect = bridge.hoverContentRect, rect.width > 1, rect.height > 1 else {
            return nil
        }
        let panelFrame = panel.frame
        return CGRect(
            x: panelFrame.minX + rect.minX,
            y: panelFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}

@MainActor
private final class FloatingSurfaceBridge: ObservableObject {
    var hasActiveVisual = false
    var activeContentRect: CGRect?
    var hoverContentRect: CGRect?
    var onVisibilityChanged: ((Bool) -> Void)?
}

private final class RequestFloatingPanel: NSPanel {
    var allowsRequestKeyboardFocus = false
    override var canBecomeKey: Bool { allowsRequestKeyboardFocus }
    override var canBecomeMain: Bool { false }
}

struct FloatingEventView: View {
    @ObservedObject var controller: IslandController
    @ObservedObject private var bridge: FloatingSurfaceBridge
    @StateObject private var pillPhysics = LiquidDropPhysics()
    @StateObject private var panelPhysics = LiquidDropPhysics()
    @State private var measuredCardSize = CGSize(width: IslandLayout.width, height: 220)
    @State private var answerPillVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    fileprivate init(controller: IslandController, bridge: FloatingSurfaceBridge) {
        self.controller = controller
        self.bridge = bridge
    }

    private var isDetails: Bool { controller.state.presentation == .details }
    private var hasCompactPill: Bool {
        guard controller.state.presentation == .compact || controller.state.presentation == .attention else { return false }
        return controller.state.headerCue != nil || controller.state.liveActivity != nil || IslandAnswerDrop.line(in: controller.state) != nil
    }
    /// Keep the floating agent pill anchored until the quick-answer pill finishes swallowing into it,
    /// so closing always chains cleanly: quick answer -> agent pill -> top edge.
    private var shouldKeepAgentPillOpen: Bool {
        !isDetails && (hasCompactPill || answerPillVisible)
    }

    private var compactPillSize: CGSize {
        if let cue = controller.state.headerCue {
            // Burst events expand strictly horizontally at the exact same 36 pt height as normal activity.
            let trailingWidth = CompactWingMotion.shoulderWidth(for: cue)
            let width = min(340, max(140, CompactWingMotion.markWidth + 14 + trailingWidth + 28))
            return CGSize(width: width, height: 36)
        }
        if let activity = controller.state.liveActivity {
            let setup = activity.kind == .voiceSetup
            return CGSize(width: setup ? 116 : 96, height: setup ? 36 + IslandLiveActivityProgress.compactExtension : 36)
        }
        return CGSize(width: 96, height: 36)
    }

    private var pillProfile: LiquidDropProfile {
        LiquidDropProfile(
            anchorY: 0,
            airGap: 10,
            cornerRadius: 18,
            useMetaballBridge: true,
            anchorWidth: 96,
            anchorHeight: 28,
            anchorCornerRadius: 12,
            tuckedOffset: -24,
            contentBlurAmount: 5,
            clipAnchorAboveTop: true
        )
    }

    private var panelProfile: LiquidDropProfile {
        LiquidDropProfile(
            anchorY: 0,
            airGap: 10,
            cornerRadius: IslandLayout.outerCornerRadius,
            useMetaballBridge: true,
            anchorWidth: 120,
            anchorHeight: 28,
            anchorCornerRadius: 12,
            tuckedOffset: -30,
            contentBlurAmount: 5,
            dropletSize: CGSize(width: 96, height: 28),
            clipAnchorAboveTop: true
        )
    }

    var body: some View {
        GeometryReader { geo in
            let canvasSize = geo.size
            let animating = pillPhysics.isAnimating || panelPhysics.isAnimating

            TimelineView(.animation(paused: !animating)) { timeline in
                ZStack(alignment: .top) {
                    // 1. Floating agent pill (drops from top edge via shared LiquidDropPhysics)
                    if pillPhysics.isVisible {
                        floatingAgentPill(canvasSize: canvasSize)
                    }

                    // 2. Detached quick-answer pill (drops strictly from the bottom of the agent pill, never the top edge)
                    if !isDetails {
                        let pillHeight = pillPhysics.isVisible ? max(16, pillPhysics.height.x) : compactPillSize.height
                        let pillWidth = pillPhysics.isVisible ? max(20, pillPhysics.width.x) : compactPillSize.width
                        let pillBottom = pillPhysics.isVisible ? (pillPhysics.y.x + pillHeight) : (10 + pillHeight)
                        IslandAnswerDropView(
                            controller: controller,
                            notchSize: CGSize(width: pillWidth, height: pillBottom),
                            anchorWidth: pillWidth,
                            anchorHeight: pillHeight,
                            anchorCornerRadius: 18,
                            onVisibilityChanged: { visible in
                                if answerPillVisible != visible {
                                    answerPillVisible = visible
                                }
                            }
                        )
                    }

                    // 3. Expanded conversation card on Control+Space (drops via LiquidDropPhysics, settles into Notch glass)
                    if panelPhysics.isVisible || isDetails {
                        floatingDetailPanel(canvasSize: canvasSize)
                    }
                }
                .frame(width: canvasSize.width, height: canvasSize.height, alignment: .top)
                .onChange(of: timeline.date) { _, date in
                    if pillPhysics.isAnimating { pillPhysics.tick(at: date) }
                    if panelPhysics.isAnimating { panelPhysics.tick(at: date) }
                    updateBridge(canvasWidth: canvasSize.width)
                }
            }
            .onAppear {
                pillPhysics.onClosed = { updateBridge(canvasWidth: canvasSize.width) }
                panelPhysics.onClosed = { updateBridge(canvasWidth: canvasSize.width) }
                syncAll(canvasWidth: canvasSize.width)
            }
            .onChange(of: controller.state.presentation) { _, _ in syncAll(canvasWidth: canvasSize.width) }
            .onChange(of: controller.state.headerCue?.id) { _, _ in syncAll(canvasWidth: canvasSize.width) }
            .onChange(of: controller.state.liveActivity?.id) { _, _ in syncAll(canvasWidth: canvasSize.width) }
            .onChange(of: controller.state.compactAnswerLine) { _, _ in syncAll(canvasWidth: canvasSize.width) }
            .onChange(of: answerPillVisible) { _, _ in syncAll(canvasWidth: canvasSize.width) }
            .onChange(of: measuredCardSize) { _, _ in syncAll(canvasWidth: canvasSize.width) }
        }
    }

    private func floatingAgentPill(canvasSize: CGSize) -> some View {
        let pW = max(20, pillPhysics.width.x)
        let pH = max(16, pillPhysics.height.x)
        let opacity = max(0, min(1, Double(pillPhysics.contentOpacity.x)))
        let blur = max(0, pillPhysics.contentBlur.x)

        return ZStack(alignment: .top) {
            LiquidDropSilhouette(physics: pillPhysics, canvasSize: canvasSize)
                .allowsHitTesting(false)

            compactPillContent
                .frame(width: pW, height: pH)
                .foregroundStyle(IslandNotchStyle.text)
                .environment(\.colorScheme, .dark)
                .buttonStyle(.plain)
                .overlay { IslandSetupShellOverlay(controller: controller) }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .opacity(opacity)
                .blur(radius: blur)
                .offset(y: pillPhysics.y.x)
        }
    }

    @ViewBuilder
    private var compactPillContent: some View {
        if let cue = controller.state.headerCue {
            Button { controller.openCompactSurface() } label: {
                HStack(spacing: 14) {
                    IslandBrandMark(controller.state.snapshot, cue: cue).accessibilityHidden(true)
                    IslandCueTrailing(cue: cue)
                }
                .padding(.horizontal, 14)
                .frame(width: compactPillSize.width, height: 36)
                .contentShape(Rectangle())
            }.accessibilityLabel(cue.title).accessibilityValue(cue.detail).accessibilityHint("Open conversation")
        } else if let activity = controller.state.liveActivity {
            let setup = activity.kind == .voiceSetup
            Button { controller.openCompactSurface() } label: {
                HStack(spacing: 16) {
                    IslandBrandMark(controller.state.snapshot, activity: activity)
                    if setup { Spacer(minLength: 0) }
                    IslandLiveActivityView(activity: activity, snapshot: controller.state.snapshot,
                                           gradientEnabled: controller.gradientAudioBars)
                }.padding(.horizontal, setup ? 18 : 0).frame(width: setup ? 116 : 96, height: 36)
                    .padding(.bottom, setup ? IslandLiveActivityProgress.compactExtension : 0)
                    .contentShape(Rectangle())
            }.help(activity.title).accessibilityLabel(activity.title)
        } else {
            Button { controller.openCompactSurface() } label: {
                IslandBrandMark(controller.state.snapshot).frame(width: 96, height: 36).contentShape(Rectangle())
            }.accessibilityLabel("Open conversation")
        }
    }

    private func floatingDetailPanel(canvasSize: CGSize) -> some View {
        let pW = max(24, panelPhysics.width.x)
        let pH = max(18, panelPhysics.height.x)
        let opacity = max(0, min(1, Double(panelPhysics.contentOpacity.x)))
        let blur = max(0, panelPhysics.contentBlur.x)
        let radius = min(IslandLayout.outerCornerRadius, pH / 2)
        // Use the solid metaball silhouette during active pinch-off/swallow, and hand off
        // cleanly to Notch's exact translucent `IslandWindowGlass` once detached so composer
        // and hover colors match the physical notch pixel-for-pixel.
        let useGlass = panelPhysics.gooBlur.x < 0.35

        return ZStack(alignment: .top) {
            if !useGlass {
                LiquidDropSilhouette(physics: panelPhysics, canvasSize: canvasSize)
                    .allowsHitTesting(false)
            }

            ZStack(alignment: .top) {
                if useGlass {
                    IslandWindowGlass(
                        tint: .black,
                        depth: IslandDesignTokens.notchGlassDepth,
                        opaqueTop: 36,
                        appearance: .darkAqua,
                        revealed: isDetails,
                        settleSeconds: 0.25
                    )
                }

                IslandDetailCard(controller: controller)
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { updateMeasuredCard(proxy.size) }
                                .onChange(of: proxy.size) { _, next in updateMeasuredCard(next) }
                        }
                    }
                    .opacity(opacity)
                    .blur(radius: blur)
            }
            .frame(width: pW, height: pH, alignment: .top)
            .clipped()
            .foregroundStyle(IslandNotchStyle.text)
            .environment(\.colorScheme, .dark)
            .buttonStyle(.plain)
            .overlay { IslandSetupShellOverlay(controller: controller) }
            .overlay {
                if useGlass {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    IslandNotchStyle.text.opacity(0.14),
                                    IslandNotchStyle.text.opacity(0.06)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .offset(y: panelPhysics.y.x)
        }
    }

    private func updateMeasuredCard(_ size: CGSize) {
        let next = CGSize(width: max(IslandLayout.width, ceil(size.width)), height: max(120, ceil(size.height)))
        if abs(measuredCardSize.width - next.width) > 1 || abs(measuredCardSize.height - next.height) > 1 {
            measuredCardSize = next
        }
    }

    private func syncAll(canvasWidth: CGFloat) {
        pillPhysics.sync(isOpen: shouldKeepAgentPillOpen, targetSize: compactPillSize, profile: pillProfile, reduceMotion: reduceMotion)
        panelPhysics.sync(isOpen: isDetails, targetSize: measuredCardSize, profile: panelProfile, reduceMotion: reduceMotion)
        updateBridge(canvasWidth: canvasWidth)
    }

    private func updateBridge(canvasWidth: CGFloat) {
        let active = pillPhysics.isVisible || panelPhysics.isVisible || answerPillVisible || IslandAnswerDrop.line(in: controller.state) != nil
        bridge.hasActiveVisual = active
        if panelPhysics.isVisible {
            let w = max(24, panelPhysics.width.x)
            let h = max(18, panelPhysics.height.x)
            let rect = CGRect(x: (canvasWidth - w) / 2, y: panelPhysics.y.x, width: w, height: h)
            bridge.activeContentRect = rect
            bridge.hoverContentRect = rect
        } else if pillPhysics.isVisible {
            let w = max(20, pillPhysics.width.x)
            let pillH = max(16, pillPhysics.height.x)
            let h = pillH + (IslandAnswerDrop.line(in: controller.state) != nil ? IslandAnswerDrop.airGap + IslandAnswerDrop.pillHeight : 0)
            bridge.activeContentRect = CGRect(x: (canvasWidth - w) / 2, y: pillPhysics.y.x, width: w, height: h)
            bridge.hoverContentRect = CGRect(x: (canvasWidth - w) / 2, y: pillPhysics.y.x, width: w, height: pillH)
        } else {
            bridge.activeContentRect = nil
            bridge.hoverContentRect = nil
        }
        bridge.onVisibilityChanged?(active)
    }
}
