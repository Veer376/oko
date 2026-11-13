import AppKit
import SwiftUI
import IslandCore

/// Both notch presentations read this same cue. An event owns both shoulders;
/// normal navigation is removed from the view tree until the cue has expired.
struct IslandTopBand: View {
    @ObservedObject var controller: IslandController
    let cameraWidth: CGFloat
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                IslandBrandMark(controller.state.snapshot, activity: controller.state.liveActivity, cue: controller.state.headerCue)
                if let cue = controller.state.headerCue { IslandCueTitle(cue: cue) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: cameraWidth)
            Group {
                if let cue = controller.state.headerCue { IslandCueTrailing(cue: cue) }
                else if let activity = controller.state.liveActivity {
                    IslandLiveActivityView(activity: activity, snapshot: controller.state.snapshot,
                                           active: controller.state.presentation == .details)
                }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(width: IslandLayout.width, height: max(32, height))
        .opacity(controller.onboardingCard != nil && controller.state.snapshot.requestPrompt == nil ? 0 : 1)
        .accessibilityHidden(controller.onboardingCard != nil && controller.state.snapshot.requestPrompt == nil)
        .accessibilityIdentifier("island.header")
    }
}

struct IslandCueLeading: View {
    let cue: IslandHeaderCue
    let snapshot: IslandActivitySnapshot

    var body: some View {
        HStack(spacing: 6) {
            IslandBrandMark(snapshot, cue: cue).accessibilityHidden(true)
            IslandCueTitle(cue: cue)
        }
        .font(SignatureTypography.font(size: 12, weight: .medium))
        .foregroundStyle(IslandNotchStyle.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(cue.title)
        .accessibilityElement(children: .ignore).accessibilityLabel(cue.title)
        .accessibilityIdentifier("island.cue.leading")
    }
}

struct IslandCueTitle: View {
    let cue: IslandHeaderCue
    var body: some View {
        HStack(spacing: 5) {
            if cue.severity == .failure {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(IslandNotchStyle.error).accessibilityHidden(true)
            }
            Text(cue.title).lineLimit(1).truncationMode(.tail)
        }.font(SignatureTypography.font(size: 12, weight: .medium)).help(cue.title)
    }
}

struct IslandCueTrailing: View {
    let cue: IslandHeaderCue
    var body: some View {
        Text(cue.detail).font(SignatureTypography.font(size: 12)).foregroundStyle(IslandNotchStyle.secondary)
            .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .trailing)
            .help(cue.detail).accessibilityIdentifier("island.cue.trailing")
    }
}

/// The notch is the product's body: black, with one warm-white ink on it.
/// The only hues are the two signals. Values come from Design/tokens.json.
enum IslandNotchStyle {
    static let text = Color(nsColor: IslandDesignTokens.signatureInk)
    static let secondary = text.opacity(0.56)
    static let accent = text
    static let error = Color(nsColor: IslandDesignTokens.signatureFailure)
    static let attention = Color(nsColor: IslandDesignTokens.signatureAttention)
}

/// The mark is the eyes, and the eyes report what is actually happening.
struct IslandBrandMark: View {
    var state = SignatureEyeState.idle
    var level: Double?
    var gesture: SignatureEyeGesture?
    var color = IslandNotchStyle.text
    var active = true

    init() {}
    init(_ snapshot: IslandActivitySnapshot, activity: IslandLiveActivity? = nil, cue: IslandHeaderCue? = nil, active: Bool = true) {
        self.active = active
        state = activity?.kind == .voiceSetup ? .idle :
            cue?.severity == .failure ? .failing : cue?.requiresAttention == true ? .asking : SignatureEyeState(snapshot)
        color = cue?.severity == .failure ? IslandNotchStyle.error : (cue?.requiresAttention == true || snapshot.requestPrompt != nil) ? IslandNotchStyle.attention : IslandNotchStyle.text
        level = snapshot.microphoneActive ? Double(snapshot.inputLevel) : nil
        gesture = activity.flatMap { $0.kind == .tool ? SignatureEyeGesture(toolSymbol: $0.symbol) : nil }
    }

    var body: some View {
        SignatureEyes(state: state, level: level, gesture: gesture, color: color, active: active)
            .frame(width: 23, height: 16)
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
                .animation(reduceMotion ? nil : .easeOut(duration: IslandDesignTokens.feedback), value: hovered)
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
            else { IslandBrandMark(snapshot) }
        }
    }
}
