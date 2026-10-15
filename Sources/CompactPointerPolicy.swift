import AppKit

/// A fixed card has an approach corridor, then a hover/exit lifecycle. Sampling
/// never changes its geometry or owns conversation visibility.
struct CompactPointerPolicy {
    let origin: NSPoint
    private(set) var entered = false
    private(set) var isProtected = false
    private var leftAt: TimeInterval?
    private var selecting = false

    mutating func sample(_ point: NSPoint, card: NSRect, pill: NSRect,
                         buttons: Bool, preview: Bool, now: TimeInterval) -> Bool {
        let bounds = card.union(pill).insetBy(dx: -12, dy: -12)
        let inside = bounds.contains(point)
        if card.insetBy(dx: -12, dy: -12).contains(point) { entered = true }
        if buttons && inside { selecting = true }
        if !buttons { selecting = false }
        isProtected = inside || selecting || preview
        if preview { entered = true }
        if isProtected { leftAt = nil; return false }
        if entered {
            if leftAt == nil { leftAt = now }
            return now - (leftAt ?? now) >= 0.15
        }
        if !PillMotionDismissal(origin: origin).shouldCollapse(at: point) { return false }
        // Convex hull of the destination and opening position. Unlike
        // a bounding box, this does not protect unrelated diagonal movement.
        return !Self.contains(point, hullOf: Self.corners(bounds) + [origin])
    }
    private static func corners(_ r: NSRect) -> [NSPoint] {
        [.init(x: r.minX, y: r.minY), .init(x: r.maxX, y: r.minY),
         .init(x: r.maxX, y: r.maxY), .init(x: r.minX, y: r.maxY)]
    }
    private static func cross(_ a: NSPoint, _ b: NSPoint, _ c: NSPoint) -> CGFloat {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }
    private static func contains(_ p: NSPoint, hullOf points: [NSPoint]) -> Bool {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        var lower: [NSPoint] = [], upper: [NSPoint] = []
        for point in sorted {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 { lower.removeLast() }
            lower.append(point)
        }
        for point in sorted.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 { upper.removeLast() }
            upper.append(point)
        }
        let hull = Array(lower.dropLast()) + Array(upper.dropLast())
        return hull.indices.allSatisfy { cross(hull[$0], hull[($0 + 1) % hull.count], p) >= 0 }
    }
}
