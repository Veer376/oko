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
    private func makeMicrophoneCapture() -> MicrophoneCapture {
        MicrophoneCapture(onNativeCapture: { [weak self] id, active in
            guard let self else { return }
            if active { audioDucking.acquire(id, reason: .recording) } else { audioDucking.release(id) }
        })
    }
    @Published private(set) var selectedCodexModel = AppCoordinator.preferences.string(forKey: "Codex.localModel")
    @Published private(set) var selectedOpenAIModel = AppCoordinator.preferences.string(forKey: "Codex.openAIModel") ?? CodexRuntimeSettings.model
    @Published private(set) var selectedReasoningEffort = AppCoordinator.savedReasoning(
        for: AppCoordinator.preferences.string(forKey: "Codex.openAIModel") ?? CodexRuntimeSettings.model) ?? .low
    @Published private(set) var openAICodexModels: [CodexModel] = []
    @Published private(set) var localCodexModels: [OllamaLocalModel] = []
    @Published private(set) var modelCatalogMessage: String?
    @Published private(set) var localModelCatalogMessage: String?
    @Published private(set) var loadingModelCatalog = false
    private var modelCatalogTask: Task<Void, Never>?
    var canSelectCodexModel: Bool { canChangePanelConversation && !loadingModelCatalog && !isQuitting }
    let apiConnections: APIConnectionStore
    private static func makeAPIConnections() -> APIConnectionStore {
        APIConnectionStore(url: isTestHost ? FileManager.default.temporaryDirectory.appendingPathComponent("APIRegistryFixture-" + UUID().uuidString + ".json") : nil)
    }
    @Published private(set) var apiConfigurationPending = false
    var selectedAPIModel: APIModel? {
        guard let value = selectedCodexModel, let (id, model) = APIConnection.parseSelection(value) else { return nil }
        return apiConnections.connections.first { $0.id == id }?.models.first { $0.id == model }
    }
    func apiConfigurationChanged() {
        objectWillChange.send()
        defer { publishModelChoices() }
        guard let selection = selectedCodexModel, APIConnection.parseSelection(selection) != nil else { return }
        guard agent.canNavigate else { apiConfigurationPending = true; return }
        let snapshot = try? apiConnections.snapshot(selection: selection)
        _ = agent.selectModel(selection, apiSnapshot: snapshot, thinking: savedAPIThinking(selection))
        apiConfigurationPending = false
    }
    var codexModelSelection: CodexModelSelection {
        selectedCodexModel.map(CodexModelSelection.external) ?? .openAI(selectedOpenAIModel)
    }
    var codexReasoningOptions: [CodexReasoningEffort] {
        openAICodexModels.first { $0.id == selectedOpenAIModel }?.efforts ?? []
    }
    var codexModelLabel: String {
        if let selectedCodexModel, let (id, model) = APIConnection.parseSelection(selectedCodexModel) {
            let connection = apiConnections.connections.first { $0.id == id }
            let available = connection?.enabled == true && selectedAPIModel?.enabled == true && apiConnections.error == nil
            return (selectedAPIModel?.title ?? model) + " · " + (connection?.sourceLabel ?? "API connection") + (available ? "" : " · Unavailable")
        }
        if let selectedCodexModel { return selectedCodexModel.hasPrefix("cliproxyapi:") ? "Previous API connection · Configure in Developer" : selectedCodexModel }
        let model = openAICodexModels.first { $0.id == selectedOpenAIModel }?.name ?? selectedOpenAIModel
        return model + " · Codex · " + selectedReasoningEffort.title
    }

    private func savedAPIThinking(_ selection: String) -> CodexThinkingSelection? {
        (AppCoordinator.preferences.dictionary(forKey: "Codex.apiThinking")?[selection] as? String).map(CodexThinkingSelection.init(rawValue:))
    }
    var currentThinkingSelection: CodexThinkingSelection {
        if let selectedCodexModel {
            if APIConnection.parseSelection(selectedCodexModel) != nil {
                return savedAPIThinking(selectedCodexModel) ?? selectedAPIModel?.defaultReasoning.map { .effort(.init(rawValue: $0)) } ?? .providerDefault
            }
            return .effort(.none)
        }
        return .effort(selectedReasoningEffort)
    }
    var thinkingChoices: [SidePanelThinkingChoice] {
        let choices: [CodexThinkingSelection]
        if let selectedCodexModel, APIConnection.parseSelection(selectedCodexModel) != nil {
            choices = [.providerDefault] + (selectedAPIModel?.reasoningLevels ?? []).map { .effort(.init(rawValue: $0)) }
        } else if selectedCodexModel != nil { choices = [.effort(.none)] }
        else { choices = codexReasoningOptions.map(CodexThinkingSelection.effort) }
        return choices.map { .init(selection: $0, selected: $0 == currentThinkingSelection) }
    }
    var modelChoices: [SidePanelModelChoice] {
        var result = openAICodexModels.map { SidePanelModelChoice(selection: .openAI($0.id), name: $0.name, source: "Codex", selected: codexModelSelection == .openAI($0.id)) }
        result += localCodexModels.map { .init(selection: .external($0.name), name: $0.name, source: "Ollama", available: $0.supportsTools, selected: codexModelSelection == .external($0.name)) }
        for connection in apiConnections.connections where connection.enabled {
            result += connection.models.filter(\.enabled).map { model in
                let selection = CodexModelSelection.external(APIConnection.selection(connection.id, model: model.id))
                return .init(selection: selection, name: model.title, source: connection.sourceLabel, selected: selection == codexModelSelection)
            }
        }
        if !result.contains(where: { $0.selection == codexModelSelection }) {
            result.append(.init(selection: codexModelSelection, name: codexModelLabel, source: "Unavailable", available: false, selected: true))
        }
        return result
    }
    @discardableResult func selectComposerModel(_ value: CodexModelSelection) -> Bool {
        guard canSelectCodexModel, modelChoices.contains(where: { $0.selection == value && $0.available }) else { return false }
        switch value { case .openAI(let id): selectOpenAIModel(id); case .external(let id): selectCodexModel(id) }
        return codexModelSelection == value
    }
    @discardableResult func selectThinking(_ value: CodexThinkingSelection) -> Bool {
        guard canSelectCodexModel, thinkingChoices.contains(where: { $0.selection == value }) else { return false }
        if let selectedCodexModel, APIConnection.parseSelection(selectedCodexModel) != nil {
            guard let snapshot = try? apiConnections.snapshot(selection: selectedCodexModel),
                  agent.selectModel(selectedCodexModel, apiSnapshot: snapshot, thinking: value) else { return false }
            var values = AppCoordinator.preferences.dictionary(forKey: "Codex.apiThinking") ?? [:]
            values[selectedCodexModel] = value.rawValue
            AppCoordinator.preferences.set(values, forKey: "Codex.apiThinking")
            objectWillChange.send(); refreshOverlay()
        } else if selectedCodexModel == nil, let effort = value.effort { selectReasoningEffort(effort) }
        return currentThinkingSelection == value
    }
    private func publishModelChoices() {
        panelPresentation.updateModelChoices(modelChoices, thinking: thinkingChoices,
            source: modelChoices.first(where: \.selected)?.source ?? "", canSelect: canSelectCodexModel)
    }

    private static func savedReasoning(for model: String) -> CodexReasoningEffort? {
        (preferences.dictionary(forKey: "Codex.reasoningEfforts")?[model] as? String).map { .init(rawValue: $0) }
    }

    private func saveReasoning() {
        var values = AppCoordinator.preferences.dictionary(forKey: "Codex.reasoningEfforts") ?? [:]
        values[selectedOpenAIModel] = selectedReasoningEffort.rawValue
        AppCoordinator.preferences.set(values, forKey: "Codex.reasoningEfforts")
    }

    func refreshLocalCodexModels() {
        guard modelCatalogTask == nil, !isQuitting else { return }
        loadingModelCatalog = true
        modelCatalogTask = Task { [weak self] in
            guard let self else { return }
            defer { loadingModelCatalog = false; modelCatalogTask = nil; publishModelChoices() }
            async let native = agent.listOpenAIModels()
            async let local = OllamaLocalCatalog.discover()
            do {
                let models = try await native
                guard !Task.isCancelled, !isQuitting else { return }
                openAICodexModels = models.filter { !$0.hidden }
                modelCatalogMessage = openAICodexModels.isEmpty ? "Codex returned no models for the picker." : nil
                if selectedCodexModel == nil, !openAICodexModels.contains(where: { $0.id == selectedOpenAIModel && $0.efforts.contains(selectedReasoningEffort) }) {
                    modelCatalogMessage = "Selected Codex model or reasoning level is unavailable. Choose an advertised option."
                }
            } catch {
                guard !Task.isCancelled, !isQuitting else { return }
                modelCatalogMessage = "Could not refresh Codex models. " + ((error as? CodexAgentError)?.userMessage ?? "Try refreshing again.")
            }
            do {
                let models = try await local
                guard !Task.isCancelled, !isQuitting else { return }
                localCodexModels = models
                localModelCatalogMessage = models.isEmpty ? "No local Ollama models installed." : nil
                if let selectedCodexModel, APIConnection.parseSelection(selectedCodexModel) == nil, !selectedCodexModel.hasPrefix("cliproxyapi:"), !models.contains(where: { $0.name == selectedCodexModel }) {
                    localModelCatalogMessage = "Selected model is unavailable locally. Choose another model."
                }
            } catch {
                guard !Task.isCancelled, !isQuitting else { return }
                localCodexModels = []
                localModelCatalogMessage = "Cannot reach local Ollama at 127.0.0.1:11434. Start Ollama, then refresh."
            }
        }
    }

    func selectCodexModel(_ name: String?) {
        guard canSelectCodexModel else { return }
        let snapshot: APIConnectionSnapshot?
        if let name, APIConnection.parseSelection(name) != nil {
            guard let value = try? apiConnections.snapshot(selection: name) else { return }
            snapshot = value
        } else {
            guard name == nil || localCodexModels.contains(where: { $0.name == name && $0.supportsTools }) else { return }
            snapshot = nil
        }
        guard agent.selectModel(name, openAIModel: selectedOpenAIModel, effort: name == nil ? selectedReasoningEffort : nil, apiSnapshot: snapshot, thinking: name.flatMap(savedAPIThinking)) else { return }
        selectedCodexModel = name
        AppCoordinator.preferences.set(name, forKey: "Codex.localModel")
        conversationTraceID = UUID(); activeTrace = nil
        publishModelChoices()
    }

    func selectOpenAIModel(_ id: String) {
        guard canSelectCodexModel, let model = openAICodexModels.first(where: { $0.id == id }) else { return }
        let effort = model.preferredEffort(AppCoordinator.savedReasoning(for: id))
        guard agent.selectModel(nil, openAIModel: id, effort: effort) else { return }
        selectedCodexModel = nil; selectedOpenAIModel = id; selectedReasoningEffort = effort
        AppCoordinator.preferences.removeObject(forKey: "Codex.localModel")
        AppCoordinator.preferences.set(id, forKey: "Codex.openAIModel"); saveReasoning()
        modelCatalogMessage = nil; conversationTraceID = UUID(); activeTrace = nil
        agent.prepare(); publishModelChoices()
    }

    func selectReasoningEffort(_ effort: CodexReasoningEffort) {
        guard canSelectCodexModel, selectedCodexModel == nil, codexReasoningOptions.contains(effort),
              selectedReasoningEffort != effort,
              agent.selectModel(nil, openAIModel: selectedOpenAIModel, effort: effort) else { return }
        selectedReasoningEffort = effort; saveReasoning(); modelCatalogMessage = nil
        agent.prepare(); publishModelChoices()
    }

    @Published var computerUseEnabled = AppCoordinator.preferences.bool(forKey: "ComputerUse.enabled") {
        didSet {
            AppCoordinator.preferences.set(computerUseEnabled, forKey: "ComputerUse.enabled")
            if !computerUseEnabled { agent.interrupt(); disconnectComputerUse() }
        }
    }
    @Published private(set) var computerUseStatus = "CuaDriver · not connected"
    @Published private(set) var computerUseApps = AppCoordinator.isTestHost ? [] : ComputerUseInstallation.selectedApps()
    private var computerUseConnectionTask: Task<Void, Never>?
    private var computerUseConnectionID = UUID()
    var canConfigureComputerUse: Bool { canChangePanelConversation && computerUseConnectionTask == nil && !isQuitting }
    private var nextControlPolicy: ComputerControlPolicy {
        // The existing Computer Use switch is the explicit authorization gate.
        // Coordinates still require a current screenshot and bound native window.
        .init(foregroundAllowed: true, visualGroundingEnabled: computerUseEnabled, enabled: computerUseEnabled)
    }
    func selectComputerUseApp() {
        guard canConfigureComputerUse else { return }
        let picker = NSOpenPanel(); picker.canChooseDirectories = false; picker.allowsMultipleSelection = false
        picker.allowedContentTypes = [.applicationBundle]; picker.directoryURL = URL(fileURLWithPath: "/Applications")
        guard picker.runModal() == .OK, let url = picker.url, let identifier = Bundle(url: url)?.bundleIdentifier else { return }
        do {
            try ComputerUseInstallation.selectApp(identifier); computerUseApps = ComputerUseInstallation.selectedApps()
            computerUseStatus = "App scope saved; applies on the next control turn."
        } catch { computerUseStatus = "Cannot save helper configuration." }
    }
    func removeComputerUseApp(_ identifier: String) {
        guard canConfigureComputerUse else { return }
        do { try ComputerUseInstallation.selectApp(identifier, remove: true); computerUseApps = ComputerUseInstallation.selectedApps(); computerUseStatus = "App scope saved; applies on the next control turn." }
        catch { computerUseStatus = "Cannot save helper configuration." }
    }
    func reconnectComputerUse() {
        guard canConfigureComputerUse else { return }
        let id = UUID(); computerUseConnectionID = id
        computerUseStatus = "Connecting…"
        computerUseConnectionTask = Task { [weak self] in
            guard let self else { return }
            defer { if computerUseConnectionID == id { computerUseConnectionTask = nil } }
            do {
                _ = try await agent.reconnectComputerUse()
                guard !Task.isCancelled, !isQuitting, computerUseConnectionID == id else { return }
                computerUseStatus = "Connected · helper permissions checked on use"
            } catch {
                guard !Task.isCancelled, !isQuitting, computerUseConnectionID == id else { return }
                computerUseStatus = error.localizedDescription
            }
        }
    }
    private func disconnectComputerUse() {
        computerUseConnectionTask?.cancel()
        let id = UUID(); computerUseConnectionID = id
        computerUseStatus = "Disconnecting…"
        computerUseConnectionTask = Task { [weak self] in
            guard let self else { return }
            defer { if computerUseConnectionID == id { computerUseConnectionTask = nil } }
            do {
                try await agent.disconnectComputerUse()
                guard !Task.isCancelled, !isQuitting, computerUseConnectionID == id else { return }
                computerUseStatus = "Disconnected"
            } catch {
                guard !Task.isCancelled, !isQuitting, computerUseConnectionID == id else { return }
                computerUseStatus = error.localizedDescription
            }
        }
    }
    func showComputerUsePermissions() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @Published var attachWindowContext = AppCoordinator.preferences.object(forKey: "attachWindowContext") as? Bool ?? true {
        didSet { AppCoordinator.preferences.set(attachWindowContext, forKey: "attachWindowContext") }
    }
    @Published private(set) var sceneContextMessage = "Focused-field context attaches to voice requests; screenshots are saved as paths."
    private let sceneTracker = SceneTargetTracker()
    private let sceneStore = SceneArtifactStore()
    private let recordingContext = RecordingContextBinding()
    private let panelComposer = ComposerModel()
    private let notchCommands = SlashCommandMenu()
    private var panelDrafts: [UUID: SidePanelDraft] = [:]
    private var skillsTask: Task<Void, Never>?
    private var skillsToken = UUID()
    private var narrationPolicy = ConversationSpeechPolicy()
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
    private lazy var onboarding = NotchOnboarding(Self.preferences)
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
    }) { [weak self] action in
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
            self?.expandConversation(); self?.panelPresentation.historyPresented = true
        case .copyResponse(let messageID):
            guard let item = self?.notchResponse(messageID) else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string)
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
        didSet { AppCoordinator.preferences.set(appearanceChoice.rawValue, forKey: "Companion.appearance"); sidePanel.setAppearance(appearanceChoice.native) }
    }
    var canChangeVoiceSettings: Bool { canChangePanelConversation && !speech.isBusy }
    var canStopCurrentInteraction: Bool { isInteractionActive || voiceSubmissionTask != nil }
    func selectTranscriptionProvider(_ value: VoiceProviderChoice) { if canChangeVoiceSettings { selectedProvider = value } }
    func selectSpeechProvider(_ value: SpeechProviderChoice) { if canChangeVoiceSettings { selectedSpeechProvider = value } }
    func selectPhononVoice(_ value: PhononVoice) { if canChangeVoiceSettings { selectedPhononVoice = value } }
    func selectedElevenLabsVoiceChanged() {
        if selectedSpeechProvider == .elevenLabs { stopSpeech() }
    }
    private var playingMessageID: String? {
        switch narrationPolicy.target {
        case .manual(let id): return id
        case .automatic(let id):
            guard let turn = panelTimeline.items.first(where: { $0.id == id.uuidString })?.turnID else { return nil }
            return panelTimeline.items.last { $0.turnID == turn && $0.kind == .assistant }?.id
        case nil: return nil
        }
    }
    private var panelTimeline = CodexTimelineSnapshot() {
        didSet {
            panelPresentation.updateDelivery(panelTimeline)
            notchMessages = IslandConversationProjection.conversation(panelTimeline.items, statuses: panelPresentation.deliveryStatuses)
        }
    }
    // Reuse the immutable timeline projection when only the input meter changes.
    private var notchMessages: [IslandMessage] = []
    private lazy var panelActions = SidePanelActions(
        onSend: { [weak self] in self?.submitPanelDraft() },
        onToggleComposerVoice: { [weak self] in self?.toggleComposerVoiceInput() },
        onAddContext: { [weak self] in self?.addPanelContext() },
        onAddScreenshot: { [weak self] in self?.addPanelScreenshot() },
        onContextAccessibility: { [weak self] in self?.showComputerUsePermissions() },
        onNewConversation: { [weak self] in self?.newConversation() },
        onStop: { [weak self] in self?.stopAnswer() },
        onResumeQueue: { [weak self] in self?.resumeCodexQueue() },
        onClearQueue: { [weak self] in self?.clearCodexQueue() },
        onAllowScreenRecording: { [weak self] in self?.requestScreenRecording() },
        onSelectChat: { [weak self] in self?.selectPanelChat($0) },
        onSpeak: { [weak self] in self?.speakMessage($0) },
        onLoadSkills: { [weak self] in self?.loadPanelSkills() },
        onOpenSettings: { [weak self] in self?.showSettings() },
        onSelectModel: { [weak self] in self?.selectComposerModel($0) ?? false },
        onSelectThinking: { [weak self] in self?.selectThinking($0) ?? false },
        onRefreshModels: { [weak self] in self?.refreshLocalCodexModels() },
        onPermissionDecision: { [weak self] in self?.permissionStore.resolve($0, decision: $1) },
        onRevokePermission: { [weak self] in self?.revokePermission($0) },
        onAddPermission: { [weak self] in self?.addPermission() },
        onManagePermissions: { [weak self] in self?.showPermissionSettings() },
        onClose: { [weak self] in self?.hideConversation() },
        onOpenPanel: { [weak self] in self?.expandConversation() },
        onPrepareCommands: { [weak self] in
            guard let self else { return }
            agent.prepare(); agent.loadHistory(); loadPanelSkills()
        }
    )
    private lazy var sidePanel = SidePanelController(composer: panelComposer, actions: panelActions, presentation: panelPresentation, defaults: AppCoordinator.preferences,
        settingsContent: { [unowned self] in AnyView(SettingsView(coordinator: self, initialSection: preferredSettingsSection)) })
    private var conversationTraceID = UUID()
    private var activeTrace: InteractionTraceSession?
    private var shortcutMonitorTrace: InteractionTraceSession?
    private var diagnosticHeartbeat: Task<Void, Never>?
    private var lastUIDiagnostic: DiagnosticDetails?
    @Published private(set) var diagnosticCapture: DiagnosticCaptureSummary?
    @Published private(set) var diagnosticMessage: String?
    @Published private(set) var voiceDisplay = VoiceDisplay()
    @Published private(set) var agentDisplay = CodexAgentDisplay()
    @Published private(set) var speechWarning: String?
    @Published private(set) var shortcutStatus: ModifierHotkeyStatus = .unavailable
    @Published private(set) var responseShortcutRegistered = false
    @Published private(set) var shortcutDiagnostics = ModifierHotkeyDiagnostics()
    private enum RecordingGesture { case shortcutPress, hold, toggle, manual, composer }
    @Published private var recordingGesture: RecordingGesture?
    /// Active capture, including latched/manual recording; not physical key state.
    var isRecordingHeld: Bool { recordingGesture != nil }
    @Published private(set) var selectedProvider: VoiceProviderChoice = VoiceProviderChoice(
        rawValue: AppCoordinator.preferences.string(forKey: "transcriptionProvider") ?? ""
    ) ?? .gemini {
        didSet {
            guard oldValue != selectedProvider else { return }
            reset()
            voiceController = nil
            let previous = oldValue
            Task { await localASRWarmRuntime.shutdownIfEngine(previous) }
            AppCoordinator.preferences.set(selectedProvider.rawValue, forKey: "transcriptionProvider")
        }
    }
    private lazy var responseHotkey = ResponseHotkeyMonitor { [weak self] in
        self?.onResponseShortcut()
    }
    private lazy var workspaceEvents = WorkspaceLifecycleMonitor(
        onReset: { [weak self] in self?.reset() },
        onWake: { [weak self] in self?.shortcut.start() }
    )
    private var manualRecording: Bool { recordingGesture == .manual || recordingGesture == .composer }
    private lazy var shortcut: ModifierHotkeyMonitor = ModifierHotkeyMonitor(
        onDown: { [weak self] in
            guard let self, self.recordingGesture == .shortcutPress else { return }
            self.recordingGesture = .hold
        },
        onUp: { [weak self] in
            guard let self, self.recordingGesture == .hold || self.recordingGesture == .shortcutPress else { return }
            self.keyUp()
        },
        onPress: { [weak self] in
            guard let self, !self.isQuitting, !self.manualRecording else { return }
            if self.onboarding.shown && self.onboarding.step != .keys { return }
            self.stopSpeech()
            // Sending a latched recording must leave that invocation eligible
            // for narration. Only a separate interruption mutes pending speech.
            if self.recordingGesture != .toggle { self.narrationPolicy.silence() }
            if self.recordingGesture == .toggle {
                self.keyUp()
                self.shortcut.resetHeldState() // This stop press cannot become another hold/tap.
            } else if self.recordingGesture == nil,
                      self.voiceDisplay.phase != .finalizing, self.voiceSubmissionTask == nil {
                self.beginRecording(.shortcutPress)
            }
        },
        onTap: { [weak self] in
            guard let self, self.recordingGesture == .shortcutPress else { return }
            self.recordingGesture = .toggle
        },
        onInvalidated: { [weak self] in
            guard let self, self.recordingGesture == .shortcutPress || self.recordingGesture == .hold else { return }
            self.cancelVoiceInput()
        },
        onStop: { [weak self] in
            guard let self, !self.isQuitting else { return }
            self.stopAnswer()
        },
        onCancelled: { [weak self] in self?.cancelVoiceInput() },
        onStatus: { [weak self] status in
            guard let self else { return }
            shortcutStatus = status
            shortcutMonitorTrace?.event(status == .ready
                ? .shortcutPollingStarted : .shortcutPollingUnavailable)
        },
        onDiagnostics: { [weak self] diagnostics in self?.shortcutDiagnostics = diagnostics }
    )
    private let localASRWarmRuntime = LocalASRWarmRuntime()
    @Published private(set) var localLiveTranscription = AppCoordinator.preferences.bool(forKey: "localLiveTranscription")
    func setLocalLiveTranscription(_ enabled: Bool) {
        guard canChangeVoiceSettings, localLiveTranscription != enabled else { return }
        localLiveTranscription = enabled
        Self.preferences.set(enabled, forKey: "localLiveTranscription")
        voiceController = nil
        if !enabled { Task { await localASRWarmRuntime.shutdownIfIdle() } }
    }
    @Published private(set) var qwenVocabulary: String = AppCoordinator.preferences.string(forKey: "qwenVocabulary") ?? ""
    func setQwenVocabulary(_ text: String) {
        guard canChangeVoiceSettings else { return }
        let bounded = String(text.prefix(2_000))
        guard qwenVocabulary != bounded else { return }
        qwenVocabulary = bounded
        Self.preferences.set(bounded, forKey: "qwenVocabulary")
        // The provider snapshots hints at construction. Rebuild it before the
        // next recording; an earlier session must never retain stale hints.
        if selectedProvider.supportsVocabulary { voiceController = nil }
    }
    @Published private(set) var selectedPhononVoice: PhononVoice = PhononVoice.preferred(
        rawValue: AppCoordinator.preferences.string(forKey: "phononVoice")
    ) {
        didSet {
            guard oldValue != selectedPhononVoice else { return }
            if selectedSpeechProvider == .phonon { stopSpeech() }
            AppCoordinator.preferences.set(selectedPhononVoice.rawValue, forKey: "phononVoice")
        }
    }
    @Published private(set) var selectedSpeechProvider: SpeechProviderChoice = SpeechProviderChoice(
        rawValue: AppCoordinator.preferences.string(forKey: "speechProvider") ?? ""
    ) ?? .phonon {
        didSet {
            guard oldValue != selectedSpeechProvider else { return }
            stopSpeech()
            AppCoordinator.preferences.set(selectedSpeechProvider.rawValue, forKey: "speechProvider")
        }
    }
    // Native UI fixtures must never enter Keychain authorization during launch.
    // Live provider tests construct their explicitly authorized account separately.
    private struct TestHostSpeechSecrets: ElevenLabsSecretStorage {
        func readKey() throws -> String? { nil }
        func saveKey(_ key: String) throws { throw ElevenLabsAccountError.keychain }
        func deleteKey() throws { throw ElevenLabsAccountError.keychain }
    }
    let elevenLabsAccount: ElevenLabsAccount = AppCoordinator.isTestHost
        ? ElevenLabsAccount(storage: TestHostSpeechSecrets(), preferences: AppCoordinator.preferences, developmentKey: { nil })
        : ElevenLabsAccount()
    private lazy var speech = SpeechCoordinator(
        makeProvider: { [unowned self] in
            switch selectedSpeechProvider {
            case .phonon: PhononSpeechProvider(voice: selectedPhononVoice)
            case .elevenLabs: ElevenLabsSpeechProvider(configuration: elevenLabsAccount.configuration())
            }
        },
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
            speechWarning = warning; sidePanel.updatePlaying(messageID: playingMessageID, warning: warning); refreshOverlay()
        },
        onFinished: { [weak self] in
            guard let self else { return }
            narrationPolicy.end(); sidePanel.updatePlaying(messageID: nil, warning: speechWarning)
            refreshOverlay()
        }
    )
    private var initialAgentSettings: CodexRuntimeSettings {
            var settings = CodexRuntimeSettings.standard
            settings.openAIModel = selectedOpenAIModel; settings.select(selectedCodexModel)
            if let selection = settings.apiSelection {
                settings.apiSnapshot = try? apiConnections.snapshot(selection: selection)
                settings.apiThinking = savedAPIThinking(selection)
                if let level = settings.apiReasoningEffort { settings.effort = level }
            }
            if settings.isOpenAI { settings.effort = selectedReasoningEffort }
            return settings
    }
    private lazy var agent: CodexAgentCoordinator = CodexAgentCoordinator(
        defaults: AppCoordinator.preferences,
        settings: initialAgentSettings,
        diagnostics: .shared,
        computerUseConfiguration: ComputerUseInstallation.configuration,
        permissionStore: permissionStore,
        publish: { [weak self] next in self?.receiveAgentDisplay(next) }
    )

    lazy var codexAccount = CodexAccountStore(
        readIdentity: {
            try await CodexAccountReader.identity()
        },
        read: {
            try await CodexAccountReader.snapshot()
        },
        login: { [weak self] in
            guard let self else { throw CodexAgentError.interrupted }
            return try await self.agent.signIn()
        },
        logout: { [weak self] in
            guard let self else { throw CodexAgentError.interrupted }
            try await self.agent.signOut()
        }
    )

    private func receiveAgentDisplay(_ next: CodexAgentDisplay) {
        agentDisplay = next
        if onboarding.shown, onboarding.step == .keys, let identity = next.submissionIdentity,
           (onboarding.questionID.map { identity.origin == .voice($0) } == true || identity.id == onboarding.typedSubmissionID) {
            if next.phase == .completed && !next.answer.isEmpty { onboarding.busy = false; onboarding.proof = String(next.answer.prefix(1000)) }
            else if next.phase == .failed || next.phase == .interrupted { onboarding.busy = false; onboarding.note = next.error ?? "Try asking again." }
            else if next.phase.isRunning { onboarding.note = "Waiting for the answer…" }
        }
        if apiConfigurationPending, !next.phase.isRunning, next.phase != .stopping {
            Task { @MainActor [weak self] in await Task.yield(); self?.apiConfigurationChanged() }
        }
        if next.error?.contains("Computer use") == true || next.error?.contains("Computer-use") == true { computerUseStatus = next.error ?? "Unavailable" }
        sidePanel.update(timeline: panelTimeline, agent: next)
        refreshOverlay()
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
        let transcriptReady: @MainActor (String, UUID) -> Void = { [weak self] text, id in
            self?.receiveVoiceTranscript(text, recordingID: id)
        }
        let controller: any VoiceInteractionHandling
        switch selectedProvider {
        case .parakeet, .qwen06, .qwen17:
            controller = StreamingVoiceController(
                recorder: makeMicrophoneCapture(),
                provider: LocalASRProvider(model: selectedProvider, vocabulary: qwenVocabulary,
                                          live: localLiveTranscription, warmRuntime: localASRWarmRuntime),
                publish: publish, onFinalTranscript: transcriptReady
            )
        case .gemini:
            controller = StreamingVoiceController(
                recorder: makeMicrophoneCapture(), provider: GeminiLiveProvider(),
                publish: publish, onFinalTranscript: transcriptReady
            )
        case .groq:
            controller = VoiceSessionController(
                recorder: makeMicrophoneCapture(), provider: GroqWhisperProvider(),
                publish: publish, onFinalTranscript: transcriptReady
            )
        }
        voiceController = controller
        return controller
    }

    /// An explicit voice boundary also lets fixture tests exercise the real
    /// Stop path without constructing microphone hardware or registering keys.
    init(voiceHandler: any VoiceInteractionHandling, display: VoiceDisplay,
         agent: CodexAgentCoordinator? = nil, speech: SpeechCoordinator? = nil, apiConnections: APIConnectionStore? = nil) {
        self.apiConnections = apiConnections ?? Self.makeAPIConnections()
        super.init()
        self.apiConnections.onChange = { [weak self] in self?.apiConfigurationChanged() }
        voiceController = voiceHandler
        voiceDisplay = display
        if let agent { self.agent = agent; agentDisplay = agent.display }
        if let speech {
            self.speech = speech
            self.agent.observeExecution { [weak self] event in self?.routeNarration(event) }
        }
    }

    #if DEBUG
    /// Exercise the production shortcut callbacks without registering global keys.
    func testShortcutSample(flags: UInt64, at time: TimeInterval) { shortcut.testSample(flags: flags, at: time) }
    func testVoiceTranscript(_ text: String, recordingID: UUID) { receiveVoiceTranscript(text, recordingID: recordingID) }
    func testVoiceDisplay(_ display: VoiceDisplay) { receiveVoiceDisplay(display) }
    func testModelCatalog(_ models: [CodexModel]) { openAICodexModels = models.filter { !$0.hidden } }
    func testLocalCatalog(_ models: [OllamaLocalModel]) { localCodexModels = models }
    func testAgentDisplay(_ display: CodexAgentDisplay) { receiveAgentDisplay(display) }
    var testPanelComposer: ComposerModel { panelComposer }
    var testPanelPresentation: SidePanelPresentation { panelPresentation }
    #endif

    override init() {
        apiConnections = Self.makeAPIConnections()
        super.init()
        apiConnections.onChange = { [weak self] in self?.apiConfigurationChanged() }
        // The XCTest app host must not register live shortcuts, construct voice
        // providers, or migrate the running application's conversation defaults.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil, NSClassFromString("XCTest.XCTestCase") == nil else { return }
        sidePanel.setAppearance(appearanceChoice.native)
        island.start()
        if !onboarding.checkpoint.finished { showOnboarding() }
        _ = voice
        _ = agent
        configurePermissions()
        agent.observeExecution { [weak self] event in self?.routeNarration(event) }
        agent.observeTimeline { [weak self] snapshot in
            guard let self else { return }
            panelTimeline = snapshot
            var shown = snapshot
            shown.canNavigate = canChangePanelConversation
            sidePanel.update(timeline: shown, agent: agentDisplay)
            sidePanel.updatePlaying(messageID: playingMessageID, warning: speechWarning)
            refreshOverlay()
        }
        shortcut.start()
        _ = responseHotkey
        responseShortcutRegistered = responseHotkey.isRegistered
        refreshOverlay()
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
        diagnostics.registerSecrets([DevelopmentCredentials.geminiKey(), DevelopmentCredentials.groqKey(),
                                     DevelopmentCredentials.elevenLabsKey()].compactMap { $0 })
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

    private func receiveVoiceDisplay(_ display: VoiceDisplay) {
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
            recordingGesture = nil
            shortcut.resetHeldState()
        }
    }

    func keyDown() { beginRecording(.hold) }

    private func beginRecording(_ gesture: RecordingGesture) {
        guard !isQuitting, recordingGesture == nil, !(onboarding.shown && onboarding.step != .keys) else { return }
        recordingGesture = gesture
        // Stop local audio at the very start of the shortcut callback: overlay
        // layout and other work must never delay audible interruption.
        stopSpeech()
        // Freeze the external window before presenting Oko or starting
        // asynchronous audio/transcription. Capture never delays mic startup.
        voiceSubmissionTask?.cancel(); voiceSubmissionTask = nil
        panelComposer.cancelVoiceAppend()
        recordingContext.cancel()
        let invocationID = UUID()
        if onboarding.shown && onboarding.step == .keys && gesture == .shortcutPress {
            onboarding.questionID = invocationID
            onboarding.proof = nil; onboarding.note = "Listening… Release both keys to ask."
        }
        let destination: RecordingContextBinding.Destination = gesture == .composer ? .composerDraft(panelComposer.draftID) : .submit
        let instructions = ResponseStyleContext.recording(shortcut: !manualRecording,
            panelVisible: sidePanel.isVisible, speechProvider: selectedSpeechProvider)
        let source = attachWindowContext ? sceneTracker.contextSource() : nil
        sceneContextMessage = attachWindowContext ? "Capturing invocation context…" : "Voice context is off"
        agent.dismiss()
        narrationPolicy.voiceInvoked(invocationID)
        panelPresentation.setFocus(.voice(invocationID)); panelPresentation.updateVoiceScene(nil); panelPresentation.updateVoiceContext(nil)
        islandInteractionID = invocationID.uuidString
        if gesture == .composer || (sidePanel.isVisible && !panelPresentation.settingsPresented) { _ = panelComposer.beginVoiceAppend(invocationID) }
        // One trace spans the shortcut, microphone, transcription and Codex.
        speechWarning = nil
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: selectedProvider.rawValue,
            trigger: manualRecording ? .menu : .shortcut
        )
        activeTrace = trace
        trace.bindScene(invocationID)
        trace.event(manualRecording ? .manualStart : .shortcutPressed)
        voice.setTrace(trace)
        voice.press()
        agent.prepare()
        let context = attachWindowContext ? InvocationContextLease(source: source, store: panelComposer.contextStore) { [weak self] attachment, error in
            guard let self, !isQuitting, narrationPolicy.latestVoice == invocationID,
                  panelPresentation.contentFocus == .voice(invocationID) else { return }
            panelPresentation.updateVoiceContext(attachment)
            sceneContextMessage = error ?? attachment?.context?.summary ?? "Context unavailable"
        } : nil
        if let id = voice.recordingID, voiceDisplay.phase != .failed, voiceDisplay.phase != .idle {
            recordingContext.bind(id, invocationID: invocationID, context: context, trace: trace, instructions: instructions, destination: destination)
        } else { context?.discard() }
    }

    func keyUp() {
        guard recordingGesture != nil else { return }
        activeTrace?.event(manualRecording ? .manualStop : .shortcutReleased)
        recordingGesture = nil
        voice.release()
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
        shortcut.resetHeldState()
        voice.cancel()
        stopSpeech()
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
        guard !isQuitting, !panelPresentation.settingsPresented, panelComposer.canEdit,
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
    func copyInteractionTrace() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(InteractionTraceStore.shared.latestTimeline(), forType: .string)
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
    private func routeNarration(_ event: CodexExecutionEvent) {
        switch event {
        case .started(let identity, let context):
            guard narrationPolicy.canStart(identity, microphoneBlocked: microphoneBlocksSpeech) else { return }
            stopSpeech(); narrationPolicy.start(identity)
            speech.begin(context: context, preload: true, automaticSubmissionID: identity.id)
        case .steeringAccepted(let input):
            // An RPC acknowledgement does not mean the model consumed the input.
            // Only its exact user-item echo can enable the updated narration.
            if case .composer = input.origin { stopSpeech() }
            else if narrationPolicy.canStart(input, microphoneBlocked: microphoneBlocksSpeech) { stopSpeech() }
        case .steered(let input, let turn, let context):
            let delivery = CodexSubmissionIdentity(id: turn.id, origin: input.origin)
            if case .composer = input.origin { stopSpeech(); return }
            guard narrationPolicy.canStart(delivery, microphoneBlocked: microphoneBlocksSpeech) else { return }
            stopSpeech(); narrationPolicy.start(delivery)
            speech.begin(context: context, preload: true, automaticSubmissionID: turn.id)
        case .delta(let identity, let text):
            if narrationPolicy.accepts(identity), !microphoneBlocksSpeech { speech.receive(delta: text) }
        case .message(let identity, let message):
            if narrationPolicy.accepts(identity), !microphoneBlocksSpeech { speech.receive(message: message) }
        case .completed(let identity, let text):
            if narrationPolicy.accepts(identity), !microphoneBlocksSpeech {
                speech.completeTurn(fallbackFinalText: text)
                sidePanel.updatePlaying(messageID: playingMessageID, warning: speechWarning)
            }
        case .failed(let identity): if narrationPolicy.accepts(identity) { stopSpeech() }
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
        voiceSubmissionTask = Task { [weak self] in
            guard let self else { request.context?.discard(); return }
            let attachment = await request.context?.take()
            self.apiConfigurationChanged()
            let id = request.invocationID
            guard !Task.isCancelled, !isQuitting, narrationPolicy.latestVoice == id,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                attachment?.discard(); panelComposer.cancelVoiceAppend(id)
                if narrationPolicy.latestVoice == id { voiceSubmissionTask = nil }
                return
            }
            var transferred = false
            defer {
                if !transferred, let attachment {
                    if Task.isCancelled || narrationPolicy.latestVoice != id ||
                       !panelComposer.recoverVoiceContext(attachment, invocationID: id) { attachment.discard() }
                }
                if narrationPolicy.latestVoice == id {
                    voiceSubmissionTask = nil; panelPresentation.updateVoiceContext(nil); refreshOverlay()
                }
            }
            if case .composerDraft(let draftID) = request.destination {
                guard panelComposer.draftID == draftID else { return }
                transferred = panelComposer.commitVoiceAppendToDraft(id, text: text, context: attachment)
                if transferred {
                    panelPresentation.setFocus(.none)
                    if !panelPresentation.settingsPresented { panelPresentation.focusRequest = UUID() }
                }
                return
            }
            if panelComposer.voiceAppend?.invocationID == id {
                let draftPreview = panelComposer.context, additional = panelComposer.additionalContext
                _ = await panelComposer.finishVoiceAppend(id, text: text) { submission in
                    guard !self.isQuitting, self.narrationPolicy.latestVoice == id else {
                        submission.scene?.discard(); submission.additionalScenes.forEach { $0.discard() }; submission.attachments.forEach { $0.discard() }; return
                    }
                    if let submitted = self.agent.submit(submission.text, trace: request.trace, scene: submission.scene,
                        attachments: submission.attachments + [attachment].compactMap { $0 }, preview: draftPreview, skills: submission.skills,
                        additionalScenes: submission.additionalScenes, additionalPreviews: additional, origin: .voice(id), controlPolicy: self.nextControlPolicy,
                        instructions: request.instructions) {
                        transferred = true; self.panelPresentation.setFocus(.submission(submitted))
                    }
                }
            } else if let submitted = agent.submit(text, trace: request.trace,
                attachments: [attachment].compactMap { $0 }, origin: .voice(id), controlPolicy: nextControlPolicy, instructions: request.instructions) {
                transferred = true; panelPresentation.setFocus(.submission(submitted))
            }
        }
    }

    private func stopSpeech() {
        speech.cancel(); narrationPolicy.end()
        sidePanel.updatePlaying(messageID: nil, warning: speechWarning)
        refreshOverlay()
    }
    private func speakMessage(_ item: CodexTimelineItem) {
        guard !microphoneBlocksSpeech, item.kind == .assistant, item.status == "completed", !item.text.isEmpty,
              panelTimeline.items.contains(where: { $0.id == item.id && $0.text == item.text }) else { return }
        if playingMessageID == item.id { stopSpeech(); return }
        speech.begin(context: agent.currentDiagnosticContext)
        narrationPolicy.selectManual(item.id)
        sidePanel.updatePlaying(messageID: item.id)
        speech.complete(finalText: item.text)
        refreshOverlay()
    }
    private func notchResponse(_ messageID: String) -> CodexTimelineItem? {
        guard let shown = panelPresentation.activity.lastAnswer, shown.id == messageID else { return nil }
        return panelTimeline.items.first { $0.kind == .assistant && $0.id == messageID && $0.text == shown.text }
    }
    private func loadPanelSkills() {
        skillsTask?.cancel(); skillsToken = UUID()
        let token = skillsToken, selected = agent.conversationID
        sidePanel.updateSkills([], error: nil)
        skillsTask = Task { [weak self] in
            guard let self else { return }
            do {
                let skills = try await agent.listSkills()
                guard !Task.isCancelled, token == skillsToken, selected == agent.conversationID else { return }
                sidePanel.updateSkills(skills, error: nil)
            } catch {
                guard !Task.isCancelled, token == skillsToken, selected == agent.conversationID else { return }
                sidePanel.updateSkills([], error: (error as? CodexAgentError)?.userMessage ?? "Skills could not be loaded.")
            }
        }
    }
    private var canChangePanelConversation: Bool {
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
        guard canChangePanelConversation else { return }
        let old = agent.conversationID
        guard agent.selectChat(id) else { return }
        conversationTraceID = UUID(); changePanelDraft(from: old)
    }
    private func cancelVoiceInput() {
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
        let voiceToCancel = (isRecordingHeld || voiceSubmissionTask != nil || [.preparing, .listening, .finalizing].contains(voiceDisplay.phase)) ? islandInteractionID : nil
        let agentWasActive = agentDisplay.phase.isRunning || agentDisplay.phase == .stopping
        cancelVoiceInput()
        stopSpeech()
        agent.interrupt()
        refreshOverlay()
        if let voiceToCancel, !agentWasActive { islandModel.announceVoiceCancellation(voiceToCancel) }
    }

    func resumeCodexQueue() { agent.resumeQueue(); refreshOverlay() }
    func clearCodexQueue() { agent.clearQueue(); refreshOverlay() }
    func quit() {
        diagnosticHeartbeat?.cancel()
        isQuitting = true
        computerUseConnectionTask?.cancel(); modelCatalogTask?.cancel(); voiceSubmissionTask?.cancel(); panelComposer.reset(); panelDrafts.removeAll(); skillsTask?.cancel()
        closeOnboarding(); hideConversation(); island.stop()
        DiagnosticStore.shared.stopCapture(reason: "quit")
        reset()
        Task { await audioDucking.shutdown(); await agent.shutdown(); await DiagnosticStore.shared.flush(); NSApplication.shared.terminate(nil) }
    }

    func toggleExpandedResponse() {
        toggleSidePanel()
    }

    private func onResponseShortcut() {
        toggleSidePanel()
    }

    func showConversation() { expandConversation() }
    func toggleSidePanel() {
        if sidePanel.isVisible { hideConversation() } else { expandConversation() }
    }
    private func expandConversation() {
        let target = sceneTracker.select()
        sidePanel.show(targetBounds: (try? target.get())?.bounds, focusComposer: true)
        agent.prepare(); agent.loadHistory(); loadPanelSkills()
    }
    private func hideConversation() { sidePanel.hide() }
    func showSettings() {
        preferredSettingsSection = .general
        expandConversation()
        panelPresentation.settingsPresented = true
        refreshLocalCodexModels()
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
        sidePanel.show(focusComposer: false)
    }

    func showPermissionSettings() {
        preferredSettingsSection = .access
        showPermissionDetails()
        panelPresentation.settingsPresented = true
    }

    func revokePermission(_ id: UUID) { permissionStore.revoke(grantID: id) }

    func addPermission() {
        let conversation = agent.conversationID
        let chooser = NSOpenPanel()
        chooser.title = "Grant command access"
        chooser.prompt = "Grant access"
        chooser.canChooseFiles = true; chooser.canChooseDirectories = true
        chooser.allowsMultipleSelection = false
        let access = NSPopUpButton(frame: .init(x: 0, y: 0, width: 160, height: 26))
        access.addItems(withTitles: ["Read", "Read and edit"])
        let scope = NSPopUpButton(frame: .init(x: 172, y: 0, width: 150, height: 26))
        scope.addItems(withTitles: ["This chat", "Always"])
        let controls = NSView(frame: .init(x: 0, y: 0, width: 322, height: 32))
        controls.addSubview(access); controls.addSubview(scope); chooser.accessoryView = controls
        chooser.begin { [weak self] result in
            guard result == .OK, let url = chooser.url else { return }
            MainActor.assumeIsolated {
                guard let self, !self.isQuitting else { return }
                do {
                    try self.permissionStore.addFile(url, access: access.indexOfSelectedItem == 0 ? .read : .write,
                        conversationID: conversation, decision: scope.indexOfSelectedItem == 0 ? .thisChat : .always)
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "Access could not be granted"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }
    }

    private func makePanelScene(target: Result<SceneTarget, SceneCaptureFailure>? = nil,
                                explicit: Bool = false) -> SceneCaptureLease {
        let selected = (explicit || attachWindowContext) ? (target ?? sceneTracker.select()) : .failure(.disabled)
        return SceneCaptureLease(target: selected, capturer: NativeWindowCapture(), store: sceneStore,
                                 diagnostics: .shared)
    }

    private func addPanelContext() {
        guard panelComposer.canEdit else { return }
        panelComposer.beginContextCapture(sceneTracker.contextSource())
    }
    private func addPanelScreenshot() {
        guard panelComposer.canEdit else { return }
        panelComposer.setScene(makePanelScene(explicit: true))
    }

    private func submitPanelDraft() {
        guard panelComposer.canEdit else { return }
        apiConfigurationChanged()
        guard agent.canAcceptSubmission() else { return }
        let preview = panelComposer.context
        let additionalPreviews = panelComposer.additionalContext
        guard let submission = panelComposer.takeSubmission() else { return }
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: "codex", trigger: .typedQuestion)
        if let scene = submission.scene { trace.bindScene(scene.id) }
        activeTrace = trace
        refreshOverlay()
        if let id = agent.submit(submission.text, trace: trace, scene: submission.scene,
                     attachments: submission.attachments, preview: preview, skills: submission.skills,
                     additionalScenes: submission.additionalScenes, additionalPreviews: additionalPreviews, origin: .composer, controlPolicy: nextControlPolicy) {
                panelPresentation.setFocus(.submission(id))
        }
    }

    func newConversation() {
        guard canChangePanelConversation else { return }
        let old = agent.conversationID
        islandInteractionID = UUID().uuidString
        stopSpeech(); agent.newConversation()
        activeTrace?.event(.conversationRestarted)
        conversationTraceID = UUID(); activeTrace = nil
        changePanelDraft(from: old)
    }

    private var isInteractionActive: Bool {
        if isRecordingHeld || speech.isBusy { return true }
        switch voiceDisplay.phase {
        case .preparing, .listening, .finalizing: return true
        case .idle, .ready, .failed: break
        }
        switch agentDisplay.phase {
        case .connecting, .working, .awaitingInput, .stopping: return true
        case .idle, .completed, .interrupted, .failed: return false
        }
    }

    private func refreshOverlay() {
        guard !isQuitting else { return }
        publishModelChoices()
        let pendingPermissions = permissionStore.pending.filter { $0.context.conversationID == agent.conversationID }
        panelPresentation.setPermissions(pending: pendingPermissions, grants: currentPermissionGrants, error: permissionStore.error)
        if panelPresentation.timeline.canNavigate != canChangePanelConversation {
            var shown = panelTimeline; shown.canNavigate = canChangePanelConversation
            sidePanel.update(timeline: shown, agent: agentDisplay)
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
            speechFailure: audioFailure, panelVisible: sidePanel.isVisible,
            request: manualResponse?.request ?? (content.request.isEmpty ? agentDisplay.question : content.request),
            work: content.work, canNavigate: canChangePanelConversation, greeting: greeting,
            inputStatus: agent.steeringPendingCount > 0 ? "Updating direction…" : nil,
            automaticSpeech: speech.automaticSubmissionID != nil && speech.automaticSubmissionID == agentDisplay.submissionIdentity?.id,
            requestPrompt: permissionStore.interactions.latest.map { .init(id: $0.id.uuidString,
                title: $0.permission == nil ? "Input needed" : "Access requested",
                detail: $0.permission?.title ?? $0.questions.first?.title ?? "",
                count: permissionStore.interactions.pending.count, blocking: $0.blocking) },
            requestID: manualResponse?.requestID ?? content.requestID, response: readableResponse,
            conversationID: agent.conversationID.uuidString, messages: notchMessages,
            requestReceipt: permissionStore.interactions.currentReceipt.map {
                .init(id: $0.id.uuidString, kind: .notice, text: $0.title)
            })
        let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: agentDisplay.phase)),
            running: isInteractionActive, visible: island.visibleFrame != nil, expanded: sidePanel.isVisible,
            notchState: .init(expanded: island.state.presentation == .details, hovered: island.state.hovered,
                              exitScheduled: island.state.exitToken != nil))
        if details != lastUIDiagnostic {
            lastUIDiagnostic = details
            DiagnosticStore.shared.emit("uiState", subsystem: .ui, context: activeTrace?.diagnosticContext, details: details)
        }
    }
}

extension AppCoordinator {
    func showOnboarding() {
        guard !onboarding.shown, !isQuitting, !isInteractionActive else { return }
        onboarding.show()
        if panelPresentation.settingsPresented { hideConversation() }
        island.presentOnboarding(AnyView(NotchSetupCard(setup: onboarding, account: codexAccount,
            primary: { [weak self] in self?.setupPrimary() },
            skip: { [weak self] in self?.advanceSetup(skip: true) },
            close: { [weak self] in self?.closeOnboarding() },
            observe: { [weak self] in self?.observeSetup() },
            typeQuestion: { [weak self] in self?.askSetupQuestion($0) },
            focusEditor: { [weak self] in self?.island.focusOnboardingEditor() },
            switchAccount: { [weak self] in
                self?.onboarding.note = nil
                self?.codexAccount.signIn(switching: true)
            })))
        if onboarding.step == .think { codexAccount.refresh() }
    }

    private func askSetupQuestion(_ text: String) {
        guard onboarding.shown, onboarding.step == .keys, !onboarding.busy,
              !onboarding.checkpoint.open.contains(.hear), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let id = agent.submit(text, controlPolicy: nextControlPolicy) {
            onboarding.typedSubmissionID = id; onboarding.busy = true; onboarding.note = "Waiting for the answer…"
        } else { onboarding.note = "The agent is busy. Try again when the current turn finishes." }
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

    private func closeOnboarding() {
        guard onboarding.shown else { return }
        cancelSetupStep(); onboarding.hide(); island.presentOnboarding(nil)
    }

    private func advanceSetup(skip: Bool = false) {
        cancelSetupStep()
        onboarding.move(skip: skip)
        if onboarding.checkpoint.finished { closeOnboarding() }
        else if onboarding.step == .think { codexAccount.refresh() }
        else if onboarding.step == .see { observeSetup() }
    }

    private func observeSetup() {
        guard onboarding.shown, !onboarding.busy, onboarding.proof == nil else { return }
        if onboarding.step == .touch { onboarding.accessibilityGranted = AXIsProcessTrusted() }
        if onboarding.step == .see, case .success(let window) = sceneTracker.select() {
            flashSetupWindow(window.bounds)
            onboarding.proof = "I see " + window.application + ": " + window.title
        } else if onboarding.step == .think, codexAccount.snapshot?.authType == "chatgpt",
                  !codexAccount.isRefreshing, !codexAccount.isChangingAccount, onboarding.note == nil {
            verifySetupAccount()
        }
    }

    private func verifySetupAccount() {
        let session = onboarding, token = session.token
        session.busy = true; session.note = "Checking Codex access…"
        setupTask = Task {
            do {
                let account = try await CodexAccountReader.setupIdentity()
                guard session.valid(token), !Task.isCancelled else { return }
                session.proof = account.email.map { "Signed in as " + $0 + "." } ?? "ChatGPT is connected."
            } catch {
                guard session.valid(token), !Task.isCancelled else { return }
                session.note = (error as? CodexAgentError)?.userMessage ?? error.localizedDescription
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
            if codexAccount.snapshot?.authType == "chatgpt" || codexAccount.isAwaitingLogin { verifySetupAccount() }
            else { codexAccount.signIn() }
        case .speak:
            guard canChangeVoiceSettings else { session.note = "Finish the current interaction before setting up local voice."; return }
            selectTranscriptionProvider(.parakeet)
            if !LocalASRPaths.installed(.parakeet) { setLocalLiveTranscription(true) }
            selectSpeechProvider(.phonon)
            session.prepareVoice(); advanceSetup()
        case .hear:
            if session.listening {
                session.listening = false; session.busy = true; session.note = "Transcribing…"
                voice.release(); return
            }
            guard selectedProvider.isLocal else { session.note = "Choose a local transcription provider in Settings for this private test, or skip it."; return }
            guard session.voiceProgress == nil else { session.note = "Wait for voice preparation to finish, then try again."; return }
            session.busy = true
            setupTask = Task {
                let granted = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
                    ? await AVCaptureDevice.requestAccess(for: .audio) : AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                guard session.valid(token), !Task.isCancelled else { return }
                session.busy = false
                guard granted else {
                    session.note = "Allow \(AppBrand.displayName) in Privacy & Security → Microphone, then retry. You can also continue by typing."
                    openSetupSettings("Microphone"); return
                }
                guard !isRecordingHeld, !voiceDisplay.microphoneActive, voiceDisplay.phase != .finalizing else { session.note = "Finish the current recording first."; return }
                voice.setTrace(nil)
                session.listening = true
                voice.press()
                session.recordingID = voice.recordingID
                session.listening = session.recordingID != nil
                session.note = session.listening ? "Say hello, then click Finish test." : voiceDisplay.failureCategory?.guidance ?? "The recorder did not start."
            }
        case .see:
            if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() { openSetupSettings("ScreenCapture") }
            observeSetup()
            if session.proof == nil { session.note = "Allow \(AppBrand.displayName) in Screen Recording, then switch to another app. If macOS asks to reopen \(AppBrand.displayName), setup will resume here." }
        case .touch:
            guard AXIsProcessTrusted() else { openSetupSettings("Accessibility"); session.note = "Enable \(AppBrand.displayName), select a few words in another app, then click Read selection."; return }
            let source = sceneTracker.contextSource()
            session.busy = true
            setupTask = Task {
                let text = await Task.detached(priority: .userInitiated) {
                    let packet = try? ContextAXCaptureReader().read(source, invokedAt: Date(), cancellation: ContextCancellation()).packet
                    if packet?.focusedField?.protectedContent == true { return nil as String? }
                    return packet?.focusedField?.selection.text ?? packet?.outsideSelection?.text
                }.value
                guard session.valid(token), !Task.isCancelled else { return }
                session.busy = false
                if let text, !text.isEmpty { session.proof = "I read: " + String(text.prefix(360)) }
                else { session.note = "No readable selection. Select some text in TextEdit or another accessible field, then retry." }
            }
        case .keys, .awake: advanceSetup()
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
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(url) }
    }
}
