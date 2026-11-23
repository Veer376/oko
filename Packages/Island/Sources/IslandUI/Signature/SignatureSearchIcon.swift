import SwiftUI

/// The icon owns its playback. A hover plays one reflection; live search owns the loop.
struct SignatureSearchIcon: View {
    let live: Bool
    let engaged: Bool
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now
    @State private var hoverPlaying = false

    private var mode: Playback { reduced ? .still : live ? .live : engaged ? .hover : .still }
    private enum Playback { case still, hover, live }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: mode != .live && (mode != .hover || !hoverPlaying))) { context in
            Self.frame(time: context.date.timeIntervalSince(start), live: mode == .live,
                       engaged: mode == .hover && hoverPlaying, reduced: reduced, size: size)
        }
        .task(id: mode) {
            guard !Task.isCancelled else { return }
            let playback = mode
            hoverPlaying = false
            guard playback != .still else { return }
            start = .now
            guard playback == .hover else { return }
            hoverPlaying = true
            do { try await Task.sleep(for: .seconds(SignatureSearchMotion.hoverDuration)) } catch { return }
            guard !Task.isCancelled else { return }
            hoverPlaying = false
        }
    }

    struct Sample {
        var pose = SignatureIcon.Pose()
        var light = SignatureIcon.Pose(opacity: 0)
    }

    private static let scanCurve: UnitCurve = {
        let (x1, y1, x2, y2) = SignatureSearchMotion.lookCurve
        return .bezier(startControlPoint: .init(x: x1, y: y1), endControlPoint: .init(x: x2, y: y2))
    }()

    static func sample(time: TimeInterval, live: Bool, engaged: Bool, reduced: Bool) -> Sample {
        guard !reduced else { return Sample() }
        let time = max(0, time)
        if live {
            let duration = SignatureSearchMotion.duration
            let t = time.truncatingRemainder(dividingBy: duration) / duration
            return Sample(pose: SignatureIcon.Motion.sample(SignatureSearchMotion.look, at: t, curve: scanCurve),
                          light: SignatureIcon.Motion.sample(SignatureSearchMotion.liveReflection, at: t))
        }
        if engaged {
            return Sample(light: SignatureIcon.Motion.sample(SignatureSearchMotion.hoverReflection,
                at: time / SignatureSearchMotion.hoverDuration))
        }
        return Sample()
    }

    private static let centre = SignatureSearchMotion.lensCentre
    private static let aperture: Path = {
        let r = SignatureSearchMotion.apertureRadius
        return Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r))
    }()
    private static let lens = SignatureIcon.artwork(.search)

    static func frame(time: TimeInterval, live: Bool, engaged: Bool, reduced: Bool, size: CGFloat = 16) -> some View {
        GlassFrame(state: sample(time: time, live: live, engaged: engaged, reduced: reduced), size: size)
    }

    private struct GlassFrame: View {
        let state: Sample
        let size: CGFloat
        @Environment(\.colorScheme) private var scheme

        // Leave a 4 pt drawing bleed around the 16 pt artwork box so the
        // rotated handle (up to +56 deg) never clips against the Canvas edge.
        private static let bleed: CGFloat = 4

        var body: some View {
            let scale = size / 16.0
            let scaledBleed = Self.bleed * scale
            Canvas { context, _ in
                var glyph = context
                glyph.scaleBy(x: scale, y: scale)
                glyph.translateBy(x: Self.bleed + state.pose.x + centre.x, y: Self.bleed + state.pose.y + centre.y)
                glyph.rotate(by: .degrees(state.pose.angle))
                glyph.translateBy(x: -centre.x, y: -centre.y)
                for part in lens {
                    var stroke = glyph
                    stroke.opacity *= part.opacity
                    stroke.stroke(part.path, with: .foreground, style: .init(lineWidth: part.stroke, lineCap: .round, lineJoin: .round))
                }
                guard state.light.opacity > 0 else { return }
                glyph.clip(to: aperture)
                glyph.opacity *= state.light.opacity
                glyph.translateBy(x: state.light.x + centre.x, y: state.light.y + centre.y)
                glyph.rotate(by: .degrees(SignatureSearchMotion.beamAngle))
                glyph.translateBy(x: -centre.x, y: -centre.y)
                let rect = SignatureSearchMotion.beam, span = SignatureSearchMotion.falloffRange
                let band = Path(rect)
                glyph.clipToLayer { mask in
                    mask.opacity = 1
                    mask.fill(band, with: .linearGradient(Self.falloff, startPoint: .init(x: 0, y: span.lowerBound),
                        endPoint: .init(x: 0, y: span.upperBound)))
                }
                glyph.fill(band, with: .linearGradient(scheme == .light ? Self.lightPanel : Self.darkPanel,
                    startPoint: .init(x: rect.minX, y: 0), endPoint: .init(x: rect.maxX, y: 0)))
            }
            .frame(width: size + scaledBleed * 2, height: size + scaledBleed * 2)
            .frame(width: size, height: size)
        }

        private static let darkPanel = gradient(SignatureSearchMotion.profile)
        private static let lightPanel = gradient(SignatureSearchMotion.profile, tint: .black.opacity(0.3))
        private static let falloff = gradient(SignatureSearchMotion.falloff)
        private static func gradient(_ stops: [SignatureSearchMotion.Stop], tint: Color = .white) -> Gradient {
            Gradient(stops: stops.map { .init(color: tint.opacity($0.opacity), location: $0.at) })
        }
    }
}
