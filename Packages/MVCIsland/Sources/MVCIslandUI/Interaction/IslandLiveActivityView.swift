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
        case .working:
            if glyph.symbol == "circle.dotted", snapshot.phase == .working {
                QuietWorkGlyph(active: active && !reduceMotion)
            } else if active && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    loading(rotation: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) * 300)
                }
            } else { loading(rotation: 0) }
        case .stopping:
            if active && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    loading(rotation: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) * 300)
                }
            } else { loading(rotation: 0) }
        case .tool where glyph.symbol == "terminal":
            TerminalActivityGlyph(active: active && !reduceMotion)
        case .tool where glyph.symbol == "magnifyingglass":
            SearchActivityGlyph(active: active && !reduceMotion)
        case .tool where glyph.symbol == "cursorarrow":
            PointerActivityGlyph(active: active && !reduceMotion)
        case .tool where glyph.symbol == "gearshape":
            GenericToolActivityGlyph(active: active && !reduceMotion)
        case .tool, .attention:
            Image(systemName: glyph.symbol).font(.system(size: 14, weight: .medium))
                .frame(width: 18, height: 18)
        }
    }

    private func loading(rotation: Double) -> some View {
        Circle().trim(from: 0.12, to: 0.86)
            .stroke(style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(width: 10, height: 10).opacity(0.5)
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
                terminal(cursorVisible: Int(time / 0.24).isMultiple(of: 2))
                    .rotationEffect(.degrees(rock))
            }
        } else { terminal(cursorVisible: true) }
    }
    private func terminal(cursorVisible: Bool) -> some View {
        ZStack {
            HStack(alignment: .bottom, spacing: 2) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                Capsule().frame(width: 4, height: 1.2).opacity(cursorVisible ? 1 : 0)
            }.offset(y: 0.5)
        }.frame(width: 18, height: 18)
    }
}

/// Rim and interior reflection share one measured lens geometry; the moving
/// band is clipped inside the glass, not to the hollow SF Symbol outline.
private struct SearchActivityGlyph: View {
    let active: Bool
    var body: some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                lens(phase: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.05) / 1.05)
            }
        } else { lens(phase: nil) }
    }
    private func lens(phase: Double?) -> some View {
        Canvas { context, _ in
            let glass = Path(ellipseIn: CGRect(x: 2, y: 2, width: 10, height: 10))
            context.fill(glass, with: .color(.white.opacity(0.07)))
            context.stroke(glass, with: .color(.white.opacity(0.8)), lineWidth: 1.4)
            var handle = Path(); handle.move(to: CGPoint(x: 11, y: 11)); handle.addLine(to: CGPoint(x: 15, y: 15))
            context.stroke(handle, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            if let phase {
                let x = phase * 24 - 6
                var reflection = context
                reflection.clip(to: Path(ellipseIn: CGRect(x: 2.8, y: 2.8, width: 8.4, height: 8.4)))
                var band = Path()
                band.move(to: CGPoint(x: x, y: 1)); band.addLine(to: CGPoint(x: x + 2.4, y: 1))
                band.addLine(to: CGPoint(x: x - 3.6, y: 13)); band.addLine(to: CGPoint(x: x - 6, y: 13)); band.closeSubpath()
                reflection.fill(band, with: .color(.white.opacity(0.72)))
                context.stroke(glass, with: .linearGradient(Gradient(colors: [.clear, .white, .clear]),
                    startPoint: CGPoint(x: x - 3, y: 0), endPoint: CGPoint(x: x + 3, y: 14)), lineWidth: 1.4)
            }
        }.frame(width: 18, height: 18)
    }
}

/// Abstract ongoing computation; never implies an unobserved tool or reasoning event.
private struct QuietWorkGlyph: View {
    let active: Bool
    var body: some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                marks(time: context.date.timeIntervalSinceReferenceDate)
            }
        } else { marks(time: 0) }
    }
    private func marks(time: Double) -> some View {
        HStack(spacing: 2.5) {
            ForEach(0..<3) { index in
                Circle().frame(width: 2.5, height: 2.5)
                    .opacity(active ? 0.3 + 0.25 * (sin(time * 5 - Double(index) * 0.9) + 1) : 0.55)
            }
        }.frame(width: 16, height: 16)
    }
}

/// Tailless cursor. Each bounded gesture returns to its origin, so randomized
/// movement/click variants join continuously without a timer or retained task.
private struct PointerActivityGlyph: View {
    let active: Bool
    @State private var seed = Double.random(in: 0..<10_000)
    var body: some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 24)) { context in
                pointer(time: context.date.timeIntervalSinceReferenceDate)
            }
        } else { pointer(time: 0) }
    }
    private func pointer(time: Double) -> some View {
        let elapsed = active ? time + seed : 0
        let cycle = floor(elapsed / 1.4)
        let phase = elapsed.truncatingRemainder(dividingBy: 1.4) / 1.4
        // Shuffle each three-gesture block so all motions occur, rather than
        // allowing random repeats to suppress clicks for a long stretch.
        let block = floor(cycle / 3)
        let shift = Int(abs(sin(block * 127.1 + seed) * 43758.5453).truncatingRemainder(dividingBy: 3))
        let variant = (Int(cycle.truncatingRemainder(dividingBy: 3)) + shift) % 3
        let envelope = active ? pow(sin(phase * .pi), 2) : 0
        let click = active && variant == 1 ? max(0, min(1, (phase - 0.55) / 0.4)) : 0
        let press = click > 0 && click < 0.3 ? sin(click / 0.3 * .pi) : 0
        let flex = active && variant == 2 ? sin(phase * .pi * 4) * envelope * 1.4 : 0
        return ZStack(alignment: .topLeading) {
            Circle().stroke(lineWidth: 0.8).frame(width: 3 + click * 9, height: 3 + click * 9)
                .offset(x: 3 - click * 4.5, y: 3 - click * 4.5)
                .opacity(click > 0 && click < 1 ? (1 - click) * 0.6 : 0)
            Path { path in
                path.move(to: CGPoint(x: 3, y: 2))
                path.addQuadCurve(to: CGPoint(x: 4 + flex, y: 14), control: CGPoint(x: 1, y: 0))
                path.addQuadCurve(to: CGPoint(x: 6 + flex, y: 14), control: CGPoint(x: 4.5 + flex, y: 16))
                path.addLine(to: CGPoint(x: 9, y: 10))
                path.addLine(to: CGPoint(x: 14, y: 9))
                path.addQuadCurve(to: CGPoint(x: 14, y: 7), control: CGPoint(x: 16, y: 8))
                path.closeSubpath()
            }.fill().scaleEffect(1 - press * 0.12, anchor: .topLeading)
                .rotationEffect(.degrees(variant == 2 ? sin(phase * .pi * 4) * envelope * 9 : 0), anchor: .topLeading)
        }
        .frame(width: 18, height: 18)
        .offset(x: variant == 0 ? sin(phase * .pi * 2) * envelope * 1.8 : 0,
                y: variant == 0 ? sin(phase * .pi * 4) * envelope * 1.2 : -press * 0.5)
    }
}

private struct GenericToolActivityGlyph: View {
    let active: Bool
    var body: some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                Image(systemName: "square.stack.3d.up").font(.system(size: 12, weight: .medium))
                    .opacity(0.55 + 0.2 * sin(context.date.timeIntervalSinceReferenceDate * 6))
            }
        } else {
            Image(systemName: "square.stack.3d.up").font(.system(size: 12, weight: .medium)).opacity(0.65)
        }
    }
}
