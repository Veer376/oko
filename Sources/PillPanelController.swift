import AppKit
import SwiftUI

/// Nonactivating overlay, always click-through so it never steals pointer input.
private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Separate content hosting model. Never replace NSHostingView.rootView for
/// every streamed token: the native scroll position and layout stay stable.
@MainActor
private final class CompanionContentPresentation: ObservableObject {
    @Published var snapshot: CompanionContentSnapshot?
}

private struct CompanionContentPanelRoot: View {
    @ObservedObject var model: CompanionContentPresentation

    var body: some View {
        if let snapshot = model.snapshot {
            CompanionContentView(
                content: snapshot,
                height: CompanionContentMetrics.preferredHeight(for: snapshot))
        } else {
            Color.clear.frame(width: CompanionContentMetrics.width, height: 1)
        }
    }
}

@MainActor
final class PillPanelController {
    private let animateTransitions: Bool
    // Native geometry tests must not depend on compositor animation progress
    // (for example, while a desktop shield obscures the XCTest host).
    init(animateTransitions: Bool = true, automaticPointerSampling: Bool = true) {
        self.animateTransitions = animateTransitions; self.automaticPointerSampling = automaticPointerSampling
    }
    private let automaticPointerSampling: Bool
    private var compactPointer: CompactPointerPolicy?
    var onCompactProtectionChanged: () -> Void = {}
    var isCompactInteractionProtected: Bool { sharedContent && (compactPointer?.isProtected == true || conversation?.compactPreviewOpen == true) }
    private var panel: CompanionPanel?
    private var contentPanel: CompanionPanel?
    private let character = CompanionLivePresentation()
    private let content = CompanionContentPresentation()
    private var contentTarget: NSRect?
    private var follower: PillFollowGeometry?
    private var currentScreen: NSScreen?
    private var compactFrame: NSRect = .zero
    private var timer: Timer?
    private var motionDismissal: PillMotionDismissal?
    private var expanded = false
    private var conversation: SidePanelPresentation?
    private var conversationActions = SidePanelActions()
    private var sharedContent = false
    private var voice = VoiceDisplay()
    private var agent = CodexAgentDisplay()

    var isExpanded: Bool { expanded }

    func configureConversation(presentation: SidePanelPresentation, actions: SidePanelActions) {
        conversation = presentation; conversationActions = actions
        if let card = contentPanel {
            card.contentView = NSHostingView(rootView: CompactConversationView(presentation: presentation, actions: actions))
        }
    }

    func showCompactContent() {
        guard let conversation else { return }
        if panel?.isVisible != true { show(voice, agent: agent) }
        guard let pill = panel, let screen = currentScreen else { return }
        if !sharedContent { compactPointer = .init(origin: NSEvent.mouseLocation) }
        sharedContent = true; expanded = true; motionDismissal = nil
        conversation.compactVisible = true
        let envelope = PillFollowGeometry.expandedFrame(from: compactFrame, in: screen.visibleFrame,
            requestedSize: NSSize(width: CompanionContentMetrics.width,
                height: PillFollowGeometry.compactSize.height + 7 + SidePanelTokens.compactCardHeight))
        let capsule = NSRect(x: envelope.minX, y: envelope.maxY - PillFollowGeometry.compactSize.height,
            width: PillFollowGeometry.compactSize.width, height: PillFollowGeometry.compactSize.height)
        pill.setFrame(capsule, display: true)
        let card = createContentPanelIfNeeded()
        // Stable hosting root and window survive repeated shows and streaming.
        if !(card.contentView is NSHostingView<CompactConversationView>) {
            card.contentView = NSHostingView(rootView: CompactConversationView(presentation: conversation, actions: conversationActions))
        }
        let height = min(SidePanelTokens.compactCardHeight, max(1, capsule.minY - 7 - screen.visibleFrame.minY))
        let target = NSRect(x: capsule.minX, y: capsule.minY - 7 - height,
            width: min(CompanionContentMetrics.width, screen.visibleFrame.width), height: height)
        contentTarget = target; card.setFrame(target, display: true); card.orderFrontRegardless()
    }

    func hideCompactContent() {
        let wasProtected = isCompactInteractionProtected
        conversation?.compactVisible = false
        sharedContent = false; compactPointer = nil
        collapse()
        if wasProtected { onCompactProtectionChanged() }
    }

    func setSpeakingAudio(active: Bool) {
        character.setSpeakingAudio(active: active, level: active ? 0.55 : 0)
    }

    /// Internal inspection hook for native integration checks. Access alone
    /// does not create, activate, or move either window.
    func nativeWindows() -> (compact: NSPanel?, content: NSPanel?) {
        (panel, contentPanel)
    }

    /// Query real window attributes without displaying the panel.
    func safetyProperties() -> (clickThrough: Bool, canBecomeKey: Bool, canBecomeMain: Bool, nonactivating: Bool) {
        let window = createPanelIfNeeded()
        return (window.ignoresMouseEvents, window.canBecomeKey,
                window.canBecomeMain, window.styleMask.contains(.nonactivatingPanel))
    }

    func contentSafetyProperties() -> (scrollEnabled: Bool, canBecomeKey: Bool, nonactivating: Bool) {
        let card = createContentPanelIfNeeded()
        return (!card.ignoresMouseEvents, card.canBecomeKey,
                card.styleMask.contains(.nonactivatingPanel))
    }

    func show(_ voiceState: VoiceDisplay, agent: CodexAgentDisplay = CodexAgentDisplay()) {
        voice = voiceState
        self.agent = agent
        let window = createPanelIfNeeded()
        if !window.isVisible {
            expanded = false
            guard let screen = screen(at: NSEvent.mouseLocation) else { return }
            currentScreen = screen
            follower = PillFollowGeometry(pointer: NSEvent.mouseLocation)
            compactFrame = follower!.compactFrame(in: screen.visibleFrame)
            window.setFrame(compactFrame, display: false)
            updateContent()
            window.orderFrontRegardless()
            startFollowing()
        } else {
            updateContent()
            if expanded && !sharedContent {
                updateExpandedCard()
            }
        }
    }

    /// Legacy snapshot fixture path. Production conversation transitions are
    /// owned by AppCoordinator and use showCompactContent/hideCompactContent.
    func toggleExpanded() {
        guard panel?.isVisible == true else { return }
        expanded ? collapse() : expand()
    }

    func hide() {
        conversation?.compactVisible = false
        stopFollowing()
        expanded = false
        sharedContent = false; compactPointer = nil
        motionDismissal = nil
        follower = nil
        currentScreen = nil
        panel?.orderOut(nil)
        contentPanel?.orderOut(nil)
        content.snapshot = nil
        contentTarget = nil
    }

    private func expand() {
        guard let window = panel, let screen = currentScreen else { return }
        guard let payload = CompanionContentSelector.select(voice: voice, agent: agent) else { return }
        motionDismissal = PillMotionDismissal(origin: NSEvent.mouseLocation)
        expanded = true
        updateContent()
        // Reserve the maximum height before docking. The character remains
        // top-left and static even as text streams into the card.
        let envelope = PillFollowGeometry.expandedFrame(
            from: compactFrame, in: screen.visibleFrame,
            requestedSize: NSSize(
                width: CompanionContentMetrics.width,
                height: PillFollowGeometry.compactSize.height + 7
                    + CompanionContentMetrics.maximumHeight))
        let capsule = NSRect(
            x: envelope.minX,
            y: envelope.maxY - PillFollowGeometry.compactSize.height,
            width: PillFollowGeometry.compactSize.width,
            height: PillFollowGeometry.compactSize.height)
        window.setFrame(capsule, display: true)
        content.snapshot = payload
        let height = CompanionContentMetrics.preferredHeight(for: payload)
        let top = capsule.minY - 7
        let target = NSRect(x: capsule.minX, y: top - height,
                            width: CompanionContentMetrics.width, height: height)
        let card = createContentPanelIfNeeded()
        contentTarget = target
        card.setFrame(NSRect(x: target.minX, y: top - 1,
                             width: target.width, height: 1), display: false)
        card.orderFrontRegardless()
        animateCard(to: target)
    }

    private func collapse() {
        guard expanded, let window = panel else { return }
        expanded = false
        motionDismissal = nil
        contentPanel?.orderOut(nil)
        content.snapshot = nil
        contentTarget = nil
        guard let screen = screen(at: NSEvent.mouseLocation) else { hide(); return }
        currentScreen = screen
        follower = PillFollowGeometry(pointer: NSEvent.mouseLocation)
        compactFrame = follower!.compactFrame(in: screen.visibleFrame)
        updateContent()
        // A response may be pinned far from the current pointer: don't sweep a
        // huge window across the desktop during an outside-click collapse.
        let travel = hypot(window.frame.midX - compactFrame.midX,
                           window.frame.midY - compactFrame.midY)
        window.setFrame(compactFrame, display: true,
                        animate: animateTransitions && travel < 300 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func startFollowing() {
        guard timer == nil, automaticPointerSampling else { return }
        // High-frequency direct placement keeps the capsule tightly attached
        // to the mouse without rebuilding its SwiftUI content per tick.
        let clock = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func stopFollowing() {
        timer?.invalidate()
        timer = nil
        panel?.alphaValue = 1
    }

    private func tick() {
        guard let window = panel, window.isVisible else { return }
        let pointer = NSEvent.mouseLocation
        if expanded {
            if sharedContent {
                let owningScreen = NSScreen.screens.first { $0 === currentScreen }
                    ?? screen(at: window.frame.origin)
                    ?? NSScreen.main ?? NSScreen.screens.first
                if let owningScreen {
                    let allowed = owningScreen.visibleFrame
                    let envelope = window.frame.union(contentPanel?.frame ?? window.frame)
                    if currentScreen !== owningScreen || !allowed.contains(envelope) {
                        currentScreen = owningScreen
                        showCompactContent()
                    }
                }
                sampleCompactPointer(pointer, buttons: NSEvent.pressedMouseButtons != 0,
                    now: ProcessInfo.processInfo.systemUptime)
                return
            }
            // Permit movement from the original pointer position into the
            // card for scroll and text reading. Outside movement still closes.
            if motionDismissal?.shouldCollapse(at: pointer) == true {
                let pointerOrigin = motionDismissal?.origin ?? pointer
                let area = window.frame
                    .union(contentPanel?.frame ?? window.frame)
                    .union(NSRect(x: pointerOrigin.x, y: pointerOrigin.y,
                                  width: 1, height: 1))
                    .insetBy(dx: -30, dy: -30)
                if !area.contains(pointer) { collapse() }
            }
            return
        }
        guard var follower else { return }
        guard let screen = screen(at: pointer) else { return }

        // Screen changes include negative display origins and hot-plugged displays.
        if currentScreen !== screen {
            currentScreen = screen
            follower.reset(pointer: pointer)
            let frame = follower.compactFrame(in: screen.visibleFrame)
            self.follower = follower
            moveCompact(to: frame)
            return
        }

        // Stay click-through and keep following even while dragging/hovering.
        // Dim during a drag, but never introduce a movement dead zone.
        let draggingElsewhere = NSEvent.pressedMouseButtons != 0 && !window.frame.contains(pointer)
        window.alphaValue = draggingElsewhere ? 0.18 : 1

        if follower.advance(toward: pointer) {
            let frame = follower.compactFrame(in: screen.visibleFrame)
            self.follower = follower
            moveCompact(to: frame)
        } else {
            // Display or Dock bounds may change while the pointer stays still.
            let frame = follower.compactFrame(in: screen.visibleFrame)
            self.follower = follower
            if window.frame != frame { moveCompact(to: frame) }
        }
    }

    /// Drives the same native path in deterministic fixtures without moving
    /// the real cursor or generating global input events.
    func sampleCompactPointer(_ point: NSPoint, buttons: Bool, now: TimeInterval) {
        guard sharedContent, let card = contentPanel, let pill = panel, var policy = compactPointer else { return }
        let protectedBefore = isCompactInteractionProtected
        let dismiss = policy.sample(point, card: card.frame, pill: pill.frame, buttons: buttons,
                                    preview: conversation?.compactPreviewOpen == true, now: now)
        compactPointer = policy
        if protectedBefore != isCompactInteractionProtected { onCompactProtectionChanged() }
        if dismiss { conversationActions.onClose() }
    }

    private func moveCompact(to frame: NSRect) {
        guard frame != compactFrame else { return }
        compactFrame = frame
        panel?.setFrame(frame, display: false)
    }

    private func screen(at point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ??
        (currentScreen.flatMap { previous in NSScreen.screens.first { $0 === previous } }) ??
        NSScreen.main ?? NSScreen.screens.first
    }

    private func updateContent() {
        // Keep the original compact pill shape and teal status logic; only
        // the numeric state changes. Never reconstruct the character view.
        character.update(voice: voice, agent: agent)
    }

    private func updateExpandedCard() {
        guard let payload = CompanionContentSelector.select(voice: voice, agent: agent) else {
            collapse()
            return
        }
        content.snapshot = payload
        guard let capsule = panel else { return }
        let height = CompanionContentMetrics.preferredHeight(for: payload)
        let target = NSRect(x: capsule.frame.minX,
                            y: capsule.frame.minY - 7 - height,
                            width: CompanionContentMetrics.width, height: height)
        // Compare target, not animated frame: frequent Codex tokens must not
        // restart the 260 ms growth animation.
        guard target != contentTarget else { return }
        contentTarget = target
        animateCard(to: target)
    }

    private func animateCard(to target: NSRect) {
        guard let contentPanel else { return }
        guard animateTransitions else { contentPanel.setFrame(target, display: true); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.26
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            contentPanel.animator().setFrame(target, display: true)
        }
    }

    private func createContentPanelIfNeeded() -> CompanionPanel {
        if let contentPanel { return contentPanel }
        let card = CompanionPanel(
            contentRect: NSRect(x: 0, y: 0,
                                width: CompanionContentMetrics.width, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        card.level = .floating
        card.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        card.ignoresMouseEvents = false
        card.hidesOnDeactivate = false
        card.isOpaque = false
        card.backgroundColor = .clear
        card.hasShadow = false
        card.isMovable = false
        card.isReleasedWhenClosed = false
        if let conversation {
            card.contentView = NSHostingView(rootView: CompactConversationView(presentation: conversation, actions: conversationActions))
        } else { card.contentView = NSHostingView(rootView: CompanionContentPanelRoot(model: content)) }
        contentPanel = card
        return card
    }

    private func createPanelIfNeeded() -> CompanionPanel {
        if let panel { return panel }
        let window = CompanionPanel(
            contentRect: NSRect(origin: .zero, size: PillFollowGeometry.compactSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = false
        window.isReleasedWhenClosed = false
        panel = window
        window.contentView = NSHostingView(
            rootView: CompanionCompactCharacter(presentation: character))
        updateContent()
        return window
    }
}
