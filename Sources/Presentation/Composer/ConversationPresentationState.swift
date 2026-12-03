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
    var onDeleteChat: (UUID) -> Void = { _ in }
    var onSpeak: (AgentTimelineItem) -> Void = { _ in }
    var onLoadSkills: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onSelectModel: (String) -> Bool = { _ in false }
    var onSelectThinking: (AgentReasoningEffort) -> Bool = { _ in false }
    var onRefreshModels: () -> Void = {}
    var onPermissionDecision: (UUID, ResourcePermissionDecision) -> Void = { _, _ in }
    var onRevokePermission: (UUID) -> Void = { _ in }
    var onManagePermissions: () -> Void = {}
    var onClose: () -> Void = {}
    var onOpenPanel: () -> Void = {}
    var onPrepareCommands: () -> Void = {}
    var onPreview: @MainActor (SidePanelPreview) -> Void = { _ in }
}

@MainActor
final class SidePanelPresentation: ObservableObject {
    @Published private(set) var timeline = AgentTimelineSnapshot()
    @Published private(set) var agent = AgentDisplay()
    @Published private(set) var playingMessageID: String?
    @Published private(set) var speechWarning: String?
    @Published private(set) var availableSkills: [AgentSkill] = []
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
    @Published private(set) var voiceContext: AgentAttachment?
    @Published var interactions: InteractionRequestStore?
    @Published private(set) var pendingPermissions: [PendingResourcePermission] = []
    @Published private(set) var permissionGrants: [ResourcePermissionGrant] = []
    @Published private(set) var permissionError: String?
    @Published var activity = IslandActivitySnapshot()
    @Published var gradientAudioBars = true
    @Published var canStop = false
    @Published var diagnosticCaptureActive = false
    @Published var focusRequest = UUID()
    private var parsed: [String: (source: String, value: MarkdownContent)] = [:]
    private(set) var deliveryStatuses: [String: IslandMessageStatus] = [:]
    private var deliveries: [String: AgentTimelineItem.Delivery] = [:]
    private var deliveryConversation: UUID?

    func updateDelivery(_ snapshot: AgentTimelineSnapshot, now: Date = .now) {
        let switched = deliveryConversation != snapshot.conversationID
        if switched { deliveries.removeAll(); deliveryStatuses.removeAll(); deliveryConversation = snapshot.conversationID }
        let current = Dictionary(uniqueKeysWithValues: snapshot.items.compactMap { item in item.delivery.map { (item.id, $0) } })
        deliveryStatuses = deliveryStatuses.filter { current[$0.key] != nil }
        for (id, delivery) in current where deliveries[id] != delivery {
            let indicator: IslandMessageStatus.Indicator = switch delivery {
            case .sending: .pending
            case .delivered: .delivered
            case .ingested: .ingested
            }
            deliveryStatuses[id] = .init(text: delivery.rawValue, indicator: indicator, expiresAt: nil)
        }
        deliveries = current
    }

    func update(timeline: AgentTimelineSnapshot, agent: AgentDisplay) {
        updateDelivery(timeline)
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
    func updateVoiceContext(_ attachment: AgentAttachment?) { if voiceContext != attachment { voiceContext = attachment } }
    func updateVoiceScene(_ evidence: SceneEvidence?) { if voiceScene != evidence { voiceScene = evidence } }
    func updateVoice(_ display: VoiceDisplay) {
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
        if composer.voiceAppend != nil { return composer.displayText }
        return hasVoiceInput(in: composer) ? voice.transcript : composer.text
    }
    func updatePlaying(messageID: String?, warning: String? = nil) { playingMessageID = messageID; speechWarning = warning }
    func updateSkills(_ skills: [AgentSkill], error: String?) { availableSkills = skills; skillsError = error }
    func markdown(for item: AgentTimelineItem) -> MarkdownContent {
        let text = item.displayText ?? item.text
        if let cached = parsed[item.id], cached.source == text { return cached.value }
        let content = MathRendering.content(text)
        parsed[item.id] = (text, content)
        return content
    }
}

/// Keep Stop/Send decisions testable and independent of view reconstruction.
enum SidePanelPrimaryAction: Equatable {
    case send, steer, stop, forceStop
    static func resolve(hasDraftInput: Bool, canStop: Bool, stopping: Bool, working: Bool) -> Self {
        if stopping { return .forceStop }
        if hasDraftInput { return working ? .steer : .send }
        return canStop ? .stop : .send
    }
    var symbol: String { switch self { case .send, .steer: "arrow.up"; case .stop: "stop.fill"; case .forceStop: "stop.circle.fill" } }
    var title: String { switch self { case .send: "Send message"; case .steer: "Steer current request"; case .stop: "Stop"; case .forceStop: "Force stop" } }
    var stops: Bool { self == .stop || self == .forceStop }
}

/// MarkdownUI 2.4.1's Swift 5 style factory is nonisolated. Defer native
/// content construction to this View's main-actor body instead of moving
/// non-Sendable SwiftUI views across actors or weakening Swift 6 checking.
struct SidePanelMarkdownBlock<Content: View>: View {
    private let content: @MainActor () -> Content
    nonisolated init(@ViewBuilder _ content: @escaping @MainActor () -> Content) { self.content = content }
    var body: some View { content() }
}

@MainActor
final class SidePanelStyleLabel<Content: View> {
    let content: Content
    init(_ content: Content) { self.content = content }
}
func sidePanelStyleLabel<Content: View>(_ content: sending Content) -> SidePanelStyleLabel<Content> {
    MainActor.assumeIsolated { SidePanelStyleLabel(content) }
}
