// Adapted from DynamicNotchKit cd0b3e5 (MIT). See ORIGIN.md and LICENSE.
import SwiftUI

/// Screen observation belongs to the host. No detached animation tasks may
/// reopen a retired window. Animation uses the original fixed native coordinate
/// space; measured shape bounds own input without feeding layout back to AppKit.
@MainActor
public final class DynamicNotch<Expanded: View, CompactLeading: View, CompactTrailing: View>: ObservableObject, DynamicNotchControllable {
    public private(set) var windowController: NSWindowController?
    public let style: DynamicNotchStyle
    public let hoverBehavior: DynamicNotchHoverBehavior
    @Published public internal(set) var namespace: Namespace.ID?
    public var transitionConfiguration = DynamicNotchTransitionConfiguration()
    /// Set before presentation. The native backing remains fixed during morphs.
    public var backingHeightFraction: CGFloat = 0.5
    /// Set before presentation. Nil keeps the notch solid black. A value makes
    /// the expanded notch smoked glass below the camera band: one behind-window
    /// blur under a black tint that eases to this opacity at the bottom edge.
    /// Compact and hidden states, and Reduce Transparency, are always solid.
    public var glassDepth: CGFloat?
    /// Outer safe-area padding applied around `expandedContent` inside the notch shell.
    /// Hosts that own their own concentric card insets can set this to `0`.
    public var expandedContentInset: CGFloat = 7.5
    /// Optional host controls in the existing camera band. The center remains excluded.
    public var expandedHeader: ((CGSize) -> AnyView)?
    /// Host ornament and controls inside the shell's mask, with its side inset.
    public var surfaceOverlay: ((_ sideInset: CGFloat) -> AnyView)?
    /// Detached compact overlay rendered outside the notch mask in the same
    /// backing window, participating in measured hit-testing bounds.
    public var detachedOverlay: ((_ notchSize: CGSize) -> AnyView)?
    /// Non-hit-testing ambient backdrop rendered behind the notch shell outside
    /// its mask and outside measured hit-testing bounds.
    public var backdropOverlay: ((_ notchSize: CGSize) -> AnyView)?
    let expandedContent: Expanded
    let compactLeadingContent: CompactLeading
    let compactTrailingContent: CompactTrailing
    @Published var disableCompactLeading = false
    @Published var disableCompactTrailing = false
    /// A host can rest at the physical notch without rendering empty shoulders.
    /// Unlike disabling both compact sections, this preserves the measured
    /// physical-notch hover target and the native window for the next cue.
    @Published public var compactContentVisible = true
    /// An optional symmetric content width for hosts that already own compact
    /// layout. Nil measures the intrinsic content of each shoulder. Keeping
    /// supplied widths explicit avoids a measured-layout animation feedback loop.
    @Published public var compactContentWidth: CGFloat?
    /// Extend the compact shell below the camera band without moving its contents.
    @Published public var compactBottomInset: CGFloat = 0
    @Published private(set) var state: DynamicNotchState = .hidden
    @Published public private(set) var notchSize: CGSize = .zero
    @Published private(set) var menubarHeight: CGFloat = 0
    @Published public private(set) var isHovering = false
    private var selectedScreen: NSScreen?
    private var selectedGeometry: DisplayGeometry?
    private var generation: UInt64 = 0
    private var visibleRect: CGRect = .zero
    private var hoverRect: CGRect = .zero
    public var visibleFrame: CGRect? {
        guard state != .hidden, !visibleRect.isEmpty, let panel = windowController?.window else { return nil }
        return CGRect(x: panel.frame.minX + visibleRect.minX,
                      y: panel.frame.maxY - visibleRect.maxY,
                      width: visibleRect.width, height: visibleRect.height)
    }
    /// Hover-trigger region excluding detached compact overlays (such as the click-only answer pill).
    public var hoverFrame: CGRect? {
        guard state != .hidden, let panel = windowController?.window else { return nil }
        let rect = hoverRect.isEmpty ? visibleRect : hoverRect
        guard !rect.isEmpty else { return nil }
        return CGRect(x: panel.frame.minX + rect.minX,
                      y: panel.frame.maxY - rect.maxY,
                      width: rect.width, height: rect.height)
    }

    /// The host's existing pointer monitors drive pass-through and hover.
    /// Driving hover directly from the measured frame avoids missed `.onHover`
    /// enters when `ignoresMouseEvents` flips from true to false in the background.
    public func updatePointerLocation(_ point: CGPoint) {
        refreshInput(at: point)
        updateHoverState(hoverFrame?.contains(point) == true)
    }
    private func refreshInput(at point: CGPoint) {
        guard let window = windowController?.window else { return }
        let shouldIgnore = visibleFrame?.contains(point) != true
        guard window.ignoresMouseEvents != shouldIgnore else { return }
        window.ignoresMouseEvents = shouldIgnore
        if !shouldIgnore, let contentView = window.contentView {
            window.invalidateCursorRects(for: contentView)
        }
    }

    public init(hoverBehavior: DynamicNotchHoverBehavior = [], style: DynamicNotchStyle = .auto,
                @ViewBuilder expanded: () -> Expanded,
                @ViewBuilder compactLeading: () -> CompactLeading = { EmptyView() },
                @ViewBuilder compactTrailing: () -> CompactTrailing = { EmptyView() }) {
        self.hoverBehavior = hoverBehavior; self.style = style
        expandedContent = expanded(); compactLeadingContent = compactLeading(); compactTrailingContent = compactTrailing()
    }
    public convenience init(hoverBehavior: DynamicNotchHoverBehavior = [], style: DynamicNotchStyle = .auto,
                            @ViewBuilder expanded: () -> Expanded) where CompactLeading == EmptyView, CompactTrailing == EmptyView {
        self.init(hoverBehavior: hoverBehavior, style: style, expanded: expanded,
                  compactLeading: { EmptyView() }, compactTrailing: { EmptyView() })
        disableCompactLeading = true; disableCompactTrailing = true
    }
    func updateHoverState(_ hovering: Bool) {
        guard state != .hidden, isHovering != hovering else { return }
        isHovering = hovering
        if hoverBehavior.contains(.hapticFeedback) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        }
    }
    public func setRequestKeyboardFocus(_ allowed: Bool) {
        guard let panel = windowController?.window as? DynamicNotchPanel else { return }
        panel.allowsRequestKeyboardFocus = allowed
        if allowed { panel.makeKey() }
        else if panel.isKeyWindow { panel.resignKey() }
    }
    public func expand(on screen: NSScreen = NSScreen.screens[0]) async { await _expand(on: screen, skipHide: true) }
    public func compact(on screen: NSScreen = NSScreen.screens[0]) async { await _compact(on: screen, skipHide: true) }
    func _expand(on screen: NSScreen, skipHide: Bool) async { present(.expanded, on: screen) }
    func _compact(on screen: NSScreen, skipHide: Bool) async {
        if style.isFloating || (disableCompactLeading && disableCompactTrailing) { dismiss() }
        else { present(.compact, on: screen) }
    }
    public func hide() async {
        guard state != .hidden else { return }
        generation &+= 1
        let token = generation
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduced ? nil : transitionConfiguration.scaledAnimation(transitionConfiguration.closingAnimation ?? style.closingAnimation)) {
            state = .hidden; isHovering = false
        }
        if !reduced {
            try? await Task.sleep(for: .seconds(transitionConfiguration.scaledDuration(0.25)))
            guard generation == token, !Task.isCancelled else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = transitionConfiguration.scaledDuration(0.15)
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                windowController?.window?.animator().alphaValue = 0
            } completionHandler: {}
            try? await Task.sleep(for: .seconds(transitionConfiguration.scaledDuration(0.15)))
        }
        guard generation == token, !Task.isCancelled else { return }
        dismiss()
    }
    public func dismiss() {
        generation &+= 1
        state = .hidden; isHovering = false
        windowController?.window?.contentView = nil
        windowController?.close(); windowController = nil; selectedScreen = nil; selectedGeometry = nil; visibleRect = .zero; hoverRect = .zero
    }
    private func present(_ next: DynamicNotchState, on screen: NSScreen) {
        guard !Task.isCancelled else { return }
        let geometry = DisplayGeometry(screen: screen)
        if selectedGeometry != geometry { dismiss() }
        selectedScreen = screen; selectedGeometry = geometry
        notchSize = geometry.notchSize; menubarHeight = screen.menubarHeight
        generation &+= 1
        let opening = windowController == nil
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let animation: Animation? = reduced ? nil : transitionConfiguration.scaledAnimation(opening
            ? (transitionConfiguration.openingAnimation ?? style.openingAnimation)
            : (transitionConfiguration.conversionAnimation ?? style.conversionAnimation))
        if opening {
            // Match the tested upstream top-centered backing window. Only
            // display migration recreates it; hover/morph never moves its origin.
            let size = CGSize(width: screen.frame.width / 2,
                              height: screen.frame.height * min(0.9, max(0.5, backingHeightFraction)))
            let frame = CGRect(x: screen.frame.midX - size.width / 2,
                               y: screen.frame.maxY - size.height,
                               width: size.width, height: size.height)
            let panel = DynamicNotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            let effective = style == .auto ? (screen.hasNotch ? DynamicNotchStyle.notch : .floating) : style
            let host = NotchHostingView(rootView: NotchContentView(dynamicNotch: self, style: effective,
                isCurrentSurface: { [weak self, weak panel] in
                    guard let self, let panel else { return false }
                    return windowController?.window === panel
                }))
            host.sizingOptions = [] // Animation must not resize the native coordinate space.
            // Keep NSHostingView's changing intrinsic constraints below an
            // AppKit-owned root. Direct hosting can still rewrite NSWindow's
            // extrema on a later layout pass even with sizingOptions empty.
            let container = NSView(frame: CGRect(origin: .zero, size: size))
            host.frame = container.bounds
            host.autoresizingMask = [.width, .height]
            container.addSubview(host)
            panel.contentView = container
            panel.isReleasedWhenClosed = false
            windowController = NSWindowController(window: panel)
            panel.setFrame(frame, display: false)
            // Establish centered hidden layout before animating state, so SwiftUI
            // drops straight down from the top edge instead of sweeping from x = 0.
            container.layoutSubtreeIfNeeded()
            panel.ignoresMouseEvents = true
        }
        withAnimation(animation) { state = next }
        if opening, !reduced { windowController?.window?.alphaValue = 0 }
        windowController?.window?.orderFrontRegardless()
        if opening, !reduced {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = transitionConfiguration.scaledDuration(0.15)
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                windowController?.window?.animator().alphaValue = 1
            }
        } else { windowController?.window?.alphaValue = 1 }
    }
    func updateVisibleRect(_ rect: CGRect) {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0 else { return }
        visibleRect = rect
        let point = NSEvent.mouseLocation
        refreshInput(at: point)
        updateHoverState(hoverFrame?.contains(point) == true)
    }
    func updateHoverRect(_ rect: CGRect) {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0 else { return }
        hoverRect = rect
        updateHoverState(hoverFrame?.contains(NSEvent.mouseLocation) == true)
    }
}

/// Accepts the first mouse click in a non-activating background panel so notch buttons
/// respond immediately without requiring an extra activation click.
private final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
