import AppKit

/// Direct cursor tracking. Each new pointer sample becomes the next origin;
/// there is deliberately no freedom zone, deadband, or smoothing delay.
struct PillFollowGeometry {
    static let compactSize = NSSize(width: 56, height: 30)
    static let expandedSize = NSSize(width: 430, height: 440)
    static let cursorGap: CGFloat = 18
    private static let screenInset: CGFloat = 12
    private static let flipHysteresis: CGFloat = 20

    private(set) var pointer: NSPoint
    private(set) var horizontalSide: HorizontalSide = .right
    private(set) var verticalSide: VerticalSide = .below

    enum HorizontalSide { case right, left }
    enum VerticalSide { case below, above }

    init(pointer: NSPoint) { self.pointer = pointer }

    mutating func reset(pointer: NSPoint) {
        self.pointer = pointer
        horizontalSide = .right
        verticalSide = .below
    }

    /// Track even a one-point movement; stationary pointer causes no update.
    @discardableResult
    mutating func advance(toward point: NSPoint) -> Bool {
        guard point != pointer else { return false }
        pointer = point
        return true
    }

    /// Prefer the lower-right of the arrow. Flip independently at the right
    /// and bottom edges. A small return margin prevents rapid left/right or
    /// above/below oscillation when the pointer is close to a threshold.
    /// This has no effect on mouse tracking: only the *side* has hysteresis.
    mutating func compactFrame(in screen: NSRect) -> NSRect {
        let gap = Self.cursorGap
        let inset = Self.screenInset
        let width = Self.compactSize.width
        let height = Self.compactSize.height
        let fitsRight = pointer.x + gap + width <= screen.maxX - inset
        let fitsLeft = pointer.x - gap - width >= screen.minX + inset
        let fitsBelow = pointer.y - gap - height >= screen.minY + inset
        let fitsAbove = pointer.y + gap + height <= screen.maxY - inset

        switch horizontalSide {
        case .right:
            if !fitsRight && fitsLeft { horizontalSide = .left }
        case .left:
            if (fitsRight && pointer.x + gap + width + Self.flipHysteresis <= screen.maxX - inset)
                || (!fitsLeft && fitsRight) { horizontalSide = .right }
        }
        switch verticalSide {
        case .below:
            if !fitsBelow && fitsAbove { verticalSide = .above }
        case .above:
            if (fitsBelow && pointer.y - gap - height - Self.flipHysteresis >= screen.minY + inset)
                || (!fitsAbove && fitsBelow) { verticalSide = .below }
        }

        let x = horizontalSide == .right ? pointer.x + gap : pointer.x - gap - width
        let y = verticalSide == .below ? pointer.y - gap - height : pointer.y + gap
        return NSRect(
            x: min(max(x, screen.minX + inset), max(screen.minX + inset, screen.maxX - width - inset)),
            y: min(max(y, screen.minY + inset), max(screen.minY + inset, screen.maxY - height - inset)),
            width: width, height: height
        )
    }

    /// Expand downward from the capsule while keeping its top edge stationary.
    /// Clamp to usable screen area, including Dock and menu-bar insets.
    static func expandedFrame(from compact: NSRect, in screen: NSRect, requestedSize: NSSize) -> NSRect {
        let inset: CGFloat = 12
        let availableWidth = max(1, screen.width - 2 * inset)
        let availableHeight = max(1, screen.height - 2 * inset)
        let size = NSSize(width: min(requestedSize.width, availableWidth),
                          height: min(requestedSize.height, availableHeight))
        return NSRect(
            x: max(screen.minX + inset, min(compact.minX, screen.maxX - inset - size.width)),
            y: max(screen.minY + inset, min(compact.maxY - size.height, screen.maxY - inset - size.height)),
            width: size.width,
            height: size.height
        )
    }
}

/// A shortcut opens the response at the current cursor location; intentional
/// movement dismisses it. Small sensor jitter must not dismiss immediately.
struct PillMotionDismissal {
    let origin: NSPoint
    var threshold: CGFloat = 28

    func shouldCollapse(at pointer: NSPoint) -> Bool {
        hypot(pointer.x - origin.x, pointer.y - origin.y) >= threshold
    }
}
