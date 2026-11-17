import AppKit
import SwiftUI
import MarkdownUI
import IslandCore

@MainActor
struct SidePanelActions {
    var onSend: () -> Void = {}
    var onToggleComposerVoice: () -> Void = {}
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
    var onOpenSettings: () -> Void = {}
    var onSelectModel: (String) -> Bool = { _ in false }
    var onSelectThinking: (CodexReasoningEffort) -> Bool = { _ in false }
    var onRefreshModels: () -> Void = {}
    var onPermissionDecision: (UUID, ResourcePermissionDecision) -> Void = { _, _ in }
    var onRevokePermission: (UUID) -> Void = { _ in }
    var onAddPermission: () -> Void = {}
    var onManagePermissions: () -> Void = {}
    var onClose: () -> Void = {}
    var onOpenPanel: () -> Void = {}
    var onPrepareCommands: () -> Void = {}
    var onPreview: @MainActor (SidePanelPreview) -> Void = { _ in }
}

@MainActor
final class SidePanelPresentation: ObservableObject {
    @Published private(set) var timeline = CodexTimelineSnapshot()
    @Published private(set) var agent = CodexAgentDisplay()
    @Published private(set) var playingMessageID: String?
    @Published private(set) var speechWarning: String?
    @Published private(set) var availableSkills: [CodexSkill] = []
    @Published private(set) var skillsError: String?
    @Published private(set) var modelChoices: [SidePanelModelChoice] = []
    @Published private(set) var thinkingChoices: [SidePanelThinkingChoice] = []
    @Published private(set) var canSelectModel = false
    func updateModelChoices(_ models: [SidePanelModelChoice], thinking: [SidePanelThinkingChoice], canSelect: Bool) {
        if modelChoices != models { modelChoices = models }
        if thinkingChoices != thinking { thinkingChoices = thinking }
        if canSelectModel != canSelect { canSelectModel = canSelect }
    }
    @Published private(set) var contentFocus: ConversationContentFocus = .none
    @Published private(set) var voice = VoiceDisplay()
    @Published private(set) var voiceScene: SceneEvidence?
    @Published private(set) var voiceContext: CodexAttachment?
    @Published var interactions: InteractionRequestStore?
    @Published private(set) var pendingPermissions: [PendingResourcePermission] = []
    @Published private(set) var permissionGrants: [ResourcePermissionGrant] = []
    @Published private(set) var permissionError: String?
    @Published var activity = IslandActivitySnapshot()
    @Published var gradientAudioBars = true
    @Published var settingsPresented = false
    @Published var historyPresented = false
    @Published var canStop = false
    @Published var diagnosticCaptureActive = false
    @Published var visible = false
    @Published var focusRequest = UUID()
    @Published var preview: SidePanelPreview?
    private var parsed: [String: (source: String, value: MarkdownContent)] = [:]
    private(set) var deliveryStatuses: [String: IslandMessageStatus] = [:]
    private var deliveries: [String: CodexTimelineItem.Delivery] = [:]
    private var deliveryConversation: UUID?

    func updateDelivery(_ snapshot: CodexTimelineSnapshot, now: Date = .now) {
        let switched = deliveryConversation != snapshot.conversationID
        if switched { deliveries.removeAll(); deliveryStatuses.removeAll(); deliveryConversation = snapshot.conversationID }
        let current = Dictionary(uniqueKeysWithValues: snapshot.items.compactMap { item in item.delivery.map { (item.id, $0) } })
        deliveryStatuses = deliveryStatuses.filter { current[$0.key] != nil }
        for (id, delivery) in current where deliveries[id] != delivery {
            let expiry: Date? = delivery == .sending ? nil : switched ? .distantPast : now.addingTimeInterval(3)
            deliveryStatuses[id] = .init(text: delivery.rawValue, expiresAt: expiry)
        }
        deliveries = current
    }

    func update(timeline: CodexTimelineSnapshot, agent: CodexAgentDisplay) {
        if self.timeline.conversationID != timeline.conversationID { preview = nil }
        updateDelivery(timeline)
        // Cache all unchanged rows, including terminal messages. Updating a
        // tool or the active answer must not parse the whole conversation.
        let IDs = Set(timeline.items.map(\.id))
        parsed = parsed.filter { IDs.contains($0.key) }
        if self.timeline != timeline { self.timeline = timeline }
        if self.agent != agent { self.agent = agent }
    }
    func setFocus(_ focus: ConversationContentFocus) { contentFocus = focus }
    func setPermissions(pending: [PendingResourcePermission], grants: [ResourcePermissionGrant], error: String?) {
        if pendingPermissions != pending { pendingPermissions = pending }
        if permissionGrants != grants { permissionGrants = grants }
        if permissionError != error { permissionError = error }
    }
    func updateVoiceContext(_ attachment: CodexAttachment?) { if voiceContext != attachment { voiceContext = attachment } }
    func updateVoiceScene(_ evidence: SceneEvidence?) { if voiceScene != evidence { voiceScene = evidence } }
    func updateVoice(_ display: VoiceDisplay) {
        // Provider dismissal does not dismiss the interaction's visible result.
        if display.phase == .idle, case .voice = contentFocus,
           voice.phase == .failed || voice.phase == .ready { return }
        if voice != display { voice = display }
    }
    func hasVoiceInput(in composer: ComposerModel) -> Bool {
        if composer.voiceAppend != nil { return true }
        guard case .voice = contentFocus else { return false }
        return activity.isVoiceDraft || [.preparing, .listening, .finalizing].contains(voice.phase)
    }
    func composerText(for composer: ComposerModel) -> String {
        // A bound draft previews its existing text and dictation together.
        // A standalone shortcut only previews what it will actually submit.
        if composer.voiceAppend != nil { return composer.displayText }
        return hasVoiceInput(in: composer) ? voice.transcript : composer.text
    }
    func updatePlaying(messageID: String?, warning: String? = nil) { playingMessageID = messageID; speechWarning = warning }
    func updateSkills(_ skills: [CodexSkill], error: String?) { availableSkills = skills; skillsError = error }
    func markdown(for item: CodexTimelineItem) -> MarkdownContent {
        let text = item.displayText ?? item.text
        if let cached = parsed[item.id], cached.source == text { return cached.value }
        let content = MathRendering.content(text)
        parsed[item.id] = (text, content)
        return content
    }
}

/// Geometry uses AppKit points; the source window uses Quartz coordinates.
enum SidePanelGeometry {
    static func appKitRect(_ quartz: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: quartz.minX, y: primaryTop - quartz.maxY, width: quartz.width, height: quartz.height)
    }
    static func frame(in visible: CGRect, width: CGFloat, height: CGFloat = 620, remembered: CGRect? = nil) -> CGRect {
        let available = visible.insetBy(dx: 16, dy: 16)
        let width = min(max(1, available.width), max(min(360, available.width), min(640, width.isFinite ? width : 440)))
        let height = min(max(1, available.height), max(min(360, available.height), min(900, height.isFinite ? height : 620)))
        let origin = remembered?.origin ?? CGPoint(x: available.maxX - width, y: available.maxY - height)
        let x = origin.x.isFinite ? origin.x : available.maxX - width
        let y = origin.y.isFinite ? origin.y : available.maxY - height
        return CGRect(x: min(max(available.minX, x), available.maxX - width),
                      y: min(max(available.minY, y), available.maxY - height), width: width, height: height)
    }
}
private final class ConversationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The only conversation window owner. Hide/settings never reconstruct its
/// hosted view, composer, history or editor. Only the header initiates dragging.
@MainActor
final class SidePanelController: NSObject, NSWindowDelegate {
    private let composer: ComposerModel
    private let actions: SidePanelActions
    private let presentation: SidePanelPresentation
    private let settingsContent: @MainActor () -> AnyView
    private let defaults: UserDefaults
    private var window: ConversationPanel?
    private var placing = false
    private var appearance: NSAppearance?
    var isVisible: Bool { window?.isVisible == true }
    init(composer: ComposerModel, actions: SidePanelActions, presentation: SidePanelPresentation = .init(),
         defaults: UserDefaults = .standard, settingsContent: @escaping @MainActor () -> AnyView = { AnyView(EmptyView()) }) {
        self.composer = composer; self.actions = actions; self.presentation = presentation
        self.defaults = defaults; self.settingsContent = settingsContent
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    func setAppearance(_ value: NSAppearance?) { appearance = value; window?.appearance = value }
    func show(targetBounds: CGRect? = nil, focusComposer: Bool = true) {
        if isVisible {
            if focusComposer { window?.makeKeyAndOrderFront(nil); presentation.focusRequest = UUID() }
            return
        }
        let source = targetBounds.flatMap { bounds -> NSScreen? in
            guard let primary = NSScreen.screens.first else { return nil }
            let target = SidePanelGeometry.appKitRect(bounds, primaryTop: primary.frame.maxY)
            return NSScreen.screens.filter { $0.frame.intersects(target) }.max {
                let a = $0.frame.intersection(target), b = $1.frame.intersection(target)
                return a.width * a.height < b.width * b.height
            }
        }
        guard let screen = source ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.screens.first else { return }
        let panel = createWindow()
        let stored = defaults.string(forKey: frameKey(screen)).map(NSRectFromString)
        let oldWidth = defaults.double(forKey: "SidePanel.width")
        placing = true
        configureLimits(panel, on: screen)
        panel.setFrame(SidePanelGeometry.frame(in: screen.visibleFrame, width: stored?.width ?? (oldWidth > 0 ? oldWidth : 440),
                                              height: stored?.height ?? 620, remembered: stored), display: true)
        placing = false; presentation.visible = true
        if focusComposer { panel.makeKeyAndOrderFront(nil); presentation.focusRequest = UUID() }
        else { panel.orderFrontRegardless() }
    }
    func hide() {
        presentation.preview = nil; presentation.settingsPresented = false; presentation.visible = false
        window?.orderOut(nil)
    }
    func showPreview(_ preview: SidePanelPreview) {
        presentation.settingsPresented = false
        show(focusComposer: false)
        guard isVisible else { return }
        window?.makeKeyAndOrderFront(nil)
        presentation.preview = preview
    }
    func update(timeline: CodexTimelineSnapshot, agent: CodexAgentDisplay) { presentation.update(timeline: timeline, agent: agent) }
    func updatePlaying(messageID: String?, warning: String? = nil) { presentation.updatePlaying(messageID: messageID, warning: warning) }
    func updateSkills(_ skills: [CodexSkill], error: String? = nil) { presentation.updateSkills(skills, error: error) }
    func nativeWindow() -> NSPanel? { window }
    func windowShouldClose(_ sender: NSWindow) -> Bool { actions.onClose(); return false }
    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidResize(_ notification: Notification) { saveFrame() }
    func windowDidChangeScreen(_ notification: Notification) { displaysChanged() }
    private func configureLimits(_ panel: NSPanel, on screen: NSScreen) {
        let width = max(1, screen.visibleFrame.width - 32), height = max(1, screen.visibleFrame.height - 32)
        panel.minSize = NSSize(width: min(360, width), height: min(360, height))
        panel.maxSize = NSSize(width: min(640, width), height: min(900, height))
    }
    private func frameKey(_ screen: NSScreen) -> String {
        "Conversation.frame." + String(describing: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? "default")
    }
    private func saveFrame() {
        guard !placing, let window, let screen = window.screen else { return }
        defaults.set(NSStringFromRect(window.frame), forKey: frameKey(screen))
        defaults.set(window.frame.width, forKey: "SidePanel.width")
    }
    @objc private func displaysChanged() {
        guard !placing, isVisible, let window, let screen = window.screen ?? NSScreen.screens.first else { return }
        placing = true
        configureLimits(window, on: screen)
        window.setFrame(SidePanelGeometry.frame(in: screen.visibleFrame, width: window.frame.width,
                                              height: window.frame.height, remembered: window.frame), display: true)
        placing = false
    }
    private func createWindow() -> ConversationPanel {
        if let window { return window }
        let panel = ConversationPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = AppBrand.displayName; panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(type)?.isHidden = true }
        panel.level = .floating; panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false; panel.isMovable = true
        panel.isMovableByWindowBackground = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.appearance = appearance; panel.hasShadow = true; panel.delegate = self
        let host = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation,
            actions: actions, onClose: actions.onClose, settingsContent: settingsContent))
        // Native geometry owns window limits; message content must never resize it.
        host.sizingOptions = []
        // Keep the host below an AppKit content container. A hosting view used
        // directly as contentView resets NSWindow limits on later layout passes.
        let container = NSView()
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        host.frame = container.bounds
        window = panel; return panel
    }
    deinit { NotificationCenter.default.removeObserver(self) }
}

struct PanelDragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
