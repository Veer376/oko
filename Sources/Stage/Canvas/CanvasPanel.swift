import AppKit
import WebKit

/// The panel a canvas column stands in: borderless, transparent, and never key or main, so the app
/// the user works in keeps the keyboard. It holds a per-canvas native macOS frosted backdrop behind
/// the web view, sizes itself to the column the page reports, supports native title-bar dragging,
/// and turns page points into screen points for marks.
///
///   page point (top-left of the web view) ──► AppKit screen point (bottom-left origin)
///   (x, y)                                     (frame.minX + x, frame.maxY − y)
@MainActor
final class CanvasPanel: NSPanel {
    /// How a click beside the canvases, but inside the panel's frame, reaches the window underneath.
    enum PassThrough: String, Codable, Sendable {
        /// AppKit's default, never setting ignoresMouseEvents: the window server lets clicks on fully
        /// transparent pixels through.
        case transparentPixels
        /// The panel ignores the mouse unless the pointer is over a canvas the page reported.
        case outsideCanvases
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    let webView: WKWebView
    let passThrough: PassThrough
    /// Invoked when the user drags the panel or scrolls inside a canvas.
    var onUserInteraction: (() -> Void)?
    /// Top-left position chosen by the user via dragging, preserved across layout updates until reset.
    private(set) var userTopLeft: CGPoint?

    private let hostView: NSView
    private let backdropContainer: NSView
    private var backdropViews: [NSVisualEffectView] = []
    private var backdropCornerRadius: CGFloat = 22
    private var backdropEnabled: Bool = true

    private var canvases: [CGRect] = []
    private var monitors: [Any] = []
    private var isDraggingPanel = false
    private var dragStartMouse: CGPoint = .zero
    private var dragStartOrigin: CGPoint = .zero

    /// Height of the draggable title bar and width reserved on the right for window control buttons.
    private static let titleBarHeight: CGFloat = 36
    private static let controlsReservedWidth: CGFloat = 72

    init(webView: WKWebView, passThrough: PassThrough = .outsideCanvases) {
        self.webView = webView
        self.passThrough = passThrough
        let initialRect = NSRect(x: 0, y: 0, width: 480, height: 400)
        self.hostView = NSView(frame: initialRect)
        self.backdropContainer = NSView(frame: initialRect)
        super.init(contentRect: initialRect,
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // the page draws each canvas's shadow
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        hostView.autoresizingMask = [.width, .height]
        backdropContainer.autoresizingMask = [.width, .height]
        webView.frame = initialRect
        webView.autoresizingMask = [.width, .height]
        hostView.addSubview(backdropContainer)
        hostView.addSubview(webView)
        contentView = hostView

        if passThrough == .outsideCanvases {
            ignoresMouseEvents = true
            let follow: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.followPointer() } }
            if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel, .leftMouseDown], handler: follow) { monitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel, .leftMouseDown], handler: { follow($0); return $0 }) { monitors.append(local) }
        }
    }

    /// Configures the per-canvas native macOS frosted backdrop to match the active canvas style.
    func setBackdropStyle(enabled: Bool, cornerRadius: CGFloat) {
        backdropEnabled = enabled
        backdropCornerRadius = cornerRadius
        updateBackdrops()
    }

    /// Puts the column's top-left at `topLeft` (AppKit screen points) at the page's reported size.
    func place(topLeft: CGPoint, size: CGSize) {
        setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height), display: true)
        updateBackdrops()
        followPointer()
    }

    /// Clears the user-dragged position so the next layout auto-places beside the active work window.
    func resetUserPosition() {
        userTopLeft = nil
    }

    /// Clamps a user-chosen top-left position so the resized panel stays inside `visibleFrame`.
    static func clampedTopLeft(_ topLeft: CGPoint, size: CGSize, in visibleFrame: CGRect, margin: CGFloat = 8) -> CGPoint {
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - size.width - margin)
        let minTopY = visibleFrame.minY + size.height + margin
        let maxTopY = max(minTopY, visibleFrame.maxY - margin)
        let x = min(max(topLeft.x, minX), maxX)
        let y = min(max(topLeft.y, minTopY), maxTopY)
        return CGPoint(x: x, y: y)
    }

    /// Computes top-left placement beside `workWindow` on the side with more room inside `visibleFrame`.
    /// Overlaps that side if neither side has enough room (`docs/oko-alive/canvas.md`).
    static func columnTopLeft(size: CGSize, beside workWindow: CGRect?, in visibleFrame: CGRect, margin: CGFloat = 12) -> CGPoint {
        let clampedW = min(size.width, visibleFrame.width)
        let topY = visibleFrame.maxY - margin
        guard let workWindow else {
            return CGPoint(x: visibleFrame.maxX - clampedW - margin, y: topY)
        }
        let roomRight = visibleFrame.maxX - workWindow.maxX
        let roomLeft = workWindow.minX - visibleFrame.minX
        let x: CGFloat
        if roomRight >= roomLeft {
            // Prefer right of the work window; if not enough room, overlap right edge of visible frame.
            let candidate = workWindow.maxX + margin
            x = min(candidate, visibleFrame.maxX - clampedW - margin)
        } else {
            // Prefer left of the work window; if not enough room, overlap left edge of visible frame.
            let candidate = workWindow.minX - clampedW - margin
            x = max(candidate, visibleFrame.minX + margin)
        }
        return CGPoint(x: max(visibleFrame.minX, min(x, visibleFrame.maxX - clampedW)), y: topY)
    }

    /// The canvases' rects in page points, from the latest layout report.
    func setCanvases(_ rects: [CGRect]) {
        canvases = rects
        updateBackdrops()
        followPointer()
    }

    func screenRect(forPage rect: CGRect) -> CGRect {
        CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    func pagePoint(forScreen point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
    }

    func stopFollowingPointer() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// Sets whether the panel takes the mouse for a pointer at `location` (the real pointer by default).
    func followPointer(at location: CGPoint = NSEvent.mouseLocation) {
        guard passThrough == .outsideCanvases, !isDraggingPanel else { return }
        let over = canvases.contains { screenRect(forPage: $0).contains(location) }
        if ignoresMouseEvents == over { ignoresMouseEvents = !over }
    }

    // MARK: - Native title-bar dragging & interaction tracking

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let pagePt = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            if isInTitleBarDragZone(pagePt) {
                isDraggingPanel = true
                dragStartMouse = NSEvent.mouseLocation
                dragStartOrigin = frame.origin
                onUserInteraction?()
                return
            }
        case .leftMouseDragged:
            if isDraggingPanel {
                let currentMouse = NSEvent.mouseLocation
                let dx = currentMouse.x - dragStartMouse.x
                let dy = currentMouse.y - dragStartMouse.y
                var nextOrigin = CGPoint(x: dragStartOrigin.x + dx, y: dragStartOrigin.y + dy)
                if let screen = screenContaining(point: currentMouse) ?? NSScreen.main ?? NSScreen.screens.first {
                    let visible = screen.visibleFrame
                    // Keep the panel's title bar reachable inside the visible frame.
                    let minX = visible.minX - frame.width + 80
                    let maxX = visible.maxX - 80
                    let minY = visible.minY - frame.height + Self.titleBarHeight + 24
                    let maxY = visible.maxY - frame.height
                    nextOrigin.x = min(max(nextOrigin.x, minX), maxX)
                    nextOrigin.y = min(max(nextOrigin.y, minY), maxY)
                }
                setFrameOrigin(nextOrigin)
                userTopLeft = CGPoint(x: frame.minX, y: frame.maxY)
                return
            }
        case .leftMouseUp:
            if isDraggingPanel {
                isDraggingPanel = false
                userTopLeft = CGPoint(x: frame.minX, y: frame.maxY)
                followPointer()
                return
            }
        case .scrollWheel:
            onUserInteraction?()
        default:
            break
        }
        super.sendEvent(event)
    }

    private func isInTitleBarDragZone(_ pagePoint: CGPoint) -> Bool {
        canvases.contains { rect in
            let dragWidth = max(0, rect.width - Self.controlsReservedWidth)
            let dragRect = CGRect(x: rect.minX, y: rect.minY, width: dragWidth, height: Self.titleBarHeight)
            return dragRect.contains(pagePoint)
        }
    }

    private func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    // MARK: - Per-canvas native macOS frosted glass backdrop

    private func updateBackdrops() {
        guard backdropEnabled, !canvases.isEmpty else {
            for view in backdropViews { view.isHidden = true }
            return
        }
        while backdropViews.count < canvases.count {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active // Always stay frosted even while another app is active.
            effect.wantsLayer = true
            effect.layer?.masksToBounds = true
            backdropContainer.addSubview(effect)
            backdropViews.append(effect)
        }
        let h = hostView.bounds.height
        for (i, view) in backdropViews.enumerated() {
            if i < canvases.count {
                let r = canvases[i]
                // Inset by 1 pt to stay cleanly inside the canvas hairline border.
                let local = NSRect(x: r.minX + 0.5, y: h - r.maxY + 0.5, width: max(0, r.width - 1), height: max(0, r.height - 1))
                view.frame = local
                view.layer?.cornerRadius = backdropCornerRadius
                view.isHidden = local.width < 2 || local.height < 2
            } else {
                view.isHidden = true
            }
        }
    }
}
