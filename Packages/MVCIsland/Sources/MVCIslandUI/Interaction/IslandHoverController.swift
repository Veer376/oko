import Foundation

/// Measured native frames, not the old half-screen backing window or guessed
/// notch dimensions. Expansion keeps an eight-point approach/exit corridor.
public enum IslandHoverRegion {
    public static func contains(_ point: CGPoint, visibleFrame: CGRect?, expanded: Bool, approachFrame: CGRect? = nil) -> Bool {
        guard let visibleFrame else { return false }
        let frame = expanded ? visibleFrame.union(approachFrame ?? visibleFrame) : visibleFrame
        return frame.insetBy(dx: expanded ? -8 : 0, dy: expanded ? -8 : 0).contains(point)
    }
}
