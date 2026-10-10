import AppKit

enum PillPlacement {
    /// AppKit uses bottom-left global coordinates; all dimensions are in points.
    static func frame(
        at pointer: NSPoint,
        within visibleFrame: NSRect,
        size: NSSize = NSSize(width: 378, height: 208),
        gap: CGFloat = 18,
        inset: CGFloat = 12
    ) -> NSRect {
        let right = pointer.x + gap
        let left = pointer.x - gap - size.width
        let x = right + size.width + inset <= visibleFrame.maxX ? right : left

        let below = pointer.y - gap - size.height
        let above = pointer.y + gap
        let y = below >= visibleFrame.minY + inset ? below : above

        return NSRect(
            x: min(max(x, visibleFrame.minX + inset), visibleFrame.maxX - size.width - inset),
            y: min(max(y, visibleFrame.minY + inset), visibleFrame.maxY - size.height - inset),
            width: size.width,
            height: size.height
        )
    }
}
