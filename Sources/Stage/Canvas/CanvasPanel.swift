import AppKit
import WebKit

/// The panel a canvas column stands in: borderless, transparent, and never key or main, so the app
/// the user works in keeps the keyboard. It holds the web view, sizes itself to the column the page
/// reports, and turns page points into screen points for marks.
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
    private var canvases: [CGRect] = []
    private var monitors: [Any] = []

    init(webView: WKWebView, passThrough: PassThrough = .outsideCanvases) {
        self.webView = webView
        self.passThrough = passThrough
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        webView.autoresizingMask = [.width, .height]
        contentView = webView
        if passThrough == .outsideCanvases {
            ignoresMouseEvents = true
            let follow: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.followPointer() } }
            if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel], handler: follow) { monitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel], handler: { follow($0); return $0 }) { monitors.append(local) }
        }
    }

    /// Puts the column's top-left at `topLeft` (AppKit screen points) at the page's reported size.
    func place(topLeft: CGPoint, size: CGSize) {
        setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height), display: true)
        followPointer()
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
        guard passThrough == .outsideCanvases else { return }
        let over = canvases.contains { screenRect(forPage: $0).contains(location) }
        if ignoresMouseEvents == over { ignoresMouseEvents = !over }
    }
}
