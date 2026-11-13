import AppKit
import SwiftUI

/// Behind-window material with a tint that eases from opaque at the top to
/// the supplied depth. Clip the host and its contents to the window shape.
public struct WindowGlass: View {
    private let tint: Color
    private let depth: CGFloat?
    private let opaqueTop: CGFloat
    private let appearance: NSAppearance.Name?
    private let revealed: Bool
    private let overshoot: CGFloat
    private let settleSeconds: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var settling = false

    public init(tint: Color, depth: CGFloat?, opaqueTop: CGFloat = 0,
                appearance: NSAppearance.Name? = nil, revealed: Bool = true,
                overshoot: CGFloat = 0, settleSeconds: Double = 0) {
        self.tint = tint; self.depth = depth; self.opaqueTop = opaqueTop
        self.appearance = appearance; self.revealed = revealed
        self.overshoot = overshoot; self.settleSeconds = settleSeconds
    }

    private var glassDepth: CGFloat? {
        guard let depth, depth.isFinite, !reduceTransparency, contrast != .increased else { return nil }
        return min(1, max(0, depth))
    }

    public var body: some View {
        ZStack {
            if let depth = glassDepth {
                if revealed || settling {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, appearance: appearance)
                        .transition(.identity)
                }
                VStack(spacing: 0) {
                    tint.frame(height: overshoot + opaqueTop)
                    LinearGradient(stops: tintStops(depth), startPoint: .top, endPoint: .bottom)
                    tint.opacity(depth).frame(height: overshoot)
                }
            }
            // Keep a solid cover while a host folds its window closed.
            tint.opacity(glassDepth != nil && revealed ? 0 : 1)
        }
        .padding(-overshoot)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: revealed) {
            guard settleSeconds > 0 else { return }
            if revealed { settling = true; return }
            guard settling else { return }
            do { try await Task.sleep(for: .seconds(settleSeconds)) } catch { return }
            guard !Task.isCancelled else { return }
            settling = false
        }
    }

    private func tintStops(_ depth: CGFloat) -> [Gradient.Stop] {
        [(0, 1), (0.16, 0.66), (0.42, 0.3), (0.71, 0.09), (1, 0)].map { location, weight in
            .init(color: tint.opacity(depth + (1 - depth) * weight), location: location)
        }
    }
}
