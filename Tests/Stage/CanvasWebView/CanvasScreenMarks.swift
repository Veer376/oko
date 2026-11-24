import AppKit
import SwiftUI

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

    /// The same marks drawn by the same pen over a snapshot of the web view, as a PNG: evidence of
    /// where the marks land on the canvas, without capturing the user's screen.
    static func composite(snapshot: NSImage, marks: [(kind: String, rect: CGRect, label: String?)], size: CGSize) -> Data? {
        let now = Date().timeIntervalSinceReferenceDate
        let live = marks.enumerated().map { index, m -> LiveOverlayMark in
            let n = CGRect(x: m.rect.minX / size.width * 1000, y: m.rect.minY / size.height * 1000,
                           width: m.rect.width / size.width * 1000, height: m.rect.height / size.height * 1000)
            let mark: StageMark = m.kind == "highlight"
                ? .highlight(x: n.minX, y: n.minY, w: n.width, h: n.height, label: m.label)
                : .ring(x: n.minX, y: n.minY, w: n.width, h: n.height, label: m.label)
            return LiveOverlayMark(id: index, beat: 0, mark: mark, drawDuration: PenTuning.drawDuration, createdAt: now - 5, inkTone: .onLight)
        }
        let view = ZStack(alignment: .topLeading) {
            Image(nsImage: snapshot).resizable().frame(width: size.width, height: size.height)
            StageMarksCanvasView(marks: live, displaySize: size, now: now, masterOpacity: 1, reducedMotion: false, palette: .initial)
        }
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
