import AppKit
import WebKit

/// The panel Oko's canvases stand in: borderless, transparent, click-through everywhere outside
/// canvas rects, and never key or main so the user's active app keeps the keyboard.
///
/// The panel spans the display's visible frame so every individual canvas can be dragged,
/// stacked, overlapped, collapsed, expanded, or closed completely independently, each with its
/// own z-ordered native macOS frosted backdrop (`NSVisualEffectView`, `state = .active`).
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

    struct CanvasSlot: Equatable, Sendable {
        let id: String
        var rect: CGRect
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    let webView: WKWebView
    let passThrough: PassThrough
    /// Invoked when the user interacts with any canvas (drag, scroll, double-click header).
    var onUserInteraction: (() -> Void)?
    /// Invoked continuously as the user drags one specific canvas to (x, y) in page coordinates.
    var onCanvasMoved: ((String, CGFloat, CGFloat) -> Void)?
    /// Invoked when the user releases a dragged canvas so JS reports final layout/mark geometry.
    var onCanvasMoveEnded: ((String) -> Void)?
    /// Invoked when the user clicks a canvas to bring it to the front of overlapping canvases.
    var onCanvasFocused: ((String) -> Void)?
    /// Invoked when the user double-clicks a canvas's title bar to collapse/expand it.
    var onCanvasToggleCollapse: ((String) -> Void)?

    /// Legacy single-panel position property retained for unit-test compatibility.
    private(set) var userTopLeft: CGPoint?

    private let hostView: NSView
    private let backdropContainer: NSView
    private var backdropByID: [String: NSVisualEffectView] = [:]
    private var backdropCornerRadius: CGFloat = 22
    private var backdropEnabled: Bool = true

    /// Canvases in z-order (bottom-to-top) in page coordinates.
    private var slots: [CanvasSlot] = []
    private var monitors: [Any] = []

    private var draggingCanvasID: String?
    private var dragStartMouse: CGPoint = .zero
    private var dragStartRect: CGRect = .zero

    /// Height of the draggable title bar and width reserved on the right for control buttons (● – ×).
    private static let titleBarHeight: CGFloat = 36
    private static let controlsReservedWidth: CGFloat = 96
    private static let edgeMargin: CGFloat = 16

    init(webView: WKWebView, passThrough: PassThrough = .outsideCanvases) {
        self.webView = webView
        self.passThrough = passThrough
        let initialRect = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 803)
        self.hostView = NSView(frame: NSRect(origin: .zero, size: initialRect.size))
        self.backdropContainer = NSView(frame: NSRect(origin: .zero, size: initialRect.size))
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
        webView.frame = NSRect(origin: .zero, size: initialRect.size)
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

    /// Sizes the panel to cover `visibleFrame` (transparent & click-through outside canvas rects).
    func placeFullscreen(in visibleFrame: CGRect) {
        if frame != visibleFrame {
            setFrame(visibleFrame, display: true)
            updateBackdrops()
        }
        followPointer()
    }

    /// Puts the panel's top-left at `topLeft` (AppKit screen points) at the given size.
    func place(topLeft: CGPoint, size: CGSize) {
        setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height), display: true)
        updateBackdrops()
        followPointer()
    }

    func resetUserPosition() {
        userTopLeft = nil
        draggingCanvasID = nil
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
            let candidate = workWindow.maxX + margin
            x = min(candidate, visibleFrame.maxX - clampedW - margin)
        } else {
            let candidate = workWindow.minX - clampedW - margin
            x = max(candidate, visibleFrame.minX + margin)
        }
        return CGPoint(x: max(visibleFrame.minX, min(x, visibleFrame.maxX - clampedW)), y: topY)
    }

    /// Updates the canvases' rects (with IDs, sorted bottom-to-top by z-order) in page points.
    func setCanvasSlots(_ newSlots: [CanvasSlot]) {
        // While actively dragging a canvas, preserve its live native drag rect until mouseUp.
        if let dragID = draggingCanvasID, let live = slots.first(where: { $0.id == dragID }) {
            slots = newSlots.map { $0.id == dragID ? live : $0 }
        } else {
            slots = newSlots
        }
        updateBackdrops()
        followPointer()
    }

    /// Compatibility overload for callers without explicit canvas IDs.
    func setCanvases(_ rects: [CGRect]) {
        setCanvasSlots(rects.enumerated().map { CanvasSlot(id: "canvas-\($0.offset)", rect: $0.element) })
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
        guard passThrough == .outsideCanvases, draggingCanvasID == nil else { return }
        let over = slots.contains { screenRect(forPage: $0.rect).contains(location) }
        if ignoresMouseEvents == over { ignoresMouseEvents = !over }
    }

    // MARK: - Independent per-canvas dragging & z-order focus

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let pagePt = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            // Hit-test top-most canvas first when canvases overlap.
            if let hitIndex = slots.lastIndex(where: { $0.rect.contains(pagePt) }) {
                let hit = slots[hitIndex]
                promoteSlotToFront(id: hit.id)
                onCanvasFocused?(hit.id)
                if isInTitleBarDragZone(pagePt, canvasRect: hit.rect) {
                    onUserInteraction?()
                    if event.clickCount == 2 {
                        onCanvasToggleCollapse?(hit.id)
                        return
                    }
                    draggingCanvasID = hit.id
                    dragStartMouse = NSEvent.mouseLocation
                    dragStartRect = hit.rect
                    return
                }
            }
        case .leftMouseDragged:
            if let dragID = draggingCanvasID, let idx = slots.firstIndex(where: { $0.id == dragID }) {
                let currentMouse = NSEvent.mouseLocation
                let dx = currentMouse.x - dragStartMouse.x
                let dy = -(currentMouse.y - dragStartMouse.y) // AppKit Y-up -> page Y-down
                let maxX = max(Self.edgeMargin, frame.width - dragStartRect.width - Self.edgeMargin)
                let maxY = max(Self.edgeMargin, frame.height - dragStartRect.height - Self.edgeMargin)
                let nextX = min(max(dragStartRect.minX + dx, Self.edgeMargin), maxX)
                let nextY = min(max(dragStartRect.minY + dy, Self.edgeMargin), maxY)
                slots[idx].rect = CGRect(x: nextX, y: nextY, width: dragStartRect.width, height: dragStartRect.height)
                updateBackdropFrame(for: slots[idx])
                onCanvasMoved?(dragID, nextX, nextY)
                return
            }
        case .leftMouseUp:
            if let dragID = draggingCanvasID {
                draggingCanvasID = nil
                onCanvasMoveEnded?(dragID)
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

    private func isInTitleBarDragZone(_ pagePoint: CGPoint, canvasRect: CGRect) -> Bool {
        let dragWidth = max(0, canvasRect.width - Self.controlsReservedWidth)
        let dragRect = CGRect(x: canvasRect.minX, y: canvasRect.minY, width: dragWidth, height: Self.titleBarHeight)
        return dragRect.contains(pagePoint)
    }

    private func promoteSlotToFront(id: String) {
        guard let idx = slots.firstIndex(where: { $0.id == id }), idx != slots.count - 1 else { return }
        let slot = slots.remove(at: idx)
        slots.append(slot)
        if let view = backdropByID[id] {
            view.removeFromSuperview()
            backdropContainer.addSubview(view)
        }
    }

    // MARK: - Per-canvas native macOS frosted glass backdrop

    private func updateBackdropFrame(for slot: CanvasSlot) {
        guard backdropEnabled, let view = backdropByID[slot.id] else { return }
        let h = hostView.bounds.height
        let r = slot.rect
        let local = NSRect(x: r.minX + 0.5, y: h - r.maxY + 0.5, width: max(0, r.width - 1), height: max(0, r.height - 1))
        view.frame = local
        view.layer?.cornerRadius = backdropCornerRadius
        view.isHidden = local.width < 2 || local.height < 2
    }

    private func updateBackdrops() {
        let activeIDs = Set(slots.map(\.id))
        for (id, view) in backdropByID where !activeIDs.contains(id) {
            view.removeFromSuperview()
            backdropByID.removeValue(forKey: id)
        }
        guard backdropEnabled, !slots.isEmpty else {
            for view in backdropByID.values { view.isHidden = true }
            return
        }
        for slot in slots {
            let view: NSVisualEffectView
            if let existing = backdropByID[slot.id] {
                view = existing
            } else {
                let effect = NSVisualEffectView()
                effect.material = .popover
                effect.blendingMode = .behindWindow
                effect.state = .active // Always stay frosted even while another app is active.
                effect.wantsLayer = true
                effect.layer?.masksToBounds = true
                backdropContainer.addSubview(effect)
                backdropByID[slot.id] = effect
                view = effect
            }
            // Keep backdrop z-order aligned with slots (bottom-to-top).
            if backdropContainer.subviews.last !== view {
                view.removeFromSuperview()
                backdropContainer.addSubview(view)
            }
            updateBackdropFrame(for: slot)
        }
    }
}
