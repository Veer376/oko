import SwiftUI

enum PointerFinish: String, CaseIterable {
    case plain = "Plain", sweep = "Sweep", full = "Full color"
    static let key = "screenPointer.finish"
    static let initial = Self.full
}

enum PointerPalette: String, CaseIterable {
    case daybreak = "Daybreak", glacier = "Glacier", citrus = "Citrus Tide", orchid = "Orchid"
    static let key = "screenPointer.palette"
    static let initial = Self.glacier

    var colors: [Color] {
        let values: [Int] = switch self {
        case .daybreak: [0xffc423, 0xff532d, 0xff349d, 0x884bff]
        case .glacier: [0x5067ff, 0x1598ff, 0x00d9ff, 0x51ffdc, 0xbcfff5]
        case .citrus: [0xffe42a, 0xb9f522, 0x55f094, 0x21d9ef]
        case .orchid: [0x8050ff, 0xd449ff, 0xff6a9c]
        }
        return values.map {
            Color(red: Double($0 >> 16) / 255, green: Double(($0 >> 8) & 255) / 255,
                  blue: Double($0 & 255) / 255)
        }
    }
}

enum PointerGesture: String, CaseIterable {
    case double = "Double nudge", glide = "Glide in", pivot = "Planted tip"
    static let key = "screenPointer.gesture"
    static let initial = Self.glide

    var duration: Double {
        switch self { case .double: 0.36; case .glide: 0.54; case .pivot: 0.46 }
    }

    func pose(at t: Double) -> (travel: Double, tilt: Double) {
        switch self {
        case .double:
            let first = t < 0.54
            let beat = first ? t / 0.54 : (t - 0.54) / 0.46
            return ((first ? 6 : 3) * pow(sin(.pi * beat), 2), 0)
        case .glide: return (11 * pow(sin(.pi * pow(t, 0.7)), 2), 0)
        case .pivot: return (0, -13 * pow(sin(.pi * t), 2))
        }
    }
}

// Fixed 3.5 pt specimen from Design/cursor/arrow.js in its 24-unit space.
// The front of the rounded cap is (0,0). Padding lets the cap extend around the hotspot.
struct ScreenPointerArrow: View {
    let finish: PointerFinish
    let palette: PointerPalette
    let phase: Double

    private static let face: Path = {
        let shoulder = CGPoint(x: 29.319622, y: 13.103030)
        let elbow = CGPoint(x: 12.976556, y: 15.916180)
        let foot = CGPoint(x: 2.661671, y: 28.240459)
        let apex = CGPoint(x: -2.830671, y: -3.909833)
        let r = 3.5 * 24 / 22
        var path = Path()
        path.move(to: CGPoint(x: 13.244476, y: 4.596598))
        path.addArc(tangent1End: shoulder, tangent2End: elbow, radius: r)
        path.addArc(tangent1End: elbow, tangent2End: foot, radius: r * 1.3)
        path.addArc(tangent1End: foot, tangent2End: apex, radius: r)
        path.addArc(tangent1End: apex, tangent2End: shoulder, radius: r)
        path.closeSubpath()
        return path
    }()

    var body: some View {
        Canvas { ctx, _ in
            ctx.translateBy(x: 4, y: 4)
            ctx.scaleBy(x: 22.0 / 24, y: 22.0 / 24)
            let face = Self.face
            let colors = palette.colors
            let graphite = Color(red: 22/255, green: 25/255, blue: 29/255)
            ctx.clip(to: face)
            ctx.fill(face, with: .color(graphite))
            // Flat face → optional color field → white inside hairline.
            if finish == .full {
                ctx.fill(face, with: .linearGradient(Gradient(colors: colors),
                    startPoint: CGPoint(x: 1, y: 1), endPoint: CGPoint(x: 19, y: 18)))
            } else if finish == .sweep && phase > 0 && phase < 1 {
                ctx.drawLayer { band in
                    band.opacity = min(1, sin(.pi * phase) * 1.65)
                    band.fill(face, with: .linearGradient(Gradient(colors: colors.reversed()),
                        startPoint: CGPoint(x: 1, y: 16), endPoint: CGPoint(x: 18, y: 6)))
                    band.opacity = 1
                    band.blendMode = .destinationIn
                    let center = 23 - 26 * phase
                    let mask = Gradient(stops: [.init(color: .clear, location: 0),
                        .init(color: .white.opacity(0.13), location: 0.18), .init(color: .white.opacity(0.8), location: 0.38),
                        .init(color: .white, location: 0.55), .init(color: .white.opacity(0.8), location: 0.72),
                        .init(color: .clear, location: 1)])
                    band.fill(face, with: .linearGradient(mask,
                        startPoint: CGPoint(x: center - 5.5, y: center - 5.5),
                        endPoint: CGPoint(x: center + 5.5, y: center + 5.5)))
                }
            }
            ctx.stroke(face, with: .color(.white), lineWidth: 1.55)
        }
        .frame(width: 30, height: 30)
        .shadow(color: .black.opacity(0.5), radius: 1, y: 0.8)
        .offset(x: -4, y: -4)
    }
}
