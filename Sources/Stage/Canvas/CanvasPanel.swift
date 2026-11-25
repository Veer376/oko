import AppKit
import QuartzCore
import WebKit

/// The panel Oko's canvases stand in: borderless, transparent, click-through everywhere outside
/// canvas rects, and never key or main so the user's active app keeps the keyboard.
///
/// The panel spans the display's visible frame so every individual canvas can be dragged,
/// stacked, overlapped, collapsed, expanded, or closed completely independently, each with its
/// own z-ordered native macOS frosted backdrop (`NSVisualEffectView`, `state = .active`).
@MainActor
final class CanvasPanel: NSPanel {
    /// How a click beside the canvases, but inside the panel's frame, reaches the window underneath.
    enum PassThrough: String, Codable, Sendable {
        case transparentPixels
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
    var onUserInteraction: (() -> Void)?
    var onCanvasMoved: ((String, CGFloat, CGFloat) -> Void)?
    var onCanvasMoveEnded: ((String) -> Void)?
    var onCanvasFocused: ((String) -> Void)?
    var onCanvasToggleCollapse: ((String) -> Void)?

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

    private static let titleBarHeight: CGFloat = 36
    private static let controlsReservedWidth: CGFloat = 124
    private static let edgeMargin: CGFloat = 24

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
        hasShadow = false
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
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .scrollWheel, .leftMouseDown, .rightMouseDown, .leftMouseUp]
            let handleGlobal: (NSEvent) -> Void = { [weak self] ev in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if ev.type == .leftMouseUp, let dragID = self.draggingCanvasID {
                        self.draggingCanvasID = nil
                        self.onCanvasMoveEnded?(dragID)
                    }
                    self.followPointer()
                }
            }
            if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handleGlobal) { monitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] ev in
                MainActor.assumeIsolated { self?.followPointer() }
                return ev
            }) { monitors.append(local) }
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

    func place(topLeft: CGPoint, size: CGSize) {
        setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height), display: true)
        updateBackdrops()
        followPointer()
    }

    func resetUserPosition() {
        userTopLeft = nil
        draggingCanvasID = nil
    }

    /// Clears slots, backdrops, drag state, and restores full click-through when hiding the panel.
    func clearForHide() {
        draggingCanvasID = nil
        userTopLeft = nil
        slots = []
        updateBackdrops()
        if passThrough == .outsideCanvases {
            ignoresMouseEvents = true
        }
    }

    static func clampedTopLeft(_ topLeft: CGPoint, size: CGSize, in visibleFrame: CGRect, margin: CGFloat = 8) -> CGPoint {
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - size.width - margin)
        let minTopY = visibleFrame.minY + size.height + margin
        let maxTopY = max(minTopY, visibleFrame.maxY - margin)
        let x = min(max(topLeft.x, minX), maxX)
        let y = min(max(topLeft.y, minTopY), maxTopY)
        return CGPoint(x: x, y: y)
    }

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
        if let dragID = draggingCanvasID {
            if let live = slots.first(where: { $0.id == dragID }),
               newSlots.contains(where: { $0.id == dragID }) {
                var merged = newSlots.filter { $0.id != dragID }
                merged.append(live) // Keep actively dragged canvas frontmost with its live drag rect.
                slots = merged
            } else {
                draggingCanvasID = nil
                slots = newSlots
            }
        } else {
            slots = newSlots
        }
        updateBackdrops()
        followPointer()
    }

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

    /// Sets whether the panel takes the mouse for a pointer at `location`.
    /// Never intercepts drags originating in other apps (`pressedMouseButtons != 0 && draggingCanvasID == nil`).
    func followPointer(at location: CGPoint = NSEvent.mouseLocation) {
        guard passThrough == .outsideCanvases, draggingCanvasID == nil else { return }
        if NSEvent.pressedMouseButtons != 0 && ignoresMouseEvents {
            return
        }
        let over = slots.contains { screenRect(forPage: $0.rect).contains(location) }
        if ignoresMouseEvents == over { ignoresMouseEvents = !over }
    }

    // MARK: - Independent per-canvas dragging & z-order focus

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let pagePt = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            if let hitIndex = slots.lastIndex(where: { $0.rect.contains(pagePt) }) {
                let hit = slots[hitIndex]
                onUserInteraction?()
                promoteSlotToFront(id: hit.id)
                onCanvasFocused?(hit.id)
                if isInTitleBarDragZone(pagePt, canvasRect: hit.rect) {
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
                let dy = -(currentMouse.y - dragStartMouse.y)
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let h = hostView.bounds.height
        let r = slot.rect
        let local = NSRect(x: r.minX + 0.5, y: h - r.maxY + 0.5, width: max(0, r.width - 1), height: max(0, r.height - 1))
        view.frame = local
        view.layer?.cornerRadius = backdropCornerRadius
        view.layer?.cornerCurve = .continuous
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
                effect.state = .active
                effect.wantsLayer = true
                effect.layer?.masksToBounds = true
                effect.layer?.cornerCurve = .continuous
                backdropContainer.addSubview(effect)
                backdropByID[slot.id] = effect
                view = effect
            }
            if backdropContainer.subviews.last !== view {
                view.removeFromSuperview()
                backdropContainer.addSubview(view)
            }
            updateBackdropFrame(for: slot)
        }
    }
}
