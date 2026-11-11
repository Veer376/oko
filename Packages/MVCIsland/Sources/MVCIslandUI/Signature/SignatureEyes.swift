import SwiftUI
import MVCIslandCore

/// The mark, alive. One view at every size: under about 20 points per eye it
/// switches to the heavier small-size drawing on its own.
///
/// The view only says what is true (`state`, an optional real `level`, the tool
/// in use); the rig decides how the eyes move. It animates only while mounted.
public struct SignatureEyes: View {
    private let state: SignatureEyeState
    private let level: Double?
    private let gesture: SignatureEyeGesture?
    private let color: Color
    private let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rig = Rig()

    public init(state: SignatureEyeState = .idle, level: Double? = nil, gesture: SignatureEyeGesture? = nil,
                color: Color = Color(nsColor: IslandDesignTokens.signatureInk), active: Bool = true) {
        self.state = state; self.level = level; self.gesture = gesture; self.color = color; self.active = active
    }

    public var body: some View {
        // Captured once: a redraw must not read view state from inside the renderer.
        let rig = rig, state = state, level = level, gesture = gesture, color = color, reduceMotion = reduceMotion
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { context in
            Canvas { graphics, size in
                rig.layout = .init(width: max(1, size.width - 2 * Self.bleed), height: max(1, size.height - 2 * Self.bleed))
                rig.sync(state: state, level: level, gesture: gesture, reduced: reduceMotion)
                rig.engine.update(at: context.date.timeIntervalSinceReferenceDate)
                Self.draw(rig.engine, in: &graphics, size: size, color: color)
            }
            // Glances, turns and dives travel past the layout box; let them.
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

    private static let bleed: CGFloat = 6
    /// Rig units a view frames at rest: the same boxes the website draws in.
    private static let microBox = CGSize(width: 156, height: 124), displayBox = CGSize(width: 250, height: 184)

    static func optical(for size: CGSize) -> (optical: SignatureEyeOptical, scale: CGFloat) {
        let small = min(size.width / microBox.width, size.height / microBox.height)
        if 100 * small < 20 { return (.micro, small) }
        return (.display, min(size.width / displayBox.width, size.height / displayBox.height))
    }

    private static func draw(_ engine: SignatureEyesEngine, in graphics: inout GraphicsContext, size: CGSize, color: Color) {
        let layout = CGSize(width: max(1, size.width - 2 * bleed), height: max(1, size.height - 2 * bleed))
        let (optical, scale) = optical(for: layout)
        let frame = engine.frame(optical)
        for (index, outline) in frame.outlines.enumerated() where outline.count >= 3 {
            var path = Path()
            path.addLines(outline.map { CGPoint(x: size.width / 2 + $0.x * scale, y: size.height / 2 + $0.y * scale) })
            path.closeSubpath()
            graphics.fill(path, with: .color(color.opacity(frame.alpha[index])))
        }
    }

    /// The view is a value; the rig has to outlive each redraw.
    private final class Rig {
        let engine = SignatureEyesEngine()
        var layout = CGSize(width: 23, height: 16)
        private var state: SignatureEyeState?
        private var gesture: SignatureEyeGesture?
        private var reduced: Bool?

        func sync(state: SignatureEyeState, level: Double?, gesture: SignatureEyeGesture?, reduced: Bool) {
            if self.reduced != reduced { self.reduced = reduced; engine.setReducedMotion(reduced) }
            engine.setLevel(level)
            // Compared with what was last asked for, not with the rig's own state:
            // a failure plays once and settles, even while the failure remains.
            if self.state != state { self.state = state; engine.setState(state) }
            if self.gesture != gesture {
                self.gesture = gesture
                if let gesture, state == .working { engine.play(gesture) }
            }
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
        case .preparing, .preparingMicrophone, .transcribing, .connecting, .preparingSpeech, .stopping: self = .loading
        case .awaitingInput: self = .asking
        case .idle, .listening, .speaking, .waiting, .completed, .interrupted: self = .idle
        }
    }
}

public extension SignatureEyeGesture {
    /// The running tool chooses how the eyes work. Unknown tools keep reading.
    init?(toolSymbol: String) {
        switch toolSymbol {
        case "terminal": self = .type
        case "magnifyingglass": self = .sweep
        case "cursorarrow": self = .dive
        default: return nil
        }
    }
}
