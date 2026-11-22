import SwiftUI

/// Shared sRGB gradient tokens used across Oko's living icons, voice surfaces, and focus blooms.
public enum IslandGradientToken: String, CaseIterable, Equatable, Sendable {
    case citrusTide
    case aurora
    case sodium

    public var rgbStops: [(Double, Double, Double)] {
        switch self {
        case .citrusTide:
            [(255/255, 228/255, 42/255), (185/255, 245/255, 34/255), (85/255, 240/255, 148/255), (33/255, 217/255, 239/255)]
        case .aurora:
            [(255/255, 176/255, 122/255), (255/255, 124/255, 166/255), (162/255, 131/255, 255/255), (108/255, 196/255, 255/255)]
        case .sodium:
            [(255/255, 240/255, 166/255), (255/255, 183/255, 50/255), (255/255, 116/255, 56/255), (244/255, 243/255, 238/255)]
        }
    }

    public var colors: [Color] {
        rgbStops.map { Color(.sRGB, red: $0.0, green: $0.1, blue: $0.2) }
    }

    public var gradient: Gradient { Gradient(colors: colors) }

    /// Smoothly morphs RGB stops across Citrus Tide -> Aurora -> Sodium -> Citrus Tide.
    public static func dynamicColors(at time: TimeInterval, cycleSeconds: Double = 2.2) -> [Color] {
        let all = Self.allCases
        let count = Double(all.count)
        let raw = (time / cycleSeconds).truncatingRemainder(dividingBy: count)
        let phase = raw < 0 ? raw + count : raw
        let i0 = Int(floor(phase)) % all.count
        let i1 = (i0 + 1) % all.count
        let f0 = phase - floor(phase)
        let f = f0 * f0 * (3 - 2 * f0)
        let s0 = all[i0].rgbStops
        let s1 = all[i1].rgbStops
        return zip(s0, s1).map { a, b in
            Color(.sRGB,
                  red: a.0 + (b.0 - a.0) * f,
                  green: a.1 + (b.1 - a.1) * f,
                  blue: a.2 + (b.2 - a.2) * f)
        }
    }
}
