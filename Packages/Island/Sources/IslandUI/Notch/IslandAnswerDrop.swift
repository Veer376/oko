import AppKit
import SwiftUI
import IslandCore

/// Detached compact answer pill below the physical notch (or below the floating
/// agent pill on notchless displays), powered by the shared `LiquidDropPhysics`.
///
/// Geometry and drawing only: IslandCore owns which line is shown and for how long.
enum IslandAnswerDrop {
    static let pillHeight: CGFloat = 28
    static let airGap: CGFloat = 7
    static let minimumPillWidth: CGFloat = 60
    static let maximumPillWidth: CGFloat = 380
    static let leadingInset: CGFloat = 12
    static let trailingInset: CGFloat = 5
    static let contentSpacing: CGFloat = 6
    static let arrowSlotSize: CGFloat = 18
    static let fontSize: CGFloat = 12

    /// Dynamic width fitting `line` plus the trailing open arrow, clamped to `[minimumPillWidth, maximumPillWidth]`.
    static func pillWidth(for line: String) -> CGFloat {
        let textWidth = measuredTextWidth(for: line)
        let needed = ceil(textWidth) + leadingInset + contentSpacing + arrowSlotSize + trailingInset
        return min(maximumPillWidth, max(minimumPillWidth, needed))
    }

    static func overflows(line: String) -> Bool {
        let needed = ceil(measuredTextWidth(for: line)) + leadingInset + contentSpacing + arrowSlotSize + trailingInset
        return needed > maximumPillWidth
    }

    private static func measuredTextWidth(for line: String) -> CGFloat {
        (line as NSString).size(withAttributes: [
            .font: SignatureTypography.native(size: fontSize, weight: .medium)
        ]).width
    }

    static func line(in state: IslandViewState) -> String? {
        state.presentation == .details || state.presentation == .hidden ? nil : state.compactAnswerLine
    }
}

/// 1.5 pt rounded downward arrow matching Oko's signature icon grammar.
private struct PillDownArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 12
        let sy = rect.height / 12
        var path = Path()
        path.move(to: CGPoint(x: 6 * sx, y: 2.5 * sy))
        path.addLine(to: CGPoint(x: 6 * sx, y: 9.25 * sy))
        path.move(to: CGPoint(x: 3.25 * sx, y: 6.5 * sy))
        path.addLine(to: CGPoint(x: 6 * sx, y: 9.25 * sy))
        path.addLine(to: CGPoint(x: 8.75 * sx, y: 6.5 * sy))
        return path
    }
}

/// Detached liquid answer pill rendered outside the `NotchShape` mask (or below
/// the floating agent pill on notchless displays). Clicking opens the conversation.
struct IslandAnswerDropView: View {
    @ObservedObject var controller: IslandController
    let notchSize: CGSize
    var anchorWidth: CGFloat = 96
    /// Explicit height of the anchor body above `notchSize.height`.
    /// When `nil` (physical notch), extends above the top edge (`anchorY + 10`).
    /// When set (floating agent pill), matches the agent pill's own height so the
    /// quick-answer pill detaches strictly from the agent pill with clear air above it.
    var anchorHeight: CGFloat? = nil
    var anchorCornerRadius: CGFloat = 12
    var onVisibilityChanged: ((Bool) -> Void)? = nil
    @StateObject private var physics = LiquidDropPhysics()
    @State private var displayedLine: String?
    @State private var isHoveringPill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var anchorY: CGFloat {
        notchSize.height > 0 ? notchSize.height : 34
    }

    private var dropProfile: LiquidDropProfile {
        LiquidDropProfile(
            anchorY: anchorY,
            airGap: IslandAnswerDrop.airGap,
            cornerRadius: nil,
            useMetaballBridge: true,
            anchorWidth: anchorWidth,
            anchorHeight: anchorHeight ?? (anchorY + 10),
            anchorCornerRadius: anchorCornerRadius,
            tuckedOffset: -22,
            contentBlurAmount: 5
        )
    }

    var body: some View {
        let activeLine = IslandAnswerDrop.line(in: controller.state)
        Group {
            if physics.isVisible || activeLine != nil {
                TimelineView(.animation(paused: !physics.isAnimating)) { timeline in
                    let canvasWidth = max(112, ceil(max(physics.width.x, IslandAnswerDrop.minimumPillWidth)) + 28)
                    let canvasHeight = anchorY + IslandAnswerDrop.airGap + IslandAnswerDrop.pillHeight + 12

                    ZStack(alignment: .top) {
                        LiquidDropSilhouette(physics: physics, canvasSize: CGSize(width: canvasWidth, height: canvasHeight))
                            .allowsHitTesting(false)

                        if let line = displayedLine ?? activeLine {
                            pillForeground(line: line)
                        }
                    }
                    .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
                    .onChange(of: timeline.date) { _, date in
                        physics.tick(at: date)
                    }
                }
            }
        }
        .onAppear {
            physics.onClosed = {
                displayedLine = nil
                onVisibilityChanged?(false)
            }
            syncLine(activeLine)
        }
        .onChange(of: activeLine) { _, next in
            syncLine(next)
        }
        .onChange(of: anchorY) { _, _ in
            syncLine(activeLine)
        }
    }

    private func syncLine(_ line: String?) {
        if let line {
            displayedLine = line
            onVisibilityChanged?(true)
            let size = CGSize(width: IslandAnswerDrop.pillWidth(for: line), height: IslandAnswerDrop.pillHeight)
            physics.sync(isOpen: true, targetSize: size, profile: dropProfile, reduceMotion: reduceMotion)
        } else {
            let size = CGSize(width: physics.width.t, height: IslandAnswerDrop.pillHeight)
            physics.sync(isOpen: false, targetSize: size, profile: dropProfile, reduceMotion: reduceMotion)
            if !physics.isVisible {
                onVisibilityChanged?(false)
            }
        }
    }

    private func pillForeground(line: String) -> some View {
        let pW = max(20, physics.width.x)
        let pH = max(16, physics.height.x)
        let opacity = max(0, min(1, Double(physics.contentOpacity.x)))
        let textBlur = max(0, physics.contentBlur.x)
        let rim = max(0, min(1, Double(physics.rimOpacity.x)))
        let overflows = IslandAnswerDrop.overflows(line: line)

        return HStack(spacing: IslandAnswerDrop.contentSpacing) {
            pillLabel(line: line, overflows: overflows)
            pillArrowButton
        }
        .padding(.leading, IslandAnswerDrop.leadingInset)
        .padding(.trailing, IslandAnswerDrop.trailingInset)
        .frame(width: pW, height: pH)
        .overlay(pillRim(opacity: rim))
        .contentShape(Capsule())
        .opacity(opacity)
        .blur(radius: textBlur)
        .offset(y: physics.y.x)
        .onHover { hovering in
            isHoveringPill = hovering
        }
        .onTapGesture {
            controller.openCompactSurface()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Answer")
        .accessibilityValue(line)
        .accessibilityHint("Open conversation")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("island.answer.line")
    }

    private func pillLabel(line: String, overflows: Bool) -> some View {
        Text(line)
            .font(SignatureTypography.font(size: IslandAnswerDrop.fontSize, weight: .medium))
            .foregroundStyle(IslandNotchStyle.text)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .mask(pillFadeMask(overflows: overflows))
    }

    @ViewBuilder
    private func pillFadeMask(overflows: Bool) -> some View {
        if overflows {
            LinearGradient(
                stops: [
                    Gradient.Stop(color: .black, location: 0),
                    Gradient.Stop(color: .black, location: 0.86),
                    Gradient.Stop(color: .clear, location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        } else {
            Color.black
        }
    }

    private var pillArrowButton: some View {
        ZStack {
            Circle()
                .fill(IslandNotchStyle.text.opacity(isHoveringPill ? 0.18 : 0.09))
            PillDownArrowShape()
                .stroke(
                    IslandNotchStyle.text.opacity(isHoveringPill ? 1.0 : 0.62),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 9.5, height: 9.5)
                .offset(y: isHoveringPill ? 0.65 : 0)
        }
        .frame(width: IslandAnswerDrop.arrowSlotSize, height: IslandAnswerDrop.arrowSlotSize)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHoveringPill)
    }

    private func pillRim(opacity: Double) -> some View {
        Capsule()
            .strokeBorder(
                LinearGradient(
                    colors: [
                        IslandNotchStyle.text.opacity(0.18 * opacity),
                        IslandNotchStyle.text.opacity(0.06 * opacity)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
    }
}
