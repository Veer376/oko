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

    func show(_ voiceState: VoiceDisplay, agent: CodexAgentDisplay = CodexAgentDisplay()) {
        guard voiceState.isVisible || agent.isVisible else {
            hide()
            return
        }
        let window = createPanelIfNeeded()
        let pointer = NSEvent.mouseLocation
        let display = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        guard let display else { return }

        let size = PillView.panelSize(voice: voiceState, agent: agent)
        // Place once per layout change, not continuously while cursor moves.
        if !window.isVisible || window.frame.size != size {
            window.setFrame(PillPlacement.frame(
                at: pointer, within: display.visibleFrame, size: size
            ), display: false)
        }
        (window.contentView as? NSHostingView<PillView>)?.rootView = PillView(
            display: voiceState, agent: agent
        )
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
            contentRect: NSRect(x: 0, y: 0, width: 378, height: 208),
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
        result.contentView = NSHostingView(rootView: PillView(display: VoiceDisplay(phase: .demo)))
        panel = result
        return result
    }
}
