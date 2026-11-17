import AppKit
import SwiftUI
import IslandCore

/// The one line the compact notch grows downward to hold. Geometry and drawing
/// only: IslandCore owns which line is shown and for how long.
enum IslandAnswerDrop {
    /// Height the shell adds below the camera band.
    static let height: CGFloat = 28
    static let lineHeight: CGFloat = 18
    /// Clears the shell's bottom corners.
    static let bottomInset: CGFloat = 9
    static let sideInset: CGFloat = 18
    static let fontSize: CGFloat = 13

    /// The shoulder width at which the shell holds `line` whole, within the widest
    /// shoulder a cue may already take. A longer line ends in an ellipsis.
    static func shoulderWidth(for line: String, notchWidth: CGFloat, base: CGFloat) -> CGFloat {
        let text = (line as NSString).size(withAttributes: [
            .font: SignatureTypography.native(size: fontSize, weight: .medium)
        ]).width
        // The compact shell is the notch, two shoulders with an 8 pt inset each,
        // and its 6 pt top corners on both sides.
        let needed = (text + sideInset * 2 - notchWidth - 12) / 2 - 8
        return min(CompactWingMotion.maximumShoulderWidth, max(base, ceil(needed)))
    }

    static func line(in state: IslandViewState) -> String? {
        state.presentation == .details || state.presentation == .hidden ? nil : state.compactAnswerLine
    }
}

struct IslandAnswerLineText: View {
    let line: String
    var body: some View {
        Text(line).font(SignatureTypography.font(size: IslandAnswerDrop.fontSize, weight: .medium))
            .foregroundStyle(IslandNotchStyle.text)
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, IslandAnswerDrop.sideInset)
            .frame(height: IslandAnswerDrop.lineHeight)
            .accessibilityLabel("Answer").accessibilityValue(line)
            .accessibilityIdentifier("island.answer.line")
    }
}

/// Drawn inside the shell mask, in the band the shell opens below the camera.
struct IslandAnswerDropView: View {
    @ObservedObject var controller: IslandController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let line = IslandAnswerDrop.line(in: controller.state)
        ZStack(alignment: .bottom) {
            if let line {
                IslandAnswerLineText(line: line)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, IslandAnswerDrop.bottomInset)
                    .id(line)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -5)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        // The words arrive after the shell has started to open, and leave before it closes.
        .animation(reduceMotion ? nil : .easeOut(duration: IslandDesignTokens.animationDuration(line == nil ? 0.3 : 0.6))
            .delay(IslandDesignTokens.animationDuration(line == nil ? 0 : 0.35)), value: line)
        .allowsHitTesting(false)
    }
}
