import SwiftUI
import MVCIslandCore
import MVCIslandUI
import AppKit
import Combine

/// Bridges the registered shortcut to the single voice session owner.
@MainActor
final class AppCoordinator: NSObject, ObservableObject {
    // Fixture views may evaluate lazy settings capabilities. Keep their
    // conversation metadata and preferences away from the installed app.
    private static var isTestHost: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil }
    private static let preferences: UserDefaults = {
        if isTestHost {
            return UserDefaults(suiteName: "Companion.TestHost." + UUID().uuidString)!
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
        didSet {
            AppCoordinator.preferences.set(attachWindowContext, forKey: "attachWindowContext")
            if !attachWindowContext { browserInvocation.discard() }
        }
    }
    @Published private(set) var sceneContextMessage = "Focused-field context attaches to voice requests; screenshots are saved as paths."
    private let sceneTracker = SceneTargetTracker()
    private let sceneStore = SceneArtifactStore()
    private let browserInvocation = BrowserInvocationCapture()
    private let recordingContext = RecordingContextBinding()
    /// For the trusted CUA turn handoff only. This is not a live tab handle,
    /// and must not be included in diagnostics or conversation serialization.
    func browserInvocationSnapshot(invocationID: UUID, trustedTurnID: UUID) -> BrowserInvocationSnapshot? {
        browserInvocation.snapshot(invocationID: invocationID, forTurn: trustedTurnID)
    }
    private func acceptBrowserInvocation(_ invocationID: UUID, submittedID: UUID) {
        // Steering retains the existing turn's identity; a new submission gets
        // its own. Never infer ownership from prompt text or conversation ID.
        let display = agent.display
        let turnID = display.phase.isRunning ? (display.submissionIdentity?.id ?? submittedID) : submittedID
        browserInvocation.accept(invocationID: invocationID, turnID: turnID)
    }
    private let panelComposer = SidePanelComposerModel()
    private var panelDrafts: [UUID: SidePanelDraft] = [:]
    private var skillsTask: Task<Void, Never>?
    private var skillsToken = UUID()
    private var narrationPolicy = ConversationSpeechPolicy()
    private var voiceSubmissionTask: Task<Void, Never>?
    private let panelPresentation = SidePanelPresentation()
    lazy var permissionStore: ResourcePermissionStore = {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil {
            return .init(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent("CompanionPermissionFixture-" + UUID().uuidString).appendingPathComponent("grants.json"))
        }
        return .init()
    }()
    @Published var preferredSettingsSection: CompanionSettingsView.Section = .general
    var currentPermissionGrants: [ResourcePermissionGrant] {
        permissionStore.grants.filter { $0.scope == .always || $0.scope == .chat(agent.conversationID) }
    }
    private var isQuitting = false
    private let islandModel = CompanionIslandModel()
    private var islandInteractionID = UUID().uuidString
    private lazy var island = MVCIslandController(eventSource: islandModel, requestContent: { [weak self] id in
        guard let self, let id = UUID(uuidString: id) else { return AnyView(EmptyView()) }
        return AnyView(self.interactionCard(id, inNotch: true))
    }, responseContent: { [weak self] text in AnyView(CompanionNotchResponse(text: text, baseURL: URL(fileURLWithPath: self?.panelTimeline.workspace ?? "/", isDirectory: true))) }) { [weak self] action in
        switch action {
        case .openConversation: self?.expandConversation()
        case .stop: self?.stopAnswer()
        case .newConversation: self?.newConversation()
        case .settings: self?.showSettings()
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
    @Published var preferredName = AppCoordinator.preferences.string(forKey: "Companion.preferredName") ?? "" {
        didSet { AppCoordinator.preferences.set(preferredName, forKey: "Companion.preferredName"); refreshOverlay() }
    }
    private var greeting: String {
        let name = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Hi, how can I help you?" : "Hi \(String(name.prefix(40))), how can I help you?"
    }
    @Published var appearanceChoice = CompanionAppearance(rawValue: AppCoordinator.preferences.string(forKey: "Companion.appearance") ?? "") ?? .system {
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
    private var panelTimeline = CodexTimelineSnapshot()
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
        onClose: { [weak self] in self?.hideConversation() }
    )
    private lazy var sidePanel = SidePanelController(composer: panelComposer, actions: panelActions, presentation: panelPresentation, defaults: AppCoordinator.preferences,
        settingsContent: { [unowned self] in AnyView(CompanionSettingsView(coordinator: self, initialSection: preferredSettingsSection)) })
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
    private var captureLimitTask: Task<Void, Never>?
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
    let elevenLabsAccount = ElevenLabsAccount()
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
        if let turnID = next.submissionIdentity?.id {
            switch next.phase {
            case .completed, .interrupted, .failed, .idle: browserInvocation.retire(turnID: turnID)
            case .connecting, .working, .awaitingInput, .stopping: break
            }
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
            receiveVoiceDisplay(next)
            panelPresentation.updateVoice(next)
            if let id = narrationPolicy.latestVoice {
                panelComposer.updateVoiceAppend(id, display: next.transcript, finalizing: next.phase == .finalizing)
            }
            if next.phase == .failed || (next.phase == .idle && voiceSubmissionTask == nil) {
                panelComposer.cancelVoiceAppend(); recordingContext.cancel(); panelPresentation.updateVoiceContext(nil)
                if let invocationID = narrationPolicy.latestVoice { browserInvocation.discardIfUnsubmitted(invocationID: invocationID) }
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
    var testPanelComposer: SidePanelComposerModel { panelComposer }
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
        if [.idle, .ready, .failed, .finalizing].contains(display.phase), recordingGesture != nil {
            captureLimitTask?.cancel(); captureLimitTask = nil
            recordingGesture = nil
            shortcut.resetHeldState()
        }
    }

    func keyDown() { beginRecording(.hold) }

    private func beginRecording(_ gesture: RecordingGesture) {
        guard !isQuitting, recordingGesture == nil else { return }
        recordingGesture = gesture
        // Stop local audio at the very start of the shortcut callback: overlay
        // layout and other work must never delay audible interruption.
        stopSpeech()
        // Freeze the external window before presenting Companion or starting
        // asynchronous audio/transcription. Capture never delays mic startup.
        voiceSubmissionTask?.cancel(); voiceSubmissionTask = nil
        panelComposer.cancelVoiceAppend()
        recordingContext.cancel()
        let invocationID = UUID()
        // Capture from the actual foreground Chrome window *now*, not when a
        // later CUA tool call runs. This read does not activate any app.
        if attachWindowContext { browserInvocation.capture(invocationID: invocationID) }
        let destination: RecordingContextBinding.Destination = gesture == .composer ? .composerDraft(panelComposer.draftID) : .submit
        let instructions = CompanionInstructionContext.recording(shortcut: !manualRecording,
            panelVisible: sidePanel.isVisible, speechProvider: selectedSpeechProvider)
        let source = attachWindowContext ? sceneTracker.contextSource() : nil
        let context = attachWindowContext ? InvocationContextLease(source: source, store: panelComposer.contextStore) { [weak self] attachment, error in
            guard let self, !isQuitting, narrationPolicy.latestVoice == invocationID,
                  panelPresentation.contentFocus == .voice(invocationID) else { return }
            panelPresentation.updateVoiceContext(attachment)
            sceneContextMessage = error ?? attachment?.context?.summary ?? "Context unavailable"
        } : nil
        sceneContextMessage = attachWindowContext ? "Capturing invocation context…" : "Voice context is off"
        agent.prepare(); agent.dismiss()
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
        if let id = voice.recordingID, voiceDisplay.phase != .failed, voiceDisplay.phase != .idle {
            recordingContext.bind(id, invocationID: invocationID, context: context, trace: trace, instructions: instructions, destination: destination)
        } else { context?.discard() }
        guard recordingGesture != nil else { return }
        captureLimitTask?.cancel()
        captureLimitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(WAVEncoding.maxSeconds))
            guard !Task.isCancelled, let self, narrationPolicy.latestVoice == invocationID,
                  recordingGesture != nil else { return }
            captureLimitTask = nil
            if voiceDisplay.phase == .listening || voiceDisplay.phase == .preparing {
                voice.interruptForLimit()
            }
            // Bound both held and latched microphone sessions.
            recordingGesture = nil
            shortcut.resetHeldState()
            refreshOverlay()
        }
    }

    func keyUp() {
        guard recordingGesture != nil else { return }
        activeTrace?.event(manualRecording ? .manualStop : .shortcutReleased)
        recordingGesture = nil
        captureLimitTask?.cancel(); captureLimitTask = nil
        voice.release()
        refreshOverlay()
    }

    func reset() {
        voiceSubmissionTask?.cancel(); voiceSubmissionTask = nil; panelComposer.cancelVoiceAppend()
        recordingContext.cancel()
        browserInvocation.discard()
        panelPresentation.updateVoiceContext(nil)
        if isRecordingHeld {
            activeTrace?.event(.interactionCancelled, failure: .shortcutReset)
        }
        captureLimitTask?.cancel(); captureLimitTask = nil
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
            : "Allow Companion in System Settings → Privacy & Security → Screen Recording, then retry."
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
        panel.nameFieldStringValue = "Companion-diagnostics-\(UUID().uuidString.prefix(8))"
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
                browserInvocation.discardIfUnsubmitted(invocationID: id)
                attachment?.discard(); panelComposer.cancelVoiceAppend(id)
                if narrationPolicy.latestVoice == id { voiceSubmissionTask = nil }
                return
            }
            var transferred = false
            defer {
                browserInvocation.discardIfUnsubmitted(invocationID: id)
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
                        instructions: request.instructions,
                        browserInvocation: self.browserInvocation.pending(invocationID: id)) {
                        self.acceptBrowserInvocation(id, submittedID: submitted)
                        transferred = true; self.panelPresentation.setFocus(.submission(submitted))
                    }
                }
            } else if let submitted = agent.submit(text, trace: request.trace,
                attachments: [attachment].compactMap { $0 }, origin: .voice(id), controlPolicy: nextControlPolicy,
                instructions: request.instructions, browserInvocation: browserInvocation.pending(invocationID: id)) {
                acceptBrowserInvocation(id, submittedID: submitted)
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
        guard let shown = panelPresentation.activity.response, shown.id == messageID,
              !panelPresentation.activity.isVoiceDraft else { return nil }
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
        browserInvocation.discard()
        conversationTraceID = UUID(); changePanelDraft(from: old)
    }
    private func cancelVoiceInput() {
        // Stop includes capture/finalization, without resetting the runtime or
        // taking the base draft. Late provider callbacks remain generation fenced.
        if isRecordingHeld || voiceDisplay.microphoneActive || [.preparing, .listening, .finalizing].contains(voiceDisplay.phase) {
            captureLimitTask?.cancel(); captureLimitTask = nil
            recordingGesture = nil
            shortcut.resetHeldState(); voice.cancel()
        }
        // Context may still be preparing before the agent owns a turn.
        // Stop must fence that handoff as well as the active agent operation.
        voiceSubmissionTask?.cancel(); voiceSubmissionTask = nil
        recordingContext.cancel(); panelComposer.cancelVoiceAppend(); panelPresentation.updateVoiceContext(nil)
        browserInvocation.discard()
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
        hideConversation(); island.stop()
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

    /// User-initiated browser authorization. The extension, not Companion,
    /// presents the approved-tab picker; this request never reads page content.
    @discardableResult
    func requestBrowserTabAccess() -> Bool {
        guard computerUseEnabled, BrowserConnectionSecretStore.runtimeReady else { return false }
        apiConfigurationChanged()
        guard agent.canAcceptSubmission() else { return false }
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: "codex", trigger: .typedQuestion)
        activeTrace = trace
        refreshOverlay()
        let request = """
        Connect to an existing tab in my currently running Chrome through the official Playwright extension.
        Use cua_repl_js with await cua.browser.tabs({action:"list"}) to initiate the extension's
        "Allow & select" tab-approval UI. Do not use native GUI automation to approve it.
        Wait for me to select a tab. Report only the authorized tab's title and URL.
        Do not navigate, click, type, inspect private page content, or create another Chrome instance.
        If I do not approve the connection, report that and stop.
        """
        guard let id = agent.submit(request, trace: trace, origin: .composer,
                                    controlPolicy: nextControlPolicy) else { return false }
        panelPresentation.setFocus(.submission(id))
        return true
    }

    func newConversation() {
        guard canChangePanelConversation else { return }
        let old = agent.conversationID
        browserInvocation.discard()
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
        let content = CompanionNotchContent(items: items, turns: panelTimeline.turns, history: panelTimeline.items,
            currentRequestID: voiceOwnsPreview ? nil : (agentDisplay.currentInputID?.uuidString ?? agentDisplay.submissionIdentity?.id.uuidString))
        let preview = content.response?.text ?? ""
        let retainedAfterFailure = [.failed, .interrupted].contains(agentDisplay.phase) || (voiceRelevant && voiceDisplay.phase == .failed)
        let manualResponse: IslandResponse?
        if case .manual(let messageID) = narrationPolicy.target,
           let message = panelTimeline.items.first(where: { $0.kind == .assistant && $0.id == messageID }) {
            manualResponse = CompanionNotchContent.response(for: message, in: panelTimeline.items)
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
            requestID: manualResponse?.requestID ?? content.requestID, response: readableResponse)
        let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: agentDisplay.phase)),
            running: isInteractionActive, visible: island.visibleFrame != nil, expanded: sidePanel.isVisible)
        if details != lastUIDiagnostic {
            lastUIDiagnostic = details
            DiagnosticStore.shared.emit("uiState", subsystem: .ui, context: activeTrace?.diagnosticContext, details: details)
        }
    }
}
