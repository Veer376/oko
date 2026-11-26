// Generated from Design/icons/icons.js. Run scripts/generate-signature-icons.py.
import SwiftUI

extension SignatureIcon {
    static func artwork(_ name: Name) -> [Part] {
        switch name {
        case .thinking:
            return [
                Part(path: Path { p in
                    p.addEllipse(in: CGRect(x: 6.6, y: 2.3, width: 2.8, height: 2.8))
                }, active: true, filled: true, stroke: 0, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.51875)),
                Part(path: Path { p in
                    p.addEllipse(in: CGRect(x: 2.6163, y: 9.2, width: 2.8, height: 2.8))
                }, active: true, filled: true, stroke: 0, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.51875)),
                Part(path: Path { p in
                    p.addEllipse(in: CGRect(x: 10.5837, y: 9.2, width: 2.8, height: 2.8))
                }, active: true, filled: true, stroke: 0, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.51875)),
            ]
        case .terminal:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 3.25, y: 5.25))
                    p.addLine(to: CGPoint(x: 6.5, y: 8))
                    p.addLine(to: CGPoint(x: 3.25, y: 10.75))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 8.25, y: 9.9, width: 4.75, height: 1.8), cornerSize: CGSize(width: 0.9, height: 0.9))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .search:
            return [
                Part(path: Path { p in
                    p.addEllipse(in: CGRect(x: 2.55, y: 2.55, width: 8.3, height: 8.3))
                }, active: false, filled: false, stroke: 1.5, opacity: 0.83),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 9.65, y: 9.65))
                    p.addLine(to: CGPoint(x: 13.25, y: 13.25))
                }, active: false, filled: false, stroke: 1.5, opacity: 0.93),
            ]
        case .pointer:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 3.7, y: 2.8))
                    p.addLine(to: CGPoint(x: 12, y: 7.4))
                    p.addLine(to: CGPoint(x: 7.5, y: 8.2))
                    p.addLine(to: CGPoint(x: 5.1, y: 11.5))
                    p.closeSubpath()
                }, active: true, filled: true, stroke: 1.3, opacity: 1, anchor: UnitPoint(x: 0.4875, y: 0.4875)),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 7.5, y: 8.2))
                    p.addLine(to: CGPoint(x: 9.7, y: 12.8))
                }, active: true, filled: false, stroke: 1.9, opacity: 1, anchor: UnitPoint(x: 0.4875, y: 0.4875)),
            ]
        case .file:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 8.9, y: 2.2))
                    p.addLine(to: CGPoint(x: 4.6, y: 2.2))
                    p.addCurve(to: CGPoint(x: 3.3, y: 3.5), control1: CGPoint(x: 3.88203, y: 2.2), control2: CGPoint(x: 3.3, y: 2.78203))
                    p.addLine(to: CGPoint(x: 3.3, y: 12.5))
                    p.addCurve(to: CGPoint(x: 4.6, y: 13.8), control1: CGPoint(x: 3.3, y: 13.21797), control2: CGPoint(x: 3.88203, y: 13.8))
                    p.addLine(to: CGPoint(x: 11.4, y: 13.8))
                    p.addCurve(to: CGPoint(x: 12.7, y: 12.5), control1: CGPoint(x: 12.11797, y: 13.8), control2: CGPoint(x: 12.7, y: 13.21797))
                    p.addLine(to: CGPoint(x: 12.7, y: 6))
                    p.closeSubpath()
                    p.move(to: CGPoint(x: 8.9, y: 2.2))
                    p.addLine(to: CGPoint(x: 8.9, y: 4.7))
                    p.addCurve(to: CGPoint(x: 10.2, y: 6), control1: CGPoint(x: 8.9, y: 5.41797), control2: CGPoint(x: 9.48203, y: 6))
                    p.addLine(to: CGPoint(x: 12.7, y: 6))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 5.4, y: 8.4))
                    p.addLine(to: CGPoint(x: 10.6, y: 8.4))
                }, active: true, filled: false, stroke: 1.5, opacity: 1, anchor: UnitPoint(x: 0.3375, y: 0.525)),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 5.4, y: 10.8))
                    p.addLine(to: CGPoint(x: 9.1, y: 10.8))
                }, active: true, filled: false, stroke: 1.5, opacity: 1, anchor: UnitPoint(x: 0.3375, y: 0.675)),
            ]
        case .tool:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 9.1, y: 2.5))
                    p.addCurve(to: CGPoint(x: 6.386467, y: 3.680901), control1: CGPoint(x: 8.053858, y: 2.408621), control2: CGPoint(x: 7.032579, y: 2.853071))
                    p.addCurve(to: CGPoint(x: 5.9, y: 6.6), control1: CGPoint(x: 5.740356, y: 4.508732), control2: CGPoint(x: 5.557267, y: 5.607379))
                    p.addLine(to: CGPoint(x: 2.8, y: 9.8))
                    p.addCurve(to: CGPoint(x: 2.985786, y: 12.414214), control1: CGPoint(x: 2.20282, y: 10.596241), control2: CGPoint(x: 2.282003, y: 11.71043))
                    p.addCurve(to: CGPoint(x: 5.6, y: 12.6), control1: CGPoint(x: 3.68957, y: 13.117997), control2: CGPoint(x: 4.803759, y: 13.19718))
                    p.addLine(to: CGPoint(x: 8.7, y: 9.4))
                    p.addCurve(to: CGPoint(x: 11.69403, y: 8.973415), control1: CGPoint(x: 9.704384, y: 9.787283), control2: CGPoint(x: 10.837777, y: 9.625798))
                    p.addCurve(to: CGPoint(x: 12.9, y: 6.2), control1: CGPoint(x: 12.550284, y: 8.321031), control2: CGPoint(x: 13.006805, y: 7.271152))
                    p.addLine(to: CGPoint(x: 10.6, y: 7.2))
                    p.addLine(to: CGPoint(x: 8.7, y: 5.3))
                    p.closeSubpath()
                }, active: true, filled: false, stroke: 1.5, opacity: 1, anchor: UnitPoint(x: 0.26875, y: 0.73125)),
                Part(path: Path { p in
                    p.addEllipse(in: CGRect(x: 3.5, y: 10.5, width: 1.4, height: 1.4))
                }, active: true, filled: true, stroke: 0, opacity: 1, anchor: UnitPoint(x: 0.26875, y: 0.73125)),
            ]
        case .skill:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 6.3, y: 2.2))
                    p.addLine(to: CGPoint(x: 7.9, y: 5.7))
                    p.addLine(to: CGPoint(x: 11.4, y: 7.3))
                    p.addLine(to: CGPoint(x: 7.9, y: 8.9))
                    p.addLine(to: CGPoint(x: 6.3, y: 12.4))
                    p.addLine(to: CGPoint(x: 4.7, y: 8.9))
                    p.addLine(to: CGPoint(x: 1.2, y: 7.3))
                    p.addLine(to: CGPoint(x: 4.7, y: 5.7))
                    p.closeSubpath()
                }, active: true, filled: true, stroke: 0, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 12.4, y: 2.2))
                    p.addLine(to: CGPoint(x: 12.4, y: 5.3))
                    p.move(to: CGPoint(x: 10.85, y: 3.75))
                    p.addLine(to: CGPoint(x: 13.95, y: 3.75))
                    p.move(to: CGPoint(x: 11.7, y: 10.9))
                    p.addLine(to: CGPoint(x: 11.7, y: 13.6))
                    p.move(to: CGPoint(x: 10.35, y: 12.25))
                    p.addLine(to: CGPoint(x: 13.05, y: 12.25))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .scrollDown:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 8, y: 2.8))
                    p.addLine(to: CGPoint(x: 8, y: 11.2))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 4.4, y: 7.8))
                    p.addLine(to: CGPoint(x: 8, y: 11.4))
                    p.addLine(to: CGPoint(x: 11.6, y: 7.8))
                }, active: true, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .mic:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 6.2, y: 2.4, width: 3.6, height: 7), cornerSize: CGSize(width: 1.8, height: 1.8))
                }, active: true, filled: true, stroke: 0, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 4.1, y: 7.9))
                    p.addCurve(to: CGPoint(x: 8, y: 11.8), control1: CGPoint(x: 4.1, y: 10.053911), control2: CGPoint(x: 5.846089, y: 11.8))
                    p.addCurve(to: CGPoint(x: 11.9, y: 7.9), control1: CGPoint(x: 10.153911, y: 11.8), control2: CGPoint(x: 11.9, y: 10.053911))
                    p.move(to: CGPoint(x: 8, y: 11.9))
                    p.addLine(to: CGPoint(x: 8, y: 13.5))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .speak:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 3, y: 5.5, width: 2.1, height: 5), cornerSize: CGSize(width: 1.05, height: 1.05))
                }, active: true, filled: true, stroke: 0, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 7.4, y: 5.3))
                    p.addCurve(to: CGPoint(x: 7.4, y: 10.7), control1: CGPoint(x: 8.847667, y: 6.808925), control2: CGPoint(x: 8.847667, y: 9.191075))
                    p.move(to: CGPoint(x: 9.9, y: 3.5))
                    p.addCurve(to: CGPoint(x: 9.9, y: 12.5), control1: CGPoint(x: 12.312779, y: 6.014875), control2: CGPoint(x: 12.312779, y: 9.985125))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .mute:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 3, y: 5.5, width: 2.1, height: 5), cornerSize: CGSize(width: 1.05, height: 1.05))
                }, active: true, filled: true, stroke: 0, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 8.25, y: 6))
                    p.addLine(to: CGPoint(x: 12.25, y: 10))
                    p.move(to: CGPoint(x: 12.25, y: 6))
                    p.addLine(to: CGPoint(x: 8.25, y: 10))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .pause:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 4.9, y: 4.2, width: 2.2, height: 7.6), cornerSize: CGSize(width: 1.1, height: 1.1))
                }, active: true, filled: true, stroke: 0, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 8.9, y: 4.2, width: 2.2, height: 7.6), cornerSize: CGSize(width: 1.1, height: 1.1))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .stop:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 4.4, y: 4.4, width: 7.2, height: 7.2), cornerSize: CGSize(width: 2.2, height: 2.2))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .copy:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 5.25, y: 5.25, width: 8.5, height: 8.5), cornerSize: CGSize(width: 2.15, height: 2.15))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 10.25, y: 2.75))
                    p.addLine(to: CGPoint(x: 4.75, y: 2.75))
                    p.addCurve(to: CGPoint(x: 2.75, y: 4.75), control1: CGPoint(x: 3.645431, y: 2.75), control2: CGPoint(x: 2.75, y: 3.645431))
                    p.addLine(to: CGPoint(x: 2.75, y: 10.25))
                }, active: true, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .compose:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 7.5, y: 3.25))
                    p.addLine(to: CGPoint(x: 5.25, y: 3.25))
                    p.addCurve(to: CGPoint(x: 3.25, y: 5.25), control1: CGPoint(x: 4.145431, y: 3.25), control2: CGPoint(x: 3.25, y: 4.145431))
                    p.addLine(to: CGPoint(x: 3.25, y: 10.75))
                    p.addCurve(to: CGPoint(x: 5.25, y: 12.75), control1: CGPoint(x: 3.25, y: 11.854569), control2: CGPoint(x: 4.145431, y: 12.75))
                    p.addLine(to: CGPoint(x: 10.75, y: 12.75))
                    p.addCurve(to: CGPoint(x: 12.75, y: 10.75), control1: CGPoint(x: 11.854569, y: 12.75), control2: CGPoint(x: 12.75, y: 11.854569))
                    p.addLine(to: CGPoint(x: 12.75, y: 8.5))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 12.4, y: 3.6))
                    p.addLine(to: CGPoint(x: 8.7, y: 7.3))
                }, active: true, filled: false, stroke: 1.9, opacity: 1),
            ]
        case .send:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 4.6, y: 7.4))
                    p.addLine(to: CGPoint(x: 8, y: 4))
                    p.addLine(to: CGPoint(x: 11.4, y: 7.4))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 7.05, y: 4.4, width: 1.9, height: 8.2), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .plus:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 3.75, y: 8))
                    p.addLine(to: CGPoint(x: 12.25, y: 8))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 7.05, y: 3.6, width: 1.9, height: 8.8), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .history:
            return [
                Part(path: Path { p in
                    p.addEllipse(in: CGRect(x: 2.75, y: 2.75, width: 10.5, height: 10.5))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 8, y: 8))
                    p.addLine(to: CGPoint(x: 10.1, y: 9.4))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 7.05, y: 4.5, width: 1.9, height: 4.45), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .lock:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 3.75, y: 7.25, width: 8.5, height: 6), cornerSize: CGSize(width: 2, height: 2))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 5.75, y: 7.25))
                    p.addLine(to: CGPoint(x: 5.75, y: 5.5))
                    p.addCurve(to: CGPoint(x: 8, y: 3.25), control1: CGPoint(x: 5.75, y: 4.257359), control2: CGPoint(x: 6.757359, y: 3.25))
                    p.addCurve(to: CGPoint(x: 10.25, y: 5.5), control1: CGPoint(x: 9.242641, y: 3.25), control2: CGPoint(x: 10.25, y: 4.257359))
                    p.addLine(to: CGPoint(x: 10.25, y: 7.25))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 7.05, y: 8.6, width: 1.9, height: 3.3), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .question:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 5, y: 3))
                    p.addLine(to: CGPoint(x: 11, y: 3))
                    p.addCurve(to: CGPoint(x: 13, y: 5), control1: CGPoint(x: 12.104569, y: 3), control2: CGPoint(x: 13, y: 3.895431))
                    p.addLine(to: CGPoint(x: 13, y: 8.75))
                    p.addCurve(to: CGPoint(x: 11, y: 10.75), control1: CGPoint(x: 13, y: 9.854569), control2: CGPoint(x: 12.104569, y: 10.75))
                    p.addLine(to: CGPoint(x: 7.6, y: 10.75))
                    p.addLine(to: CGPoint(x: 5.25, y: 13))
                    p.addLine(to: CGPoint(x: 5.25, y: 10.75))
                    p.addLine(to: CGPoint(x: 5, y: 10.75))
                    p.addCurve(to: CGPoint(x: 3, y: 8.75), control1: CGPoint(x: 3.895431, y: 10.75), control2: CGPoint(x: 3, y: 9.854569))
                    p.addLine(to: CGPoint(x: 3, y: 5))
                    p.addCurve(to: CGPoint(x: 5, y: 3), control1: CGPoint(x: 3, y: 3.895431), control2: CGPoint(x: 3.895431, y: 3))
                    p.closeSubpath()
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 7.05, y: 4.75, width: 1.9, height: 4.25), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .folder:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 2.75, y: 5.5))
                    p.addCurve(to: CGPoint(x: 4.25, y: 4), control1: CGPoint(x: 2.75, y: 4.671573), control2: CGPoint(x: 3.421573, y: 4))
                    p.addLine(to: CGPoint(x: 6.45, y: 4))
                    p.addLine(to: CGPoint(x: 7.85, y: 5.5))
                    p.addLine(to: CGPoint(x: 11.75, y: 5.5))
                    p.addCurve(to: CGPoint(x: 13.25, y: 7), control1: CGPoint(x: 12.578427, y: 5.5), control2: CGPoint(x: 13.25, y: 6.171573))
                    p.addLine(to: CGPoint(x: 13.25, y: 11))
                    p.addCurve(to: CGPoint(x: 11.75, y: 12.5), control1: CGPoint(x: 13.25, y: 11.828427), control2: CGPoint(x: 12.578427, y: 12.5))
                    p.addLine(to: CGPoint(x: 4.25, y: 12.5))
                    p.addCurve(to: CGPoint(x: 2.75, y: 11), control1: CGPoint(x: 3.421573, y: 12.5), control2: CGPoint(x: 2.75, y: 11.828427))
                    p.closeSubpath()
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 5, y: 8.6, width: 3.6, height: 1.7), cornerSize: CGSize(width: 0.85, height: 0.85))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .window:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 2.75, y: 3.25, width: 10.5, height: 9.5), cornerSize: CGSize(width: 2.2, height: 2.2))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 4.6, y: 5.1, width: 3.2, height: 1.7), cornerSize: CGSize(width: 0.85, height: 0.85))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .image:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 2.75, y: 3.25, width: 10.5, height: 9.5), cornerSize: CGSize(width: 2.2, height: 2.2))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 3.6, y: 10.9))
                    p.addLine(to: CGPoint(x: 6.4, y: 8.2))
                    p.addLine(to: CGPoint(x: 8.7, y: 10.3))
                    p.addLine(to: CGPoint(x: 10.3, y: 8.9))
                    p.addLine(to: CGPoint(x: 12.5, y: 10.9))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addEllipse(in: CGRect(x: 8.85, y: 5.05, width: 2.3, height: 2.3))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .screenshot:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 5.25, y: 2.75))
                    p.addLine(to: CGPoint(x: 4.25, y: 2.75))
                    p.addCurve(to: CGPoint(x: 2.75, y: 4.25), control1: CGPoint(x: 3.421573, y: 2.75), control2: CGPoint(x: 2.75, y: 3.421573))
                    p.addLine(to: CGPoint(x: 2.75, y: 5.25))
                }, active: true, filled: false, stroke: 1.5, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.5)),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 10.75, y: 2.75))
                    p.addLine(to: CGPoint(x: 11.75, y: 2.75))
                    p.addCurve(to: CGPoint(x: 13.25, y: 4.25), control1: CGPoint(x: 12.578427, y: 2.75), control2: CGPoint(x: 13.25, y: 3.421573))
                    p.addLine(to: CGPoint(x: 13.25, y: 5.25))
                }, active: true, filled: false, stroke: 1.5, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.5)),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 13.25, y: 10.75))
                    p.addLine(to: CGPoint(x: 13.25, y: 11.75))
                    p.addCurve(to: CGPoint(x: 11.75, y: 13.25), control1: CGPoint(x: 13.25, y: 12.578427), control2: CGPoint(x: 12.578427, y: 13.25))
                    p.addLine(to: CGPoint(x: 10.75, y: 13.25))
                }, active: true, filled: false, stroke: 1.5, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.5)),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 5.25, y: 13.25))
                    p.addLine(to: CGPoint(x: 4.25, y: 13.25))
                    p.addCurve(to: CGPoint(x: 2.75, y: 11.75), control1: CGPoint(x: 3.421573, y: 13.25), control2: CGPoint(x: 2.75, y: 12.578427))
                    p.addLine(to: CGPoint(x: 2.75, y: 10.75))
                }, active: true, filled: false, stroke: 1.5, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.5)),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 7.05, y: 5.9, width: 1.9, height: 4.2), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1, anchor: UnitPoint(x: 0.5, y: 0.5)),
            ]
        case .settings:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 2.75, y: 5.5))
                    p.addLine(to: CGPoint(x: 13.25, y: 5.5))
                    p.move(to: CGPoint(x: 2.75, y: 10.5))
                    p.addLine(to: CGPoint(x: 13.25, y: 10.5))
                }, active: false, filled: false, stroke: 1.5, opacity: 0.55),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 9.3, y: 3.4, width: 1.9, height: 4.2), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 4.8, y: 8.4, width: 1.9, height: 4.2), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .hide:
            return [
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 2.75, y: 3.25, width: 10.5, height: 9.5), cornerSize: CGSize(width: 2.2, height: 2.2))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
                Part(path: Path { p in
                    p.addRoundedRect(in: CGRect(x: 9.4, y: 5.3, width: 1.9, height: 5.4), cornerSize: CGSize(width: 0.95, height: 0.95))
                }, active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .check:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 3.75, y: 8.4))
                    p.addLine(to: CGPoint(x: 6.65, y: 11.25))
                    p.addLine(to: CGPoint(x: 12.25, y: 5.25))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .chevron:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 6, y: 3.75))
                    p.addLine(to: CGPoint(x: 10.25, y: 8))
                    p.addLine(to: CGPoint(x: 6, y: 12.25))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .close:
            return [
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 4.5, y: 4.5))
                    p.addLine(to: CGPoint(x: 11.5, y: 11.5))
                    p.move(to: CGPoint(x: 11.5, y: 4.5))
                    p.addLine(to: CGPoint(x: 4.5, y: 11.5))
                }, active: false, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .penStroke:
            return [
                Part(path: Path(ellipseIn: CGRect(x: 3.0, y: 3.4, width: 10.0, height: 9.2)),
                     active: true, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .waitCursor, .waitMatched:
            return artwork(.pointer)
        case .typeText:
            return [
                Part(path: Path(roundedRect: CGRect(x: 2.2, y: 3.6, width: 9.6, height: 2.1), cornerRadius: 1.05),
                     active: false, filled: true, stroke: 0, opacity: 0.45),
                Part(path: Path(roundedRect: CGRect(x: 2.2, y: 8.6, width: 7.2, height: 2.1), cornerRadius: 1.05),
                     active: true, filled: true, stroke: 0, opacity: 1),
            ]
        case .insertCaret:
            return [
                Part(path: Path(roundedRect: CGRect(x: 7.0, y: 2.2, width: 2.0, height: 8.6), cornerRadius: 1.0),
                     active: true, filled: true, stroke: 0, opacity: 1),
                Part(path: Path { p in
                    p.move(to: CGPoint(x: 2.4, y: 13.0))
                    p.addLine(to: CGPoint(x: 13.6, y: 13.0))
                }, active: false, filled: false, stroke: 1.6, opacity: 0.6),
            ]
        case .keycap:
            return [
                Part(path: Path(roundedRect: CGRect(x: 2.2, y: 2.8, width: 11.6, height: 9.6), cornerRadius: 2.5),
                     active: true, filled: false, stroke: 1.5, opacity: 1),
            ]
        case .copyDone:
            return artwork(.copy)
        case .canvas:
            return [
                Part(path: Path(roundedRect: CGRect(x: 1.6, y: 2.0, width: 12.8, height: 4.5), cornerRadius: 1.5),
                     active: false, filled: true, stroke: 0, opacity: 0.90),
                Part(path: Path(roundedRect: CGRect(x: 1.6, y: 8.1, width: 7.3, height: 5.9), cornerRadius: 1.5),
                     active: false, filled: false, stroke: 1.15, opacity: 0.90),
                Part(path: Path(roundedRect: CGRect(x: 10.3, y: 8.1, width: 4.1, height: 5.9), cornerRadius: 1.5),
                     active: true, filled: true, stroke: 0, opacity: 0.96),
            ]
        }
    }
}
