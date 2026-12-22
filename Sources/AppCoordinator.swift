// File: AppCoordinator.swift
// Top-level application owner coordinating shortcuts, voice capture, agent execution, TTS speech,
// the notch/side-panel UI, `OkoActionRouter`, and `StageCoordinator`.

import SwiftUI
import IslandCore
import IslandUI
import AppKit
import AVFoundation
import ApplicationServices
import Combine

/// Bridges the registered shortcut to the single voice session owner.
@MainActor
final class AppCoordinator: NSObject, ObservableObject {
    // Fixture views may evaluate lazy settings capabilities. Keep their
    // conversation metadata and preferences away from the installed app.
    private static var isTestHost: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil }
    private static let preferences: UserDefaults = {
        if isTestHost {
            return UserDefaults(suiteName: "Oko.TestHost." + UUID().uuidString)!
        }
        return .standard
    }()
    var audioDuckingSupported: Bool { if #available(macOS 14.2, *) { return true }; return false }
    @Published private(set) var audioDuckingWarning: String?
    private lazy var audioDucking = AudioDuckingCoordinator(
        enabled: audioDuckingSupported && !Self.isTestHost,
        onWarning: { [weak self] warning in
            guard let self else { return }
            self.audioDuckingWarning = warning

        }
    )
    /// Push-to-talk records with the plain microphone. A hands-free conversation keeps one open
    /// of its own; Apple's voice processing lowers other audio itself while that one cancels
    /// echo, and Oko's own lowering cannot run beside it: it failed within about a second, at
    /// every send and every spoken answer (18 Dec 2026).
    private func makeMicrophone() -> ConversationMicrophone {
        let recording: @MainActor (UUID, Bool) -> Void = { [weak self] id, active in
            guard let self else { return }
            if active { audioDucking.acquire(id, reason: .recording) } else { audioDucking.release(id) }
        }
        return ConversationMicrophone(
            plain: MicrophoneCapture(onNativeCapture: recording), stream: NativeConversationAudioStream(),
            onNativeCapture: recording, onEchoCancellation: { [weak self] active in
                guard let self else { return }
                audioDucking.setEnabled(!active && audioDuckingSupported && !Self.isTestHost)
            })
    }
    @Published private(set) var selectedOpenAIModel = AppCoordinator.preferences.string(forKey: "Agent.openAIModel") ?? AgentRuntimeSettings.model
    @Published private(set) var selectedReasoningEffort = AppCoordinator.savedReasoning(
        for: AppCoordinator.preferences.string(forKey: "Agent.openAIModel") ?? AgentRuntimeSettings.model) ?? .low
    @Published private(set) var openAIModels: [AgentModel] = []
    @Published private(set) var modelCatalogMessage: String?
    @Published private(set) var loadingModelCatalog = false
    private var modelCatalogTask: Task<Void, Never>?
    private var modelCatalogToken = UUID()
    var harnessModel: String? { agent.harnessModel }
    var canSelectModel: Bool {
        canChangePanelConversation && !loadingModelCatalog && !isQuitting &&
        !account.isChangingAccount && (account.identityState == .connected || !openAIModels.isEmpty)
    }
    var reasoningOptions: [AgentReasoningEffort] {
        openAIModels.first { $0.id == selectedOpenAIModel }?.efforts ?? []
    }
    var usesModelDefaultReasoning: Bool {
        openAIModels.first { $0.id == selectedOpenAIModel }?.efforts.isEmpty == true
    }
    var thinkingChoices: [SidePanelThinkingChoice] {
        reasoningOptions.map { .init(selection: $0, selected: $0 == selectedReasoningEffort) }
    }
    var modelChoices: [SidePanelModelChoice] {
        var models = openAIModels.map { SidePanelModelChoice(selection: $0.id, name: $0.name, selected: $0.id == selectedOpenAIModel) }
        if !models.contains(where: \.selected) {
            models.append(.init(selection: selectedOpenAIModel, name: selectedOpenAIModel, available: false, selected: true))
        }
        return models
    }
    @discardableResult func selectComposerModel(_ value: String) -> Bool {
        guard canSelectModel, openAIModels.contains(where: { $0.id == value }) else { return false }
        selectOpenAIModel(value)
        return selectedOpenAIModel == value
    }
    @discardableResult func selectThinking(_ value: AgentReasoningEffort) -> Bool {
        guard canSelectModel, reasoningOptions.contains(value) else { return false }
        selectReasoningEffort(value)
        return selectedReasoningEffort == value
    }
    private func publishModelChoices() {
        panelPresentation.updateModelChoices(modelChoices, thinking: thinkingChoices, canSelect: canSelectModel)
    }

    private static func savedReasoning(for model: String) -> AgentReasoningEffort? {
        (preferences.dictionary(forKey: "Agent.reasoningEfforts")?[model] as? String).map { .init(rawValue: $0) }
    }

    private func saveReasoning() {
        var values = AppCoordinator.preferences.dictionary(forKey: "Agent.reasoningEfforts") ?? [:]
        values[selectedOpenAIModel] = selectedReasoningEffort.rawValue
        AppCoordinator.preferences.set(values, forKey: "Agent.reasoningEfforts")
    }

    func refreshModels() {
        loadModelCatalog(refresh: true, forceRestart: true)
    }

    private func loadModelCatalog(refresh: Bool, forceRestart: Bool = false) {
        guard !isQuitting else { return }
        if forceRestart {
            modelCatalogTask?.cancel()
            modelCatalogTask = nil
        } else if modelCatalogTask != nil {
            return
        }
        let token = UUID()
        modelCatalogToken = token
        loadingModelCatalog = true
        publishModelChoices()
        modelCatalogTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if modelCatalogToken == token {
                    loadingModelCatalog = false
                    modelCatalogTask = nil
                    publishModelChoices()
                }
            }
            do {
                let models = try await agent.listOpenAIModels(refresh: refresh)
                guard modelCatalogToken == token, !Task.isCancelled, !isQuitting else { return }
                openAIModels = models.filter { !$0.hidden }
                let accountSettled = account.identityState != .unchecked
                    && account.identityState != .checking
                    && !account.isAwaitingLogin
                    && !account.isChangingAccount
                if canChangeAgentSelection,
                   let model = openAIModels.first(where: { $0.id == selectedOpenAIModel })
                       ?? (accountSettled ? openAIModels.first : nil) {
                    applyModelSelection(model.id, effort: model.preferredEffort(AppCoordinator.savedReasoning(for: model.id)))
                }
                modelCatalogMessage = openAIModels.isEmpty ? "No models available for the picker." : nil
                if !openAIModels.isEmpty,
                   !openAIModels.contains(where: { $0.id == selectedOpenAIModel && ($0.efforts.isEmpty || $0.efforts.contains(selectedReasoningEffort)) }) {
                    modelCatalogMessage = accountSettled
                        ? "Selected model or reasoning level is unavailable. Choose an advertised option."
                        : nil
                }
                onboarding.refreshPrerequisites()
            } catch {
                guard modelCatalogToken == token, !Task.isCancelled, !isQuitting else { return }
                openAIModels = []
                modelCatalogMessage = "Could not refresh models. " + ((error as? AgentError)?.userMessage ?? "Try refreshing again.")
                onboarding.refreshPrerequisites()
            }
        }
    }

    func selectOpenAIModel(_ id: String) {
        guard canSelectModel, let model = openAIModels.first(where: { $0.id == id }) else { return }
        let effort = model.preferredEffort(AppCoordinator.savedReasoning(for: id))
        applyModelSelection(id, effort: effort)
    }

    private func applyModelSelection(_ id: String, effort: AgentReasoningEffort) {
        guard agent.selectModel(id, effort: effort) else { return }
        providerRegistry.select(modelID: id)
        guard selectedOpenAIModel != id || selectedReasoningEffort != effort else { return }
        selectedOpenAIModel = id; selectedReasoningEffort = effort
        AppCoordinator.preferences.set(id, forKey: "Agent.openAIModel"); saveReasoning()
        modelCatalogMessage = nil; conversationTraceID = UUID(); activeTrace = nil
        agent.prepare(); publishModelChoices()
    }

    func selectReasoningEffort(_ effort: AgentReasoningEffort) {
        guard canSelectModel, reasoningOptions.contains(effort),
              selectedReasoningEffort != effort,
              agent.selectModel(selectedOpenAIModel, effort: effort) else { return }
        selectedReasoningEffort = effort; saveReasoning(); modelCatalogMessage = nil
        agent.prepare(); publishModelChoices()
    }

    @Published var computerUseEnabled = AppCoordinator.preferences.bool(forKey: "ComputerUse.enabled") {
        didSet {
            AppCoordinator.preferences.set(computerUseEnabled, forKey: "ComputerUse.enabled")
            if !computerUseEnabled { agent.interrupt() }
        }
    }
    private var nextControlPolicy: ComputerControlPolicy { .init(enabled: computerUseEnabled) }
    func showComputerUsePermissions() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    /// Window context is always on in the app: there is no setting and nothing is
    /// stored. Fixtures switch it off to run a voice request without a capture.
    var attachWindowContext = true
    @Published private(set) var sceneContextMessage = ""
    private let sceneTracker = SceneTargetTracker()
    private let sceneStore = SceneArtifactStore()
    private let recordingContext = RecordingContextBinding()
    private let composerTargets = ComposerTargetStore()
    private let displaySnapshots = DisplaySnapshotStore()
    private let stageOverlay = StageOverlayController()
    private lazy var quickActions = QuickActionCoordinator(snapshots: displaySnapshots, presenter: stageOverlay, ledger: hostActions)
    private lazy var stage = StageCoordinator(snapshots: displaySnapshots, presenter: stageOverlay)
    private let okoTimeline = OkoTimelineLedger()
    private var activeOkoTurnKey: String?
    private var stageWaitStatus: String?
    private var stageNotchActivity: StageNotchActivity?
    private var desktopLiveActivity: IslandWorkActivity?
    private var desktopLiveActivityClearTask: Task<Void, Never>?
    private var hostEventTask: Task<Void, Never>?
    private var backgroundWakeups: BackgroundCommandWakeups?
    private var hostEventGeneration = 0
    @Published private(set) var composerInsertDebugStatus = "No insert run yet"
    private var composerInsertDebugTask: Task<Void, Never>?
    private var composerSkipReason: String?
    /// Enabled with `defaults write <bundle id> ComposerInsert.debugMenu -bool YES`.
    var composerInsertDebugEnabled: Bool { Self.preferences.bool(forKey: "ComposerInsert.debugMenu") }
    var composerInsertDebugDelivery: ComposerPasteDelivery {
        ComposerPasteDelivery(rawValue: Self.preferences.string(forKey: "ComposerInsert.pasteDelivery") ?? "") ?? .process
    }
    func toggleComposerInsertDebugDelivery() {
        Self.preferences.set((composerInsertDebugDelivery == .process ? ComposerPasteDelivery.system : .process).rawValue,
                             forKey: "ComposerInsert.pasteDelivery")
        objectWillChange.send()
    }
    /// Inserts synthetic text into the composer of the latest shortcut invocation.
    /// The delay leaves time to close the menu, wait, or switch away.
    func debugComposerInsert(after seconds: Int, replaceAll: Bool = false, long: Bool = false) {
        composerInsertDebugTask?.cancel()
        guard composerTargets.current != nil else {
            composerInsertDebugStatus = "No composer captured" + (composerSkipReason.map { " (\($0))" } ?? "") + ". Invoke Oko on one first."
            return
        }
        let delivery = composerInsertDebugDelivery
        composerTargets.makeInserter = { ComposerInserter(delivery: delivery) }
        composerInsertDebugStatus = "Inserting in \(seconds) s…"
        composerInsertDebugTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !isQuitting else { return }
            let stamp = Date().formatted(date: .omitted, time: .standard)
            let text = long ? "Oko insert test \(stamp).\n\nSecond paragraph with \"quotes\", an apostrophe's mark and an emoji 🙂.\n\nThird paragraph ends here."
                            : "Oko insert test \(stamp)."
            guard let result = await composerTargets.insert(text, replaceAll: replaceAll) else {
                composerInsertDebugStatus = "No composer captured."; return
            }
            composerInsertDebugStatus = [result.message, result.failure?.rawValue, result.detail, result.method?.rawValue,
                                         result.fellBack ? "after ignored write" : nil, result.delivery.map { "key to \($0.rawValue)" },
                                         result.clipboardRestored == false ? "clipboard not restored" : nil,
                                         "target \(result.targetAgeMS / 1000) s old", "\(result.durationMS) ms"]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }
    /// Lets a script run the signed-app checks without the shortcut or the menu. It is
    /// registered only while the debug menu is on, accepts four fixed command names
    /// and never carries text.
    private var composerInsertDebugObserver: NSObjectProtocol?
    private func observeComposerInsertDebugCommands() {
        guard composerInsertDebugEnabled else { return }
        composerInsertDebugObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("dev.macvoicecompanion.composerInsert.debug"), object: nil, queue: .main) { [weak self] note in
                let command = note.object as? String
                MainActor.assumeIsolated {
                    guard let self, !self.isQuitting else { return }
                    switch command {
                    case "capture": self.debugCaptureComposer()
                    case "sentence": self.debugComposerInsert(after: 0)
                    case "paragraphs": self.debugComposerInsert(after: 0, long: true)
                    case "replaceAll": self.debugComposerInsert(after: 0, replaceAll: true)
                    default: break
                    }
                }
            }
    }
    /// Captures the focused composer of the frontmost app as an invocation does, with
    /// no recording, screenshot or stored attachment.
    func debugCaptureComposer(after seconds: Int = 0) {
        composerInsertDebugTask?.cancel()
        composerInsertDebugStatus = seconds > 0 ? "Capturing in \(seconds) s…" : "Capturing…"
        composerInsertDebugTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !isQuitting else { return }
            var source = sceneTracker.contextSource()
            source?.screenshotTarget = nil
            let capture = try? await NativeWindowContext().capture(source, invokedAt: Date())
            guard !Task.isCancelled, !isQuitting else { return }
            composerTargets.replace(capture?.composer)
            composerSkipReason = capture?.composer == nil ? capture?.composerSkip ?? "captureFailed" : nil
            composerTargets.recordCapture(bundleID: source?.bundleID, skipped: composerSkipReason)
            composerInsertDebugStatus = composerSkipReason.map { "No composer captured (\($0))." }
                ?? "Composer captured in \(source?.application ?? "the app")."
        }
    }
    private let panelComposer = ComposerModel()
    private let notchCommands = SlashCommandMenu()
    private var panelDrafts: [UUID: SidePanelDraft] = [:]
    private var skillsTask: Task<Void, Never>?
    private var skillsToken = UUID()
    private var narrationPolicy = ConversationSpeechPolicy()
    /// Dispatches ```oko actions from live assistant answers.
    private let okoActions = OkoActionRouter()
    /// What the host did with each block. Every surface shows it on the agent's timeline.
    private let hostActions = HostActionLedger()
    private var voiceSubmissionTask: Task<Void, Never>?
    private let panelPresentation = SidePanelPresentation()
    lazy var permissionStore: ResourcePermissionStore = {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil {
            return .init(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent("OkoPermissionFixture-" + UUID().uuidString).appendingPathComponent("grants.json"))
        }
        return .init()
    }()
    @Published var preferredSettingsSection: SettingsView.Section = .general
    var currentPermissionGrants: [ResourcePermissionGrant] {
        permissionStore.grants.filter { $0.scope == .always || $0.scope == .chat(agent.conversationID) }
    }
    private var isQuitting = false
    private lazy var onboarding: NotchOnboarding = {
        let setup = NotchOnboarding(Self.preferences, readPrerequisites: { [weak self] in
            guard let self else { return .init() }
            let paths = VoiceModelPaths.bundled
            let voice = (try? paths.manifest().packs.allSatisfy { paths.isInstalled($0) }) == true
            return .init(account: account.identityState == .connected || !openAIModels.isEmpty, voice: voice,
                         microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                         screen: CGPreflightScreenCaptureAccess(), accessibility: AXIsProcessTrusted())
        })
        setup.onChange = { [weak self] in self?.setupReadinessChanged() }
        setup.onSurfaceChange = { [weak self] in self?.syncSetupSurface() }
        return setup
    }()
    private var setupObservers: [NSObjectProtocol] = []
    private var hasAnnouncedLaunchGreeting = false
    var setupReady: Bool { onboarding.isReady }
    private func announceLaunchGreetingIfReady() {
        guard !hasAnnouncedLaunchGreeting, !isQuitting,
              !ProcessInfo.processInfo.arguments.contains("--show-conversation"),
              onboarding.checkpoint.step == .complete, !onboarding.shown else { return }
        onboarding.refreshPrerequisites()
        let prereqs = onboarding.prerequisites
        guard prereqs.voice, prereqs.microphone, prereqs.screen, prereqs.accessibility else { return }
        hasAnnouncedLaunchGreeting = true
        islandModel.announceLaunchGreeting()
    }
    @discardableResult private func permitRegularInteraction() -> Bool {
        guard !isQuitting else { return false }
        onboarding.refreshPrerequisites()
        guard onboarding.isReady else {
            showOnboarding() // a refused shortcut shows why
            DiagnosticStore.shared.emit(onboarding.step.diagnosticEvent, subsystem: .ui,
                details: .init(outcome: .rejected, generation: onboarding.token))
            return false
        }
        return true
    }
    private func setupReadinessChanged() {
        guard !isQuitting else { return }
        syncSetupSurface()
        setupTask?.cancel(); setupTask = nil
        objectWillChange.send()
        DiagnosticStore.shared.emit(onboarding.step.diagnosticEvent, subsystem: .ui,
            details: .init(outcome: onboarding.isReady ? .completed : .started,
                           generation: onboarding.token))
        if onboarding.isReady { dismissCompletedSetup() }
        else {
            if onboarding.step != .keys && isInteractionActive { stopAnswer() }
            hideConversation()
            if !onboarding.shown { showOnboarding() }
        }
    }
    private func accountIdentityChanged() {
        guard !isQuitting else { return }
        if account.identityState != .unchecked && account.identityState != .checking {
            loadModelCatalog(refresh: false, forceRestart: true)
        }
        onboarding.refreshPrerequisites()
        if !onboarding.isReady, account.identityState != .unchecked, account.identityState != .checking,
           !account.isAwaitingLogin, !account.isChangingAccount, !onboarding.shown {
            showOnboarding()
        }
        objectWillChange.send()
    }
    private var setupTask: Task<Void,Never>?
    private let islandModel = IslandActivitySource()
    private var islandInteractionID = UUID().uuidString
    private lazy var island = IslandController(eventSource: islandModel, requestContent: { [weak self] id in
        guard let self, let id = UUID(uuidString: id) else { return AnyView(EmptyView()) }
        return AnyView(self.interactionCard(id, inNotch: true))
    }, responseContent: { [weak self] text in AnyView(IslandResponseView(text: text, baseURL: URL(fileURLWithPath: self?.panelTimeline.workspace ?? "/", isDirectory: true))) },
    composerContent: { [weak self] controller in
        guard let self else { return AnyView(EmptyView()) }
        return AnyView(IslandComposer(composer: panelComposer, presentation: panelPresentation,
            controller: controller, menu: notchCommands, actions: panelActions))
    }, commandContent: { [weak self] _, height in
        guard let self else { return AnyView(EmptyView()) }
        return AnyView(IslandSlashMenu(menu: notchCommands, composer: panelComposer,
            presentation: panelPresentation, actions: panelActions, height: height))
    }, onReaderLayout: { [weak self] observation in
        DiagnosticStore.shared.emit(observation.durationMS == nil ? "notchReaderLayoutStarted" : "notchReaderLayoutEnded",
            subsystem: .ui, context: self?.activeTrace?.diagnosticContext,
            details: .init(durationMS: observation.durationMS, generation: Int(clamping: observation.generation),
                notchLayout: .init(width: observation.width, contentHeight: observation.height)))
    }, copyDraft: { [weak self] messageID in
        guard let self, permitRegularInteraction() else { return false }
        return copyNotchDraft(messageID: messageID)
    }) { [weak self] action in
        if case .stop = action {} else { guard self?.permitRegularInteraction() == true else { return } }
        switch action {
        case .openConversation: self?.expandConversation()
        case .stop: self?.stopAnswer()
        case .newConversation: self?.newConversation()
        case .settings: self?.showSettings()
        case .clearNotchCommand:
            if self?.panelComposer.text.hasPrefix("/") == true { self?.panelComposer.text = "" }
        case .addContext:
            self?.addPanelContext(); self?.expandConversation()
        case .history:
            self?.expandConversation(); self?.panelComposer.text = "/history "
        case .copyResponse(let messageID):
            guard let item = self?.notchResponse(messageID) else { return }
            ClipboardCopy.write(item.text)
        case .copyDraft(let messageID):
            _ = self?.copyNotchDraft(messageID: messageID)
        case .focusCanvas(let id):
            self?.stage.focusCanvas(id: id)
        case .speakResponse(let messageID):
            guard let self, let item = notchResponse(messageID) else { return }
            speakMessage(item)
        case .permissionDetails: self?.showPermissionDetails()
        case .permissionDecision(let requestID, let choice):
            guard let id = UUID(uuidString: requestID) else { return }
            let decision: ResourcePermissionDecision
            switch choice { case .notNow: decision = .notNow; case .thisChat: decision = .thisChat; case .always: decision = .always }
            self?.permissionStore.resolve(id, decision: decision)
        }
    }
    // Keep the persisted keys used by existing installs.
    @Published var preferredName = AppCoordinator.preferences.string(forKey: "Companion.preferredName") ?? "" {
        didSet { AppCoordinator.preferences.set(preferredName, forKey: "Companion.preferredName"); refreshOverlay() }
    }
    private var greeting: String {
        let name = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Hi 👋, how can I help you?" : "Hi 👋 \(String(name.prefix(40))), how can I help you?"
    }
    @Published var appearanceChoice = AppAppearance(rawValue: AppCoordinator.preferences.string(forKey: "Companion.appearance") ?? "") ?? .system {
        didSet {
            AppCoordinator.preferences.set(appearanceChoice.rawValue, forKey: "Companion.appearance")
            settingsWindow.setAppearance(appearanceChoice.native)
            iphoneHandoffWindow.setAppearance(appearanceChoice.native)
        }
    }
    @Published var canvasStyle = CanvasStyle(rawValue: AppCoordinator.preferences.string(forKey: "Companion.canvasStyle") ?? "") ?? .glass {
        didSet {
            guard oldValue != canvasStyle else { return }
            AppCoordinator.preferences.set(canvasStyle.rawValue, forKey: "Companion.canvasStyle")
            stage.setCanvasStyle(canvasStyle)
        }
    }
    @Published var soundsEnabled = AppCoordinator.preferences.object(forKey: ShortcutSoundPlayer.okoSoundsPreferenceKey) as? Bool ?? true {
        didSet {
            guard oldValue != soundsEnabled else { return }
            AppCoordinator.preferences.set(soundsEnabled, forKey: ShortcutSoundPlayer.okoSoundsPreferenceKey)
        }
    }
    private static let gradientAudioBarsKey = "Companion.gradientAudioBars"
    @Published var gradientAudioBars = AppCoordinator.preferences.object(forKey: AppCoordinator.gradientAudioBarsKey) as? Bool ?? true {
        didSet {
            guard oldValue != gradientAudioBars else { return }
            Self.preferences.set(gradientAudioBars, forKey: Self.gradientAudioBarsKey)
            applyAudioBarAppearance()
        }
    }
    private func applyAudioBarAppearance() {
        island.gradientAudioBars = gradientAudioBars
        panelPresentation.gradientAudioBars = gradientAudioBars
    }
    var canStopCurrentInteraction: Bool { isInteractionActive || voiceSubmissionTask != nil }
    private var playingMessageID: String? {
        switch narrationPolicy.target {
        case .manual(let id): return id
        case .automatic(let id):
            guard let turn = panelTimeline.items.first(where: { $0.id == id.uuidString })?.turnID else { return nil }
            return panelTimeline.items.last { $0.turnID == turn && $0.kind == .assistant }?.id
        case nil: return nil
        }
    }
    private var panelTimeline = AgentTimelineSnapshot() {
        didSet {
            panelPresentation.updateDelivery(panelTimeline)
            rebuildNotchMessages()
        }
    }
    // Reuse the immutable timeline projection when only the input meter changes.
    private var notchMessages: [IslandMessage] = []
    private func rebuildNotchMessages() {
        notchMessages = IslandConversationProjection.conversation(
            panelTimeline.items,
            turns: panelTimeline.turns,
            statuses: panelPresentation.deliveryStatuses,
            okoBlocks: okoTimeline.blocksByTurn(),
            keptCanvases: okoTimeline.keptCanvasesByTurn()
        )
    }
    private lazy var panelActions = SidePanelActions(
        onSend: { [weak self] in self?.submitPanelDraft() },
        onToggleComposerVoice: { [weak self] in self?.toggleComposerVoiceInput() },
        onAddContext: { [weak self] in self?.addPanelContext() },
        onAddScreenshot: { [weak self] in self?.addPanelScreenshot() },
        onContextAccessibility: { [weak self] in self?.showComputerUsePermissions() },
        onNewConversation: { [weak self] in self?.newConversation() },
        onStop: { [weak self] in self?.stopAnswer() },
        onResumeQueue: { [weak self] in self?.resumeAgentQueue() },
        onClearQueue: { [weak self] in self?.clearAgentQueue() },
        onAllowScreenRecording: { [weak self] in self?.requestScreenRecording() },
        onSelectChat: { [weak self] in self?.selectPanelChat($0) },
        onDeleteChat: { [weak self] in self?.deletePanelChat($0) },
        onSpeak: { [weak self] in self?.speakMessage($0) },
        onLoadSkills: { [weak self] in self?.loadPanelSkills() },
        onOpenSettings: { [weak self] in self?.showSettings() },
        onSelectModel: { [weak self] in self?.selectComposerModel($0) ?? false },
        onSelectThinking: { [weak self] in self?.selectThinking($0) ?? false },
        onRefreshModels: { [weak self] in self?.refreshModels() },
        onPermissionDecision: { [weak self] in self?.permissionStore.resolve($0, decision: $1) },
        onRevokePermission: { [weak self] in self?.revokePermission($0) },
        onManagePermissions: { [weak self] in self?.showPermissionSettings() },
        onClose: { [weak self] in self?.hideConversation() },
        onOpenPanel: { [weak self] in self?.expandConversation() },
        onPrepareCommands: { [weak self] in
            guard let self, self.permitRegularInteraction() else { return }
            agent.prepare(); agent.loadHistory(); loadPanelSkills()
            Task { await self.agent.refreshHistoryIndex() }
        },
        onPreview: { [weak self] in self?.previewPanelAttachment($0) }
    )
    private lazy var settingsWindow = SettingsWindowController(
        content: { [unowned self] in AnyView(SettingsView(coordinator: self, initialSection: preferredSettingsSection)) })
    private lazy var iphoneHandoffWindow = IPhoneHandoffWindowController(
        content: { [unowned self] in AnyView(IPhoneHandoffSetupView(coordinator: self)) })
    private var conversationTraceID = UUID()
    private var activeTrace: InteractionTraceSession?
    private var shortcutMonitorTrace: InteractionTraceSession?
    private var diagnosticHeartbeat: Task<Void, Never>?
    private var lastUIDiagnostic: DiagnosticDetails?
    @Published private(set) var diagnosticCapture: DiagnosticCaptureSummary?
    @Published private(set) var diagnosticMessage: String?
    @Published private(set) var voiceDisplay = VoiceDisplay()
    @Published private(set) var agentDisplay = AgentDisplay()
    @Published private(set) var speechWarning: String?
    @Published private(set) var shortcutStatus: ModifierHotkeyStatus = .unavailable
    @Published private(set) var responseShortcutRegistered = false
    @Published private(set) var shortcutDiagnostics = ModifierHotkeyDiagnostics()
    /// `.live`: a short press's recording that goes on hands-free until the turn detector ends it.
    private enum RecordingGesture { case hold, manual, composer, handoff, live }
    @Published private var recordingGesture: RecordingGesture?
    /// Active capture, including latched/manual recording; not physical key state.
    var isRecordingHeld: Bool { recordingGesture != nil }
    @Published private(set) var iphoneHandoffConfig: IPhoneHandoffConfig = IPhoneHandoffConfig.loadOrCreate()
    @Published private(set) var iphoneHandoffListening = false
    private lazy var iphoneHandoff = IPhoneHandoffServer(
        config: iphoneHandoffConfig,
        onListeningStateChanged: { [weak self] listening in
            Task { @MainActor [weak self] in
                self?.iphoneHandoffListening = listening
            }
        },
        onShortcutDownload: { endpointURL, token in
            try await IPhoneShortcutExporter.buildSignedShortcutData(endpointURL: endpointURL, token: token)
        },
        onScreenshot: { [weak self] imageData in
            guard let self else { return .unavailable }
            return await self.receiveIPhoneScreenshot(imageData)
        }
    )
    private lazy var responseHotkey = ResponseHotkeyMonitor { [weak self] in
        self?.onResponseShortcut()
    }
    private lazy var workspaceEvents = WorkspaceLifecycleMonitor(
        onReset: { [weak self] in self?.reset() },
        onWake: { [weak self] in self?.shortcut.start() }
    )
    private var manualRecording: Bool { recordingGesture == .manual || recordingGesture == .composer || recordingGesture == .handoff }
    /// What the press of the talk keys in progress does, settled as they go down. Its recording
    /// starts at once, so no word is lost while the press may still turn out short or long.
    ///
    ///   as the keys go down                 short press                          long press
    ///   .talk    no conversation            a hands-free conversation begins     sent on release
    ///   .leave   its answer is under way    stops the answer and ends it         sent on release, and it is over
    ///   .send    it is listening            sent now; ends it if nothing was said (either length)
    ///
    /// Nil when the press does nothing: an extra tap, or no recording can start.
    private enum TalkPress { case talk, leave, send }
    private var talkPress: TalkPress?
    /// A hands-free conversation, begun by a short press. `.listening` while its recording runs,
    /// `.answering` from the send until Oko has finished answering, speech included; then it
    /// listens again. The microphone stays open through the answer: Oko's voice fades when it hears
    /// a voice, and once that is a person's it listens to them at once. Saying nothing, a press
    /// before saying anything or during an answer, Stop, a failed answer or another recording ends it.
    ///
    ///   short press ─► listening ─ turn ends ─► answering ─ answer and speech done ─► listening …
    ///                                              └─ a voice ─► Oko fades ─┬─ a person ─► listening …
    ///                                                                       └─ nobody ─► Oko goes on
    private enum LiveConversation { case listening, answering }
    private var liveConversation: LiveConversation?
    /// How long a hands-free turn whose words are ready still waits for the picture of the screen.
    /// It was started at the pause, at least 0.3 s before; past this the turn goes without it.
    private static let liveScreenWait: Duration = .milliseconds(500)
    /// A picture of the screen this recent still shows what a press sends the words about.
    private static let recentScreen: TimeInterval = 1
    /// Reads the screen for a spoken request. Tests replace it.
    var screenCapturer: any WindowContextCapturing = NativeWindowContext(displayCapture: NativeDisplayCapture())
    private var liveContinuation: Task<Void, Never>?
    /// Hands-free turns in a row that held no words; the second ends the conversation, so
    /// noise alone cannot keep the microphone open.
    private var liveWordlessTurns = 0
    /// A press sent the current hands-free turn. If it held no words, the press meant to leave.
    private var liveTurnSentByPress = false
    /// Whether a hands-free conversation keeps an echo-cancelled microphone open while Oko answers,
    /// so it can be talked over. On unless turned off with
    /// `defaults write <bundle id> LiveMode.listenWhileAnswering -bool NO`; read at each send.
    var listensWhileAnswering: Bool {
        get { Self.preferences.object(forKey: "LiveMode.listenWhileAnswering") as? Bool ?? true }
        set { Self.preferences.set(newValue, forKey: "LiveMode.listenWhileAnswering") }
    }
    #if DEBUG
    private(set) var testShortcutCues: [ShortcutSoundPlayer.Cue] = []
    private(set) var testShortcutCueLevels: [Float] = []
    private(set) var testStopAnswerCount = 0
    #endif
    private lazy var shortcutSounds = ShortcutSoundPlayer(
        okoSoundsEnabled: { [weak self] in self?.soundsEnabled ?? true },
        isMicrophoneOpen: { [weak self] in self?.microphoneBlocksSpeech ?? false },
        isInConversation: { [weak self] in self.map { $0.liveConversation != nil || $0.talkPress == .leave } ?? false },
        onEvent: { [weak self] cue, _, volume, _, _ in
            #if DEBUG
            self?.testShortcutCues.append(cue)
            self?.testShortcutCueLevels.append(volume / cue.volume)
            #endif
        }
    )
    private lazy var shortcut: ModifierHotkeyMonitor = ModifierHotkeyMonitor(
        onDown: { [weak self] in self?.shortcutPressed() },
        onUp: { [weak self] release in self?.shortcutReleased(release) },
        onInvalidated: { [weak self] in
            guard let self else { return }
            defer { talkPress = nil }
            // Another key: the press was some other shortcut. Listening hands-free goes on.
            guard recordingGesture == .hold else { return }
            shortcutSounds.play(.cancel)
            cancelVoiceInput()
        },
        onCancelled: { [weak self] in
            guard let self else { return }
            if recordingGesture == .hold { shortcutSounds.play(.cancel) }
            cancelVoiceInput()
        },
        onStatus: { [weak self] status in
            guard let self else { return }
            shortcutStatus = status
            shortcutMonitorTrace?.event(status == .ready
                ? .shortcutPollingStarted : .shortcutPollingUnavailable)
        },
        onDiagnostics: { [weak self] diagnostics in self?.shortcutDiagnostics = diagnostics }
    )
    private let parakeetRuntime = ParakeetWorkerRuntime()
    private lazy var speech = SpeechCoordinator(
        makePlayer: { [weak self] gain, onPlaying, onFailure in
            StreamingPCMPlayer(gain: gain, onPlaying: onPlaying, onFailure: onFailure,
                onNativePlayback: { [weak self] id, active in
                    guard let self else { return }
                    if active { audioDucking.acquire(id, reason: .playback) } else { audioDucking.release(id) }
                })
        },
        onPlaying: { [weak self] active in
            guard let self else { return }
            refreshOverlay()
        },
        onWarning: { [weak self] warning in
            guard let self else { return }
            speechWarning = warning; panelPresentation.updatePlaying(messageID: playingMessageID, warning: warning); refreshOverlay()
        },
        onFinished: { [weak self] in self?.speechFinished() }
    )
    private var initialAgentSettings: AgentRuntimeSettings {
        var settings = AgentRuntimeSettings.standard
        settings.openAIModel = selectedOpenAIModel; settings.effort = selectedReasoningEffort
        return settings
    }
    private lazy var harnessAuthorization = ChatGPTAuthorization(
        preferredModel: initialAgentSettings.openAIModel, preferredEffort: initialAgentSettings.effort.rawValue)
    private lazy var providerRegistry = ModelProviderRegistry(
        providers: [
            ChatGPTProvider(authorization: harnessAuthorization),
            CLIProxyProvider(),
            ClaudeProvider(keys: claudeKeys)
        ],
        initialModelID: initialAgentSettings.openAIModel)
    private lazy var harnessRuntime = makeHarnessRuntime()
    private func makeHarnessRuntime() -> OkoAgentRuntime {
        let registry = providerRegistry
        return OkoAgentRuntime.makeDefault(settings: initialAgentSettings, authorizer: registry,
            permissionStore: permissionStore, diagnostics: .shared,
            configuration: { try await registry.modelSelection(model: $0, effort: $1) },
            modelCatalog: { try await registry.models(refresh: $0) },
            openCanvases: { [weak self] in self?.stage.openCanvases ?? [] })
    }
    private lazy var nativeComputerUse = ComputerUseBridge(store: permissionStore) { [weak self] in
        self?.sceneTracker.select() ?? .failure(.noWindow)
    }
    private lazy var agent: AgentCoordinator = AgentCoordinator(
        defaults: AppCoordinator.preferences,
        settings: initialAgentSettings,
        harness: harnessRuntime,
        diagnostics: .shared,
        computerUse: nativeComputerUse,
        permissionStore: permissionStore,
        publish: { [weak self] next in self?.receiveAgentDisplay(next) }
    )

    lazy var account = makeAccountStore()
    private let claudeKeys = ClaudeAPIKeyStore()
    lazy var claudeKey = ClaudeKeySettings(store: claudeKeys) { [weak self] in self?.refreshModels() }
    private func makeAccountStore() -> AccountStore {
        let session = harnessAuthorization
        let read: @MainActor () async throws -> AccountSnapshot = { .init(summary: try await session.summary()) }
        return AccountStore(readIdentity: read, read: read,
            login: { try await session.beginLogin() },
            logout: { [weak self] in
                guard let self else { throw CancellationError() }
                try await self.prepareAccountChange()
                try await session.signOut()
            },
            loginRegistration: { [weak self] registration, adding in
                guard let self else { throw CancellationError() }
                try await self.prepareAccountChange()
                return try await session.beginLogin(registrationID: registration, adding: adding)
            }, cancelLogin: { await session.cancelLogin() }, identityDeadline: .seconds(50))
    }

    private func prepareAccountChange() async throws {
        stopAnswer()
        modelCatalogTask?.cancel()
        await modelCatalogTask?.value
        openAIModels = []; modelCatalogMessage = nil; publishModelChoices()
        await agent.resetForAccountChange()
        guard !isQuitting, !Task.isCancelled else { throw CancellationError() }
        let old = agent.conversationID
        agent.newConversation(); changePanelDraft(from: old)
        conversationTraceID = UUID(); activeTrace = nil
    }

    private func speechFinished() {
        narrationPolicy.end(); panelPresentation.updatePlaying(messageID: nil, warning: speechWarning)
        stage.turnCompleted()
        okoTimeline.settleActiveTurn(status: .completed)
        rebuildNotchMessages()
        refreshOverlay()
        scheduleLiveContinuation()
    }

    private func receiveAgentDisplay(_ next: AgentDisplay) {
        agentDisplay = next
        if onboarding.shown, onboarding.step == .keys, let identity = next.submissionIdentity,
           onboarding.questionID.map({ identity.origin == .voice($0) }) == true {
            if next.phase == .completed && !next.answer.isEmpty { onboarding.busy = false; onboarding.proof = String(next.answer.prefix(1000)) }
            else if next.phase == .failed || next.phase == .interrupted { onboarding.busy = false; onboarding.note = next.error ?? "Try asking again." }
            else if next.phase.isRunning { onboarding.note = "Waiting for the answer…" }
        }
        panelPresentation.update(timeline: panelTimeline, agent: next)
        refreshOverlay()
        // A failed or stopped answer ends a hands-free conversation; the person reads what happened.
        if liveConversation == .answering, [.failed, .interrupted].contains(next.phase) { endLiveConversation() }
        scheduleLiveContinuation()
    }

    private var voiceController: (any VoiceInteractionHandling)?
    private var voice: any VoiceInteractionHandling {
        if let voiceController { return voiceController }
        let publish: @MainActor (VoiceDisplay) -> Void = { [weak self] next in
            guard let self else { return }
            if onboarding.shown && onboarding.step == .hear && (onboarding.listening || onboarding.recordingID != nil) {
                var state = next
                state.transcript = ""
                receiveVoiceDisplay(state)
                return
            }
            publishConversationVoice(next)
        }
        let transcriptReady: @MainActor (String, UUID) -> Void = { [weak self] text, id in
            self?.receiveVoiceTranscript(text, recordingID: id)
        }
        let microphone = makeMicrophone()
        nonisolated(unsafe) let preferences = Self.preferences // UserDefaults is thread-safe.
        let controller = StreamingVoiceController(
            recorder: microphone, conversation: microphone,
            provider: ParakeetTranscriber(runtime: parakeetRuntime),
            // The words alone decide when a hands-free turn ends. `defaults write <bundle id>
            // LiveMode.turnJudge -bool YES` asks Apple's model too, from the next listening.
            turnJudge: AppleTurnJudge(isEnabled: { preferences.bool(forKey: "LiveMode.turnJudge") }),
            publish: publish, onFinalTranscript: transcriptReady
        )
        voiceController = controller
        return controller
    }

    /// An explicit voice boundary also lets fixture tests exercise the real
    /// Stop path without constructing microphone hardware or registering keys.
    init(voiceHandler: any VoiceInteractionHandling, display: VoiceDisplay,
         agent: AgentCoordinator? = nil, speech: SpeechCoordinator? = nil,
         setup: NotchOnboarding? = nil, account: AccountStore? = nil) {
        super.init()
        voiceController = voiceHandler
        voiceDisplay = display
        if let setup {
            onboarding = setup
            setup.onChange = { [weak self] in self?.setupReadinessChanged() }
            setup.onSurfaceChange = { [weak self] in self?.syncSetupSurface() }
        }
        if let account {
            self.account = account
            account.onIdentityChange = { [weak self] in self?.accountIdentityChanged() }
            account.onLoginWaitChange = { [weak self] in self?.syncSetupSurface() }
        }
        if let agent { self.agent = agent; agentDisplay = agent.display }
        if let speech {
            self.speech = speech
            self.agent.observeExecution { [weak self] event in self?.routeExecution(event) }
        }
    }

    #if DEBUG
    /// Exercise the production shortcut callbacks without registering global keys.
    func testShortcutSample(flags: UInt64, at time: TimeInterval, keyDownCount: UInt32 = 0) {
        shortcut.testSample(flags: flags, at: time, keyDownCount: keyDownCount)
    }
    func testVoiceTranscript(_ text: String, recordingID: UUID) { receiveVoiceTranscript(text, recordingID: recordingID) }
    func testVoiceDisplay(_ display: VoiceDisplay) { publishConversationVoice(display) }
    /// An injected speech coordinator reports to its own test callback; this stands in for its finish.
    func testSpeechFinished() { speechFinished() }
    func testModelCatalog(_ models: [AgentModel]) { openAIModels = models.filter { !$0.hidden } }
    func testAgentDisplay(_ display: AgentDisplay) { receiveAgentDisplay(display) }
    func testSubmitPanelDraft() { submitPanelDraft() }
    func testAddPanelContext() { addPanelContext() }
    func testAddPanelScreenshot() { addPanelScreenshot() }
    func testSetupPrimary() { setupPrimary() }
    var testSetup: NotchOnboarding { onboarding }
    var testPanelComposer: ComposerModel { panelComposer }
    var testPanelPresentation: SidePanelPresentation { panelPresentation }
    var testNotchExpanded: Bool { island.state.presentation == .details }
    var testSetupPutAway: Bool { island.state.setupPutAway }
    /// The XCTest host skips `init`'s launch work, the island included.
    func testStartIsland() { island.start(observeDesktop: false) }
    func testStopIsland() { island.stop() }
    var testSettingsVisible: Bool { settingsWindow.isVisible }
    #endif

    override init() {
        super.init()
        // The XCTest app host must not register live shortcuts, construct voice
        // providers, or migrate the running application's conversation defaults.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil, NSClassFromString("XCTest.XCTestCase") == nil else { return }
        settingsWindow.setAppearance(appearanceChoice.native)
        iphoneHandoffWindow.setAppearance(appearanceChoice.native)
        applyAudioBarAppearance()
        stage.setCanvasStyle(canvasStyle)
        account.onIdentityChange = { [weak self] in self?.accountIdentityChanged() }
        account.onLoginWaitChange = { [weak self] in self?.syncSetupSurface() }
        account.onLoginComplete = { [weak self] in
            guard let self, !isQuitting else { return }
            preferredSettingsSection = .account
            settingsWindow.show()
        }
        island.start()
        // When onboarding was already completed previously, verify saved sign-in silently
        // instead of flashing the onboarding card during the startup auth check.
        if onboarding.checkpoint.step != .complete {
            showOnboarding()
        }
        account.refresh(includeDetails: false)
        loadModelCatalog(refresh: false)
        setupObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isQuitting else { return }
                    self.onboarding.refreshPrerequisites()
                    if self.account.isAwaitingLogin { self.account.refresh(includeDetails: false) }
                }
            })
        observeComposerInsertDebugCommands()
        hostActions.onRecord = { [weak self] _, outcome, announce in
            guard let self, !isQuitting else { return }
            // The host reports the outcome itself. It is shown, never spoken.
            showTimeline(panelTimeline)
            if let announce { islandModel.announce(outcome, for: announce) }
        }
        // Register all desktop and stage actions directly on `OkoActionRouter`.
        // Opening and the clipboard are harness tools (`HarnessHostTools`); their outcomes arrive as `.hostOutcome`.
        okoActions.register(InsertHereHandler(targets: composerTargets, ledger: hostActions))
        okoActions.register(ClickActionHandler(coordinator: quickActions))
        okoActions.register(TypeTextActionHandler(coordinator: quickActions))
        okoActions.register(PressKeyActionHandler(coordinator: quickActions))
        okoActions.register(MemoryActionHandler(.remember, store: .standard, ledger: hostActions))
        okoActions.register(MemoryActionHandler(.forget, store: .standard, ledger: hostActions))
        stage.onEnqueueSpeechBeat = { [weak self] beat, text in
            self?.speech.enqueueBeat(beat, text: text)
        }
        stage.onHostEvent = { [weak self] envelope in
            self?.dispatchHostEvent(envelope, captureScreen: true)
        }
        if let jobs = harnessRuntime.backgroundCommands {
            let wakeups = BackgroundCommandWakeups(source: jobs, quietPeriod: IslandTiming().answerLinger,
                isQuiet: { [weak self] in self?.isQuietForBackgroundCommands == true },
                currentConversation: { [agent] in agent.conversationID },
                submit: { [weak self] envelope in self?.submitHostEvent(envelope) == true })
            backgroundWakeups = wakeups
            jobs.onEnded = { [weak wakeups] in wakeups?.poke() }
            wakeups.poke()
        }
        stage.onWaitStatusChanged = { [weak self] status in
            guard let self, self.stageWaitStatus != status else { return }
            self.stageWaitStatus = status
            self.refreshOverlay()
        }
        stage.onNotchActivityChanged = { [weak self] activity in
            guard let self, self.stageNotchActivity != activity else { return }
            self.stageNotchActivity = activity
            self.refreshOverlay()
        }
        stage.onWaitMatched = { [weak self] spec in
            self?.islandModel.announceWaitMatched(spec)
            if let self, let turnKey = self.currentOkoTurnKey() {
                self.okoTimeline.settleStep(turnKey: turnKey, coalesceKey: "wait:\(spec.id)", status: "completed")
                self.okoTimeline.settleTurn(turnKey, status: .completed)
                self.rebuildNotchMessages()
                self.refreshOverlay()
            }
        }
        stage.onMarkReleased = { [weak self] released in
            guard let self, let turnKey = self.currentOkoTurnKey() else { return }
            let presentation = OkoActionPresentation.forStageMark(released.mark)
            self.okoTimeline.recordStep(turnKey: turnKey, id: "stage:mark:\(released.id)", presentation: presentation)
            self.rebuildNotchMessages()
            self.refreshOverlay()
        }
        stage.onCanvasStatementReleased = { [weak self] statement in
            guard let self, let turnKey = self.currentOkoTurnKey() else { return }
            let presentation = OkoActionPresentation.forCanvasStatement(statement)
            self.okoTimeline.recordStep(
                turnKey: turnKey,
                id: "stage:canvas:\(statement.canvasID ?? "default")",
                presentation: presentation
            )
            if statement.actionName == "canvas", let canvasID = statement.canvasID, statement.keep == true {
                let title = OkoActionPresentation.cleanCanvasTitle(statement.title)
                    ?? OkoActionPresentation.prettifyCanvasID(canvasID)
                    ?? "Canvas"
                self.okoTimeline.recordKeptCanvas(turnKey: turnKey, id: canvasID, title: title)
            }
            self.rebuildNotchMessages()
            self.refreshOverlay()
        }
        stage.onWaitArmed = { [weak self] spec in
            guard let self, let turnKey = self.currentOkoTurnKey() else { return }
            let presentation = OkoActionPresentation.forWaitSpec(spec)
            self.okoTimeline.recordStep(turnKey: turnKey, id: "stage:wait:\(spec.id)", presentation: presentation)
            self.rebuildNotchMessages()
            self.refreshOverlay()
        }
        stage.onCanvasDismissed = { [weak self] id in
            guard let self else { return }
            self.okoTimeline.removeKeptCanvas(id: id)
            self.rebuildNotchMessages()
            self.refreshOverlay()
        }
        stage.onCanvasUserRequest = { [weak self] request in
            self?.handleCanvasUserRequest(request)
        }
        stage.onSoundCue = { [weak self] cue in
            _ = self?.shortcutSounds.play(cue)
        }
        okoActions.onActionDispatched = { [weak self] kind, context in
            self?.pulseDesktopLiveActivity(for: kind, context: context)
        }
        okoActions.onActionExecuted = { [weak self] kind, action, context in
            guard let self, kind.category == .desktop else { return }
            let turnKey = context.turnID.isEmpty ? IslandActivityProjection.activityID(for: context.submission) : context.turnID
            self.activeOkoTurnKey = turnKey
            let presentation = OkoActionPresentation.forDesktopAction(kind, action: action)
            self.okoTimeline.recordStep(
                turnKey: turnKey,
                id: "oko:\(kind.rawValue):\(context.position)",
                presentation: presentation
            )
            self.rebuildNotchMessages()
            self.refreshOverlay()
        }
        speech.onBeatStarted = { [weak self] beat, duration in
            self?.stage.onBeatStarted(beat, estimatedDuration: duration)
        }
        speech.onBeatDurationUpdated = { [weak self] beat, duration in
            self?.stage.onBeatDurationUpdated(beat, actualDuration: duration)
        }
        speech.onBeatFallback = { [weak self] in
            self?.stage.onBeatFallback()
        }
        for handler in stage.makeHandlers() {
            okoActions.register(handler)
        }
        _ = voice
        _ = agent
        configurePermissions()
        agent.observeExecution { [weak self] event in self?.routeExecution(event) }
        agent.observeTimeline { [weak self] snapshot in self?.showTimeline(snapshot) }
        shortcut.start()
        IPhoneShortcutExporter.removeSharedCopies()
        if iphoneHandoffConfig.enabled { iphoneHandoff.start() }
        _ = responseHotkey
        responseShortcutRegistered = responseHotkey.isRegistered
        refreshOverlay()
        announceLaunchGreetingIfReady()
        // A launch-level trace exists even when no shortcut is recognized;
        // pair it with the existing polling/chord counters in the menu.
        shortcutMonitorTrace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID,
            provider: "shortcut-monitor", trigger: .system
        )
        shortcutMonitorTrace?.event(shortcutStatus == .ready
            ? .shortcutPollingStarted : .shortcutPollingUnavailable)
        _ = workspaceEvents
        let diagnostics = DiagnosticStore.shared
        diagnostics.startHeartbeat()
        diagnosticHeartbeat = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                diagnostics.mainActorAlive()
                diagnosticCapture = diagnostics.captureSummary
                refreshOverlay()
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
        #if DEBUG
        // Native acceptance can expose the real composer without relying on
        // automation of a windowless menu-bar extra. No alternate agent path.
        if ProcessInfo.processInfo.arguments.contains("--show-conversation") {
            Task { @MainActor [weak self] in self?.expandConversation() }
        }
        #endif
    }

    private func publishConversationVoice(_ next: VoiceDisplay) {
        receiveVoiceDisplay(next)
        panelPresentation.updateVoice(next)
        if let id = narrationPolicy.latestVoice {
            panelComposer.updateVoiceAppend(id, display: next.transcript, finalizing: next.phase == .finalizing)
        }
        if next.phase == .failed || (next.phase == .idle && voiceSubmissionTask == nil) {
            panelComposer.cancelVoiceAppend(); recordingContext.cancel(); panelPresentation.updateVoiceContext(nil)
        }
        refreshOverlay()
    }

    private func receiveVoiceDisplay(_ display: VoiceDisplay) {
        let previous = voiceDisplay.phase
        voiceDisplay = display
        if onboarding.shown, onboarding.step == .keys, onboarding.questionID != nil {
            onboarding.listening = display.microphoneActive
            if display.phase == .failed { onboarding.note = display.failureCategory?.guidance ?? "Try asking again." }
        }
        if onboarding.shown, onboarding.step == .hear, onboarding.recordingID != nil {
            if display.phase == .failed || display.phase == .idle {
                onboarding.listening = false; onboarding.busy = false; onboarding.recordingID = nil
                onboarding.note = display.failureCategory?.guidance ?? "No phrase was heard. Try again."
            }
        }
        if [.idle, .ready, .failed, .finalizing].contains(display.phase), recordingGesture != nil {
            // Also ends a hands-free recording that failed: no key release will come for it.
            recordingGesture = nil
            talkPress = nil
            if liveConversation == .listening { endLiveConversation() }
            shortcut.resetHeldState()
        }
        guard liveConversation == .answering else { return }
        if display.phase == .failed {
            endLiveConversation()
        } else if [.preparing, .listening, .finalizing].contains(previous), display.phase == .idle {
            // The turn held no words, so no answer is coming: listen again, once.
            liveWordlessTurns += 1
            if liveWordlessTurns < 2, !liveTurnSentByPress { scheduleLiveContinuation() } else { endLiveConversation() }
        }
    }

    func keyDown() { beginRecording(.hold) }

    private func receiveIPhoneScreenshot(_ imageData: Data) async -> IPhoneHandoffOutcome {
        guard !isQuitting, permitRegularInteraction() else { return .unavailable }
        let staged: AgentAttachment
        do {
            staged = try await panelComposer.contextStore.stageImage(imageData, name: "iPhone screenshot.png", createdAt: Date())
        } catch {
            return .invalidImage
        }
        guard !isQuitting else {
            await panelComposer.contextStore.discard(staged.id)
            return .unavailable
        }
        let lease = AttachmentLease(attachment: staged, store: panelComposer.contextStore)
        if recordingGesture == .handoff {
            if recordingContext.replaceExtraAttachments([lease]) {
                panelPresentation.updateVoiceContext(staged)
                sceneContextMessage = "iPhone screenshot attached"
                shortcutSounds.play(.press)
                refreshOverlay()
                return .updatedExisting
            }
            lease.discard()
            return .busy
        }
        guard recordingGesture == nil,
              voiceDisplay.phase != .finalizing,
              voiceSubmissionTask == nil else {
            lease.discard()
            return .busy
        }
        shortcut.resetHeldState()
        shortcutSounds.play(.press)
        beginRecording(.handoff, handoffAttachment: lease)
        return recordingGesture == .handoff ? .accepted : .unavailable
    }

    /// `inConversation` marks a hands-free conversation's own next turn, which keeps it going.
    /// It looks at the screen when the person pauses, not while nobody has said anything.
    private func beginRecording(_ gesture: RecordingGesture, handoffAttachment: AttachmentLease? = nil,
                                inConversation: Bool = false) {
        guard !isQuitting, recordingGesture == nil else {
            handoffAttachment?.discard()
            return
        }
        onboarding.refreshPrerequisites()
        let setupShortcut = onboarding.shown && onboarding.step == .keys && gesture == .hold
        guard setupShortcut || permitRegularInteraction() else {
            handoffAttachment?.discard()
            return
        }
        recordingGesture = gesture
        // Any other recording leaves a hands-free conversation; a short press then begins a new one.
        if !inConversation { endLiveConversation() }
        // Stop local audio at the very start of the shortcut callback: overlay
        // layout and other work must never delay audible interruption.
        stopSpeech()
        speech.resume() // A fade belonged to the answer that just ended; the next one speaks.
        // Freeze the external window before presenting Oko or starting
        // asynchronous audio/transcription. Capture never delays mic startup.
        voiceSubmissionTask?.cancel(); voiceSubmissionTask = nil
        panelComposer.cancelVoiceAppend()
        recordingContext.cancel()
        let invocationID = UUID()
        // The composer of an earlier invocation is given up now: a draft that is still
        // being written for it is not inserted.
        composerTargets.replace(nil, invocation: invocationID)
        displaySnapshots.replace(nil, invocation: invocationID)
        cancelPendingHostEvent()
        quickActions.cancel()
        stageOverlay.dismiss(reason: .superseded)
        stage.stop()
        if onboarding.shown && onboarding.step == .keys && gesture == .hold {
            onboarding.questionID = invocationID
            onboarding.proof = nil; onboarding.note = "Listening… Release both keys to ask."
            island.openSetupCard() // the test answers in the card
        }
        let destination: RecordingContextBinding.Destination = gesture == .composer ? .composerDraft(panelComposer.draftID) : .submit
        let shouldCaptureWindowContext = attachWindowContext && handoffAttachment == nil && !inConversation
        let source = shouldCaptureWindowContext ? sceneTracker.contextSource() : nil
        if handoffAttachment != nil {
            sceneContextMessage = "iPhone screenshot attached"
        } else if !attachWindowContext {
            sceneContextMessage = "Voice context is off"
        } else {
            sceneContextMessage = inConversation ? "Hands-free: looks at the screen when you pause" : "Capturing invocation context…"
        }
        agent.dismiss()
        narrationPolicy.voiceInvoked(invocationID)
        panelPresentation.setFocus(.voice(invocationID)); panelPresentation.updateVoiceScene(nil)
        panelPresentation.updateVoiceContext(handoffAttachment?.attachment)
        islandInteractionID = invocationID.uuidString
        if gesture == .composer || (island.state.presentation == .details && !settingsWindow.isVisible) { _ = panelComposer.beginVoiceAppend(invocationID) }
        // One trace spans the shortcut, microphone, transcription and agent.
        speechWarning = nil
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: "parakeet",
            trigger: manualRecording ? .menu : .shortcut
        )
        activeTrace = trace
        trace.bindScene(invocationID)
        trace.event(manualRecording ? .manualStart : .shortcutPressed)
        voice.setTrace(trace)
        voice.press()
        agent.prepare()
        let context = shouldCaptureWindowContext ? captureScreen(source, for: invocationID) : nil
        let extraAttachments = [handoffAttachment].compactMap { $0 }
        if let id = voice.recordingID, voiceDisplay.phase != .failed, voiceDisplay.phase != .idle {
            recordingContext.bind(id, invocationID: invocationID, context: context,
                                  extraAttachments: extraAttachments, trace: trace, destination: destination)
        } else {
            context?.discard()
            extraAttachments.forEach { $0.discard() }
            recordingGesture = nil
        }
    }

    /// Starts capturing the screen for a spoken request: its picture, the text around the cursor,
    /// and what pointing at it or writing there needs.
    private func captureScreen(_ source: WindowContextSource?, for invocationID: UUID) -> InvocationContextLease {
        let id = UUID()
        func isLatest(_ app: AppCoordinator) -> Bool {
            !app.isQuitting && app.narrationPolicy.latestVoice == invocationID && app.recordingContext.latestContext == id
        }
        return InvocationContextLease(
            id: id, source: source,
            store: panelComposer.contextStore,
            capturer: screenCapturer
        ) { [weak self] attachment, error in
            guard let self, isLatest(self), panelPresentation.contentFocus == .voice(invocationID) else { return }
            panelPresentation.updateVoiceContext(attachment)
            sceneContextMessage = error ?? attachment?.context?.summary ?? "Context unavailable"
        } onComposer: { [weak self] target, skipped in
            guard let self, isLatest(self) else { return }
            composerTargets.replace(target, invocation: invocationID); composerSkipReason = skipped
            composerTargets.recordCapture(bundleID: source?.bundleID, skipped: skipped)
        } onDisplaySnapshot: { [weak self] snapshot in
            guard let self, isLatest(self) else { return }
            displaySnapshots.replace(snapshot, invocation: invocationID)
        }
    }

    /// A hands-free turn is sent with what the person sees as they fall quiet, not as they began:
    /// they may have changed the window while talking.
    ///
    ///   talking ─ pause ─► captured ─┬─ the turn ends ─► sent with it
    ///                                └─ they go on ─ pause ─► captured again, the earlier one deleted
    private func lookAtScreen() {
        guard recordingGesture == .live, attachWindowContext, let invocationID = narrationPolicy.latestVoice else { return }
        recordingContext.replaceContext(captureScreen(sceneTracker.contextSource(), for: invocationID))
    }

    /// The turn ends without a pause: only a recent picture still shows what it is about.
    private func lookAtScreenUnlessRecent() {
        if let taken = recordingContext.capturedAt, Date().timeIntervalSince(taken) < Self.recentScreen { return }
        lookAtScreen()
    }

    /// The talk keys went down: `TalkPress` says what for.
    private func shortcutPressed() {
        talkPress = nil
        guard !isQuitting else { return }
        if recordingGesture == .handoff {
            shortcut.resetHeldState()
            shortcutSounds.play(.release)
            keyUp()
            return
        }
        guard !manualRecording, liveConversation == nil || !shortcut.pressIsExtraTap else { return }
        if recordingGesture == .live {
            talkPress = .send
            lookAtScreenUnlessRecent()
            return
        }
        guard onboarding.shown && onboarding.step == .keys || permitRegularInteraction() else { return }
        // A request's words are still on their way to the agent; a new recording would drop them.
        guard recordingGesture == nil, voiceDisplay.phase != .finalizing, voiceSubmissionTask == nil else { return }
        talkPress = liveConversation == .answering ? .leave : .talk
        stopSpeech()
        shortcutSounds.play(.press)
        beginRecording(.hold)
    }

    private func shortcutReleased(_ release: ModifierHotkeyRelease) {
        defer { talkPress = nil }
        guard !isQuitting else { return }
        switch talkPress {
        case .send:
            guard recordingGesture == .live else { return } // The turn just ended by itself.
            liveTurnSentByPress = true
            shortcut.absorbExtraTaps()
            shortcutSounds.play(.release)
            keyUp()
        case .leave where release == .tap:
            shortcutSounds.play(.cancel)
            stopAnswer()
        case .talk, .leave:
            guard recordingGesture == .hold else { return }
            if release == .tap, beginLiveConversation() { return }
            shortcutSounds.play(.release)
            keyUp()
        case nil:
            break
        }
    }

    /// The press was short: its recording goes on hands-free. What it captured of the screen as the
    /// keys went down stays until the first pause. The setup's trial question is asked by holding.
    private func beginLiveConversation() -> Bool {
        guard !(onboarding.shown && onboarding.step == .keys), beginLiveListening() else { return false }
        shortcut.absorbExtraTaps()
        return true
    }

    /// Turns the held recording into a hands-free one.
    private func beginLiveListening() -> Bool {
        guard recordingGesture == .hold,
              voice.listenHandsFree(onPause: { [weak self] in self?.lookAtScreen() },
                                    onTurnEnd: { [weak self] end in self?.liveTurnEnded(end) }) else { return false }
        recordingGesture = .live
        liveTurnSentByPress = false
        liveConversation = .listening
        activeTrace?.event(.liveListeningStarted)
        refreshOverlay()
        return true
    }

    /// Listens again once Oko has finished answering a hands-free turn, speech included.
    /// Runs after the current callback, so the answer's last state changes have all landed.
    private func scheduleLiveContinuation() {
        guard liveConversation == .answering, liveContinuation == nil else { return }
        liveContinuation = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            liveContinuation = nil
            // Drawing that stays on screen does not hold the conversation; the answer and its speech do.
            let answering = [agent.display.phase, agentDisplay.phase].contains { $0.isRunning || $0 == .stopping }
            guard liveConversation == .answering, !isQuitting, !answering, !speech.isBusy,
                  recordingGesture == nil, voiceSubmissionTask == nil, !quickActions.isRunning, hostEventTask == nil,
                  ![.preparing, .listening, .finalizing].contains(voiceDisplay.phase) else { return }
            if listenInLiveConversation() { shortcutSounds.play(.press) }
        }
    }

    private func heardOverAnswer(_ heard: TalkOver) {
        switch heard {
        case .began: speech.hold()
        case .nobody: speech.resume()
        case .person: interruptedBySpeech()
        }
    }

    /// The person is talking over a hands-free answer: Oko stays quiet and listens. Their words
    /// reach the turn in progress, as they do when the keys are held during an answer.
    private func interruptedBySpeech() {
        let answering = [agent.display.phase, agentDisplay.phase].contains { $0.isRunning } || speech.isBusy
        // While the last turn's words are still on their way to the agent, a new recording would drop them.
        guard liveConversation == .answering, !isQuitting, answering, recordingGesture == nil, voiceSubmissionTask == nil,
              ![.preparing, .listening, .finalizing].contains(voiceDisplay.phase) else { return }
        stopSpeech()
        narrationPolicy.silence()
        if listenInLiveConversation() { activeTrace?.event(.liveInterrupted) }
    }

    /// Starts the conversation's next listening turn. Failing to ends the conversation.
    private func listenInLiveConversation() -> Bool {
        beginRecording(.hold, inConversation: true)
        guard beginLiveListening() else {
            endLiveConversation()
            if recordingGesture != nil { cancelVoiceInput() }
            return false
        }
        return true
    }

    private func endLiveConversation() {
        liveConversation = nil
        speech.resume()
        liveContinuation?.cancel(); liveContinuation = nil
        liveWordlessTurns = 0
        voiceController?.standDown()
    }

    /// The turn detector decided. `frameCount` records the silence it waited, in 16 kHz frames.
    private func liveTurnEnded(_ end: LiveTurnEnd) {
        guard recordingGesture == .live else { return }
        activeTrace?.event(.liveTurnEnded, frameCount: Int(end.afterSpeech * Double(WAVEncoding.rate)))
        if end.reason == .nothingSaid {
            // Quiet for the whole listen: the conversation is over.
            shortcutSounds.play(.cancel)
            cancelVoiceInput()
        } else {
            if end.reason == .endless { lookAtScreenUnlessRecent() }
            shortcutSounds.play(.release)
            keyUp()
        }
    }

    func keyUp() {
        guard recordingGesture != nil else { return }
        let live = recordingGesture == .live
        if live { liveConversation = .answering }
        activeTrace?.event(manualRecording ? .manualStop : .shortcutReleased)
        recordingGesture = nil
        voice.release()
        // The conversation's microphone stays open through the answer, so it can be talked over.
        if live, listensWhileAnswering {
            voice.standBy(oko: { [weak self] in self?.speech.ownVoice ?? .init() },
                          onHeard: { [weak self] heard in self?.heardOverAnswer(heard) })
        }
        refreshOverlay()
    }

    func reset() {
        voiceSubmissionTask?.cancel(); voiceSubmissionTask = nil; panelComposer.cancelVoiceAppend()
        recordingContext.cancel()
        panelPresentation.updateVoiceContext(nil)
        if isRecordingHeld {
            activeTrace?.event(.interactionCancelled, failure: .shortcutReset)
        }
        recordingGesture = nil
        endLiveConversation()
        talkPress = nil
        shortcut.resetHeldState()
        voice.cancel()
        stopSpeech()
        cancelPendingHostEvent()
        quickActions.cancel()
        stageOverlay.dismiss(reason: .superseded)
        stage.stop()
        audioDucking.reset()
        agent.resetRuntime()
        agent.dismiss()
        refreshOverlay()
    }

    func toggleManualRecording() {
        if isRecordingHeld {
            keyUp()
        } else {
            guard !isQuitting, voiceDisplay.phase != .finalizing, voiceSubmissionTask == nil else { return }
            shortcut.resetHeldState()
            beginRecording(.manual)
        }
    }

    /// A composer microphone records into the draft that existed at press.
    /// Global shortcut/manual invocations retain their existing submission policy.
    func toggleComposerVoiceInput() {
        if isRecordingHeld { keyUp(); return }
        guard !isQuitting, !settingsWindow.isVisible, panelComposer.canEdit,
              voiceDisplay.phase != .finalizing, voiceSubmissionTask == nil else { return }
        shortcut.resetHeldState()
        beginRecording(.composer)
    }

    func retryShortcut() {
        cancelVoiceInput()
        shortcut.start()
    }

    func checkShortcutAccess() {
        shortcut.refreshAuthorization()
    }

    func requestScreenRecording() {
        let granted = CGRequestScreenCaptureAccess()
        sceneContextMessage = granted ? "Screen Recording allowed. Add window context or start a new voice recording."
            : "Allow \(AppBrand.displayName) in System Settings → Privacy & Security → Screen Recording, then retry."
    }
    private func copyNotchDraft(messageID: String) -> Bool {
        guard let draft = panelTimeline.items.first(where: { $0.id == messageID })?.draft else { return false }
        return ClipboardCopy.write(draft)
    }

    func revealInteractionTrace() {
        NSWorkspace.shared.activateFileViewerSelecting([
            InteractionTraceStore.shared.directory
        ])
    }

    func deleteDiagnosticContent() {
        DiagnosticStore.shared.deleteContent(); diagnosticCapture = nil
        diagnosticMessage = "Previous captured content deleted; ongoing diagnostics remain active."
    }
    func exportDiagnostics(includeContent: Bool) {
        let selected = includeContent ? DiagnosticStore.shared.captureSummary?.id : nil
        guard !includeContent || selected != nil else { diagnosticMessage = "No content session is available."; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(AppBrand.displayName)-diagnostics-\(UUID().uuidString.prefix(8))"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await DiagnosticStore.shared.exportBundle(to: url, sessionID: selected)
                diagnosticMessage = "Diagnostic bundle exported. Check its manifest for incomplete evidence."
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch { diagnosticMessage = "Diagnostic export failed; collection health records the failure." }
        }
    }

    private var microphoneBlocksSpeech: Bool {
        isRecordingHeld || voiceDisplay.microphoneActive || [.preparing, .listening].contains(voiceDisplay.phase)
    }
    private func routeExecution(_ event: AgentExecutionEvent) {
        switch event {
        case .started(let identity, let context):
            let canSpeak = narrationPolicy.canStart(identity, microphoneBlocked: microphoneBlocksSpeech)
            stage.configureSpeechActive(canSpeak)
            okoActions.turnStarted(identity, context: context)
            let turnKey = IslandActivityProjection.activityID(for: identity)
            activeOkoTurnKey = turnKey
            okoTimeline.beginTurn(turnKey)
            guard canSpeak else { return }
            stopSpeech(); narrationPolicy.start(identity)
            speech.begin(context: context, preload: true, automaticSubmissionID: identity.id)
        case .steeringAccepted(let input):
            // An RPC acknowledgement does not mean the model consumed the input.
            // Only its exact user-item echo can enable the updated narration.
            if case .composer = input.origin { stopSpeech() }
            else if narrationPolicy.canStart(input, microphoneBlocked: microphoneBlocksSpeech) { stopSpeech() }
        case .steered(let input, let turn, let context):
            let delivery = AgentSubmissionIdentity(id: turn.id, origin: input.origin)
            let canSpeak: Bool = if case .composer = input.origin { false } else { narrationPolicy.canStart(delivery, microphoneBlocked: microphoneBlocksSpeech) }
            stage.configureSpeechActive(canSpeak)
            okoActions.turnSteered(turn, by: input, context: context)
            if case .composer = input.origin { stopSpeech(); return }
            guard canSpeak else { return }
            stopSpeech(); narrationPolicy.start(delivery)
            speech.begin(context: context, preload: true, automaticSubmissionID: turn.id)
        case .delta(let identity, let text):
            if narrationPolicy.accepts(identity), !microphoneBlocksSpeech { speech.receive(delta: text) }
        case .message(let identity, let message):
            if narrationPolicy.accepts(identity), !microphoneBlocksSpeech { speech.receive(message: message) }
        case .block(let identity, let event): okoActions.dispatch(event, identity: identity)
        case .mediaProvenance(_, let text): stage.allowCanvasRemoteMediaURLs(from: text)
        // The host reports a tool's outcome itself. It is shown, never spoken.
        case .hostOutcome(let identity, let outcome): islandModel.announce(outcome, for: identity)
        case .completed(let identity, let text):
            if narrationPolicy.accepts(identity), !microphoneBlocksSpeech {
                speech.completeTurn(fallbackFinalText: text)
                panelPresentation.updatePlaying(messageID: playingMessageID, warning: speechWarning)
            } else {
                stage.turnCompleted()
                okoTimeline.settleActiveTurn(status: .completed)
                rebuildNotchMessages()
                refreshOverlay()
            }
        case .failed(let identity):
            okoTimeline.settleActiveTurn(status: .failed)
            rebuildNotchMessages()
            if narrationPolicy.accepts(identity) { stopSpeech() } else { refreshOverlay() }
        }
    }
    private func receiveVoiceTranscript(_ text: String, recordingID: UUID) {
        if onboarding.shown, onboarding.step == .hear, onboarding.recordingID == recordingID {
            // Clear the recorder's retained preview before its normal dismiss timer fires.
            voice.cancel()
            onboarding.note = nil
            onboarding.listening = false; onboarding.busy = false; onboarding.recordingID = nil
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onboarding.note = "No phrase was heard. Try again." }
            else { onboarding.proof = "I heard: " + String(text.prefix(360)) }
            return
        }
        guard let request = recordingContext.take(recordingID) else { return }
        acceptVoiceTranscript(text, request: request)
    }

    private func acceptVoiceTranscript(_ text: String, request: RecordingContextBinding.Request) {
        liveWordlessTurns = 0
        let extraAttachments = request.extraAttachments
        onboarding.refreshPrerequisites()
        guard onboarding.isReady || (onboarding.shown && onboarding.step == .keys && onboarding.questionID == request.invocationID) else {
            request.context?.discard(); extraAttachments.forEach { $0.discard() }; panelComposer.cancelVoiceAppend(request.invocationID); return
        }
        voiceSubmissionTask = Task { [weak self] in
            guard let self else { request.context?.discard(); extraAttachments.forEach { $0.discard() }; return }
            let attachment = liveConversation == nil ? await request.context?.take() : await takeLiveScreen(request)
            let id = request.invocationID
            defer {
                if narrationPolicy.latestVoice == id {
                    voiceSubmissionTask = nil; panelPresentation.updateVoiceContext(nil); refreshOverlay()
                    // Nothing was sent (an empty transcript): a hands-free conversation listens again.
                    scheduleLiveContinuation()
                }
            }
            guard !Task.isCancelled, !isQuitting, narrationPolicy.latestVoice == id,
                  (onboarding.isReady || (onboarding.shown && onboarding.step == .keys && onboarding.questionID == id)),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                attachment?.discard(); extraAttachments.forEach { $0.discard() }; panelComposer.cancelVoiceAppend(id)
                return
            }
            var transferred = false
            defer {
                if !transferred {
                    extraAttachments.forEach { $0.discard() }
                    if let attachment {
                        if Task.isCancelled || narrationPolicy.latestVoice != id ||
                           !panelComposer.recoverVoiceContext(attachment, invocationID: id) { attachment.discard() }
                    }
                }
            }
            if case .composerDraft(let draftID) = request.destination {
                guard panelComposer.draftID == draftID else { return }
                transferred = panelComposer.commitVoiceAppendToDraft(id, text: text, context: attachment)
                if transferred {
                    panelPresentation.setFocus(.none)
                    if !settingsWindow.isVisible { panelPresentation.focusRequest = UUID() }
                }
                return
            }
            let combinedAttachments = extraAttachments + [attachment].compactMap { $0 }
            if panelComposer.voiceAppend?.invocationID == id {
                let draftPreview = panelComposer.context, additional = panelComposer.additionalContext
                _ = await panelComposer.finishVoiceAppend(id, text: text) { submission in
                    guard !self.isQuitting, self.narrationPolicy.latestVoice == id,
                          (self.onboarding.isReady || (self.onboarding.shown && self.onboarding.step == .keys && self.onboarding.questionID == id)) else {
                        submission.scene?.discard(); submission.additionalScenes.forEach { $0.discard() }; submission.attachments.forEach { $0.discard() }; return
                    }
                    self.stage.allowCanvasRemoteMediaURLs(from: submission.text)
                    if let submitted = self.agent.submit(submission.text, trace: request.trace, scene: submission.scene,
                        attachments: submission.attachments + combinedAttachments, preview: draftPreview, skills: submission.skills,
                        additionalScenes: submission.additionalScenes, additionalPreviews: additional, origin: .voice(id), controlPolicy: self.nextControlPolicy) {
                        transferred = true; self.panelPresentation.setFocus(.submission(submitted))
                    }
                }
            } else if let submitted = agent.submit(text, trace: request.trace,
                attachments: combinedAttachments, origin: .voice(id), controlPolicy: nextControlPolicy) {
                transferred = true; panelPresentation.setFocus(.submission(submitted))
            }
        }
        refreshOverlay()
    }

    /// The picture for a hands-free turn whose words are ready. Records whether it goes along,
    /// how long the words waited for it and how old it is.
    private func takeLiveScreen(_ request: RecordingContextBinding.Request) async -> AttachmentLease? {
        guard let context = request.context else { return nil }
        let asked = Date()
        let attachment = await context.take(within: Self.liveScreenWait)
        guard !Task.isCancelled else { return attachment }
        request.trace?.diagnosticStore?.emit("liveScreen", subsystem: .scene, context: request.trace?.diagnosticContext, details: .init(
            liveScreen: .init(sent: attachment?.attachment.context?.capturedScreenshot != nil,
                              waitedMS: Int(Date().timeIntervalSince(asked) * 1000),
                              ageMS: Int(Date().timeIntervalSince(context.invokedAt) * 1000))))
        return attachment
    }

    private func stopSpeech() {
        speech.cancel(); narrationPolicy.end()
        panelPresentation.updatePlaying(messageID: nil, warning: speechWarning)
        refreshOverlay()
    }
    private func speakMessage(_ item: AgentTimelineItem) {
        guard permitRegularInteraction(), !microphoneBlocksSpeech, item.kind == .assistant, item.status == "completed", !item.text.isEmpty,
              panelTimeline.items.contains(where: { $0.id == item.id && $0.text == item.text }) else { return }
        if playingMessageID == item.id { stopSpeech(); return }
        speech.begin(context: agent.currentDiagnosticContext)
        narrationPolicy.selectManual(item.id)
        panelPresentation.updatePlaying(messageID: item.id)
        speech.complete(finalText: item.text)
        refreshOverlay()
    }
    private func notchResponse(_ messageID: String) -> AgentTimelineItem? {
        guard let shown = panelPresentation.activity.lastAnswer, shown.id == messageID else { return nil }
        return panelTimeline.items.first { $0.kind == .assistant && $0.id == messageID && $0.text == shown.text }
    }
    private func loadPanelSkills() {
        guard permitRegularInteraction() else { return }
        skillsTask?.cancel(); skillsToken = UUID()
        let token = skillsToken, selected = agent.conversationID
        panelPresentation.updateSkills([], error: nil)
        skillsTask = Task { [weak self] in
            guard let self else { return }
            do {
                let skills = try await agent.listSkills()
                guard !Task.isCancelled, token == skillsToken, selected == agent.conversationID else { return }
                panelPresentation.updateSkills(skills, error: nil)
            } catch {
                guard !Task.isCancelled, token == skillsToken, selected == agent.conversationID else { return }
                panelPresentation.updateSkills([], error: (error as? AgentError)?.userMessage ?? "Skills could not be loaded.")
            }
        }
    }
    private var canChangePanelConversation: Bool {
        onboarding.isReady && canChangeAgentSelection
    }
    private var canChangeAgentSelection: Bool {
        agent.canNavigate && panelComposer.voiceAppend == nil && voiceSubmissionTask == nil && !isRecordingHeld &&
        ![.preparing, .listening, .finalizing].contains(voiceDisplay.phase)
    }
    private func changePanelDraft(from old: UUID) {
        stopSpeech(); panelDrafts[old] = panelComposer.takeDraft()
        panelPresentation.setFocus(.none); panelPresentation.updateVoiceScene(nil); panelPresentation.updateVoice(.init())
        if let draft = panelDrafts.removeValue(forKey: agent.conversationID) { panelComposer.restoreDraft(draft) }
        loadPanelSkills()
    }
    private func selectPanelChat(_ id: UUID) {
        guard permitRegularInteraction(), canChangePanelConversation else { return }
        let old = agent.conversationID
        guard agent.selectChat(id) else { return }
        conversationTraceID = UUID(); changePanelDraft(from: old)
    }
    private func deletePanelChat(_ id: UUID) {
        guard permitRegularInteraction(), canChangePanelConversation else { return }
        let old = agent.conversationID
        panelDrafts.removeValue(forKey: id)
        Task { [weak self] in
            guard let self else { return }
            guard await agent.deleteChat(id) else { return }
            if id == old {
                conversationTraceID = UUID()
                changePanelDraft(from: old)
            }
        }
    }
    private func cancelVoiceInput() {
        talkPress = nil
        endLiveConversation()
        // Stop includes capture/finalization, without resetting the runtime or
        // taking the base draft. Late provider callbacks remain generation fenced.
        if isRecordingHeld || voiceDisplay.microphoneActive || [.preparing, .listening, .finalizing].contains(voiceDisplay.phase) {
            recordingGesture = nil
            shortcut.resetHeldState(); voice.cancel()
        }
        // Context may still be preparing before the agent owns a turn.
        // Stop must fence that handoff as well as the active agent operation.
        voiceSubmissionTask?.cancel(); voiceSubmissionTask = nil
        recordingContext.cancel(); panelComposer.cancelVoiceAppend(); panelPresentation.updateVoiceContext(nil)
        if case .voice = panelPresentation.contentFocus { panelPresentation.setFocus(.none) }
        refreshOverlay()
    }

    func stopAnswer() {
        #if DEBUG
        testStopAnswerCount += 1
        #endif
        let voiceToCancel = (isRecordingHeld || voiceSubmissionTask != nil || [.preparing, .listening, .finalizing].contains(voiceDisplay.phase)) ? islandInteractionID : nil
        let agentWasActive = agentDisplay.phase.isRunning || agentDisplay.phase == .stopping
        cancelVoiceInput()
        stopSpeech()
        cancelPendingHostEvent()
        quickActions.cancel()
        stageOverlay.dismiss(reason: .superseded)
        stage.stop()
        okoTimeline.settleActiveTurn(status: .interrupted)
        rebuildNotchMessages()
        agent.interrupt()
        refreshOverlay()
        if let voiceToCancel, !agentWasActive { islandModel.announceVoiceCancellation(voiceToCancel) }
    }

    func resumeAgentQueue() { guard permitRegularInteraction() else { return }; agent.resumeQueue(); refreshOverlay() }
    func clearAgentQueue() { agent.clearQueue(); refreshOverlay() }
    func quit() {
        diagnosticHeartbeat?.cancel()
        isQuitting = true
        iphoneHandoff.stop()
        IPhoneShortcutExporter.removeSharedCopies()
        modelCatalogTask?.cancel(); voiceSubmissionTask?.cancel(); panelComposer.reset(); panelDrafts.removeAll(); skillsTask?.cancel()
        cancelSetupStep(); onboarding.hide(); account.shutdown()
        setupObservers.forEach { NotificationCenter.default.removeObserver($0) }; setupObservers.removeAll()
        if let observer = composerInsertDebugObserver { DistributedNotificationCenter.default().removeObserver(observer) }
        composerInsertDebugObserver = nil
        hideConversation(); settingsWindow.hide(); iphoneHandoffWindow.hide(); island.stop()
        DiagnosticStore.shared.stopCapture(reason: "quit")
        reset()
        Task {
            await harnessRuntime.backgroundCommands?.shutdown()
            await onboarding.waitForVoicePreparationToStop()
            await parakeetRuntime.shutdown()
            await audioDucking.shutdown()
            await agent.shutdown()
            await providerRegistry.shutdown()
            await DiagnosticStore.shared.flush()
            NSApplication.shared.terminate(nil)
        }
    }

    func toggleExpandedResponse() {
        toggleSidePanel()
    }

    private func onResponseShortcut() {
        toggleSidePanel()
    }

    func showConversation() { expandConversation() }
    func toggleSidePanel() {
        if onboarding.shown, island.state.presentation == .details { putSetupAway(); return }
        if island.state.presentation == .details { hideConversation() } else { expandConversation() }
    }
    private func expandConversation() {
        guard permitRegularInteraction() else { return }
        island.expandDetails(focusComposer: true)
        agent.prepare(); agent.loadHistory(); loadPanelSkills()
    }
    private func hideConversation() { island.collapseDetails() }
    func showSettings() {
        guard permitRegularInteraction() else { return }
        preferredSettingsSection = .general
        settingsWindow.show()
        refreshModels()
    }

    func showIPhoneHandoff() {
        guard permitRegularInteraction() else { return }
        iphoneHandoffWindow.show()
    }

    /// The setup window's switch. Off stops the listener and its Bonjour announcement at once.
    func setIPhoneHandoffEnabled(_ enabled: Bool) {
        guard enabled != iphoneHandoffConfig.enabled else { return }
        let next = IPhoneHandoffConfig.setEnabled(enabled, in: iphoneHandoffConfig)
        iphoneHandoffConfig = next
        iphoneHandoff.updateConfig(next)
        if enabled { iphoneHandoff.start() } else { iphoneHandoff.stop() }
    }

    func regenerateIPhoneHandoffToken() {
        let next = IPhoneHandoffConfig.regenerate(port: iphoneHandoffConfig.port, enabled: iphoneHandoffConfig.enabled)
        iphoneHandoffConfig = next
        iphoneHandoff.updateConfig(next)
    }

    func exportSignedIPhoneShortcut(endpointURL: String) async throws -> Data {
        try await IPhoneShortcutExporter.buildSignedShortcutData(endpointURL: endpointURL, token: iphoneHandoffConfig.token)
    }

    private func configurePermissions() {
        permissionStore.interactions.isCurrent = { [weak self] context in self?.agent.isCurrentPermissionContext(context) == true }
        permissionStore.interactions.onChange = { [weak self] in
            self?.agent.permissionStateDidChange(); self?.refreshOverlay()
        }
        panelPresentation.interactions = permissionStore.interactions
        permissionStore.isContextCurrent = { [weak self] context in self?.agent.isCurrentPermissionContext(context) == true }
        permissionStore.onChange = { [weak self] in
            guard let self else { return }
            permissionStore.interactions.syncPermissions(permissionStore.pending)
            agent.permissionStateDidChange()
            objectWillChange.send()
            refreshOverlay()
        }
        permissionStore.onRevocation = { [weak self] in self?.agent.revokeExecutionAccess() }
    }

    private func interactionCard(_ id: UUID, inNotch: Bool) -> some View {
        InteractionRequestCard(store: permissionStore.interactions, id: id, inNotch: inNotch,
            permissionDecision: { [weak self] in self?.permissionStore.resolve($0, decision: $1) },
            beginEditing: { [weak self] in if inNotch { self?.island.focusRequestEditor(requestID: id.uuidString) } })
    }
    private func showPermissionDetails() {
        expandConversation()
    }

    func showPermissionSettings() {
        preferredSettingsSection = .access
        settingsWindow.show()
    }

    func revokePermission(_ id: UUID) { permissionStore.revoke(grantID: id) }

    private func makePanelScene(target: Result<SceneTarget, SceneCaptureFailure>? = nil,
                                explicit: Bool = false) -> SceneCaptureLease {
        let selected = (explicit || attachWindowContext) ? (target ?? sceneTracker.select()) : .failure(.disabled)
        return SceneCaptureLease(target: selected, capturer: NativeWindowCapture(), store: sceneStore,
                                 diagnostics: .shared)
    }

    private func addPanelContext() {
        guard permitRegularInteraction(), panelComposer.canEdit else { return }
        panelComposer.beginContextCapture(sceneTracker.contextSource())
    }
    private func addPanelScreenshot() {
        guard permitRegularInteraction(), panelComposer.canEdit else { return }
        panelComposer.setScene(makePanelScene(explicit: true))
    }
    private func previewPanelAttachment(_ preview: SidePanelPreview) {
        guard permitRegularInteraction() else { return }
        NSWorkspace.shared.open(preview.url)
    }

    private func submitPanelDraft() {
        guard permitRegularInteraction(), panelComposer.canEdit else { return }
        let preview = panelComposer.context
        let additionalPreviews = panelComposer.additionalContext
        guard let submission = panelComposer.takeSubmission() else { return }
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: "oko", trigger: .typedQuestion)
        if let scene = submission.scene { trace.bindScene(scene.id) }
        activeTrace = trace
        refreshOverlay()
        stage.allowCanvasRemoteMediaURLs(from: submission.text)
        if let id = agent.submit(submission.text, trace: trace, scene: submission.scene,
                     attachments: submission.attachments, preview: preview, skills: submission.skills,
                     additionalScenes: submission.additionalScenes, additionalPreviews: additionalPreviews, origin: .composer, controlPolicy: nextControlPolicy) {
                panelPresentation.setFocus(.submission(id))
        }
    }

    /// Acts on a control a person pressed on a canvas.
    ///
    ///   .ask       ──► agent.submit, origin .composer   starts a turn, or redirects the one running
    ///   .openLink  ──► the default browser
    private func handleCanvasUserRequest(_ request: CanvasUserRequest) {
        guard permitRegularInteraction() else { return }
        switch request {
        case .ask(_, let text): submitCanvasAsk(text)
        case .openLink(let url): NSWorkspace.shared.open(url)
        }
    }

    /// Submits a question asked from a canvas as a message typed into the chat is submitted, leaving
    /// the composer's draft alone. One thing differs: the model wrote this text into the canvas, so
    /// it does not vouch for web addresses the way a person's own words do, and canvases gain no
    /// remote media from it.
    private func submitCanvasAsk(_ text: String) {
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: "oko", trigger: .typedQuestion)
        activeTrace = trace
        refreshOverlay()
        if let id = agent.submit(text, trace: trace, origin: .composer, controlPolicy: nextControlPolicy) {
            panelPresentation.setFocus(.submission(id))
        }
    }

    func newConversation() {
        guard permitRegularInteraction(), canChangePanelConversation else { return }
        let old = agent.conversationID
        islandInteractionID = UUID().uuidString
        cancelPendingHostEvent()
        stopSpeech(); stage.stop()
        okoTimeline.clear()
        activeOkoTurnKey = nil
        agent.newConversation()
        activeTrace?.event(.conversationRestarted)
        conversationTraceID = UUID(); activeTrace = nil
        changePanelDraft(from: old)
    }

    /// True when Oko has active work that `stopAnswer()` can stop.
    var isWorking: Bool {
        agent.display.phase.isRunning
            || agent.display.phase == .stopping
            || agentDisplay.phase.isRunning
            || agentDisplay.phase == .stopping
            || speech.isPlaying
            || stage.isActive
            || stageOverlay.isActive
            || quickActions.isRunning
            || hostEventTask != nil
    }

    private var isInteractionActive: Bool {
        if isRecordingHeld || speech.isBusy || voiceSubmissionTask != nil { return true }
        switch voiceDisplay.phase {
        case .preparing, .listening, .finalizing: return true
        case .idle, .ready, .failed: break
        }
        switch agentDisplay.phase {
        case .connecting, .working, .awaitingInput, .stopping: return true
        case .idle, .completed, .interrupted, .failed: return false
        }
    }

    /// Every surface shows the agent's timeline with the host's action outcomes written on it.
    private func showTimeline(_ snapshot: AgentTimelineSnapshot) {
        panelTimeline = hostActions.annotated(snapshot)
        var shown = panelTimeline
        shown.canNavigate = canChangePanelConversation
        panelPresentation.update(timeline: shown, agent: agentDisplay)
        panelPresentation.updatePlaying(messageID: playingMessageID, warning: speechWarning)
        refreshOverlay()
    }

    private func refreshOverlay() {
        guard !isQuitting else { return }
        publishModelChoices()
        let pendingPermissions = permissionStore.pending.filter { $0.context.conversationID == agent.conversationID }
        panelPresentation.setPermissions(pending: pendingPermissions, grants: currentPermissionGrants, error: permissionStore.error)
        if panelPresentation.timeline.canNavigate != canChangePanelConversation {
            var shown = panelTimeline; shown.canNavigate = canChangePanelConversation
            panelPresentation.update(timeline: shown, agent: agentDisplay)
        }
        panelPresentation.canStop = canStopCurrentInteraction
        panelPresentation.diagnosticCaptureActive = diagnosticCapture?.state == .capturing
        let voiceRelevant: Bool
        if case .voice = panelPresentation.contentFocus { voiceRelevant = true } else { voiceRelevant = false }
        let voiceOwnsPreview = [.preparing, .listening, .finalizing].contains(voiceDisplay.phase) || voiceSubmissionTask != nil ||
            (voiceRelevant && voiceDisplay.phase == .failed)
        let previewFocus = voiceOwnsPreview ? panelPresentation.contentFocus :
            agentDisplay.submissionIdentity.map { ConversationContentFocus.submission($0.id) } ?? panelPresentation.contentFocus
        var items = ConversationPreviewSelection.items(in: panelTimeline, focus: previewFocus)
        if items.isEmpty, !voiceOwnsPreview, agentDisplay.submissionIdentity == nil,
           let user = panelTimeline.items.last(where: { $0.kind == .user }), let turn = user.turnID {
            items = panelTimeline.items.filter { $0.id == user.id || ($0.turnID == turn && $0.kind != .user) }
        }
        let content = IslandConversationProjection(items: items, turns: panelTimeline.turns, history: panelTimeline.items,
            currentRequestID: voiceOwnsPreview ? nil : (agentDisplay.currentInputID?.uuidString ?? agentDisplay.submissionIdentity?.id.uuidString))
        let preview = content.response?.text ?? ""
        let retainedAfterFailure = [.failed, .interrupted].contains(agentDisplay.phase) || (voiceRelevant && voiceDisplay.phase == .failed)
        let manualResponse: IslandResponse?
        if case .manual(let messageID) = narrationPolicy.target,
           let message = panelTimeline.items.first(where: { $0.kind == .assistant && $0.id == messageID }) {
            manualResponse = IslandConversationProjection.response(for: message, in: panelTimeline.items)
        } else { manualResponse = nil }
        let readableResponse = manualResponse ?? content.response ?? (retainedAfterFailure ? content.previousResponse : nil)
        let audioFailure = speech.automaticSubmissionID != nil && speech.automaticSubmissionID == agentDisplay.submissionIdentity?.id ? speech.failure?.userMessage : nil
        panelPresentation.activity = islandModel.publish(id: islandInteractionID, voice: voiceDisplay, voiceRelevant: voiceRelevant,
            agent: agentDisplay, speechPlaying: speech.isPlaying, speechBusy: speech.isBusy,
            preparingSubmission: voiceSubmissionTask != nil, preview: preview,
            captureActive: diagnosticCapture?.state == .capturing, speechWarning: speechWarning,
            speechFailure: audioFailure, panelVisible: false,
            request: manualResponse?.request ?? (content.request.isEmpty ? agentDisplay.question : content.request),
            work: content.work, canNavigate: canChangePanelConversation, greeting: greeting,
            inputStatus: agent.steeringPendingCount > 0 ? "Updating direction…" : stageWaitStatus,
            automaticSpeech: speech.automaticSubmissionID != nil && speech.automaticSubmissionID == agentDisplay.submissionIdentity?.id,
            requestPrompt: permissionStore.interactions.latest.map { .init(id: $0.id.uuidString,
                title: $0.permission == nil ? "Question" : "Access",
                detail: $0.permission?.title ?? $0.questions.first?.title ?? "",
                count: permissionStore.interactions.pending.count, blocking: $0.blocking,
                kind: $0.permission == nil ? .question : .access) },
            requestID: manualResponse?.requestID ?? content.requestID, response: readableResponse,
            conversationID: agent.conversationID.uuidString, messages: notchMessages,
            requestReceipt: permissionStore.interactions.currentReceipt.map {
                .init(id: $0.id.uuidString, kind: .notice, text: $0.title)
            },
            stageActivity: currentNotchActionActivity)
        let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: agentDisplay.phase)),
            running: isInteractionActive, visible: island.visibleFrame != nil, expanded: island.state.presentation == .details,
            notchState: .init(expanded: island.state.presentation == .details, hovered: island.state.hovered,
                              exitScheduled: island.state.exitToken != nil))
        if details != lastUIDiagnostic {
            lastUIDiagnostic = details
            DiagnosticStore.shared.emit("uiState", subsystem: .ui, context: activeTrace?.diagnosticContext, details: details)
        }
        backgroundWakeups?.poke()
    }

    private var isQuietForBackgroundCommands: Bool {
        !isQuitting && onboarding.isReady && !isWorking && !isInteractionActive && agent.canNavigate && hostEventTask == nil
    }

    private var currentNotchActionActivity: IslandWorkActivity? {
        if let stageNotchActivity {
            switch stageNotchActivity {
            case .waitingForUser(let spec):
                let label = spec.label?.isEmpty == false ? spec.label! : "Waiting for you"
                return .init(id: "stage:wait:\(spec.id)", title: label, symbol: "wait.cursor")
            case .presentingCanvas:
                return .init(id: "stage:canvas", title: "Presenting", symbol: "rectangle.3.group")
            case .sketching:
                return .init(id: "stage:sketch", title: "Drawing", symbol: "pencil.tip")
            case .speaking:
                return .init(id: "stage:speak", title: "Speaking", symbol: "speaker.wave.2")
            }
        }
        return desktopLiveActivity
    }

    private func currentOkoTurnKey() -> String? {
        if let turnID = panelTimeline.turns.last(where: { $0.status == "inProgress" })?.id {
            activeOkoTurnKey = turnID
            return turnID
        }
        if let activeOkoTurnKey { return activeOkoTurnKey }
        if let identity = agentDisplay.submissionIdentity {
            return IslandActivityProjection.activityID(for: identity)
        }
        return panelTimeline.items.last(where: { $0.kind == .user })?.turnID
            ?? panelTimeline.items.last(where: { $0.kind == .user })?.id
    }

    private func pulseDesktopLiveActivity(for kind: OkoActionKind, context: OkoActionContext) {
        let spec: (title: String, symbol: String)? = switch kind {
        case .quickClick: ("Clicking", "cursorarrow.click")
        case .quickTypeText: ("Typing", "keyboard")
        case .quickPressKey: ("Pressing key", "command")
        default: nil
        }
        guard let spec else { return }
        desktopLiveActivityClearTask?.cancel()
        let activity = IslandWorkActivity(id: "oko:\(kind.rawValue):\(context.position)", title: spec.title, symbol: spec.symbol)
        desktopLiveActivity = activity
        refreshOverlay()
        desktopLiveActivityClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(950))
            guard let self, !Task.isCancelled, self.desktopLiveActivity?.id == activity.id else { return }
            self.desktopLiveActivity = nil
            self.refreshOverlay()
        }
    }

    private func cancelPendingHostEvent() {
        hostEventGeneration += 1
        hostEventTask?.cancel()
        hostEventTask = nil
    }

    /// A guided step lets the target window settle before optionally capturing its new state.
    func dispatchHostEvent(_ envelope: HostEventEnvelope, captureScreen: Bool) {
        guard !isQuitting, onboarding.isReady, !isRecordingHeld else { return }
        cancelPendingHostEvent()
        let generation = hostEventGeneration
        let targetConversation = agent.conversationID
        let eventID = UUID()

        hostEventTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.hostEventGeneration == generation {
                    self.hostEventTask = nil
                    self.backgroundWakeups?.poke()
                }
            }
            // Allow the target app's UI (menus, dialogs, navigation) to settle before re-capturing.
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, !self.isQuitting,
                  self.hostEventGeneration == generation,
                  self.agent.conversationID == targetConversation,
                  !self.isRecordingHeld else { return }

            var attachmentLease: AttachmentLease?
            if captureScreen, self.attachWindowContext {
                let source = self.sceneTracker.contextSource()
                let lease = InvocationContextLease(
                    source: source,
                    store: self.panelComposer.contextStore,
                    capturer: NativeWindowContext(displayCapture: NativeDisplayCapture()),
                    onDisplaySnapshot: { [weak self] snapshot in
                        guard let self, !self.isQuitting, self.hostEventGeneration == generation else { return }
                        self.displaySnapshots.replace(snapshot, invocation: eventID)
                    }
                )
                attachmentLease = await lease.take()
                guard !Task.isCancelled, !self.isQuitting,
                      self.hostEventGeneration == generation,
                      self.agent.conversationID == targetConversation,
                      !self.isRecordingHeld else {
                    attachmentLease?.discard()
                    return
                }
            }

            self.submitHostEvent(envelope, eventID: eventID, attachment: attachmentLease)
        }
        backgroundWakeups?.poke()
    }

    @discardableResult private func submitHostEvent(_ envelope: HostEventEnvelope, eventID: UUID = UUID(),
                                                     attachment: AttachmentLease? = nil) -> Bool {
        let trace = InteractionTraceStore.shared.begin(conversationID: conversationTraceID, provider: "oko", trigger: .system)
        activeTrace = trace
        guard let submitted = agent.submit(envelope.renderedMessage, trace: trace, attachments: [attachment].compactMap { $0 },
            origin: .hostEvent(envelope.makeOrigin(id: eventID)), controlPolicy: nextControlPolicy) else {
            attachment?.discard()
            return false
        }
        islandInteractionID = eventID.uuidString
        panelPresentation.setFocus(.submission(submitted))
        refreshOverlay()
        return true
    }
}

extension AppCoordinator {
    /// Shows setup, or brings its put-away card back (the menu's Continue setup…, a refused shortcut).
    func showOnboarding() {
        guard !isQuitting else { return }
        guard !onboarding.shown else { island.openSetupCard(); return }
        onboarding.show()
        guard onboarding.shown else { return }
        // See passes by itself once the person is in another app's window.
        sceneTracker.onExternalActivation = { [weak self] in
            guard let self, onboarding.shown, onboarding.step == .see else { return }
            observeSetup()
        }
        hideConversation()
        island.presentOnboarding(AnyView(NotchSetupCard(setup: onboarding, account: account,
            primary: { [weak self] in self?.setupPrimary() },
            observe: { [weak self] in self?.observeSetup() },
            switchAccount: { [weak self] in
                self?.onboarding.note = nil
                self?.account.signIn(switching: true)
            })), later: { [weak self] in self?.putSetupAway() })
        syncSetupSurface()
        if account.identityState == .unchecked { account.refresh(includeDetails: false) }
    }

    /// The one writer of setup's surface: the download line, and what setup waits
    /// for outside its card (the voice, the browser sign-in, a switch in System Settings).
    private func syncSetupSurface() {
        guard !isQuitting else { return }
        island.updateOnboarding(download: onboarding.voiceDownload,
                                waiting: onboarding.wait(awaitingLogin: account.isAwaitingLogin))
    }

    private func cancelSetupStep() {
        setupTask?.cancel(); setupTask = nil
        if onboarding.step == .keys, let question = onboarding.questionID,
           narrationPolicy.latestVoice == question, isRecordingHeld || voiceSubmissionTask != nil || voiceDisplay.phase == .finalizing {
            cancelVoiceInput()
        }
        if onboarding.recordingID != nil {
            voice.cancel(); onboarding.recordingID = nil
        }
    }

    /// The card's cross, or ⌃Space on the open card. A folded card cannot show that Oko
    /// is listening, so a microphone test running in it ends first.
    private func putSetupAway() {
        if onboarding.listening, onboarding.recordingID != nil {
            voice.cancel(); onboarding.recordingID = nil; onboarding.listening = false; onboarding.note = nil
        }
        island.putSetupAway()
    }

    private func dismissCompletedSetup() {
        guard onboarding.isReady, onboarding.shown else { return }
        cancelSetupStep(); onboarding.hide(); island.presentOnboarding(nil)
    }

    private func advanceSetup() {
        cancelSetupStep()
        onboarding.move()
        dismissCompletedSetup()
        if onboarding.step == .see { observeSetup() }
    }

    private func observeSetup() {
        onboarding.refreshPrerequisites()
        guard onboarding.shown, !onboarding.busy, onboarding.proof == nil else { return }
        if onboarding.step == .see, case .success(let window) = sceneTracker.select() {
            flashSetupWindow(window.bounds)
            onboarding.note = nil
            onboarding.proof = "I see " + window.application + ": " + window.title
            island.openSetupCard() // the check passed: a put-away card says so
        }
    }

    private func verifySetupAccount() {
        let session = onboarding, token = session.token
        guard account.identityState == .connected || !openAIModels.isEmpty else { return }
        session.busy = true; session.note = "Checking model access…"
        setupTask = Task {
            do {
                _ = try await providerRegistry.modelSelection()
                guard session.valid(token), !Task.isCancelled, (account.identityState == .connected || !openAIModels.isEmpty) else { return }
                session.note = nil; session.proof = account.identityState == .connected ? "ChatGPT is connected." : "Model provider is connected."
                session.busy = false
                advanceSetup()
            } catch {
                guard session.valid(token), !Task.isCancelled else { return }
                session.note = (error as? AgentError)?.userMessage ?? error.localizedDescription
            }
            session.busy = false
        }
    }

    private func setupPrimary() {
        let session = onboarding, token = session.token
        guard session.shown, !session.busy else { return }
        if session.proof != nil { advanceSetup(); return }
        switch session.step {
        case .wake:
            #if arch(arm64)
            advanceSetup()
            #else
            session.note = "\(AppBrand.displayName) needs a Mac with Apple silicon."
            #endif
        case .think:
            switch account.identityState {
            case .connected: verifySetupAccount()
            case .signedOut:
                if !openAIModels.isEmpty { verifySetupAccount() } else { account.signIn() }
            case .failed:
                if !openAIModels.isEmpty { verifySetupAccount() }
                else if account.snapshot?.summary.issue == nil { account.signIn() }
                else { account.refresh(includeDetails: false) }
            case .unchecked, .checking:
                if account.isAwaitingLogin { account.refresh(includeDetails: false) }
                else if !openAIModels.isEmpty { verifySetupAccount() }
            }
        case .speak:
            if session.prerequisites.voice { advanceSetup() }
            else { session.prepareVoice() }
        case .hear:
            if session.listening {
                session.listening = false; session.busy = true; session.note = "Transcribing…"
                voice.release(); return
            }
            guard !session.voicePreparing else { session.note = "Wait for voice preparation to finish, then try again."; return }
            session.busy = true
            setupTask = Task {
                let granted = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
                    ? await AVCaptureDevice.requestAccess(for: .audio) : AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                guard session.valid(token), !Task.isCancelled else { return }
                session.busy = false
                session.refreshPrerequisites()
                guard session.valid(token), session.step == .hear, !Task.isCancelled else { return }
                guard granted else {
                    session.note = "Allow \(AppBrand.displayName) in Privacy & Security → Microphone, then retry."
                    openSetupSettings("Microphone"); return
                }
                guard !isRecordingHeld, !voiceDisplay.microphoneActive, voiceDisplay.phase != .finalizing else { session.note = "Finish the current recording first."; return }
                voice.setTrace(nil)
                session.listening = true
                voice.press()
                session.recordingID = voice.recordingID
                session.listening = session.recordingID != nil
                // Put away while macOS asked for the microphone: the test runs in the card.
                if session.listening { island.openSetupCard() }
                session.note = session.listening ? "Say hello, then click Finish test." : voiceDisplay.failureCategory?.guidance ?? "The recorder did not start."
            }
        case .see:
            guard CGPreflightScreenCaptureAccess() else {
                session.note = "Turn on \(AppBrand.displayName) in Screen Recording, then choose Quit & Reopen. Keep System Settings open until \(AppBrand.displayName) is back, about 3 seconds."
                sendToSettings("ScreenCapture") { _ = CGRequestScreenCaptureAccess() }
                return
            }
            observeSetup()
            if session.proof == nil { session.note = "Open a window in any other app, and \(AppBrand.displayName) reads its name." }
        case .touch:
            guard AXIsProcessTrusted() else {
                session.note = "Turn on \(AppBrand.displayName) in Accessibility. Setup carries on here when the switch is on."
                // "AXTrustedCheckOptionPrompt" is kAXTrustedCheckOptionPrompt's value; the
                // imported global is not concurrency-safe to read.
                sendToSettings("Accessibility") { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
                return
            }
            advanceSetup() // the switch is the whole step: macOS reports it reliably
        case .keys, .awake: advanceSetup()
        case .complete: dismissCompletedSetup()
        }
    }
    private func flashSetupWindow(_ bounds: CGRect) {
        guard let top = NSScreen.screens.first?.frame.maxY else { return }
        let rect = NSRect(x: bounds.minX, y: top - bounds.maxY, width: bounds.width, height: bounds.height)
        let outline = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        outline.backgroundColor = .clear; outline.isOpaque = false; outline.ignoresMouseEvents = true
        outline.hasShadow = false; outline.level = .floating; outline.isReleasedWhenClosed = false
        outline.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.8), lineWidth: 2))
        outline.orderFrontRegardless()
        setupTask = Task {
            try? await Task.sleep(for: .milliseconds(650))
            outline.orderOut(nil)
        }
    }
    private func openSetupSettings(_ pane: String) {
        openPrivacyPane(pane)
        onboarding.awaitSettings()
    }
    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(url) }
    }
    /// Asks macOS for a permission, then gets the person to its switch. The request
    /// lists Oko on the privacy page, switched off. When Oko was not listed, macOS also
    /// shows its own alert, whose button opens System Settings; Oko opens the page
    /// itself only when no alert came, so the person never has both to answer.
    /// The alert appears near the top of the screen, so the card folds the moment it
    /// shows, without waiting for its explanation or for the pointer to leave.
    ///
    ///   press ── request ── look every 0.1 s ──┬─ macOS alert is up ── the card folds now;
    ///                                          │                       its button opens Settings
    ///                                          └─ none after 0.8 s ─── Oko opens Settings
    private func sendToSettings(_ pane: String, request: () -> Void) {
        let session = onboarding, token = session.token
        request()
        session.awaitSettings()
        setupTask = Task {
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(100))
                guard session.valid(token), !Task.isCancelled else { return }
                if SystemPermissionAlert.isShowing { island.putSetupAway(); return }
            }
            openPrivacyPane(pane)
        }
    }
}
