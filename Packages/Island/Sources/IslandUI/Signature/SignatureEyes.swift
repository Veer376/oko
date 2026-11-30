import SwiftUI
import IslandCore

/// Something that just happened, for the eyes to act out once. `id` names the
/// event, so a redraw does not replay it. `standing` marks an outcome that stays
/// true long after it happened (a finished turn): eyes that could not be seen
/// when it happened do not act it out later.
public struct SignatureEyeOutcome: Equatable, Sendable {
    public let act: SignatureEyeAct
    public let id: String
    public let standing: Bool
    public init(_ act: SignatureEyeAct, id: String, standing: Bool = false) { self.act = act; self.id = id; self.standing = standing }
}

/// The mark, alive. One view at every size: under about 20 points per eye it
/// switches to the heavier small-size drawing on its own.
///
/// The view only says what is true (`state`, a real `level`, the running `tool`,
/// a `signal`, what just happened); the rig decides how the eyes move. It
/// animates only while mounted and `active`.
public struct SignatureEyes: View {
    private let state: SignatureEyeState
    private let level: Double?
    private let tool: SignatureEyeGesture?
    private let signal: SignatureEyeSignal?
    private let outcome: SignatureEyeOutcome?
    private let color: Color
    private let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rig = Rig()

    public init(state: SignatureEyeState = .idle, level: Double? = nil, tool: SignatureEyeGesture? = nil,
                signal: SignatureEyeSignal? = nil, outcome: SignatureEyeOutcome? = nil,
                color: Color = Color(nsColor: IslandDesignTokens.signatureInk), active: Bool = true) {
        self.state = state; self.level = level; self.tool = tool; self.signal = signal; self.outcome = outcome
        self.color = color; self.active = active
    }

    public var body: some View {
        // Captured once: a redraw must not read view state from inside the renderer.
        let rig = rig, color = color, active = active
        let facts = Facts(state: state, level: level, tool: tool, signal: signal, outcome: outcome, reduced: reduceMotion)
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { context in
            Canvas { graphics, size in
                let now = context.date.timeIntervalSinceReferenceDate
                rig.layout = .init(width: max(1, size.width - 2 * Self.bleed), height: max(1, size.height - 2 * Self.bleed))
                rig.sync(facts, active: active, now: now)
                rig.engine.update(at: now)
                Self.draw(rig.engine, in: &graphics, size: size, color: color)
            }
            // Glances, nods and a drifting z travel past the layout box; let them.
            .padding(-Self.bleed)
        }
        .onContinuousHover { phase in
            guard active, !reduceMotion else { return }
            switch phase {
            case .active(let point):
                rig.engine.setPointer(x: (point.x - rig.layout.width / 2) / (rig.layout.width * 0.9),
                                      y: (point.y - rig.layout.height / 2) / (rig.layout.height * 1.1))
            case .ended: rig.engine.clearPointer()
            }
        }
        .accessibilityHidden(true)
    }

    private static let bleed: CGFloat = 8
    /// Rig units a view frames at rest: sized for the capsule pair (184 units wide) and classic pair alike.
    private static let microBox = CGSize(width: 208, height: 136), displayBox = CGSize(width: 276, height: 196)

    static func optical(for size: CGSize) -> (optical: SignatureEyeOptical, scale: CGFloat) {
        let small = min(size.width / microBox.width, size.height / microBox.height)
        if 100 * small < 20 { return (.micro, small) }
        return (.display, min(size.width / displayBox.width, size.height / displayBox.height))
    }

    static func draw(_ engine: SignatureEyesEngine, in graphics: inout GraphicsContext, size: CGSize, color: Color) {
        let layout = CGSize(width: max(1, size.width - 2 * bleed), height: max(1, size.height - 2 * bleed))
        let (optical, scale) = optical(for: layout)
        func place(_ point: SignatureEyePoint) -> CGPoint {
            CGPoint(x: size.width / 2 + point.x * scale, y: size.height / 2 + point.y * scale)
        }
        let frame = engine.frame(optical)
        // Plain ink, or the signal light: one field fixed to the notch that both eyes are cut from.
        let ink: GraphicsContext.Shading = engine.light().map { stops in
            .linearGradient(Gradient(stops: stops.map {
                .init(color: Color(red: $0.red / 255, green: $0.green / 255, blue: $0.blue / 255), location: min(1, max(0, $0.at)))
            }), startPoint: place(SignatureEyesEngine.lightAxis.from), endPoint: place(SignatureEyesEngine.lightAxis.to))
        } ?? .color(color)
        for eye in frame.eyes {
            guard let eye, eye.alpha > 0.002 else { continue }
            var layer = graphics
            if let window = eye.window, window.count >= 3 { layer.clip(to: polygon(window.map(place))) }
            layer.opacity = eye.alpha
            layer.fill(path(eye, place: place), with: ink)
        }
        for mark in frame.marks where mark.points.count >= 2 && mark.alpha > 0.002 {
            var line = Path()
            line.addLines(mark.points.map(place))
            graphics.stroke(line, with: .color(color.opacity(mark.alpha)),
                            style: StrokeStyle(lineWidth: mark.width * scale, lineCap: .round, lineJoin: .round))
        }
    }

    /// One eye as a path, filled with the nonzero rule: its loops overlap on purpose.
    static func path(_ eye: SignatureEyeShape, place: (SignatureEyePoint) -> CGPoint) -> Path {
        var path = Path()
        for loop in eye.loops where loop.points.count >= 3 {
            let points = loop.points.map(place)
            if loop.round { path.addPath(curve(points)) } else { path.addPath(polygon(points)) }
        }
        return path
    }

    private static func polygon(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }

    /// A closed curve through the midpoints of a loop, bending at its points: no corners at any size.
    private static func curve(_ points: [CGPoint]) -> Path {
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var path = Path()
        path.move(to: mid(points[points.count - 1], points[0]))
        for (index, point) in points.enumerated() {
            path.addQuadCurve(to: mid(point, points[(index + 1) % points.count]), control: point)
        }
        path.closeSubpath()
        return path
    }

    /// Everything the host says is true right now.
    struct Facts: Equatable {
        var state = SignatureEyeState.idle
        var level: Double?
        var tool: SignatureEyeGesture?
        var signal: SignatureEyeSignal?
        var outcome: SignatureEyeOutcome?
        var reduced = false
    }

    /// The view is a value; the rig has to outlive each redraw.
    final class Rig {
        /// How long a request goes unanswered before the eyes nod off beside it.
        static let patience: TimeInterval = 45
        /// Give a tool time to read, including the pointer's first press.
        private static let minimumToolDuration: TimeInterval = 0.6
        let engine = SignatureEyesEngine()
        var layout = CGSize(width: 23, height: 16)
        private var state: SignatureEyeState?
        private var reduced: Bool?
        private var askedAt: TimeInterval?
        private var toolHeldUntil: TimeInterval = -.infinity
        private var seen: [String] = []
        private var shown = false

        func sync(_ facts: Facts, active: Bool, now: TimeInterval) {
            if reduced != facts.reduced { reduced = facts.reduced; engine.setReducedMotion(facts.reduced) }
            engine.setLevel(facts.level)
            syncTool(facts, active: active, now: now)
            engine.setSignal(facts.signal)
            var state = facts.state
            if state == .access || state == .question {
                let since = askedAt ?? now
                askedAt = since
                if now - since > Self.patience { state = .drowsy }
            } else { askedAt = nil }
            // Compared with what was last asked for, not with the rig's own state:
            // a failure plays once and settles, even while the failure remains.
            // Setting a state cuts off an act. Let the current insert cue finish
            // across ordinary phase changes, but yield to capture, requests and errors.
            let playingInsert = engine.act == .lookDown
            let finishingInsert = playingInsert && active && !facts.reduced &&
                facts.outcome?.id == seen.last && [.idle, .loading, .working, .speaking].contains(state)
            if !finishingInsert && (self.state != state || playingInsert) {
                let mounting = self.state == nil
                self.state = state; engine.setState(state)
                if mounting && state == .sleep { engine.advance(0.6) } // eyes that mount asleep are already asleep
            }
            if let outcome = facts.outcome, !seen.contains(outcome.id) {
                if outcome.standing && !(active && shown) { remember(outcome.id) }
                else if active { remember(outcome.id); engine.play(outcome.act) }
            }
            if active { shown = true }
        }

        private func syncTool(_ facts: Facts, active: Bool, now: TimeInterval) {
            guard active, facts.state == .working, !facts.reduced else {
                engine.setTool(nil)
                toolHeldUntil = -.infinity
                return
            }
            guard now >= toolHeldUntil, facts.tool != engine.tool else { return }
            engine.setTool(facts.tool)
            if facts.tool != nil { toolHeldUntil = now + Self.minimumToolDuration }
        }

        private func remember(_ id: String) {
            seen.append(id)
            if seen.count > 8 { seen.removeFirst() }
        }
    }
}

public extension SignatureEyeState {
    /// What the eyes should say for a snapshot. Capture and playback are facts
    /// from their owners, so they win over the phase label.
    init(_ snapshot: IslandActivitySnapshot) {
        if snapshot.microphoneActive || snapshot.phase == .listening { self = .listening; return }
        if snapshot.playbackActive || snapshot.phase == .speaking { self = .speaking; return }
        switch snapshot.phase {
        case .failed: self = .failing
        case .working: self = .working
        case .preparingMicrophone: self = .perk
        case .transcribing: self = .transcribing
        case .preparing, .connecting, .preparingSpeech: self = .loading
        case .stopping: self = .stopping
        case .awaitingInput: self = snapshot.requestPrompt?.kind == .question ? .question : .access
        case .idle, .listening, .speaking, .waiting, .completed, .interrupted: self = .idle
        }
    }
}

public extension SignatureEyeGesture {
    /// The running tool chooses how the eyes work. A tool with no gesture of its own thinks.
    init?(toolSymbol: String) {
        switch toolSymbol {
        case "terminal", "keyboard", "text.cursor": self = .type
        case "magnifyingglass": self = .search
        case "cursorarrow", "cursorarrow.click": self = .point
        case "doc.text", "pencil.tip", "scribble", "sparkles": self = .write
        case "gearshape", "command": self = .run
        default: return nil
        }
    }
}

public extension SignatureEyeOutcome {
    /// What a cue says just happened: text put where the cursor was, a stop, an answer.
    init?(_ cue: IslandHeaderCue) {
        guard cue.severity != .failure, !cue.requiresAttention, !cue.warns else { return nil }
        switch cue.indicator {
        case .application: self.init(.lookDown, id: cue.id)
        case .symbol("arrow.down"), .symbol("arrow.down.to.line"): self.init(.lookDown, id: cue.id)
        case .symbol("stop.fill"): self.init(.interrupted, id: cue.id)
        case .symbol("wait.matched"), .symbol("doc.on.clipboard"): self.init(.done, id: cue.id)
        case .symbol: if cue.severity == .completion { self.init(.done, id: cue.id) } else { return nil }
        case .wake: self.init(.wake, id: cue.id)
        }
    }

    /// How a turn ended. It stays true until the next turn, so it is `standing`.
    init?(_ snapshot: IslandActivitySnapshot) {
        switch snapshot.phase {
        case .completed: self.init(.done, id: "\(snapshot.id):completed", standing: true)
        case .interrupted: self.init(.interrupted, id: "\(snapshot.id):interrupted", standing: true)
        default: return nil
        }
    }
}
