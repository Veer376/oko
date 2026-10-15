import SwiftUI

struct CompactGlassButton: View {
    let icon: String
    let title: String
    let action: () -> Void
    @FocusState private var focused: Bool
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: SidePanelTokens.glassControlSize, height: SidePanelTokens.glassControlSize)
        }
        .buttonStyle(GlassControlStyle())
        .focused($focused)
        .overlay {
            if focused { RoundedRectangle(cornerRadius: SidePanelTokens.glassRadius)
                .stroke(Color(nsColor: SidePanelTokens.accent), lineWidth: SidePanelTokens.glassFocusWidth) }
        }
        .help(title).accessibilityLabel(title)
    }
}

private struct GlassControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Surface(configuration: configuration) }
    private struct Surface: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var hovered = false
        var body: some View {
            configuration.label
                .foregroundStyle(Color(nsColor: SidePanelTokens.ink))
                .background {
                    let shape = RoundedRectangle(cornerRadius: SidePanelTokens.glassRadius)
                    if reduceTransparency { shape.fill(Color(nsColor: SidePanelTokens.surface)) }
                    else { shape.fill(SidePanelTokens.glassMaterial) }
                    shape.fill(Color(nsColor: SidePanelTokens.surface).opacity(configuration.isPressed
                        ? SidePanelTokens.glassPressedOpacity : hovered ? SidePanelTokens.glassHoverOpacity : SidePanelTokens.glassTintOpacity))
                }
                .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.glassRadius)
                    .stroke(Color(nsColor: SidePanelTokens.line).opacity(contrast == .increased ? 1 : SidePanelTokens.glassBorderOpacity),
                            lineWidth: SidePanelTokens.lineWidth))
                .shadow(color: Color(nsColor: SidePanelTokens.glassShadow).opacity(SidePanelTokens.glassShadowOpacity), radius: SidePanelTokens.glassShadowRadius,
                        y: SidePanelTokens.glassShadowY)
                .onHover { hovered = $0 }
        }
    }
}
