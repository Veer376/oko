import AppKit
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
        let width = CompactWingContent(state)?.shoulderWidth ?? wingMotion.shoulderWidth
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
}

/// Shared shoulder dimensions and motion policy. Explicit symmetric widths
/// give the native shell one geometry target without measurement feedback.
enum CompactWingMotion {
    static let liveWidth: CGFloat = 24
    static func shoulderWidth(for cue: IslandHeaderCue?) -> CGFloat {
        guard let cue else { return 84 }
        let title = (cue.title as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold)
        ]).width + 16 + 6 + 4
        let detail = (cue.detail as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 12)
        ]).width + 4
        // The physical camera remains fixed: both shoulders share one bounded
        // width, including short audio cues and longer event summaries.
        return min(148, max(84, ceil(max(title, detail))))
    }

    static func shape(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: 0.48, extraBounce: 0)
    }

    static func text(isAttention: Bool, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return .easeOut(duration: isAttention ? 0.22 : 0.13)
            .delay(isAttention ? 0.11 : 0)
    }
}

/// Persistent activity and transient cues use the same mounted wing hosts.
/// Tool changes replace only the clipped glyph in the trailing shoulder.
struct CompactLeadingWing: View {
    @ObservedObject var controller: MVCIslandController
    @ObservedObject var motion: CompactWingAnimationState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            switch motion.content {
            case .cue(let cue):
                IslandCueLeading(cue: cue, snapshot: controller.state.snapshot)
                    .id(cue.id).transition(.identity)
                    .padding(.leading, 4)
            case .activity(let activity):
                IslandBrandMark().frame(width: CompactWingMotion.liveWidth, height: 20)
                    .id(activity.kind).transition(.identity)
            case nil: EmptyView()
            }
        }
        // Live glyphs reveal through the shell's width clip. Applying another
        // delayed opacity animation to retained TimelineViews can leave their
        // compositor layers invisible after an idle gap. Cues retain the fade.
        .opacity(motion.activity != nil || motion.expanded ? 1 : 0)
        .animation(motion.activity != nil ? nil : CompactWingMotion.text(isAttention: motion.expanded, reduceMotion: reduceMotion), value: motion.expanded)
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
        .frame(width: motion.shoulderWidth, alignment: .leading)
        .clipped().contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(motion.cue == nil ? "Open conversation" : motion.title)
        .accessibilityValue(motion.detail)
        .accessibilityHidden(!motion.expanded)
        .accessibilityHint("Open conversation").accessibilityAddTraits(.isButton)
        .onTapGesture { controller.dispatch(.interaction(.actionSelected(.openConversation))) }
    }
}

struct CompactTrailingWing: View {
    @ObservedObject var controller: MVCIslandController
    @ObservedObject var motion: CompactWingAnimationState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .trailing) {
            switch motion.content {
            case .cue(let cue):
                IslandCueTrailing(cue: cue).id(cue.id).transition(.identity)
                    .padding(.trailing, 4)
            case .activity(let activity):
                IslandLiveActivityView(activity: activity, snapshot: controller.state.snapshot,
                                       active: motion.expanded && controller.state.presentation != .details)
                    .frame(width: CompactWingMotion.liveWidth, height: 20)
            case nil: EmptyView()
            }
        }
        // Live glyphs reveal through the shell's width clip. Applying another
        // delayed opacity animation to retained TimelineViews can leave their
        // compositor layers invisible after an idle gap. Cues retain the fade.
        .opacity(motion.activity != nil || motion.expanded ? 1 : 0)
        .animation(motion.activity != nil ? nil : CompactWingMotion.text(isAttention: motion.expanded, reduceMotion: reduceMotion), value: motion.expanded)
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
        .frame(width: motion.shoulderWidth, alignment: .trailing)
        .clipped().contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(motion.title).accessibilityValue(motion.detail)
        .accessibilityHidden(!motion.expanded)
        .accessibilityHint("Open conversation").accessibilityAddTraits(.isButton)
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
