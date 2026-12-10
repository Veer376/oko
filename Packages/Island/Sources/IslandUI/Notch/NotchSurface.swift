import AppKit
import SwiftUI
import DynamicNotchKit
import IslandCore

/// Sole DynamicNotchKit adapter; replace it without changing core event semantics.
@MainActor
final class NotchSurface {
    private let notch: DynamicNotch<IslandDetailCard, CompactLeadingWing, CompactTrailingWing>
    private let wingMotion: CompactWingAnimationState

    init(controller: IslandController) {
        let motion = CompactWingAnimationState()
        wingMotion = motion
        notch = DynamicNotch(hoverBehavior: .all, style: .notch(topCornerRadius: 15, bottomCornerRadius: IslandLayout.outerCornerRadius)) {
            IslandDetailCard(controller: controller, includesTopBand: false)
        } compactLeading: {
            CompactLeadingWing(controller: controller, motion: motion)
        } compactTrailing: {
            CompactTrailingWing(controller: controller, motion: motion)
        }
        // Default transitions hide the notch for 250 ms between expanded and
        // compact. A direct morph keeps the hover target stable on re-entry.
        notch.expandedHeader = { size in AnyView(IslandTopBand(controller: controller, cameraWidth: size.width, height: size.height)) }
        notch.surfaceOverlay = { sideInset in
            AnyView(IslandSetupShellOverlay(controller: controller, sideInset: sideInset))
        }
        notch.detachedOverlay = { notchSize in
            AnyView(IslandAnswerDropView(controller: controller, notchSize: notchSize))
        }
        notch.backdropOverlay = { notchSize in
            AnyView(IslandListeningGlowView(controller: controller, motion: motion, notchSize: notchSize))
        }
        notch.transitionConfiguration.skipIntermediateHides = true
        notch.backingHeightFraction = IslandLayout.backingHeightFraction
        notch.glassDepth = IslandDesignTokens.notchGlassDepth
        notch.expandedContentInset = 0
        // The library's base transitions are 400 ms; shell and reader have independent tokens.
        notch.transitionConfiguration.animationDurationScale = IslandDesignTokens.shellTransition / 0.4
        notch.compactContentVisible = false
        motion.expansionChanged = { [weak notch] visible in
            notch?.compactContentVisible = visible
        }
    }

    func display(_ state: IslandViewState, on screen: NSScreen) async {
        // All agent events update one motion source, keeping both wings in sync.
        // Repeated events during attention replace content without restarting the shape.
        // The controller snapshot is read before the library's async transition.
        update(state)
        switch state.presentation {
        case .hidden: await notch.hide()
        case .compact, .attention: await notch.compact(on: screen)
        case .details: await notch.expand(on: screen)
        }
    }

    func update(_ state: IslandViewState) {
        // Rest keeps a physical-notch hover target, without empty black wings.
        // The answer pill detaches below the notch, so the top shoulders stay tight.
        let width = CompactWingContent(state)?.shoulderWidth ?? wingMotion.shoulderWidth
        // The voice download draws its line under the compact shell.
        let bottomInset = state.setupMode.waitingActivity?.kind == .voiceSetup ? IslandLiveActivityProgress.compactExtension : 0
        if notch.compactBottomInset != bottomInset { notch.compactBottomInset = bottomInset }
        if notch.compactContentWidth != width {
            withAnimation(CompactWingMotion.shape(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                notch.compactContentWidth = width
            }
        }
        wingMotion.update(from: state, deferInitialReveal: notch.windowController == nil)
    }

    func stop() {
        wingMotion.stop()
        notch.dismiss()
    }

    func setRequestKeyboardFocus(_ allowed: Bool) { notch.setRequestKeyboardFocus(allowed) }

    func updatePointerLocation(_ point: CGPoint) { notch.updatePointerLocation(point) }

    var visibleFrame: CGRect? { notch.visibleFrame }
    var hoverFrame: CGRect? { notch.hoverFrame }
}

/// Shared shoulder dimensions and motion policy. Explicit symmetric widths
/// give the native shell one geometry target without measurement feedback.
enum CompactWingMotion {
    /// Width of each live shoulder. Leaves 5 pt trailing bleed past the 24 pt
    /// mark slot so glances, shakes, and hops stay >= 2 pt clear of the notch
    /// shell's clip edge without adding unused slack next to the camera housing.
    static let liveWidth: CGFloat = 29
    static let markWidth: CGFloat = 24
    static let markHeight: CGFloat = 26
    static let cueInset: CGFloat = 4
    static let maximumShoulderWidth: CGFloat = 148
    static func shoulderWidth(for cue: IslandHeaderCue?) -> CGFloat {
        guard let cue else { return 84 }
        let title = (cue.title as NSString).size(withAttributes: [
            .font: SignatureTypography.native(size: 12, weight: .medium)
        ]).width
        // Both shoulders use the same width; context does not widen the burst.
        return min(maximumShoulderWidth, max(84, ceil(title + IslandCueTrailing.spacing + IslandCueTrailing.iconWidth + cueInset)))
    }

    static func shape(reduceMotion: Bool, opening: Bool = false) -> Animation? {
        guard !reduceMotion else { return nil }
        let duration = IslandDesignTokens.notchShape
        return opening ? .bouncy(duration: duration) : .smooth(duration: duration, extraBounce: 0)
    }

    static func text(isAttention: Bool, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return .easeOut(duration: IslandDesignTokens.animationDuration(isAttention ? 0.22 : 0.13))
            .delay(isAttention ? IslandDesignTokens.animationDuration(0.11) : 0)
    }
}

/// Persistent activity and transient cues use the same mounted wing hosts.
/// Tool changes replace only the clipped glyph in the trailing shoulder.
struct CompactLeadingWing: View {
    @ObservedObject var controller: IslandController
    @ObservedObject var motion: CompactWingAnimationState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            if motion.content != nil {
                IslandBrandMark(controller.state.snapshot, activity: motion.activity, cue: motion.cue, active: motion.expanded)
                    .frame(width: CompactWingMotion.markWidth, height: CompactWingMotion.markHeight)
            }
        }
        // Live glyphs reveal through the shell's width clip. Applying another
        // delayed opacity animation to retained TimelineViews can leave their
        // compositor layers invisible after an idle gap. Cues retain the fade.
        .opacity(motion.activity != nil || motion.expanded ? 1 : 0)
        .animation(motion.activity != nil ? nil : CompactWingMotion.text(isAttention: motion.expanded, reduceMotion: reduceMotion), value: motion.expanded)
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
        .frame(width: motion.shoulderWidth, alignment: .leading)
        // Eye motion can cross the mark's layout box. The notch shell clips the reveal.
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(controller.state.setupMode.waitingActivity != nil ? motion.title : "Open conversation")
        .accessibilityHidden(!motion.expanded || motion.cue != nil)
        .accessibilityHint(controller.state.setupMode.waitingActivity != nil ? "Open setup" : "Open conversation")
        .accessibilityAddTraits(.isButton)
        .onTapGesture { controller.openCompactSurface() }
    }
}

struct CompactTrailingWing: View {
    @ObservedObject var controller: IslandController
    @ObservedObject var motion: CompactWingAnimationState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .trailing) {
            switch motion.content {
            case .cue(let cue):
                IslandCueTrailing(cue: cue).id(cue.id).transition(.identity)
                    .padding(.trailing, CompactWingMotion.cueInset)
            case .activity(let activity):
                IslandLiveActivityView(activity: activity, snapshot: controller.state.snapshot,
                                       active: motion.expanded && controller.state.presentation != .details,
                                       gradientEnabled: controller.gradientAudioBars)
                    .frame(width: CompactWingMotion.markWidth, height: CompactWingMotion.markHeight)
            case .line, nil: EmptyView()
            }
        }
        // Live glyphs reveal through the shell's width clip. Applying another
        // delayed opacity animation to retained TimelineViews can leave their
        // compositor layers invisible after an idle gap. Cues retain the fade.
        .opacity(motion.activity != nil || motion.expanded ? 1 : 0)
        .animation(motion.activity != nil ? nil : CompactWingMotion.text(isAttention: motion.expanded, reduceMotion: reduceMotion), value: motion.expanded)
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
        .frame(width: motion.shoulderWidth, alignment: .trailing)
        // Live icon motion can cross the 20 pt row; the notch shell clips the reveal.
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(motion.title).accessibilityValue(motion.detail)
        .accessibilityHidden(!motion.expanded || (motion.cue == nil && motion.activity == nil))
        .accessibilityHint(controller.state.setupMode.waitingActivity != nil ? "Open setup" : "Open conversation")
        .accessibilityAddTraits(.isButton)
        .onTapGesture { controller.openCompactSurface() }
    }
}


// Fixture adapter; production uses the original separately anchored wings above.
struct CompactWing: View {
    let controller: IslandController
    let leading: Bool
    @StateObject private var motion = CompactWingAnimationState()
    var body: some View {
        Group { if leading { CompactLeadingWing(controller: controller, motion: motion) } else { CompactTrailingWing(controller: controller, motion: motion) } }
            .onAppear { motion.update(from: controller.state) }
            .onChange(of: controller.state) { _, value in motion.update(from: value) }
    }
}
