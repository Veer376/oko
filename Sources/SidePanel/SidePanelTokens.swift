import AppKit
import SwiftUI
import IslandUI

/// Native conversation roles backed by the shared portable design system.
enum SidePanelTokens {
    static let canvas = IslandDesignTokens.canvas
    static let surface = IslandDesignTokens.surface
    static let ink = IslandDesignTokens.text
    static let secondary = IslandDesignTokens.secondary
    static let line = IslandDesignTokens.line
    static let border = IslandDesignTokens.border
    static let soft = IslandDesignTokens.tint
    static let control = IslandDesignTokens.controlFill
    static let faint = IslandDesignTokens.faint
    static let success = IslandDesignTokens.success
    static let error = IslandDesignTokens.error
    static let composerTop = IslandDesignTokens.composerTop
    static let composerBottom = IslandDesignTokens.composerBottom
    static let glassTop = IslandDesignTokens.glassTop
    static let accent = IslandDesignTokens.accent
    /// Accent is the ink itself, so system controls (switches, pickers) get a
    /// graphite tint that keeps their own knobs and marks visible.
    static let controlTint = IslandDesignTokens.controlTint
    static let tint = IslandDesignTokens.tint
    static let warning = IslandDesignTokens.warning
    static let onInk = canvas
    static let bodySize = IslandDesignTokens.body
    static let composerSize = IslandDesignTokens.body
    static let captionSize = IslandDesignTokens.caption
    static let labelSize = IslandDesignTokens.label
    static let titleSize = IslandDesignTokens.heading
    static let headingSize = IslandDesignTokens.heading
    static let body = SignatureTypography.font(size: bodySize)
    static let caption = SignatureTypography.font(size: captionSize)
    static let label = SignatureTypography.font(size: labelSize, weight: .medium)
    static let title = SignatureTypography.font(size: titleSize, weight: .medium)
    static let mono = SignatureTypography.font(size: captionSize, mono: true)
    static let gap = IslandDesignTokens.space12
    static let smallGap = IslandDesignTokens.space4
    static let inset = IslandDesignTokens.inset
    static let compactInset = IslandDesignTokens.space12
    static let rowGap: CGFloat = 14
    static let radius = IslandDesignTokens.radius
    static let controlRadius = IslandDesignTokens.controlRadius
    static let cardRadius = IslandDesignTokens.cardRadius
    static let lineWidth: CGFloat = 1
    static let iconSize: CGFloat = 16
    static let controlSize = IslandDesignTokens.control
    static let disabledOpacity: Double = 0.4
    static let minimumHeight: CGFloat = 300
    static let thumbnailHeight: CGFloat = 86
    static let composerMinimumHeight: CGFloat = 34
    static let composerMaximumHeight: CGFloat = 106
    static let commandMenuMaximumHeight: CGFloat = 220
    static let commandRowHeight: CGFloat = 40
    static let toolbarHeight: CGFloat = 48
    static let composerRadius: CGFloat = 17
    static let readingInset: CGFloat = 30
    static let defaultWidth: CGFloat = 440
    static let minimumWidth: CGFloat = 360
    static let maximumWidth: CGFloat = 640
    static let screenInset: CGFloat = 16
    static let entranceDuration = IslandDesignTokens.feedback
    static let previewSize = CGSize(width: 700, height: 520)
    static let historyBatch = 50
    static let bottomSlop: CGFloat = 60
    static let codeScale: CGFloat = 0.9
    static let paragraphLineSpacing: CGFloat = 0.25
}
