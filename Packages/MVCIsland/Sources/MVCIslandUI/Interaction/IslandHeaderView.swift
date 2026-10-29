import AppKit
import SwiftUI
import MVCIslandCore

/// Both notch presentations read this same cue. An event owns both shoulders;
/// normal navigation is removed from the view tree until the cue has expired.
struct IslandTopBand: View {
    @ObservedObject var controller: MVCIslandController
    let cameraWidth: CGFloat
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if let cue = controller.state.headerCue {
                    IslandCueLeading(cue: cue, snapshot: controller.state.snapshot)
                } else {
                    Button { controller.dispatch(.interaction(.actionSelected(.openConversation))) } label: {
                        IslandBrandMark().frame(width: 32, height: 32)
                    }
                    .buttonStyle(IslandIconButtonStyle())
                    .help("Open conversation").accessibilityLabel("Open conversation")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: cameraWidth)
            Group {
                if let cue = controller.state.headerCue {
                    IslandCueTrailing(cue: cue)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 2) { newButton; settingsButton }
                        settingsButton
                        Color.clear.frame(width: 0)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(width: 400, height: max(32, height))
        .accessibilityIdentifier("island.header")
    }

    private var newButton: some View {
        IslandIconButton(symbol: "square.and.pencil", title: "New conversation") {
            controller.dispatch(.interaction(.actionSelected(.newConversation)))
        }.disabled(!controller.state.snapshot.canNavigate)
    }
    private var settingsButton: some View {
        IslandIconButton(symbol: "slider.horizontal.3", title: "Settings") {
            controller.dispatch(.interaction(.actionSelected(.settings)))
        }
    }
}

struct IslandCueLeading: View {
    let cue: IslandHeaderCue
    let snapshot: IslandActivitySnapshot

    var body: some View {
        HStack(spacing: 6) {
            Group {
                switch cue.indicator {
                case .symbol(let symbol): Image(systemName: symbol)
                case .microphone, .playback: IslandSignal(snapshot: snapshot)
                }
            }.frame(width: 16, height: 18).accessibilityHidden(true)
            Text(cue.title).lineLimit(1).truncationMode(.tail)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(cue.severity == .failure ? IslandNotchStyle.error : cue.requiresAttention ? IslandNotchStyle.attention : IslandNotchStyle.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(cue.title)
        .accessibilityElement(children: .ignore).accessibilityLabel(cue.title)
        .accessibilityIdentifier("island.cue.leading")
    }
}

struct IslandCueTrailing: View {
    let cue: IslandHeaderCue
    var body: some View {
        Text(cue.detail).font(.system(size: 12)).foregroundStyle(IslandNotchStyle.secondary)
            .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .trailing)
            .help(cue.detail).accessibilityIdentifier("island.cue.trailing")
    }
}

enum IslandNotchStyle {
    static let text = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.66)
    static let accent = Color(red: 0.45, green: 0.58, blue: 1)
    static let error = Color(red: 1, green: 0.41, blue: 0.45)
    static let attention = Color(red: 1, green: 0.66, blue: 0.28)
}

struct IslandBrandMark: View {
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(IslandNotchStyle.text).frame(width: 11, height: 2)
                .rotationEffect(.degrees(-27)).offset(y: 1)
            Capsule().fill(IslandNotchStyle.accent).frame(width: 8, height: 2)
                .rotationEffect(.degrees(28)).offset(x: 14)
        }.frame(width: 23, height: 16, alignment: .leading).accessibilityHidden(true)
    }
}

struct IslandIconButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }.buttonStyle(IslandIconButtonStyle()).help(title).accessibilityLabel(title)
    }
}

private struct IslandIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IslandButtonLabel(configuration: configuration)
    }
    private struct IslandButtonLabel: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false
        var body: some View {
            configuration.label
                .foregroundStyle(IslandNotchStyle.text.opacity(enabled ? hovered ? 1 : 0.74 : 0.35))
                .background(Color.white.opacity(enabled && (hovered || configuration.isPressed) ? 0.09 : 0),
                            in: RoundedRectangle(cornerRadius: 8))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

/// Animation runs only for a real playback snapshot. Input bars use actual
/// capture level; a finalization operation never keeps the microphone moving.
public struct IslandSignal: View {
    let snapshot: IslandActivitySnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(snapshot: IslandActivitySnapshot) { self.snapshot = snapshot }
    public var body: some View {
        Group {
            if snapshot.playbackActive && !snapshot.microphoneActive && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    bars(time: context.date.timeIntervalSinceReferenceDate)
                }
            } else { bars(time: 0) }
        }
        .frame(width: 16, height: 18)
        .foregroundStyle(snapshot.microphoneActive ? IslandNotchStyle.accent : IslandNotchStyle.text)
        .accessibilityHidden(true)
    }
    private func bars(time: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<4) { index in
                let level = reduceMotion ? 0 : snapshot.microphoneActive ? Double(snapshot.inputLevel) :
                    snapshot.playbackActive ? (sin(time * 8 + Double(index) * 1.7) + 1) / 2 : 0
                Capsule().frame(width: 2, height: 4 + CGFloat(level) * CGFloat([7, 12, 9, 5][index]))
            }
        }
    }
}

/// Kept for public fixture callers; the permanent compact phase marker is gone.
struct IslandActivityIndicator: View {
    let snapshot: IslandActivitySnapshot
    var body: some View {
        Group {
            if snapshot.microphoneActive || snapshot.playbackActive { IslandSignal(snapshot: snapshot) }
            else { IslandBrandMark() }
        }
    }
}
