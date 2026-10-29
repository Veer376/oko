import SwiftUI
import DynamicNotchKit
import MVCIslandCore

/// Sole DynamicNotchKit adapter; replace it without changing core event semantics.
@MainActor
final class NotchSurface {
    private let notch: DynamicNotch<IslandDetailCard, CompactLeadingWing, CompactTrailingWing>
    private let wingMotion: CompactWingAnimationState

    init(controller: MVCIslandController) {
        let motion = CompactWingAnimationState()
        wingMotion = motion
        notch = DynamicNotch(hoverBehavior: .all, style: .notch) {
            IslandDetailCard(controller: controller, includesTopBand: false)
        } compactLeading: {
            CompactLeadingWing(controller: controller, motion: motion)
        } compactTrailing: {
            CompactTrailingWing(controller: controller, motion: motion)
        }
        // Default transitions hide the notch for 250 ms between expanded and
        // compact. A direct morph keeps the hover target stable on re-entry.
        notch.expandedHeader = { size in AnyView(IslandTopBand(controller: controller, cameraWidth: size.width, height: size.height)) }
        notch.transitionConfiguration.skipIntermediateHides = true
    }

    func display(_ state: IslandViewState, on screen: NSScreen) async {
        // All agent events update one motion source, keeping both wings in sync.
        // Repeated events during attention replace content without restarting the shape.
        // The controller snapshot is read before the library's async transition.
        wingMotion.update(from: state)
        switch state.presentation {
        case .hidden: await notch.hide()
        case .compact, .attention: await notch.compact(on: screen)
        case .details: await notch.expand(on: screen)
        }
    }

    func update(_ state: IslandViewState) { wingMotion.update(from: state) }

    func stop() {
        wingMotion.stop()
        notch.dismiss()
    }

    func setRequestKeyboardFocus(_ allowed: Bool) { notch.setRequestKeyboardFocus(allowed) }

    func updatePointerLocation(_ point: CGPoint) { notch.updatePointerLocation(point) }

    var visibleFrame: CGRect? { notch.visibleFrame }
}

/// Shared wing dimensions and motion policy. DynamicNotchKit measures the
/// compact views to animate the outer black shape; changing the view hierarchy
/// during attention causes a one-frame width jump and blurred text flicker.
enum CompactWingMotion {
    static let compactWidth: CGFloat = 22
    static let leadingAttentionWidth: CGFloat = 170
    static let trailingAttentionWidth: CGFloat = 166

    static func shape(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: 0.48, extraBounce: 0)
    }

    static func text(isAttention: Bool, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return .easeOut(duration: isAttention ? 0.22 : 0.13)
            .delay(isAttention ? 0.11 : 0)
    }
}

/// The icon precedes the event title at the outer leading edge. Keep the
/// content mounted while the wing reveals, preserving the original morph.
struct CompactLeadingWing: View {
    @ObservedObject var controller: MVCIslandController
    @ObservedObject var motion: CompactWingAnimationState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isAttention = motion.expanded
        let width = isAttention ? CompactWingMotion.leadingAttentionWidth : CompactWingMotion.compactWidth
        ZStack(alignment: .leading) {
            // Compact activity stays camera-anchored as the event reveals.
            IslandActivityIndicator(snapshot: controller.state.snapshot)
                .frame(width: 16, height: 18)
                .opacity(isAttention ? 0 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08).delay(isAttention ? 0 : 0.13), value: isAttention)
                .padding(.trailing, 6)
                .frame(width: width, alignment: .trailing)
            HStack(spacing: 6) {
                IslandEventIndicator(severity: motion.severity)
                    .frame(width: 16, height: 18)
                Text(motion.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 140, alignment: .leading)
            }
            .padding(.leading, 4)
            .opacity(isAttention ? 1 : 0)
            .animation(CompactWingMotion.text(isAttention: isAttention, reduceMotion: reduceMotion),
                       value: isAttention)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: isAttention ? CompactWingMotion.leadingAttentionWidth : CompactWingMotion.compactWidth,
               alignment: .leading)
        .clipped()
        .animation(CompactWingMotion.shape(reduceMotion: reduceMotion), value: isAttention)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(motion.expanded ? motion.title : controller.state.snapshot.title)
        .accessibilityValue(motion.expanded ? motion.detail : controller.state.snapshot.detail)
        .accessibilityHint("Open conversation")
        .accessibilityAddTraits(.isButton)
        .onTapGesture { controller.dispatch(.interaction(.actionSelected(.openConversation))) }
    }
}

/// Detail is right-justified at the outer event edge. Compact status stays
/// mounted but fades out during attention, avoiding a redundant event icon.
struct CompactTrailingWing: View {
    @ObservedObject var controller: MVCIslandController
    @ObservedObject var motion: CompactWingAnimationState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isAttention = motion.expanded
        ZStack(alignment: .trailing) {
            Group {
                if controller.state.snapshot.diagnosticCaptureActive {
                    Image(systemName: "record.circle").foregroundStyle(.red)
                } else { Color.clear }

            }
            .frame(width: 16, height: 18)
            .opacity(isAttention ? 0 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08).delay(isAttention ? 0 : 0.13), value: isAttention)
            Text(motion.detail)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 158, alignment: .trailing)
                .opacity(isAttention ? 1 : 0)
                .animation(CompactWingMotion.text(isAttention: isAttention, reduceMotion: reduceMotion),
                           value: isAttention)
        }
        .padding(.trailing, 4)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: isAttention ? CompactWingMotion.trailingAttentionWidth : CompactWingMotion.compactWidth,
               alignment: .trailing)
        .clipped()
        .animation(CompactWingMotion.shape(reduceMotion: reduceMotion), value: isAttention)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(motion.expanded ? motion.title : controller.state.snapshot.title)
        .accessibilityValue(motion.expanded ? motion.detail : controller.state.snapshot.detail)
        .accessibilityHint("Open conversation")
        .accessibilityAddTraits(.isButton)
        .onTapGesture { controller.dispatch(.interaction(.actionSelected(.openConversation))) }
    }
}


/// Events retain their own meaning when live work changes underneath them.
/// A current phase must never supply the icon for an older notification.
struct IslandEventIndicator: View {
    let severity: IslandNotificationSeverity
    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(severity == .failure ? Color(red: 1, green: 0.376, blue: 0.412) : .white)
            .accessibilityHidden(true)
    }
    private var symbol: String {
        switch severity {
        case .progress: "info.circle"
        case .completion: "text.bubble"
        case .failure: "exclamationmark.circle.fill"
        }
    }
}

// Fixture adapter; production uses the original separately anchored wings above.
struct CompactWing: View {
    let controller: MVCIslandController
    let leading: Bool
    @StateObject private var motion = CompactWingAnimationState()
    var body: some View {
        Group { if leading { CompactLeadingWing(controller: controller, motion: motion) } else { CompactTrailingWing(controller: controller, motion: motion) } }
            .onAppear { motion.update(from: controller.state) }
            .onChange(of: controller.state) { _, value in motion.update(from: value) }
    }
}
