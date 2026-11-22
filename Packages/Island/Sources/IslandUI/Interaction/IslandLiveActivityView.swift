import SwiftUI
import IslandCore

/// The compact status owns only glyph presentation. SwiftUI cancels a pending
/// replacement when a newer tool arrives or the wing leaves the view tree.
/// The camera shoulder and its hit region never participate in this animation.
struct IslandLiveActivityView: View {
    let activity: IslandLiveActivity
    let snapshot: IslandActivitySnapshot
    var active = true
    let gradientEnabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: IslandLiveGlyph

    init(activity: IslandLiveActivity, snapshot: IslandActivitySnapshot, active: Bool = true, gradientEnabled: Bool) {
        self.activity = activity; self.snapshot = snapshot; self.active = active
        self.gradientEnabled = gradientEnabled
        _displayed = State(initialValue: IslandLiveGlyph(activity))
    }

    private var desired: IslandLiveGlyph { IslandLiveGlyph(activity) }
    var body: some View {
        ZStack {
            if desired.kind == .listening || desired.kind == .speaking {
                // Capture/playback follow their actual owners directly. A
                // TimelineView must not inherit an outgoing tool's transition
                // opacity when audio starts after a hidden finalization gap.
                IslandSignal(snapshot: snapshot, active: active, gradientEnabled: gradientEnabled)
                    .id(desired.kind)
                    .transition(.identity)
            } else if desired.kind == .preparingMicrophone {
                glyph(desired).transition(.identity)
            } else {
                glyph(displayed)
                    .id(displayed)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .offset(x: 14).combined(with: .opacity).animation(SignatureMotion.arrive(0.22)),
                        removal: .offset(x: -14).combined(with: .opacity).animation(SignatureMotion.arrive(0.15))))
            }
        }
        .frame(width: 24, height: 24)
        .clipped()
        .frame(width: 20, height: 20)
        .foregroundStyle(activity.requiresAttention ? IslandNotchStyle.attention : IslandNotchStyle.text)
        .environment(\.colorScheme, .dark)
        .task(id: desired) {
            guard displayed != desired else { return }
            // Tool chains often publish several intermediate identities in the
            // same short interval. Keep only the latest; requests bypass dwell.
            if desired.kind != .preparingMicrophone && desired.kind != .attention && desired.kind != .listening && desired.kind != .speaking && !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let audio = desired.kind == .preparingMicrophone || desired.kind == .listening || desired.kind == .speaking
            withAnimation(reduceMotion || !active || audio ? nil : SignatureMotion.arrive(0.22)) {
                displayed = desired
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.title)
        .help(activity.title)
        .accessibilityIdentifier("island.live-activity")
    }

    @ViewBuilder
    private func glyph(_ glyph: IslandLiveGlyph) -> some View {
        switch glyph.kind {
        case .voiceSetup:
            SignatureIcon(.speak)
        case .listening, .speaking:
            IslandSignal(snapshot: snapshot, active: active, gradientEnabled: gradientEnabled)
        case .working where snapshot.phase == .working:
            SignatureIcon(.thinking, live: active)
        case .working, .preparingMicrophone, .stopping:
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active || reduceMotion)) { context in
                let angle = !active || reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) * 450
                ZStack {
                    Circle().stroke(lineWidth: 1.5).opacity(0.22)
                    Circle().trim(from: 0, to: 0.25).stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(angle - 90))
                }.frame(width: 10, height: 10)
            }
        case .tool, .attention:
            SignatureIcon(.init(toolSymbol: glyph.symbol), live: active && glyph.kind == .tool)

        }
    }

}

/// Identity follows the visible meaning, not a request/tool invocation ID.
/// Repeated commands keep their terminal cursor alive instead of sliding the
/// same symbol in again for every output or status publication.
struct IslandLiveGlyph: Equatable, Hashable {
    let kind: IslandLiveActivityKind
    let symbol: String
    init(_ activity: IslandLiveActivity) { kind = activity.kind; symbol = activity.symbol }
}
