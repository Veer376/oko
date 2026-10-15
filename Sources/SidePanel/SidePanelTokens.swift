import AppKit
import SwiftUI

/// All appearance values for the chat surface live here. The cursor pill has
/// its own independent tokens and does not inherit this theme.
enum SidePanelTokens {
    static let paper = adaptive("Paper", light: 0xF4F1EB, dark: 0x211F1B)
    static let surface = adaptive("Surface", light: 0xFFFDF8, dark: 0x28251F)
    static let ink = adaptive("Ink", light: 0x25241F, dark: 0xF0EBE1)
    static let secondary = adaptive("Secondary", light: 0x6D675E, dark: 0xB7AFA2, contrastLight: 0x4D463C, contrastDark: 0xDDD7CC)
    static let line = adaptive("Line", light: 0xDDD6CB, dark: 0x484137, contrastLight: 0x8A8274, contrastDark: 0xAAA393)
    static let accent = adaptive("Accent", light: 0x946016, dark: 0xEDBA63, contrastLight: 0x75450B, contrastDark: 0xF8CC82)
    static let tint = adaptive("Tint", light: 0xEEE6D7, dark: 0x353026)
    static let warning = adaptive("Warning", light: 0xA3362C, dark: 0xF3A397)
    static let onInk = paper
    static let bodySize: CGFloat = 14
    static let composerSize: CGFloat = 14
    static let captionSize: CGFloat = 11
    static let labelSize: CGFloat = 12
    static let titleSize: CGFloat = 25
    static let headingSize: CGFloat = 22
    static let body = Font.system(size: bodySize)
    static let caption = Font.system(size: captionSize)
    static let label = Font.system(size: labelSize, weight: .medium)
    static let title = editorialFont(size: titleSize)
    static let mono = Font.system(size: captionSize, design: .monospaced)
    static let gap: CGFloat = 12
    static let smallGap: CGFloat = 6
    static let inset: CGFloat = 22
    static let compactCardHeight: CGFloat = 168
    static let glassControlSize: CGFloat = 30
    static let glassInset: CGFloat = 8
    static let glassGap: CGFloat = 6
    static let glassContentClearance = glassInset + glassControlSize + glassGap
    static let glassRadius: CGFloat = 15
    static let glassTintOpacity = 0.28
    static let glassHoverOpacity = 0.52
    static let glassPressedOpacity = 0.70
    static let glassBorderOpacity = 0.60
    static let glassShadowOpacity = 0.14
    static let glassShadow = NSColor.black
    static let glassShadowRadius: CGFloat = 5
    static let glassShadowY: CGFloat = 2
    static let glassFocusWidth: CGFloat = 2
    static let glassMaterial: Material = .ultraThinMaterial
    static let compactInset: CGFloat = 12
    static let rowGap: CGFloat = 24
    static let radius: CGFloat = 16
    static let cardRadius: CGFloat = 10
    static let lineWidth: CGFloat = 1
    static let iconSize: CGFloat = 16
    static let controlSize: CGFloat = 30
    static let disabledOpacity: Double = 0.4
    static let minimumHeight: CGFloat = 300
    static let thumbnailHeight: CGFloat = 86
    static let composerMinimumHeight: CGFloat = 52
    static let composerMaximumHeight: CGFloat = 132
    static let commandMenuMaximumHeight: CGFloat = 220
    static let commandRowHeight: CGFloat = 56
    static let defaultWidth: CGFloat = 440
    static let minimumWidth: CGFloat = 360
    static let maximumWidth: CGFloat = 640
    static let screenInset: CGFloat = 16
    static let entranceDuration: TimeInterval = 0.22
    static let previewSize = CGSize(width: 700, height: 520)
    static let historyBatch = 50
    static let bottomSlop: CGFloat = 60
    static let codeScale: CGFloat = 0.9
    static let paragraphLineSpacing: CGFloat = 0.25
    static let editorialFamily = NSFont(name: "IowanOldStyle-Roman", size: titleSize)?.familyName ?? "Georgia"
    static func editorialFont(size: CGFloat) -> Font {
        Font(NSFont(name: "IowanOldStyle-Roman", size: size) ?? NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size))
    }
    private static func adaptive(_ name: String, light: UInt32, dark: UInt32,
                                 contrastLight: UInt32? = nil, contrastDark: UInt32? = nil) -> NSColor {
        NSColor(name: NSColor.Name("SidePanel." + name)) { appearance in
            let match = appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua])
            let value: UInt32
            switch match {
            case .accessibilityHighContrastDarkAqua: value = contrastDark ?? dark
            case .accessibilityHighContrastAqua: value = contrastLight ?? light
            case .darkAqua: value = dark
            default: value = light
            }
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }
}
