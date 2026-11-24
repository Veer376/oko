import AppKit
@testable import Oko

/// Screen marks at named canvas places, drawn with Oko's pen: the page resolves a name to a rect,
/// the panel turns it into screen points, and the existing StageOverlayController draws the mark
/// through StagePenRenderer, exactly as it draws marks on the user's screen.
///
///   "bell.curve:#one" ──page──► page rect ──panel──► AppKit screen rect ──► 0…1000 on the display
///                                                                          ──► StageMark.ring / .highlight
@MainActor
final class CanvasScreenMarks {
    let overlay = StageOverlayController()
    private var nextID = 1

    /// The display a screen belongs to, in the form the overlay expects.
    static func signature(for screen: NSScreen) -> DisplaySignature? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let id = number.uint32Value
        return DisplaySignature(displayID: id, displayBoundsCG: CGDisplayBounds(id), displayFrameAppKit: screen.frame,
                                backingScaleFactor: screen.backingScaleFactor, frontmostPID: nil, frontmostBundleID: nil,
                                frontmostWindowID: nil, frontmostWindowBounds: nil)
    }

    /// An AppKit screen rect in the overlay's 0…1000 coordinates for that display (top-left origin).
    static func normalized(_ rect: CGRect, on signature: DisplaySignature) -> CGRect {
        let f = signature.displayFrameAppKit
        return CGRect(x: (rect.minX - f.minX) / f.width * 1000, y: (f.maxY - rect.maxY) / f.height * 1000,
                      width: rect.width / f.width * 1000, height: rect.height / f.height * 1000)
    }

    /// Draws a ring or a highlight over a page rect of the panel; returns the mark drawn.
    @discardableResult
    func draw(_ kind: String, around pageRect: CGRect, label: String?, in panel: CanvasPanel, beat: Int) -> ReleasedStageMark? {
        guard let screen = panel.screen ?? NSScreen.main, let signature = Self.signature(for: screen) else { return nil }
        let n = Self.normalized(panel.screenRect(forPage: pageRect), on: signature)
        let mark: StageMark = kind == "highlight"
            ? .highlight(x: n.minX, y: n.minY, w: n.width, h: n.height, label: label)
            : .ring(x: n.minX, y: n.minY, w: n.width, h: n.height, label: label)
        let released = ReleasedStageMark(id: nextID, beat: beat, mark: mark, drawDuration: PenTuning.drawDuration)
        nextID += 1
        overlay.showMark(released, displaySignature: signature, inkTone: .onLight)
        return released
    }

    func clear() {
        overlay.dismissImmediately()
    }
}
