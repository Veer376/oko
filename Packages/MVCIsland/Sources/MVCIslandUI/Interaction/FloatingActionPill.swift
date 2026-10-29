import SwiftUI

/// Shared native glass container for floating action groups in the panel and
/// notch. Actions retain their own hit targets, focus, help and accessibility.
public struct FloatingActionPill<Content: View>: View {
    private let surface: Color
    private let highlight: Color
    private let border: Color
    private let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    public init(surface: Color = Color(white: 0.15), highlight: Color = .white,
                border: Color = .white.opacity(0.18), @ViewBuilder content: () -> Content) {
        self.surface = surface; self.highlight = highlight; self.border = border
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: IslandDesignTokens.floatingPillSpacing) { content }
            .padding(IslandDesignTokens.floatingPillInset)
            .background {
                Capsule().fill(reduceTransparency || contrast == .increased ? surface : .clear)
                if !reduceTransparency && contrast != .increased { Capsule().fill(.ultraThinMaterial) }
                Capsule().fill(LinearGradient(colors: [highlight.opacity(scheme == .dark ? 0.6 : 0.45), .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay(Capsule().strokeBorder(border.opacity(contrast == .increased ? 1 : scheme == .dark ? 0.65 : 0.5), lineWidth: 1))
            .clipShape(Capsule())
            .shadow(color: .black.opacity(scheme == .dark ? 0.12 : 0.035), radius: 3, y: 2)
    }
}
