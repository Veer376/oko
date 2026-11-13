import SwiftUI

/// One gradient profile for surfaces whose content passes behind floating
/// controls. Apply it to the scroll viewport, then overlay controls afterwards.
/// The solid color belongs to the host surface; these layers never capture input.
public struct ScrollEdgeFade: View {
    let edge: VerticalEdge
    let surface: Color
    let height: CGFloat

    public init(edge: VerticalEdge, surface: Color, height: CGFloat = IslandDesignTokens.scrollFadeHeight) {
        self.edge = edge; self.surface = surface; self.height = height
    }

    public var body: some View {
        LinearGradient(stops: edge == .top ? [
            .init(color: surface, location: 0),
            .init(color: surface.opacity(IslandDesignTokens.scrollFadeShoulderOpacity), location: IslandDesignTokens.scrollFadePlateau),
            .init(color: .clear, location: 1)
        ] : [
            .init(color: .clear, location: 0),
            .init(color: surface.opacity(IslandDesignTokens.scrollFadeShoulderOpacity), location: 1 - IslandDesignTokens.scrollFadePlateau),
            .init(color: surface, location: 1)
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
    }
}

public extension View {
    /// Fade the content's alpha so the material beneath can show through.
    func maskedScrollEdges(top: Bool = true, bottom: Bool = true,
                           topHeight: CGFloat = IslandDesignTokens.scrollFadeHeight,
                           bottomHeight: CGFloat = IslandDesignTokens.scrollFadeHeight) -> some View {
        mask {
            Rectangle()
                .overlay(alignment: .top) {
                    ScrollEdgeFade(edge: .top, surface: .black, height: topHeight)
                        .opacity(top ? 1 : 0).blendMode(.destinationOut)
                }
                .overlay(alignment: .bottom) {
                    ScrollEdgeFade(edge: .bottom, surface: .black, height: bottomHeight)
                        .opacity(bottom ? 1 : 0).blendMode(.destinationOut)
                }
                .compositingGroup()
        }
    }

    func scrollEdgeFades(surface: Color, top: Bool = true, bottom: Bool = true,
                         topHeight: CGFloat = IslandDesignTokens.scrollFadeHeight,
                         bottomHeight: CGFloat = IslandDesignTokens.scrollFadeHeight) -> some View {
        overlay(alignment: .top) { if top { ScrollEdgeFade(edge: .top, surface: surface, height: topHeight) } }
            .overlay(alignment: .bottom) { if bottom { ScrollEdgeFade(edge: .bottom, surface: surface, height: bottomHeight) } }
    }
}
