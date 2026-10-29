import AppKit
import SwiftUI
import MVCIslandCore

@MainActor
final class FloatingEventSurface {
    private let panel: RequestFloatingPanel
    private let host: NSHostingView<FloatingEventView>
    init(controller: MVCIslandController) {
        panel = RequestFloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NSHostingView(rootView: FloatingEventView(controller: controller))
        panel.contentView = host; panel.backgroundColor = .clear; panel.isOpaque = false
        panel.acceptsMouseMovedEvents = true
        panel.hasShadow = true; panel.level = .floating; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.hidesOnDeactivate = false
    }
    func display(_ presentation: IslandPresentation, on screen: NSScreen) {
        guard presentation != .hidden else { hide(); return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let width = min(screen.visibleFrame.width - 24, max(260, size.width))
        let height = min(screen.visibleFrame.height - 24, max(44, size.height))
        let frame = CGRect(x: screen.visibleFrame.midX - width / 2, y: screen.visibleFrame.maxY - height - 12, width: width, height: height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.orderFrontRegardless()
    }
    func setRequestKeyboardFocus(_ allowed: Bool) {
        panel.allowsRequestKeyboardFocus = allowed
        if allowed { panel.makeKey() } else if panel.isKeyWindow { panel.resignKey() }
    }
    func hide() { panel.orderOut(nil) }
    func dismiss() {
        panel.orderOut(nil); panel.contentView = nil; panel.close()
    }
    var visibleFrame: CGRect? { panel.isVisible ? panel.frame : nil }
}
private final class RequestFloatingPanel: NSPanel {
    var allowsRequestKeyboardFocus = false
    override var canBecomeKey: Bool { allowsRequestKeyboardFocus }
    override var canBecomeMain: Bool { false }
}
private struct FloatingEventView: View {
    @ObservedObject var controller: MVCIslandController
    var body: some View {
        Group {
            if controller.state.presentation == .details { IslandDetailCard(controller: controller) }
            else {
                HStack(spacing: 8) {
                    Button { controller.dispatch(.interaction(.actionSelected(.openConversation))) } label: {
                        HStack(spacing: 8) {
                            if let event = controller.state.attention { IslandEventIndicator(severity: event.severity) }
                            else { IslandActivityIndicator(snapshot: controller.state.snapshot) }
                            Text(controller.state.attention?.title ?? controller.state.snapshot.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        }.frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
                    }.help("Open conversation").accessibilityLabel("Open conversation")
                    if controller.state.snapshot.canStop {
                        Button { controller.dispatch(.interaction(.actionSelected(.stop))) } label: { Image(systemName: "stop.fill").frame(width: 32, height: 32) }
                            .help("Stop").accessibilityLabel("Stop")
                    }
                }.padding(.horizontal, 16).frame(width: 356, height: 48)
            }
        }.foregroundStyle(.white).buttonStyle(.plain)
            .background(.black, in: RoundedRectangle(cornerRadius: 18))
            .onHover { controller.dispatch(.interaction($0 ? .pointerEntered : .pointerExited)) }
    }
}
