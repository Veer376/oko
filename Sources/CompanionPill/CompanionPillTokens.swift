import SwiftUI

/// Single source of truth for the original cursor pill's native geometry
/// and palette. Motion must never hardcode or subtly mutate the border.
enum CompanionPillTokens {
    static let backgroundColor = Color(red: 10.0 / 255, green: 10.0 / 255, blue: 10.0 / 255)
    static let outlineColor = Color(red: 247.0 / 255, green: 247.0 / 255, blue: 247.0 / 255)
    static let eyeColor = outlineColor
    static let outlineWidth: CGFloat = 2
    static let size = CGSize(width: 58, height: 27)
    static let eyeDiameter: CGFloat = 6
    static let eyeSpacing: CGFloat = 11
}
