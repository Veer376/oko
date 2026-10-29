import AppKit
import SwiftUI

/// The response identity occupies its own line, never a gutter beside Markdown.
struct SidePanelSignalMark: View {
    var large = false
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(LinearGradient(colors: [Color(nsColor: SidePanelTokens.ink), Color(nsColor: SidePanelTokens.ink).opacity(large ? 0.72 : 1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: large ? 33 : 11, height: large ? 9 : 2)
                .rotationEffect(.degrees(-27)).offset(x: 0, y: large ? 2 : 1)
            Capsule().fill(LinearGradient(colors: [Color(nsColor: SidePanelTokens.accent), Color(nsColor: SidePanelTokens.accent).opacity(large ? 0.75 : 1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: large ? 23 : 8, height: large ? 9 : 2)
                .rotationEffect(.degrees(28)).offset(x: large ? 38 : 14)
        }
        .frame(width: large ? 62 : 23, height: large ? 40 : 16, alignment: .leading)
        .background {
            if large { RadialGradient(colors: [Color(nsColor: SidePanelTokens.accent).opacity(0.07), .clear], center: .center, startRadius: 0, endRadius: 40).blur(radius: 5) }
        }
        .accessibilityHidden(true)
    }
}

/// Material belongs to each action group; the header itself is transparent.
struct SidePanelGlassGroup<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 2) { content }
            .padding(3)
            .background {
                Capsule().fill(reduceTransparency ? Color(nsColor: SidePanelTokens.surface) : Color.clear)
                if !reduceTransparency { Capsule().fill(.ultraThinMaterial) }
                Capsule().fill(LinearGradient(colors: [Color(nsColor: SidePanelTokens.glassTop).opacity(scheme == .dark ? 0.6 : 0.45), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay(Capsule().strokeBorder(Color(nsColor: SidePanelTokens.border).opacity(scheme == .dark ? 0.65 : 0.5), lineWidth: 1))
            .clipShape(Capsule())
            .shadow(color: .black.opacity(scheme == .dark ? 0.12 : 0.035), radius: 3, y: 2)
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
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
        }
    }
}

/// Input-derived bars run only during actual microphone capture. No idle loop.
struct SidePanelInputWaveform: View {
    let level: Double
    let capturing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let heights: [CGFloat] = [6, 10, 17, 9, 20, 13, 17, 8, 15, 10, 6]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !capturing || reduceMotion)) { context in
            let tick = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(Array(heights.enumerated()), id: \.offset) { index, height in
                    let movement = reduceMotion ? 1 : 0.55 + 0.45 * abs(sin(tick * 8 + Double(index) * 0.8))
                    let amplitude = capturing ? max(0.25, min(1, level * 3)) : 0.25
                    Capsule().fill(Color(nsColor: SidePanelTokens.accent))
                        .frame(width: 2, height: max(3, height * movement * amplitude))
                }
            }.frame(width: 46, height: 22)
        }
        .accessibilityHidden(true)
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
