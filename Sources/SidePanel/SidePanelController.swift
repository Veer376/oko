import AppKit
import SwiftUI
import MarkdownUI

@MainActor
struct SidePanelActions {
    var onSend: () -> Void = {}
    var onAddContext: () -> Void = {}
    var onAddScreenshot: () -> Void = {}
    var onContextAccessibility: () -> Void = {}
    var onNewConversation: () -> Void = {}
    var onStop: () -> Void = {}
    var onResumeQueue: () -> Void = {}
    var onClearQueue: () -> Void = {}
    var onAllowScreenRecording: () -> Void = {}
    var onSelectChat: (UUID) -> Void = { _ in }
    var onSpeak: (CodexTimelineItem) -> Void = { _ in }
    var onLoadSkills: () -> Void = {}
    var onExpand: () -> Void = {}
    var onCollapse: () -> Void = {}
    var onClose: () -> Void = {}
}

@MainActor
final class SidePanelPresentation: ObservableObject {
    @Published private(set) var timeline = CodexTimelineSnapshot()
    @Published private(set) var agent = CodexAgentDisplay()
    @Published private(set) var playingMessageID: String?
    @Published private(set) var speechWarning: String?
    @Published private(set) var availableSkills: [CodexSkill] = []
    @Published private(set) var skillsError: String?
    @Published private(set) var contentFocus: ConversationContentFocus = .none
    @Published private(set) var voice = VoiceDisplay()
    @Published private(set) var voiceScene: SceneEvidence?
    @Published private(set) var voiceContext: CodexAttachment?
    @Published var compactPreviewOpen = false
    @Published var compactVisible = false
    @Published var visible = false
    @Published var focusRequest = UUID()
    private var parsed: [String: (source: String, value: MarkdownContent)] = [:]

    func update(timeline: CodexTimelineSnapshot, agent: CodexAgentDisplay) {
        // Cache all unchanged rows, including terminal messages. Updating a
        // tool or the active answer must not parse the whole conversation.
        let IDs = Set(timeline.items.map(\.id))
        parsed = parsed.filter { IDs.contains($0.key) }
        if self.timeline != timeline { self.timeline = timeline }
        if self.agent != agent { self.agent = agent }
    }
    func setFocus(_ focus: ConversationContentFocus) { contentFocus = focus }
    func updateVoiceContext(_ attachment: CodexAttachment?) { if voiceContext != attachment { voiceContext = attachment } }
    func updateVoiceScene(_ evidence: SceneEvidence?) { if voiceScene != evidence { voiceScene = evidence } }
    func updateVoice(_ display: VoiceDisplay) {
        // Provider dismissal does not dismiss the interaction's visible result.
        if display.phase == .idle, case .voice = contentFocus,
           voice.phase == .failed || voice.phase == .ready { return }
        if voice != display { voice = display }
    }
    func updatePlaying(messageID: String?, warning: String? = nil) { playingMessageID = messageID; speechWarning = warning }
    func updateSkills(_ skills: [CodexSkill], error: String?) { availableSkills = skills; skillsError = error }
    func markdown(for item: CodexTimelineItem) -> MarkdownContent {
        if let cached = parsed[item.id], cached.source == item.text { return cached.value }
        let content = MarkdownContent(item.text)
        parsed[item.id] = (item.text, content)
        return content
    }
}

enum SidePanelGeometry {
    /// Target bounds use Quartz top-left coordinates; screen frames use AppKit
    /// bottom-left coordinates. The primary screen establishes the conversion.
    static func appKitRect(_ quartz: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: quartz.minX, y: primaryTop - quartz.maxY, width: quartz.width, height: quartz.height)
    }
    static func frame(in visible: CGRect, width: CGFloat) -> CGRect {
        let inset = SidePanelTokens.screenInset
        let available = max(1, visible.width - inset * 2)
        let width = min(available, max(min(SidePanelTokens.minimumWidth, available),
            min(SidePanelTokens.maximumWidth, width)))
        return CGRect(x: visible.maxX - inset - width, y: visible.minY + inset,
            width: width, height: max(1, visible.height - inset * 2))
    }
}

private final class ConversationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns exactly one persistent panel and its hosted view. Hiding does not
/// clear the draft or change the agent, microphone, or cursor pill lifetime.
@MainActor
final class SidePanelController: NSObject, NSWindowDelegate {
    private let composer: SidePanelComposerModel
    private let actions: SidePanelActions
    private let presentation: SidePanelPresentation
    private var window: ConversationPanel?
    private var selectedScreen: NSScreen?
    private var placing = false
    private let defaults: UserDefaults
    private static let widthKey = "SidePanel.width"
    var isVisible: Bool { window?.isVisible == true }

    init(composer: SidePanelComposerModel, actions: SidePanelActions, presentation: SidePanelPresentation = SidePanelPresentation(), defaults: UserDefaults = .standard) {
        self.composer = composer; self.actions = actions; self.presentation = presentation; self.defaults = defaults
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    func show(targetBounds: CGRect? = nil, focusComposer: Bool = true) {
        if isVisible {
            if focusComposer { window?.makeKeyAndOrderFront(nil); presentation.focusRequest = UUID() }
            return
        }
        let screen: NSScreen?
        if let targetBounds, let primary = NSScreen.screens.first {
            let target = SidePanelGeometry.appKitRect(targetBounds, primaryTop: primary.frame.maxY)
            screen = NSScreen.screens.max { intersectionArea($0.frame, target) < intersectionArea($1.frame, target) }
                .flatMap { intersectionArea($0.frame, target) > 0 ? $0 : nil }
        } else { screen = nil }
        selectedScreen = screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main ?? NSScreen.screens.first
        guard let selectedScreen else { return }
        let window = createWindow()
        let remembered = defaults.double(forKey: Self.widthKey)
        place(in: selectedScreen, width: remembered > 0 ? remembered : SidePanelTokens.defaultWidth)
        let newlyVisible = !window.isVisible
        if newlyVisible { window.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0 }
        presentation.visible = true
        if focusComposer { window.makeKeyAndOrderFront(nil); presentation.focusRequest = UUID() }
        else { window.orderFrontRegardless() }
        if newlyVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : SidePanelTokens.entranceDuration
                window.animator().alphaValue = 1
            }
        }
    }
    func hide() {
        presentation.visible = false
        window?.orderOut(nil)
    }
    func update(timeline: CodexTimelineSnapshot, agent: CodexAgentDisplay) {
        presentation.update(timeline: timeline, agent: agent)
    }
    func updatePlaying(messageID: String?, warning: String? = nil) { presentation.updatePlaying(messageID: messageID, warning: warning) }
    func updateSkills(_ skills: [CodexSkill], error: String? = nil) { presentation.updateSkills(skills, error: error) }
    func nativeWindow() -> NSPanel? { window }
    func windowShouldClose(_ sender: NSWindow) -> Bool { actions.onClose(); return false }
    func windowDidResize(_ notification: Notification) {
        guard !placing, let window, let selectedScreen else { return }
        let width = window.frame.width
        defaults.set(min(SidePanelTokens.maximumWidth, max(SidePanelTokens.minimumWidth, width)), forKey: Self.widthKey)
        place(in: selectedScreen, width: width)
    }
    @objc private func displaysChanged() {
        guard isVisible else { return }
        if let previous = selectedScreen,
           let current = NSScreen.screens.first(where: { $0 === previous }) { selectedScreen = current }
        else { selectedScreen = NSScreen.main ?? NSScreen.screens.first }
        if let selectedScreen { place(in: selectedScreen, width: window?.frame.width ?? SidePanelTokens.defaultWidth) }
        else { hide() }
    }
    private func place(in screen: NSScreen, width: CGFloat) {
        placing = true
        let frame = SidePanelGeometry.frame(in: screen.visibleFrame, width: width)
        window?.minSize = NSSize(width: min(SidePanelTokens.minimumWidth, frame.width),
                                height: min(SidePanelTokens.minimumHeight, frame.height))
        window?.setFrame(frame, display: true)
        placing = false
    }
    private func createWindow() -> ConversationPanel {
        if let window { return window }
        let panel = ConversationPanel(contentRect: .zero,
            styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Companion"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.minSize = NSSize(width: SidePanelTokens.minimumWidth, height: SidePanelTokens.minimumHeight)
        panel.maxSize = NSSize(width: SidePanelTokens.maximumWidth, height: CGFloat.greatestFiniteMagnitude)
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: SidePanelView(composer: composer,
            presentation: presentation, actions: actions, onClose: actions.onClose))
        window = panel
        return panel
    }
    private func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let area = a.intersection(b); return area.isNull ? 0 : area.width * area.height
    }
    deinit { NotificationCenter.default.removeObserver(self) }
}
