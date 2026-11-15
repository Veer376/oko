import AppKit
import SwiftUI
import IslandUI

/// The response identity occupies its own line, never a gutter beside Markdown.
/// It is the same mark as the notch: the eyes, in the panel's ink.
struct SidePanelSignalMark: View {
    var large = false
    var body: some View {
        SignatureEyes(color: Color(nsColor: SidePanelTokens.ink))
            .frame(width: large ? 62 : 23, height: large ? 40 : 16, alignment: .leading)
    }
}

/// Material belongs to each action group; the header itself is transparent.
struct SidePanelGlassGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        FloatingActionPill(surface: Color(nsColor: SidePanelTokens.surface),
                           highlight: Color(nsColor: SidePanelTokens.glassTop),
                           border: Color(nsColor: SidePanelTokens.border)) { content }
    }
}

struct SidePanelToolbarButtonStyle: ButtonStyle {
    var selected = false
    var size: CGFloat = 30
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        ChromeLabel(configuration: configuration, selected: selected, enabled: enabled, size: size)
    }
    private struct ChromeLabel: View {
        let configuration: Configuration
        let selected: Bool
        let enabled: Bool
        let size: CGFloat
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: .regular))
                .frame(width: size, height: size)
                .foregroundStyle(Color(nsColor: selected ? SidePanelTokens.accent : SidePanelTokens.secondary))
                .background(Color(nsColor: selected ? SidePanelTokens.accent : SidePanelTokens.control)
                    .opacity(selected ? 0.14 : enabled && (hovered || configuration.isPressed) ? 0.75 : 0), in: Circle())
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.35)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: SidePanelTokens.entranceDuration), value: hovered)
        }
    }
}

/// Keep Stop/Send decisions testable and independent of view reconstruction.
enum SidePanelPrimaryAction: Equatable {
    case send, steer, stop, forceStop
    static func resolve(hasDraftInput: Bool, canStop: Bool, stopping: Bool, working: Bool) -> Self {
        if stopping { return .forceStop }
        if hasDraftInput { return working ? .steer : .send }
        return canStop ? .stop : .send
    }
    var symbol: String { switch self { case .send, .steer: "arrow.up"; case .stop: "stop.fill"; case .forceStop: "stop.circle.fill" } }
    var title: String { switch self { case .send: "Send message"; case .steer: "Steer current request"; case .stop: "Stop"; case .forceStop: "Force stop" } }
    var stops: Bool { self == .stop || self == .forceStop }
}
