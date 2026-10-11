import SwiftUI

/// Shared shape interpolation between the two permanent eye lobes.
/// Both the visual-reference renderer and the live cursor pill use it.
enum PillLiquidBridge {
    static func path(
        left: PillEyeGeometry,
        right: PillEyeGeometry,
        thickness: Double,
        offset: CGSize = .zero
    ) -> Path {
        let a = left.x + left.width * 0.24 + Double(offset.width)
        let b = right.x - right.width * 0.24 + Double(offset.width)
        guard b > a, thickness > 0 else { return Path() }

        let mid = (a + b) / 2
        let center = left.y + Double(offset.height)
        let half = max(0.4, thickness)
        var p = Path()
        p.move(to: CGPoint(x: a, y: center - 1.8))
        p.addCurve(to: CGPoint(x: mid, y: center - half),
            control1: CGPoint(x: a + (mid-a) * 0.6, y: center - 1.8),
            control2: CGPoint(x: mid - (mid-a) * 0.22, y: center - half))
        p.addCurve(to: CGPoint(x: b, y: center - 1.8),
            control1: CGPoint(x: mid + (b-mid) * 0.22, y: center - half),
            control2: CGPoint(x: b - (b-mid) * 0.6, y: center - 1.8))
        p.addLine(to: CGPoint(x: b, y: center + 1.8))
        p.addCurve(to: CGPoint(x: mid, y: center + half),
            control1: CGPoint(x: b - (b-mid) * 0.6, y: center + 1.8),
            control2: CGPoint(x: mid + (b-mid) * 0.22, y: center + half))
        p.addCurve(to: CGPoint(x: a, y: center + 1.8),
            control1: CGPoint(x: mid - (mid-a) * 0.22, y: center + half),
            control2: CGPoint(x: a + (mid-a) * 0.6, y: center + 1.8))
        p.closeSubpath()
        return p
    }
}
