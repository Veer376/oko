import SwiftUI
import IslandCore

/// Citrus Tide, shared by the notch and the composer. Listening shows the
/// quiet pose until a dedicated microphone meter is available.
public struct IslandSignal: View {
    public enum Surface { case notch, composer }

    private let surface: Surface
    private let animatesPlayback: Bool
    private let gradientEnabled: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(snapshot: IslandActivitySnapshot, active: Bool = true, gradientEnabled: Bool = true) {
        surface = .notch
        animatesPlayback = active && snapshot.playbackActive && !snapshot.microphoneActive
        self.gradientEnabled = gradientEnabled
    }

    public init(surface: Surface, gradientEnabled: Bool = true) {
        self.surface = surface
        animatesPlayback = false
        self.gradientEnabled = gradientEnabled
    }

    public var body: some View {
        Group {
            if animatesPlayback && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    glyph(at: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                glyph(at: nil)
            }
        }.accessibilityHidden(true)
    }

    // Design/icons/listen/signal.js: the four Citrus Tide stops land at the
    // capsule centers, including in the three-point quiet pose.
    private static let barWidth: CGFloat = 2.3
    private static let pitch: CGFloat = barWidth + 1.7
    private static let rise: [CGFloat] = [6, 10, 13, 7]
    private static let artWidth = pitch * CGFloat(rise.count - 1) + barWidth
    public static let listeningGradientColors: [Color] = [
        Color(.sRGB, red: 255 / 255, green: 228 / 255, blue: 42 / 255),
        Color(.sRGB, red: 185 / 255, green: 245 / 255, blue: 34 / 255),
        Color(.sRGB, red: 85 / 255, green: 240 / 255, blue: 148 / 255),
        Color(.sRGB, red: 33 / 255, green: 217 / 255, blue: 239 / 255)
    ]
    public static let listeningGradient = Gradient(colors: listeningGradientColors)
    private static let vivid = palette([0xffe42a, 0xb9f522, 0x55f094, 0x21d9ef])
    private static let deep = palette([0x786000, 0x556a00, 0x087347, 0x006982])
    private static let highlight = Gradient(stops: [
        .init(color: .white.opacity(1.0 / 3), location: 0), .init(color: .clear, location: 0.47),
        .init(color: .black.opacity(4.0 / 15), location: 1)
    ])
    private static let shade = Gradient(stops: [
        .init(color: .clear, location: 0.15), .init(color: .black.opacity(4.0 / 15), location: 1)
    ])

    private static func palette(_ values: [UInt32]) -> Gradient {
        Gradient(stops: values.enumerated().map { index, rgb in
            let color = Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                              green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
            return .init(color: color, location: (CGFloat(index) * pitch + barWidth / 2) / artWidth)
        })
    }

    private func glyph(at time: TimeInterval?) -> some View {
        let composer = surface == .composer
        let scaleX: CGFloat = composer ? 1.65 : 1
        let scaleY: CGFloat = composer ? 1.18 : 1
        let light = composer && scheme == .light
        return Canvas { context, size in
            let width = Self.barWidth * scaleX, artWidth = Self.artWidth * scaleX
            let left = (size.width - artWidth) / 2
            let bars = Self.rise.enumerated().map { index, rise in
                // The existing playback beat is gated on actual playback.
                let level = time.map { (sin($0 * 8 + Double(index) * 1.7) + 1) / 2 } ?? 0
                let height = (3 + rise * CGFloat(level)) * scaleY
                return CGRect(x: left + CGFloat(index) * Self.pitch * scaleX,
                              y: (size.height - height) / 2, width: width, height: height)
            }
            var silhouette = Path()
            for bar in bars {
                silhouette.addRoundedRect(in: bar, cornerSize: .init(width: width / 2, height: width / 2))
            }
            guard gradientEnabled else {
                context.fill(silhouette, with: .color(light ? Color(nsColor: IslandDesignTokens.text) : IslandNotchStyle.text))
                return
            }
            var ink = context
            ink.clip(to: silhouette)
            ink.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(light ? Self.deep : Self.vivid,
                startPoint: .init(x: left, y: 0), endPoint: .init(x: left + artWidth, y: 0)))
            for bar in bars {
                ink.fill(Path(bar), with: .linearGradient(light ? Self.shade : Self.highlight,
                    startPoint: .init(x: bar.midX, y: bar.minY), endPoint: .init(x: bar.midX, y: bar.maxY)))
            }
        }.frame(width: composer ? 46 : 16, height: composer ? 22 : 18)
    }
}
