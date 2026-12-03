import AppKit
import Darwin
import QuartzCore
import WebKit

/// Transparent overlay positioned ABOVE `WKWebView` that owns hit-testing and cursor rects
/// exclusively on canvas resize edges and corners. Returning `nil` from `hitTest` everywhere else
/// lets all interior clicks, scrolls, and title-bar buttons pass straight to `WKWebView`, while
/// preventing WebKit from overriding the directional resize cursor on edges—even when Oko is a
/// non-activating background panel.
@MainActor
private final class CanvasResizeOverlayView: NSView {
    struct Region {
        let rect: NSRect
        let edges: CanvasPanel.ResizeEdges
    }

    var cursorProvider: ((CanvasPanel.ResizeEdges) -> NSCursor)?
    private var regions: [Region] = []
    private var areas: [NSTrackingArea] = []

    func setRegions(_ next: [Region]) {
        regions = next
        for area in areas { removeTrackingArea(area) }
        areas.removeAll()
        let opts: NSTrackingArea.Options = [.cursorUpdate, .mouseEnteredAndExited, .activeAlways]
        for region in regions {
            let area = NSTrackingArea(rect: region.rect, options: opts, owner: self, userInfo: ["edges": region.edges.rawValue])
            addTrackingArea(area)
            areas.append(area)
        }
        window?.invalidateCursorRects(for: self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return regions.contains(where: { $0.rect.contains(local) }) ? self : nil
    }

    override func resetCursorRects() {
        guard let cursorProvider else { return }
        for region in regions {
            addCursorRect(region.rect, cursor: cursorProvider(region.edges))
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if let raw = event.trackingArea?.userInfo?["edges"] as? Int,
           let cursor = cursorProvider?(CanvasPanel.ResizeEdges(rawValue: raw)) {
            cursor.set()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        cursorUpdate(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }
}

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

    private var allowKeyForTextSelection = false
    override var canBecomeKey: Bool { allowKeyForTextSelection }
    override var canBecomeMain: Bool { false }

    let webView: WKWebView
    let passThrough: PassThrough
    var onUserInteraction: (() -> Void)?
    var onCanvasMoved: ((String, CGFloat, CGFloat) -> Void)?
    var onCanvasMoveEnded: ((String) -> Void)?
    var onCanvasResized: ((String, CGFloat, CGFloat, CGFloat, CGFloat) -> Void)?
    var onCanvasResizeEnded: ((String) -> Void)?
    enum TitleBarControl: String, Equatable, Sendable {
        case minimize
        case close
    }

    var onCanvasFocused: ((String) -> Void)?
    var onCanvasToggleCollapse: ((String) -> Void)?
    var onCanvasClose: ((String) -> Void)?
    var onCanvasHoverChanged: ((String?, TitleBarControl?) -> Void)?
    var onCanvasPointerMoved: ((String, CGFloat, CGFloat) -> Void)?

    struct ResizeEdges: OptionSet, Equatable {
        let rawValue: Int
        static let left   = ResizeEdges(rawValue: 1 << 0)
        static let right  = ResizeEdges(rawValue: 1 << 1)
        static let top    = ResizeEdges(rawValue: 1 << 2)
        static let bottom = ResizeEdges(rawValue: 1 << 3)
    }

    private(set) var userTopLeft: CGPoint?

    private let hostView: NSView
    private let backdropContainer: NSView
    private let resizeOverlay: CanvasResizeOverlayView
    private var backdropByID: [String: NSVisualEffectView] = [:]
    private var backdropCornerRadius: CGFloat = 22
    private var backdropEnabled: Bool = true

    /// Canvases in z-order (bottom-to-top) in page coordinates.
    private var slots: [CanvasSlot] = []
    private var monitors: [Any] = []

    private var draggingCanvasID: String?
    private var resizingCanvasID: String?
    private var pressedControl: (id: String, control: TitleBarControl)?
    private var hoveredCanvasID: String?
    private var hoveredControl: TitleBarControl?
    private var lastPointerEmitTime: CFTimeInterval = 0
    private var suppressNextBackdropAnimation = false
    private var resizeEdges: ResizeEdges = []
    private var dragStartMouse: CGPoint = .zero
    private var dragStartRect: CGRect = .zero
    private var showingResizeCursor: Bool = false

    private static let titleBarHeight: CGFloat = 36
    private static let controlsReservedWidth: CGFloat = 76
    private static let edgeMargin: CGFloat = 24
    private static let resizeEdgeThickness: CGFloat = 8
    private static let resizeCornerThickness: CGFloat = 14
    static let minCanvasWidth: CGFloat = 260
    static let minCanvasHeight: CGFloat = 120

    init(webView: WKWebView, passThrough: PassThrough = .outsideCanvases) {
        self.webView = webView
        self.passThrough = passThrough
        let initialRect = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 803)
        self.hostView = NSView(frame: NSRect(origin: .zero, size: initialRect.size))
        self.backdropContainer = NSView(frame: NSRect(origin: .zero, size: initialRect.size))
        self.resizeOverlay = CanvasResizeOverlayView(frame: NSRect(origin: .zero, size: initialRect.size))
        super.init(contentRect: initialRect,
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Self.enableBackgroundCursorChangesOnce()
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
        resizeOverlay.autoresizingMask = [.width, .height]
        resizeOverlay.cursorProvider = { Self.cursor(for: $0) }
        webView.frame = NSRect(origin: .zero, size: initialRect.size)
        webView.autoresizingMask = [.width, .height]
        hostView.addSubview(backdropContainer)
        hostView.addSubview(webView)
        hostView.addSubview(resizeOverlay, positioned: .above, relativeTo: webView)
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
                    if ev.type == .leftMouseUp, let resizeID = self.resizingCanvasID {
                        self.resizingCanvasID = nil
                        self.resizeEdges = []
                        self.onCanvasResizeEnded?(resizeID)
                    }
                    if ev.type == .leftMouseUp, self.pressedControl != nil {
                        self.pressedControl = nil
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
        resizingCanvasID = nil
        resizeEdges = []
    }

    /// Clears slots, backdrops, drag state, and restores full click-through when hiding the panel.
    func clearForHide() {
        draggingCanvasID = nil
        resizingCanvasID = nil
        pressedControl = nil
        resizeEdges = []
        clearHoverState()
        resetResizeCursorIfNeeded()
        userTopLeft = nil
        slots = []
        updateBackdrops()
        updateResizeTrackingAreas()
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
        if let activeID = draggingCanvasID ?? resizingCanvasID {
            if let live = slots.first(where: { $0.id == activeID }),
               newSlots.contains(where: { $0.id == activeID }) {
                var merged = newSlots.filter { $0.id != activeID }
                merged.append(live) // Keep actively dragged canvas frontmost with its live drag rect.
                slots = merged
            } else {
                draggingCanvasID = nil
                resizingCanvasID = nil
                resizeEdges = []
                slots = newSlots
            }
        } else {
            slots = newSlots
        }
        updateBackdrops()
        updateResizeTrackingAreas()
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
        guard passThrough == .outsideCanvases, draggingCanvasID == nil, resizingCanvasID == nil else { return }
        if NSEvent.pressedMouseButtons != 0 && ignoresMouseEvents {
            return
        }
        let over = slots.contains { screenRect(forPage: $0.rect).contains(location) }
        if ignoresMouseEvents == over {
            ignoresMouseEvents = !over
            if over {
                invalidateCursorRects(for: hostView)
            }
        }
        if over {
            updateHoverAndCursor(at: pagePoint(forScreen: location))
        } else {
            clearHoverState()
            resetResizeCursorIfNeeded()
        }
    }

    private func updateHoverAndCursor(at pagePt: CGPoint) {
        let hit = slots.last(where: { $0.rect.contains(pagePt) })
        let nextCanvasID = hit?.id
        let nextControl = hit.flatMap { Self.titleBarControl(for: pagePt, in: $0.rect) }
        if nextCanvasID != hoveredCanvasID || nextControl != hoveredControl {
            hoveredCanvasID = nextCanvasID
            hoveredControl = nextControl
            onCanvasHoverChanged?(nextCanvasID, nextControl)
        }
        if let hit, nextControl == nil {
            let now = CACurrentMediaTime()
            if now - lastPointerEmitTime >= 0.04 {
                lastPointerEmitTime = now
                let ox = hit.rect.minX + 26
                let oy = hit.rect.minY + 17
                let nx = max(-1, min(1, (pagePt.x - ox) / max(120, hit.rect.width * 0.55)))
                let ny = max(-1, min(1, (pagePt.y - oy) / max(100, hit.rect.height * 0.55)))
                onCanvasPointerMoved?(hit.id, nx, ny)
            }
        }
        if nextControl != nil {
            NSCursor.pointingHand.set()
            showingResizeCursor = true
        } else if let hit {
            applyResizeCursor(for: Self.resizeEdges(for: pagePt, in: hit.rect))
        } else {
            resetResizeCursorIfNeeded()
        }
    }

    private func clearHoverState() {
        guard hoveredCanvasID != nil || hoveredControl != nil else { return }
        hoveredCanvasID = nil
        hoveredControl = nil
        onCanvasHoverChanged?(nil, nil)
    }

    // MARK: - Independent per-canvas dragging & z-order focus

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let pagePt = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            if let hitIndex = slots.lastIndex(where: { $0.rect.contains(pagePt) }) {
                let hit = slots[hitIndex]
                onUserInteraction?()
                if let control = Self.titleBarControl(for: pagePt, in: hit.rect) {
                    allowKeyForTextSelection = false
                    pressedControl = (hit.id, control)
                    return
                }
                promoteSlotToFront(id: hit.id)
                onCanvasFocused?(hit.id)
                let edges = Self.resizeEdges(for: pagePt, in: hit.rect)
                if !edges.isEmpty {
                    allowKeyForTextSelection = false
                    resizingCanvasID = hit.id
                    resizeEdges = edges
                    dragStartMouse = NSEvent.mouseLocation
                    dragStartRect = hit.rect
                    applyResizeCursor(for: edges)
                    return
                }
                if isInTitleBarDragZone(pagePt, canvasRect: hit.rect) {
                    allowKeyForTextSelection = false
                    if event.clickCount == 2 {
                        onCanvasToggleCollapse?(hit.id)
                        return
                    }
                    draggingCanvasID = hit.id
                    dragStartMouse = NSEvent.mouseLocation
                    dragStartRect = hit.rect
                    return
                }
                // Interior body click: allow non-activating key focus so text selection and Cmd+C work.
                allowKeyForTextSelection = true
                if !isKeyWindow { makeKey() }
            }
        case .leftMouseDragged:
            if let resizeID = resizingCanvasID, let idx = slots.firstIndex(where: { $0.id == resizeID }) {
                let currentMouse = NSEvent.mouseLocation
                let dx = currentMouse.x - dragStartMouse.x
                let dy = -(currentMouse.y - dragStartMouse.y)
                let nextRect = Self.resizedRect(
                    from: dragStartRect,
                    edges: resizeEdges,
                    dx: dx,
                    dy: dy,
                    viewportSize: frame.size
                )
                slots[idx].rect = nextRect
                updateBackdropFrame(for: slots[idx])
                applyResizeCursor(for: resizeEdges)
                onCanvasResized?(resizeID, nextRect.minX, nextRect.minY, nextRect.width, nextRect.height)
                return
            }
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
            if let pressed = pressedControl {
                pressedControl = nil
                let upPagePt = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
                if let slot = slots.first(where: { $0.id == pressed.id }),
                   Self.titleBarControl(for: upPagePt, in: slot.rect, slop: 6) == pressed.control {
                    switch pressed.control {
                    case .close:
                        onCanvasClose?(pressed.id)
                    case .minimize:
                        onCanvasToggleCollapse?(pressed.id)
                    }
                }
                followPointer()
                return
            }
            if let resizeID = resizingCanvasID {
                resizingCanvasID = nil
                resizeEdges = []
                suppressNextBackdropAnimation = true
                updateResizeTrackingAreas()
                onCanvasResizeEnded?(resizeID)
                followPointer()
                return
            }
            if let dragID = draggingCanvasID {
                draggingCanvasID = nil
                suppressNextBackdropAnimation = true
                updateResizeTrackingAreas()
                onCanvasMoveEnded?(dragID)
                followPointer()
                return
            }
        case .mouseMoved:
            if draggingCanvasID == nil && resizingCanvasID == nil {
                let pagePt = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
                updateHoverAndCursor(at: pagePt)
            }
        case .scrollWheel:
            onUserInteraction?()
        default:
            break
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) {
                return true
            }
            webView.evaluateJavaScript("window.getSelection()?.toString() ?? ''") { result, _ in
                guard let text = result as? String, !text.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    static func titleBarControl(for pagePoint: CGPoint, in rect: CGRect, slop: CGFloat = 0) -> TitleBarControl? {
        guard rect.width >= controlsReservedWidth else { return nil }
        let controlsRect = CGRect(
            x: rect.maxX - controlsReservedWidth - slop,
            y: rect.minY - slop,
            width: controlsReservedWidth + slop * 2,
            height: titleBarHeight + slop * 2
        )
        guard controlsRect.contains(pagePoint) else { return nil }
        let splitX = rect.maxX - (controlsReservedWidth / 2)
        return pagePoint.x >= splitX ? .close : .minimize
    }

    static func resizeEdges(for pagePoint: CGPoint, in rect: CGRect) -> ResizeEdges {
        guard rect.contains(pagePoint), rect.height > 42 else { return [] }
        // Keep the entire top-right title-bar controls zone (collapse, close) free of resize grabs.
        let controlsRect = CGRect(
            x: rect.maxX - controlsReservedWidth,
            y: rect.minY,
            width: controlsReservedWidth,
            height: titleBarHeight
        )
        if controlsRect.contains(pagePoint) { return [] }

        let nearLeft = (pagePoint.x - rect.minX) <= resizeEdgeThickness
        let nearRight = (rect.maxX - pagePoint.x) <= resizeEdgeThickness
        let nearTop = (pagePoint.y - rect.minY) <= resizeEdgeThickness
        let nearBottom = (rect.maxY - pagePoint.y) <= resizeEdgeThickness

        var edges: ResizeEdges = []
        if nearLeft { edges.insert(.left) }
        if nearRight { edges.insert(.right) }
        if nearTop { edges.insert(.top) }
        if nearBottom { edges.insert(.bottom) }

        // Expand corner grab zones slightly so diagonal drags feel effortless.
        if edges.rawValue.nonzeroBitCount == 1 {
            if (edges.contains(.left) || edges.contains(.right)) {
                if (pagePoint.y - rect.minY) <= resizeCornerThickness && !controlsRect.contains(pagePoint) {
                    edges.insert(.top)
                } else if (rect.maxY - pagePoint.y) <= resizeCornerThickness {
                    edges.insert(.bottom)
                }
            } else if (edges.contains(.top) || edges.contains(.bottom)) {
                if (pagePoint.x - rect.minX) <= resizeCornerThickness {
                    edges.insert(.left)
                } else if (rect.maxX - pagePoint.x) <= resizeCornerThickness && !controlsRect.contains(pagePoint) {
                    edges.insert(.right)
                }
            }
        }
        return edges
    }

    static func resizedRect(
        from start: CGRect,
        edges: ResizeEdges,
        dx: CGFloat,
        dy: CGFloat,
        viewportSize: CGSize
    ) -> CGRect {
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY

        let clampMinX = edgeMargin
        let clampMaxX = max(edgeMargin + minCanvasWidth, viewportSize.width - edgeMargin)
        let clampMinY = edgeMargin
        let clampMaxY = max(edgeMargin + minCanvasHeight, viewportSize.height - edgeMargin)

        if edges.contains(.left) {
            minX = min(max(start.minX + dx, clampMinX), maxX - minCanvasWidth)
        }
        if edges.contains(.right) {
            maxX = max(min(start.maxX + dx, clampMaxX), minX + minCanvasWidth)
        }
        if edges.contains(.top) {
            minY = min(max(start.minY + dy, clampMinY), maxY - minCanvasHeight)
        }
        if edges.contains(.bottom) {
            maxY = max(min(start.maxY + dy, clampMaxY), minY + minCanvasHeight)
        }
        return CGRect(x: minX, y: minY, width: max(minCanvasWidth, maxX - minX), height: max(minCanvasHeight, maxY - minY))
    }

    private func applyResizeCursor(for edges: ResizeEdges) {
        guard !edges.isEmpty else {
            resetResizeCursorIfNeeded()
            return
        }
        Self.cursor(for: edges).set()
        showingResizeCursor = true
    }

    static func cursor(for edges: ResizeEdges) -> NSCursor {
        let horizontal = edges.contains(.left) || edges.contains(.right)
        let vertical = edges.contains(.top) || edges.contains(.bottom)
        if horizontal && vertical {
            if (edges.contains(.left) && edges.contains(.top)) || (edges.contains(.right) && edges.contains(.bottom)) {
                return NSCursor.frameResize(position: .topLeft, directions: .all)
            } else {
                return NSCursor.frameResize(position: .topRight, directions: .all)
            }
        } else if horizontal {
            return NSCursor.resizeLeftRight
        } else {
            return NSCursor.resizeUpDown
        }
    }

    private func resetResizeCursorIfNeeded() {
        guard showingResizeCursor else { return }
        NSCursor.arrow.set()
        showingResizeCursor = false
    }

    /// Updates the native resize overlay above `WKWebView` with each canvas's resize edges and corners.
    private func updateResizeTrackingAreas() {
        let h = hostView.bounds.height
        guard h > 0, !slots.isEmpty else {
            resizeOverlay.setRegions([])
            return
        }
        let edge = Self.resizeEdgeThickness
        let corner = Self.resizeCornerThickness
        let ctrlW = Self.controlsReservedWidth
        let barH = Self.titleBarHeight
        var regions: [CanvasResizeOverlayView.Region] = []

        func addArea(pageRect r: CGRect, edges: ResizeEdges) {
            guard r.width > 0.5, r.height > 0.5 else { return }
            let local = NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
            regions.append(.init(rect: local, edges: edges))
        }

        for slot in slots {
            let r = slot.rect
            guard r.width >= corner * 2, r.height > 42 else { continue }
            addArea(pageRect: CGRect(x: r.minX, y: r.minY + corner, width: edge, height: r.height - corner * 2), edges: .left)
            addArea(pageRect: CGRect(x: r.maxX - edge, y: r.minY + barH, width: edge, height: r.height - barH - corner), edges: .right)
            addArea(pageRect: CGRect(x: r.minX + corner, y: r.minY, width: max(0, r.width - corner - ctrlW), height: edge), edges: .top)
            addArea(pageRect: CGRect(x: r.minX + corner, y: r.maxY - edge, width: r.width - corner * 2, height: edge), edges: .bottom)
            addArea(pageRect: CGRect(x: r.minX, y: r.minY, width: corner, height: corner), edges: [.left, .top])
            addArea(pageRect: CGRect(x: r.minX, y: r.maxY - corner, width: corner, height: corner), edges: [.left, .bottom])
            addArea(pageRect: CGRect(x: r.maxX - corner, y: r.maxY - corner, width: corner, height: corner), edges: [.right, .bottom])
        }
        resizeOverlay.setRegions(regions)
    }

    /// Allows this background/non-activating app to update the WindowServer cursor on hover.
    private static var didEnableBackgroundCursorChanges = false
    private static func enableBackgroundCursorChangesOnce() {
        guard !didEnableBackgroundCursorChanges else { return }
        didEnableBackgroundCursorChanges = true
        typealias MainConnFn = @convention(c) () -> Int32
        typealias SetPropFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let mainSym = dlsym(rtldDefault, "CGSMainConnectionID"),
              let propSym = dlsym(rtldDefault, "CGSSetConnectionProperty") else { return }
        let mainConn = unsafeBitCast(mainSym, to: MainConnFn.self)
        let setProp = unsafeBitCast(propSym, to: SetPropFn.self)
        let cid = mainConn()
        _ = setProp(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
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

    private func updateBackdropFrame(for slot: CanvasSlot, animated: Bool = false) {
        guard backdropEnabled, let view = backdropByID[slot.id] else { return }
        let h = hostView.bounds.height
        let r = slot.rect
        let local = NSRect(x: r.minX + 0.5, y: h - r.maxY + 0.5, width: max(0, r.width - 1), height: max(0, r.height - 1))
        let radius = r.height <= 42 ? min(backdropCornerRadius, 18) : backdropCornerRadius
        let hidden = local.width < 2 || local.height < 2
        if animated && !hidden && !view.isHidden && view.frame.width > 2 && view.frame != local {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                view.animator().frame = local
                view.layer?.cornerRadius = radius
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.frame = local
            view.layer?.cornerRadius = radius
            view.layer?.cornerCurve = .continuous
            view.isHidden = hidden
            CATransaction.commit()
        }
    }

    private func updateBackdrops() {
        let suppressAnim = suppressNextBackdropAnimation
        suppressNextBackdropAnimation = false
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
            let isNew: Bool
            if let existing = backdropByID[slot.id] {
                view = existing
                isNew = false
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
                isNew = true
            }
            if backdropContainer.subviews.last !== view {
                view.removeFromSuperview()
                backdropContainer.addSubview(view)
            }
            let shouldAnimate = !isNew && !suppressAnim && draggingCanvasID == nil && resizingCanvasID == nil
            updateBackdropFrame(for: slot, animated: shouldAnimate)
        }
    }
}
