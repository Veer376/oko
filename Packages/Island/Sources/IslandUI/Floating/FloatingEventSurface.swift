import AppKit
import SwiftUI
import IslandCore

@MainActor
final class FloatingEventSurface {
    private let panel: RequestFloatingPanel
    private let host: NSHostingView<FloatingEventView>
    private var retired = false
    init(controller: IslandController) {
        panel = RequestFloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NSHostingView(rootView: FloatingEventView(controller: controller))
        panel.contentView = host; panel.backgroundColor = .clear; panel.isOpaque = false
        panel.acceptsMouseMovedEvents = true
        panel.hasShadow = true; panel.level = .floating; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.hidesOnDeactivate = false
    }
    func display(_ presentation: IslandPresentation, on screen: NSScreen) {
        guard !retired else { return }
        guard presentation != .hidden else { hide(); return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let width = min(screen.visibleFrame.width - 24, max(96, size.width))
        let height = min(screen.visibleFrame.height - 24, max(36, size.height))
        let frame = CGRect(x: screen.visibleFrame.midX - width / 2, y: screen.visibleFrame.maxY - height - 12, width: width, height: height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.orderFrontRegardless()
    }
    func setRequestKeyboardFocus(_ allowed: Bool) {
        guard !retired else { return }
        panel.allowsRequestKeyboardFocus = allowed
        if allowed { panel.makeKey() } else if panel.isKeyWindow { panel.resignKey() }
    }
    func hide() { panel.orderOut(nil) }
    func dismiss() {
        retired = true
        panel.orderOut(nil); panel.contentView = nil; panel.close()
    }
    var visibleFrame: CGRect? { panel.isVisible ? panel.frame : nil }
}
private final class RequestFloatingPanel: NSPanel {
    var allowsRequestKeyboardFocus = false
    override var canBecomeKey: Bool { allowsRequestKeyboardFocus }
    override var canBecomeMain: Bool { false }
}
struct FloatingEventView: View {
    @ObservedObject var controller: IslandController
    var body: some View {
        let line = IslandAnswerDrop.line(in: controller.state)
        VStack(spacing: 0) {
            if controller.state.presentation == .details { IslandDetailCard(controller: controller) }
            else if let cue = controller.state.headerCue {
                Button { controller.openCompactSurface() } label: {
                    HStack(spacing: 16) {
                        IslandBrandMark(controller.state.snapshot, cue: cue).accessibilityHidden(true)
                        IslandCueTrailing(cue: cue)
                    }
                    .padding(.horizontal, 16).frame(width: 356, height: 48)
                    .contentShape(Rectangle())
                }.accessibilityLabel(cue.title).accessibilityValue(cue.detail).accessibilityHint("Open conversation")
            } else if let activity = controller.state.liveActivity {
                let setup = activity.kind == .voiceSetup
                Button { controller.openCompactSurface() } label: {
                    HStack(spacing: 16) {
                        IslandBrandMark(controller.state.snapshot, activity: activity)
                        if setup { Spacer(minLength: 0) }
                        IslandLiveActivityView(activity: activity, snapshot: controller.state.snapshot,
                                               gradientEnabled: controller.gradientAudioBars)
                    }.padding(.horizontal, setup ? 18 : 0).frame(width: setup ? 116 : 96, height: 36)
                        .padding(.bottom, setup ? IslandLiveActivityProgress.compactExtension : 0)
                        .contentShape(Rectangle())
                }.help(activity.title).accessibilityLabel(activity.title)
            } else if line != nil {
                Button { controller.openCompactSurface() } label: {
                    IslandBrandMark(controller.state.snapshot).frame(width: 96, height: 36).contentShape(Rectangle())
                }.accessibilityLabel("Open conversation")
            }
            // A display without a notch carries the same line under its floating mark.
            if let line {
                IslandAnswerLineText(line: line).frame(maxWidth: IslandLayout.width - 28)
                    .padding(.bottom, IslandAnswerDrop.bottomInset)
            }
        }.foregroundStyle(.white).buttonStyle(.plain)
            .background(.black, in: RoundedRectangle(cornerRadius: 18))
            .overlay { IslandSetupShellOverlay(controller: controller) }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .onHover { controller.dispatch(.interaction($0 ? .pointerEntered : .pointerExited)) }
    }
}
