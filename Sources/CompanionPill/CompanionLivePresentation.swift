import AppKit
import SwiftUI

/// The original cursor pill remains the visible shell and activity indicator.
/// Its eyes and error outline now use the independent state/motion engine.
/// The model is owned by the panel controller and is never reconstructed for
/// microphone packets or streaming Codex tokens.
@MainActor
final class CompanionLivePresentation: ObservableObject {
    @Published private(set) var voice = VoiceDisplay()
    @Published private(set) var agent = CodexAgentDisplay()
    let motion = PillMotionDirector()
    private var audioPlaying = false

    var active: Bool { voice.microphoneActive || agent.isVisible || audioPlaying }
    var status: String { audioPlaying ? "Speaking" : (agent.isVisible ? agent.heading : voice.title) }

    func update(voice: VoiceDisplay, agent: CodexAgentDisplay) {
        if self.voice != voice { self.voice = voice }
        if self.agent != agent { self.agent = agent }
        let phase: PillPhase
        switch voice.phase {
        case .failed: phase = .error
        case .listening: phase = .listening
        case .preparing, .finalizing: phase = .idle
        case .idle, .demo, .ready:
            phase = agent.phase == .failed ? .error : .idle
        }
        // Only genuine audio playback activates Speaking, not Codex text deltas.
        motion.setPhase(audioPlaying ? .speaking : phase)
        motion.signalLevel = audioPlaying ? 0.55 : (phase == .listening
            ? min(1, max(0, Double(voice.signalLevel))) : 0)
    }

    func setSpeakingAudio(active: Bool, level: Double = 0) {
        audioPlaying = active
        if active {
            motion.setPhase(.speaking)
            motion.signalLevel = min(1, max(0, level))
        } else {
            update(voice: voice, agent: agent)
        }
    }
}

/// Preserve the pre-existing small charcoal capsule and teal status indicator
/// while adopting the new eyes, liquid four-bar morph, and red Signal Break.
/// This view deliberately uses the old 56×30 pointer-follow footprint.
struct CompanionCompactCharacter: View {
    @ObservedObject var presentation: CompanionLivePresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let charcoal = Color(red: 0.11, green: 0.13, blue: 0.16)
    private let teal = Color(red: 0.40, green: 0.84, blue: 0.82)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            Canvas { context, size in
                let pose = presentation.motion.channels(
                    at: timeline.date.timeIntervalSinceReferenceDate,
                    reduceMotion: reduceMotion)
                let bounds = CGRect(origin: .zero, size: size)
                let shell = Path(roundedRect: bounds.insetBy(dx: 0.45, dy: 0.45),
                                 cornerRadius: bounds.height / 2)
                context.fill(shell, with: .color(charcoal))
                let border = pose.signalBreak > 0.01
                    ? brokenBorder(in: bounds.insetBy(dx: 0.55, dy: 0.55),
                                   fraction: pose.signalBreak)
                    : shell
                context.stroke(border,
                               with: .color(pose.signalBreak > 0.01
                                            ? pose.border.color : .white.opacity(0.25)),
                               lineWidth: pose.signalBreak > 0.01 ? 1.2 : 0.75)

                let eyes = PillEyeResolver.eyes(pose: pose,
                    at: timeline.date.timeIntervalSinceReferenceDate,
                    signal: presentation.motion.signalLevel,
                    reduceMotion: reduceMotion)
                // Original cursor status pill width is 56 pt; source character
                // geometry is 58×27. Center rather than resizing eye shapes.
                for eye in eyes {
                    let rect = CGRect(
                        x: eye.x - eye.width / 2 - 1,
                        y: eye.y - eye.height / 2 + 1.5,
                        width: eye.width, height: eye.height)
                    context.fill(Path(roundedRect: rect,
                                      cornerRadius: min(rect.width, rect.height) / 2),
                                 with: .color(CompanionPillTokens.eyeColor))
                }
                let bridgeStrength = PillEyeResolver.bridgeStrength(morph: pose.speakingMorph)
                if bridgeStrength > 0.01 {
                    for pair in [0, 2] {
                        context.fill(PillLiquidBridge.path(
                            left: eyes[pair], right: eyes[pair + 1],
                            thickness: bridgeStrength,
                            offset: CGSize(width: -1, height: 1.5)),
                            with: .color(CompanionPillTokens.eyeColor))
                    }
                }
                // Incoming audio has a different signal from outgoing four
                // bars: two understated receiving curves within the old shell.
                if pose.attention > 0.01 {
                    for i in 0..<2 {
                        let x = CGFloat(6 + i * 4)
                        var mark = Path()
                        mark.move(to: CGPoint(x: x + 2, y: 9))
                        mark.addQuadCurve(to: CGPoint(x: x + 2, y: 21),
                            control: CGPoint(x: x - 1, y: 15))
                        context.stroke(mark,
                            with: .color(.white.opacity(pose.attention * (i == 0 ? 0.5 : 0.3))),
                            style: StrokeStyle(lineWidth: 0.75, lineCap: .round))
                    }
                }
                if pose.errorDecoration > 0.01 {
                    let red = PillRGB.errorRed.color.opacity(pose.errorDecoration)
                    for (a, b) in [
                        (CGPoint(x: 43, y: 5), CGPoint(x: 46, y: 2)),
                        (CGPoint(x: 47, y: 9), CGPoint(x: 51, y: 8))
                    ] {
                        var mark = Path()
                        mark.move(to: a); mark.addLine(to: b)
                        context.stroke(mark, with: .color(red),
                            style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    }
                }
                // The original status dot remains independent of expression.
                if presentation.active {
                    context.fill(Path(ellipseIn: CGRect(x: size.width - 12,
                                                        y: 4, width: 5, height: 5)),
                                 with: .color(pose.signalBreak > 0.5
                                    ? PillRGB.errorRed.color : teal))
                }
            }
        }
        .frame(width: PillFollowGeometry.compactSize.width,
               height: PillFollowGeometry.compactSize.height)
        .accessibilityLabel("Companion: \(presentation.status). Press Control Shift P to expand")
    }

    private func brokenBorder(in rect: CGRect, fraction: Double) -> Path {
        // An actual gap (not a painted mask), still confined to the old capsule.
        let r = rect.height / 2
        let k = r * 0.55228475
        let midpoint = rect.maxX - r - 3
        let gap = CGFloat(1.8 * fraction)
        var p = Path()
        p.move(to: CGPoint(x: midpoint + gap, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.midY),
            control1: CGPoint(x: rect.maxX - r + k, y: rect.minY),
            control2: CGPoint(x: rect.maxX, y: rect.midY - k))
        p.addCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY),
            control1: CGPoint(x: rect.maxX, y: rect.midY + k),
            control2: CGPoint(x: rect.maxX - r + k, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.minX, y: rect.midY),
            control1: CGPoint(x: rect.minX + r - k, y: rect.maxY),
            control2: CGPoint(x: rect.minX, y: rect.midY + k))
        p.addCurve(to: CGPoint(x: rect.minX + r, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.midY - k),
            control2: CGPoint(x: rect.minX + r - k, y: rect.minY))
        p.addLine(to: CGPoint(x: midpoint - gap, y: rect.minY))
        return p
    }
}
