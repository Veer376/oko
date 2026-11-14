// Generated from Design/icons/icon-motion.json. Run scripts/generate-signature-icons.py.
import Foundation

extension SignatureIcon {
    static func motion(_ name: Name, part: Int) -> Motion? {
        switch (name, part) {
        case (.thinking, 0):
            return Motion(duration: 2.05, hover: .init(), frames: [
                .init(time: 0, pose: .init(sx: 1, sy: 1, angle: 0)),
                .init(time: 0.06, pose: .init(sx: 1, sy: 1, angle: 0)),
                .init(time: 0.26, pose: .init(sx: 0.72, sy: 0.72, angle: -7)),
                .init(time: 0.59, pose: .init(sx: 0.72, sy: 0.72, angle: 127)),
                .init(time: 0.69, pose: .init(sx: 0.76, sy: 0.76, angle: 120)),
                .init(time: 0.85, pose: .init(sx: 1.04, sy: 1.04, angle: 120)),
                .init(time: 0.96, pose: .init(sx: 1, sy: 1, angle: 120)),
                .init(time: 1, pose: .init(sx: 1, sy: 1, angle: 120)),
            ])
        case (.thinking, 1):
            return Motion(duration: 2.05, hover: .init(), frames: [
                .init(time: 0, pose: .init(sx: 1, sy: 1, angle: 0)),
                .init(time: 0.06, pose: .init(sx: 1, sy: 1, angle: 0)),
                .init(time: 0.26, pose: .init(sx: 0.72, sy: 0.72, angle: -7)),
                .init(time: 0.59, pose: .init(sx: 0.72, sy: 0.72, angle: 127)),
                .init(time: 0.69, pose: .init(sx: 0.76, sy: 0.76, angle: 120)),
                .init(time: 0.85, pose: .init(sx: 1.04, sy: 1.04, angle: 120)),
                .init(time: 0.96, pose: .init(sx: 1, sy: 1, angle: 120)),
                .init(time: 1, pose: .init(sx: 1, sy: 1, angle: 120)),
            ])
        case (.thinking, 2):
            return Motion(duration: 2.05, hover: .init(), frames: [
                .init(time: 0, pose: .init(sx: 1, sy: 1, angle: 0)),
                .init(time: 0.06, pose: .init(sx: 1, sy: 1, angle: 0)),
                .init(time: 0.26, pose: .init(sx: 0.72, sy: 0.72, angle: -7)),
                .init(time: 0.59, pose: .init(sx: 0.72, sy: 0.72, angle: 127)),
                .init(time: 0.69, pose: .init(sx: 0.76, sy: 0.76, angle: 120)),
                .init(time: 0.85, pose: .init(sx: 1.04, sy: 1.04, angle: 120)),
                .init(time: 0.96, pose: .init(sx: 1, sy: 1, angle: 120)),
                .init(time: 1, pose: .init(sx: 1, sy: 1, angle: 120)),
            ])
        case (.pointer, 0):
            return Motion(duration: 2.8, hover: .init(angle: -12), frames: [
                .init(time: 0, pose: .init()),
                .init(time: 0.2, pose: .init(y: 1.2)),
                .init(time: 0.29, pose: .init(y: 1.2, sx: 0.86, sy: 0.86)),
                .init(time: 0.39, pose: .init(y: 1.2)),
                .init(time: 0.52, pose: .init()),
                .init(time: 1, pose: .init()),
            ])
        case (.pointer, 1):
            return Motion(duration: 2.8, hover: .init(angle: -12), frames: [
                .init(time: 0, pose: .init()),
                .init(time: 0.2, pose: .init(y: 1.2)),
                .init(time: 0.29, pose: .init(y: 1.2, sx: 0.86, sy: 0.86)),
                .init(time: 0.39, pose: .init(y: 1.2)),
                .init(time: 0.52, pose: .init()),
                .init(time: 0.62, pose: .init()),
                .init(time: 0.66, pose: .init(angle: -13)),
                .init(time: 0.7, pose: .init(angle: 8)),
                .init(time: 0.74, pose: .init(angle: -9)),
                .init(time: 0.78, pose: .init()),
                .init(time: 1, pose: .init()),
            ])
        case (.file, 1):
            return Motion(duration: 2.8, hover: .init(sx: 0.8), frames: [
                .init(time: 0, pose: .init()),
                .init(time: 0.2, pose: .init(sx: 0.55, opacity: 0.5)),
                .init(time: 0.43, pose: .init()),
                .init(time: 1, pose: .init()),
            ])
        case (.file, 2):
            return Motion(duration: 2.8, hover: .init(sx: 1.25), frames: [
                .init(time: 0, pose: .init()),
                .init(time: 0.43, pose: .init()),
                .init(time: 0.65, pose: .init(sx: 0.55, opacity: 0.5)),
                .init(time: 0.88, pose: .init()),
                .init(time: 1, pose: .init()),
            ])
        case (.tool, 0):
            return Motion(duration: 3.2, hover: .init(angle: -14), frames: [
                .init(time: 0, pose: .init()),
                .init(time: 0.28, pose: .init(angle: -14)),
                .init(time: 0.5, pose: .init()),
                .init(time: 0.73, pose: .init(angle: 10)),
                .init(time: 1, pose: .init()),
            ])
        case (.tool, 1):
            return Motion(duration: 3.2, hover: .init(angle: -14), frames: [
                .init(time: 0, pose: .init()),
                .init(time: 0.28, pose: .init(angle: -14)),
                .init(time: 0.5, pose: .init()),
                .init(time: 0.73, pose: .init(angle: 10)),
                .init(time: 1, pose: .init()),
            ])
        case (.copy, 1):
            return Motion(duration: 1, hover: .init(x: -1.2, y: -1.2), frames: [
            ])
        case (.skill, 0):
            return Motion(duration: 1, hover: .init(sx: 1.08, sy: 1.08, angle: 12), frames: [
            ])
        case (.scrollDown, 1):
            return Motion(duration: 1, hover: .init(y: 2.3), frames: [
            ])
        case (.screenshot, 0):
            return Motion(duration: 1, hover: .init(x: 0.65, y: 0.65), frames: [
            ])
        case (.screenshot, 1):
            return Motion(duration: 1, hover: .init(x: -0.65, y: 0.65), frames: [
            ])
        case (.screenshot, 2):
            return Motion(duration: 1, hover: .init(x: -0.65, y: -0.65), frames: [
            ])
        case (.screenshot, 3):
            return Motion(duration: 1, hover: .init(x: 0.65, y: -0.65), frames: [
            ])
        case (.screenshot, 4):
            return Motion(duration: 1, hover: .init(sy: 0.78), frames: [
            ])
        default: return nil
        }
    }
}

// Search uses a whole-glyph pose and a separately clipped reflection.
enum SignatureSearchMotion {
    struct Stop { let at: Double; let opacity: Double }
    static let duration: TimeInterval = 4.8
    static let hoverDuration: TimeInterval = 0.76
    static let lensCentre = CGPoint(x: 6.7, y: 6.7)
    static let apertureRadius: CGFloat = 3.3
    static let beamAngle: Double = -45
    static let beam = CGRect(x: 4.2, y: -5.3, width: 3.15, height: 24)
    static let falloffRange: ClosedRange<CGFloat> = 2.9...10.5
    static let profile: [Stop] = [.init(at: 0, opacity: 0), .init(at: 0.2, opacity: 0.07), .init(at: 0.48, opacity: 0.19), .init(at: 0.68, opacity: 0.34), .init(at: 0.79, opacity: 0.74), .init(at: 0.87, opacity: 0.48), .init(at: 1, opacity: 0)]
    static let falloff: [Stop] = [.init(at: 0, opacity: 0.3), .init(at: 0.24, opacity: 0.64), .init(at: 0.46, opacity: 1), .init(at: 0.66, opacity: 0.78), .init(at: 1, opacity: 0.22)]
    static let lookCurve: (Double, Double, Double, Double) = (0.22, 0.8, 0.22, 1)
    static let look: [SignatureIcon.Motion.Frame] = [
        .init(time: 0, pose: .init()),
        .init(time: 0.18, pose: .init()),
        .init(time: 0.27, pose: .init(x: 1, y: -0.8, angle: 56)),
        .init(time: 0.36, pose: .init(x: 1, y: -0.8, angle: 56)),
        .init(time: 0.49, pose: .init(x: -0.65, y: 0.2, angle: -26)),
        .init(time: 0.56, pose: .init(x: -0.65, y: 0.2, angle: -26)),
        .init(time: 0.69, pose: .init()),
        .init(time: 1, pose: .init()),
    ]
    static let liveReflection: [SignatureIcon.Motion.Frame] = [
        .init(time: 0, pose: .init(x: -4, y: 4, opacity: 0)),
        .init(time: 0.02, pose: .init(x: -4, y: 4, opacity: 0)),
        .init(time: 0.0479, pose: .init(x: -2.56, y: 2.56, opacity: 0.28)),
        .init(time: 0.0789, pose: .init(x: -0.96, y: 0.96, opacity: 0.84)),
        .init(time: 0.10525, pose: .init(x: 0.4, y: -0.4, opacity: 1)),
        .init(time: 0.1378, pose: .init(x: 2.08, y: -2.08, opacity: 0.64)),
        .init(time: 0.1626, pose: .init(x: 3.36, y: -3.36, opacity: 0.16)),
        .init(time: 0.175, pose: .init(x: 4, y: -4, opacity: 0)),
        .init(time: 0.7, pose: .init(x: -4, y: 4, opacity: 0)),
        .init(time: 0.7315, pose: .init(x: -2.56, y: 2.56, opacity: 0.28)),
        .init(time: 0.7665, pose: .init(x: -0.96, y: 0.96, opacity: 0.84)),
        .init(time: 0.79625, pose: .init(x: 0.4, y: -0.4, opacity: 1)),
        .init(time: 0.833, pose: .init(x: 2.08, y: -2.08, opacity: 0.64)),
        .init(time: 0.861, pose: .init(x: 3.36, y: -3.36, opacity: 0.16)),
        .init(time: 0.875, pose: .init(x: 4, y: -4, opacity: 0)),
        .init(time: 1, pose: .init(x: 4, y: -4, opacity: 0)),
    ]
    static let hoverReflection: [SignatureIcon.Motion.Frame] = [
        .init(time: 0, pose: .init(x: -4, y: 4, opacity: 0)),
        .init(time: 0.18, pose: .init(x: -2.56, y: 2.56, opacity: 0.28)),
        .init(time: 0.38, pose: .init(x: -0.96, y: 0.96, opacity: 0.84)),
        .init(time: 0.55, pose: .init(x: 0.4, y: -0.4, opacity: 1)),
        .init(time: 0.76, pose: .init(x: 2.08, y: -2.08, opacity: 0.64)),
        .init(time: 0.92, pose: .init(x: 3.36, y: -3.36, opacity: 0.16)),
        .init(time: 1, pose: .init(x: 4, y: -4, opacity: 0)),
    ]
}
