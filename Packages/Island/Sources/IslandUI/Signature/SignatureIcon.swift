import SwiftUI

/// The two easing curves shared by the design studies (Design/study.css).
public enum SignatureMotion {
    public static func arrive(_ seconds: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: seconds) }
    public static func spring(_ seconds: Double) -> Animation { .timingCurve(0.3, 1.36, 0.45, 1, duration: seconds) }
    static let out = UnitCurve.bezier(startControlPoint: .init(x: 0.2, y: 0.8), endControlPoint: .init(x: 0.2, y: 1))
}

struct SignatureControlEngaged: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var signatureControlEngaged: Bool {
        get { self[SignatureControlEngaged.self] }
        set { self[SignatureControlEngaged.self] = newValue }
    }
}

/// Shared vector artwork and motion keep the reference page and native controls in step.
public struct SignatureIcon: View {
    public enum Name: String, CaseIterable {
        case thinking, terminal, search, pointer, file, tool, skill, scrollDown, mic, speak, mute, pause, stop
        case copy, compose, send, plus, history, lock, question, folder, window, image, screenshot, settings, hide, check, chevron, close
        case penStroke, waitCursor, waitMatched, typeText, insertCaret, keycap, copyDone, canvas

        public init(toolSymbol: String) {
            switch toolSymbol {
            case "terminal": self = .terminal
            case "magnifyingglass": self = .search
            case "cursorarrow", "cursorarrow.click": self = .pointer
            case "doc.text": self = .file
            case "photo": self = .image
            case "lock.shield": self = .lock
            case "pencil.tip", "scribble", "sparkles": self = .penStroke
            case "wait.cursor": self = .waitCursor
            case "wait.matched": self = .waitMatched
            case "keyboard", "text.cursor": self = .typeText
            case "arrow.down.to.line", "arrow.down": self = .insertCaret
            case "command": self = .keycap
            case "doc.on.clipboard": self = .copyDone
            case "rectangle.3.group", "canvas": self = .canvas
            default: self = .tool
            }
        }

        /// Maps a cue symbol to a bespoke SignatureIcon when one owns its presentation.
        static func cueIcon(for symbol: String) -> Name? {
            switch symbol {
            case "doc.on.clipboard": return .copyDone
            case "arrow.down", "arrow.down.to.line": return .insertCaret
            case "cursorarrow", "cursorarrow.click": return .pointer
            case "keyboard", "text.cursor": return .typeText
            case "command": return .keycap
            case "pencil.tip", "scribble", "sparkles": return .penStroke
            case "wait.cursor": return .waitCursor
            case "wait.matched": return .waitMatched
            case "rectangle.3.group", "canvas": return .canvas
            default: return nil
            }
        }
    }
    struct Part {
        let path: Path
        let active: Bool
        let filled: Bool
        let stroke: CGFloat
        let opacity: Double
        var anchor: UnitPoint? = nil
    }
    let name: Name
    let live: Bool
    let engagedOverride: Bool?
    let size: CGFloat
    @State private var start = Date()
    @Environment(\.signatureControlEngaged) private var engaged
    @Environment(\.accessibilityReduceMotion) private var reduced
    public init(_ name: Name, live: Bool = false, engaged: Bool? = nil, size: CGFloat = 16) {
        self.name = name; self.live = live; self.engagedOverride = engaged; self.size = size
    }
    @ViewBuilder
    public var body: some View {
        let isEngaged = engagedOverride ?? engaged
        switch name {
        case .search:
            SignatureSearchIcon(live: live, engaged: isEngaged, size: size).accessibilityHidden(true)
        case .thinking:
            SignatureThinkingIcon(live: live, engaged: isEngaged, size: size)
        case .pointer:
            SignaturePointerIcon(live: live, engaged: isEngaged, size: size)
        case .terminal:
            SignatureTerminalIcon(live: live, engaged: isEngaged, size: size)
        case .file:
            SignatureFileIcon(live: live, engaged: isEngaged, size: size)
        case .tool:
            SignatureToolIcon(live: live, engaged: isEngaged, size: size)
        case .send:
            SignatureSendIcon(engaged: engagedOverride, size: size)
        case .copy:
            SignatureCopyIcon(engaged: engagedOverride, copied: false, size: size)
        case .copyDone:
            SignatureCopyCueIcon(size: size)
        case .screenshot:
            SignatureScreenshotIcon(live: live, engaged: isEngaged, size: size)
        case .penStroke:
            SignaturePenStrokeIcon(live: live, engaged: isEngaged, size: size)
        case .waitCursor:
            SignatureWaitIcon(live: live, matched: false, size: size)
        case .waitMatched:
            SignatureWaitIcon(live: true, matched: true, size: size)
        case .typeText:
            SignatureTypeIcon(live: live, engaged: isEngaged, size: size)
        case .insertCaret:
            SignatureInsertIcon(live: live, size: size)
        case .keycap:
            SignatureKeycapIcon(live: live, engaged: isEngaged, size: size)
        case .canvas:
            SignatureCanvasIcon(live: live, engaged: isEngaged, size: size)
        default:
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !live || reduced)) { context in
                let time = live && !reduced ? max(0, context.date.timeIntervalSince(start)) : 0
                Self.frame(name, time: time, live: live, engaged: isEngaged, reduced: reduced)
            }
            .frame(width: 16, height: 16)
            .scaleEffect(size / 16.0)
            .frame(width: size, height: size)
            .animation(reduced || live ? nil : SignatureMotion.spring(0.42), value: isEngaged)
            .onChange(of: live) { _, playing in if playing { start = Date() } }
            .accessibilityHidden(true)
        }
    }
    @ViewBuilder
    static func frame(_ name: Name, time: Double, live: Bool, engaged: Bool, reduced: Bool, size: CGFloat = 16) -> some View {
        switch name {
        case .search:
            SignatureSearchIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .thinking:
            SignatureThinkingIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .pointer:
            SignaturePointerIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .terminal:
            SignatureTerminalIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .file:
            SignatureFileIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .tool:
            SignatureToolIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .penStroke:
            SignaturePenStrokeIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .waitCursor:
            SignatureWaitIcon.frame(time: time, live: live, matched: false, reduced: reduced, size: size)
        case .waitMatched:
            SignatureWaitIcon.frame(time: time, live: true, matched: true, reduced: reduced, size: size)
        case .typeText:
            SignatureTypeIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .insertCaret:
            SignatureInsertIcon.frame(time: time, live: live, reduced: reduced, size: size)
        case .keycap:
            SignatureKeycapIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        case .canvas:
            SignatureCanvasIcon.frame(time: time, live: live, engaged: engaged, reduced: reduced, size: size)
        default:
            ZStack {
                ForEach(Array(artwork(name).enumerated()), id: \.offset) { index, part in
                    let pose = pose(name, part: part, index: index, time: time, live: live, engaged: engaged, reduced: reduced)
                    part.path.fill(.primary).opacity(part.filled ? 1 : 0)
                        .overlay(part.path.stroke(.primary, style: StrokeStyle(lineWidth: part.stroke, lineCap: .round, lineJoin: .round)))
                        .scaleEffect(x: pose.sx, y: pose.sy, anchor: anchor(part))
                        .rotationEffect(.degrees(pose.angle), anchor: name == .history ? .center : anchor(part))
                        .offset(x: pose.x, y: pose.y).opacity(part.opacity * pose.opacity)
                }
            }.frame(width: 16, height: 16)
        }
    }
    private static func anchor(_ part: Part) -> UnitPoint {
        if let anchor = part.anchor { return anchor }
        let rect = part.path.boundingRect
        return .init(x: rect.midX / 16, y: rect.midY / 16)
    }
    struct Pose: Equatable { var x = 0.0, y = 0.0, sx = 1.0, sy = 1.0, angle = 0.0, opacity = 1.0 }
    struct Motion {
        struct Frame { let time: Double; let pose: Pose }
        let duration: Double
        let hover: Pose
        let frames: [Frame]
        func sample(_ time: Double) -> Pose {
            let t = max(0, time).truncatingRemainder(dividingBy: duration) / duration
            return Self.sample(frames, at: t, curve: SignatureMotion.out)
        }
        static func sample(_ frames: [Frame], at time: Double, curve: UnitCurve = .linear) -> Pose {
            guard let end = frames.firstIndex(where: { $0.time > time }) else { return frames.last?.pose ?? .init() }
            guard end > 0 else { return frames[0].pose }
            let a = frames[end - 1], b = frames[end]
            let progress = curve.value(at: (time - a.time) / (b.time - a.time))
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * progress }
            return Pose(x: mix(a.pose.x, b.pose.x), y: mix(a.pose.y, b.pose.y),
                        sx: mix(a.pose.sx, b.pose.sx), sy: mix(a.pose.sy, b.pose.sy),
                        angle: mix(a.pose.angle, b.pose.angle), opacity: mix(a.pose.opacity, b.pose.opacity))
        }
    }
    static func pose(_ name: Name, part: Part, index: Int, time: Double, live: Bool, engaged: Bool, reduced: Bool) -> Pose {
        guard part.active, !reduced else { return .init() }
        if let motion = motion(name, part: index) {
            return live ? motion.sample(time) : engaged ? motion.hover : .init()
        }
        var p = Pose()
        if live {
            switch name {
            case .terminal: p.opacity = time.truncatingRemainder(dividingBy: 1.1) < 0.55 ? 1 : 0
            case .speak:
                let t = time.truncatingRemainder(dividingBy: 0.9) / 0.45
                p.sy = 1 + 0.28 * SignatureMotion.out.value(at: t < 1 ? t : 2 - t)
            default: break
            }
            return p
        }
        guard engaged else { return p }
        switch name {
        case .terminal: p.x = 1.6
        case .lock: p.angle = 90
        case .mic: p.sy = 1.12
        case .speak, .mute: p.sy = 1.22
        case .pause: p.sy = 0.62
        case .stop: p.sx = 0.84; p.sy = 0.84
        case .compose: p.x = -1.3; p.y = 1.3
        case .plus: p.sy = 1.16
        case .history: p.angle = -55
        case .question: p.y = -1
        case .folder, .window: p.sx = 1.4
        case .image: p.y = -1.2
        case .hide: p.x = 1.5
        case .settings: p.x = index == 1 ? -3.2 : 3.2
        case .thinking, .search, .pointer, .file, .tool, .skill, .scrollDown, .copy, .copyDone, .send, .check, .chevron, .close, .screenshot, .penStroke, .waitCursor, .waitMatched, .typeText, .insertCaret, .keycap, .canvas: break
        }
        return p
    }
}

/// Reusable identity-to-action class, kept separate from stable attachment icons.
public struct SignatureActionIcon: View {
    let identity: SignatureIcon.Name
    let action: SignatureIcon.Name
    @Environment(\.signatureControlEngaged) private var engaged
    @Environment(\.accessibilityReduceMotion) private var reduced
    public init(_ identity: SignatureIcon.Name, action: SignatureIcon.Name) {
        self.identity = identity; self.action = action
    }
    public var body: some View {
        ZStack {
            SignatureIcon(identity, engaged: false).opacity(engaged ? 0 : 1)
                .scaleEffect(reduced || !engaged ? 1 : 0.72)
            SignatureIcon(action, engaged: false).opacity(engaged ? 1 : 0)
                .scaleEffect(reduced || engaged ? 1 : 0.72)
        }
        .frame(width: 16, height: 16).accessibilityHidden(true)
        .animation(reduced ? nil : SignatureMotion.arrive(0.22), value: engaged)
    }
}

public struct SignatureButtonStyle: ButtonStyle {
    public enum Treatment { case quiet, secondary, solid, danger }
    var treatment: Treatment
    var selected: Bool
    var ink: Color
    var ground: Color
    var focused: Bool
    var cornerRadius: CGFloat
    public init(_ treatment: Treatment = .quiet, selected: Bool = false,
                ink: Color = Color(nsColor: IslandDesignTokens.signatureInk), ground: Color = .black,
                focused: Bool = false, cornerRadius: CGFloat = 9) {
        self.treatment = treatment; self.selected = selected; self.ink = ink; self.ground = ground
        self.focused = focused; self.cornerRadius = cornerRadius
    }
    public func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, treatment: treatment, selected: selected, ink: ink, ground: ground,
              focused: focused, cornerRadius: cornerRadius)
    }
    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let treatment: Treatment
        let selected: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced
        let ink: Color
        let ground: Color
        let focused: Bool
        let cornerRadius: CGFloat
        var body: some View {
            configuration.label
                .foregroundStyle(treatment == .solid ? ground : treatment == .danger ? Color(nsColor: IslandDesignTokens.signatureFailure) : ink)
                .background(background, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius).stroke(ink.opacity(hovered && enabled && treatment == .solid ? 0.16 : 0), lineWidth: 3).padding(-1.5))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius + 2).stroke(ink.opacity(focused && enabled ? 1 : 0), lineWidth: 1.5).padding(-2))
                .opacity(enabled ? 1 : 0.32)
                .scaleEffect(configuration.isPressed && !reduced ? 0.94 : 1)
                .environment(\.signatureControlEngaged, enabled && (hovered || focused || configuration.isPressed))
                .onHover { hovered = $0 }
                .animation(reduced ? nil : SignatureMotion.spring(0.3), value: configuration.isPressed)
                .animation(reduced ? nil : SignatureMotion.arrive(0.18), value: hovered)
        }
        private var background: Color {
            switch treatment {
            case .solid: ink
            case .secondary: ink.opacity(hovered && enabled ? 0.15 : 0.08)
            case .danger: Color(nsColor: IslandDesignTokens.signatureFailure).opacity(hovered && enabled ? 0.2 : 0.16)
            case .quiet: ink.opacity(selected || ((hovered || focused) && enabled) ? 0.08 : 0)
            }
        }
    }
}
