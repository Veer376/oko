import SwiftUI
import MVCIslandCore

/// The compact status owns only glyph presentation. SwiftUI cancels a pending
/// replacement when a newer tool arrives or the wing leaves the view tree.
/// The camera shoulder and its hit region never participate in this animation.
struct IslandLiveActivityView: View {
    let activity: IslandLiveActivity
    let snapshot: IslandActivitySnapshot
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: IslandLiveGlyph

    init(activity: IslandLiveActivity, snapshot: IslandActivitySnapshot, active: Bool = true) {
        self.activity = activity; self.snapshot = snapshot; self.active = active
        _displayed = State(initialValue: IslandLiveGlyph(activity))
    }

    private var desired: IslandLiveGlyph { IslandLiveGlyph(activity) }
    var body: some View {
        ZStack {
            if desired.kind == .listening || desired.kind == .speaking {
                // Capture/playback follow their actual owners directly. A
                // TimelineView must not inherit an outgoing tool's transition
                // opacity when audio starts after a hidden finalization gap.
                IslandSignal(snapshot: snapshot)
                    .id(desired.kind)
                    .transition(.identity)
            } else {
                glyph(displayed)
                    .id(displayed)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)))
            }
        }
        .frame(width: 20, height: 20)
        .clipped()
        .foregroundStyle(activity.requiresAttention ? IslandNotchStyle.attention : IslandNotchStyle.text)
        .task(id: desired) {
            guard displayed != desired else { return }
            // Tool chains often publish several intermediate identities in the
            // same short interval. Keep only the latest; requests bypass dwell.
            if desired.kind != .attention && desired.kind != .listening && desired.kind != .speaking && !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let audio = desired.kind == .listening || desired.kind == .speaking
            withAnimation(reduceMotion || !active || audio ? nil : .easeInOut(duration: 0.34)) {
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
        case .listening, .speaking:
            IslandSignal(snapshot: snapshot)
        case .working, .stopping:
            if active && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    loading(rotation: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) * 300)
                }
            } else { loading(rotation: 0) }
        case .tool where glyph.symbol == "terminal":
            TerminalActivityGlyph(active: active && !reduceMotion)
        case .tool where glyph.symbol == "magnifyingglass":
            SearchActivityGlyph(active: active && !reduceMotion)
        case .tool, .attention:
            Image(systemName: glyph.symbol).font(.system(size: 14, weight: .medium))
                .frame(width: 18, height: 18)
        }
    }

    private func loading(rotation: Double) -> some View {
        Circle().trim(from: 0.12, to: 0.86)
            .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .frame(width: 13, height: 13)
            .rotationEffect(.degrees(rotation))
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

/// A tiny terminal follows the SF Symbol silhouette, using SF's chevron plus a
/// blinking insertion cursor. The periodic view exists only for active work.
private struct TerminalActivityGlyph: View {
    let active: Bool
    var body: some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 24)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                // A brief, small rock once per four seconds; the glyph remains
                // inside its fixed clipping box and never shifts the shell.
                let phase = time.truncatingRemainder(dividingBy: 4)
                let rock = phase < 0.6 ? sin(phase / 0.6 * .pi * 4) * 1.5 * sin(phase / 0.6 * .pi) : 0
                terminal(cursorVisible: Int(time / 0.65).isMultiple(of: 2))
                    .rotationEffect(.degrees(rock))
            }
        } else { terminal(cursorVisible: true) }
    }
    private func terminal(cursorVisible: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.5).stroke(lineWidth: 1.1).frame(width: 17, height: 13)
            HStack(alignment: .bottom, spacing: 2) {
                Image(systemName: "chevron.right").font(.system(size: 6.5, weight: .semibold))
                Capsule().frame(width: 4, height: 1).opacity(cursorVisible ? 1 : 0)
            }.offset(y: 0.5)
        }.frame(width: 18, height: 18)
    }
}

/// The moving highlight is masked to the SF Symbol, never painted across the
/// notch. Only an active search mounts a periodic view; reduced motion is static.
private struct SearchActivityGlyph: View {
    let active: Bool
    private var icon: some View {
        Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium))
            .frame(width: 18, height: 18)
    }
    var body: some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 24)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.8) / 2.8
                icon.opacity(0.7).overlay {
                    LinearGradient(colors: [.clear, .white.opacity(0.95), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 10, height: 28).rotationEffect(.degrees(25))
                        .offset(x: phase * 40 - 20)
                        .frame(width: 18, height: 18)
                        .mask(icon)
                }
            }
        } else { icon }
    }
}
