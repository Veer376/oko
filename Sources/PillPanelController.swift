import AppKit
import SwiftUI

/// Prevents the desktop overlay from ever being key/main, even if asked to become so.
private final class ClickThroughPillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PillPanelController {
    private var panel: ClickThroughPillPanel?

    /// Tested without displaying the window or invoking OS keyboard services.
    func safetyProperties() -> (clickThrough: Bool, canBecomeKey: Bool, canBecomeMain: Bool, nonactivating: Bool) {
        let window = createPanelIfNeeded()
        return (
            window.ignoresMouseEvents,
            window.canBecomeKey,
            window.canBecomeMain,
            window.styleMask.contains(.nonactivatingPanel)
        )
    }

    func show(_ phase: InteractionState.Phase) {
        guard phase != .hidden else {
            hide()
            return
        }
        let window = createPanelIfNeeded()
        let pointer = NSEvent.mouseLocation
        let display = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        guard let display else { return }

        // Place once on press. Release updates content in place; there is no cursor tracker.
        if !window.isVisible || phase == .held {
            window.setFrame(PillPlacement.frame(at: pointer, within: display.visibleFrame), display: false)
        }
        (window.contentView as? NSHostingView<PillViewContainer>)?.rootView = PillViewContainer(phase: phase)
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func createPanelIfNeeded() -> ClickThroughPillPanel {
        if let panel { return panel }
        let result = ClickThroughPillPanel(
            contentRect: NSRect(x: 0, y: 0, width: 218, height: 72),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        result.level = .floating
        result.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        result.ignoresMouseEvents = true
        result.hidesOnDeactivate = false
        result.isOpaque = false
        result.backgroundColor = .clear
        result.hasShadow = false
        result.isMovable = false
        result.isReleasedWhenClosed = false
        result.contentView = NSHostingView(rootView: PillViewContainer(phase: .held))
        panel = result
        return result
    }
}

/// Ten-point invisible margins let SwiftUI paint a soft shadow without clipping.
private struct PillViewContainer: View {
    let phase: InteractionState.Phase

    var body: some View {
        PillView(phase: phase).frame(width: 218, height: 72)
    }
}
