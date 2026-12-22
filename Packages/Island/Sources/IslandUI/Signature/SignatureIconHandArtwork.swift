import SwiftUI

/// Icons drawn by hand in Swift, because their stroke widths and opacities do not fit the classes of
/// `Design/icons/icons.js`. The generated `artwork(_:)` asks here for every name it does not know.
extension SignatureIcon {
    static func handArtwork(_ name: Name) -> [Part] {
        switch name {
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
        default:
            return []
        }
    }
}
