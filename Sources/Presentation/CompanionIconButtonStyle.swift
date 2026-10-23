import SwiftUI

struct CompanionIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, enabled: enabled)
    }
    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let enabled: Bool
        @State private var hovered = false
        var body: some View {
            configuration.label
                .frame(minWidth: SidePanelTokens.controlSize, minHeight: SidePanelTokens.controlSize)
                .background(Color(nsColor: SidePanelTokens.tint).opacity(enabled && (hovered || configuration.isPressed) ? 1 : 0),
                            in: RoundedRectangle(cornerRadius: SidePanelTokens.controlRadius))
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }
    }
}
