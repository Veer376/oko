import AppKit
import ApplicationServices
import AVFoundation
import SwiftUI
import MVCIslandUI

enum CompanionAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var native: NSAppearance? {
        switch self { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
    }
}

/// An embeddable settings plane. The conversation panel owns navigation and
/// keeps its editor/history mounted while this view is visible. Preferences
/// remain bindings to their existing owners; presenting Settings starts no work.
struct CompanionSettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var section = Section.general
    @State private var showPhononVoicePicker = false
    @State private var showElevenLabsKeyEditor = false
    @State private var permissions: SettingsPermissionState
    private let permissionSnapshot: SettingsPermissionState?
    private let applicationSnapshot: [String]?
    private var allowedApplications: [String] { applicationSnapshot ?? coordinator.computerUseApps }
    init(coordinator: AppCoordinator, initialSection: Section = .general,
         permissionSnapshot: SettingsPermissionState? = nil, applicationSnapshot: [String]? = nil) {
        self.coordinator = coordinator
        self.permissionSnapshot = permissionSnapshot
        self.applicationSnapshot = applicationSnapshot
        _section = State(initialValue: initialSection)
        _permissions = State(initialValue: permissionSnapshot ?? .read())
    }
    enum Section: String, CaseIterable {
        case general = "General", voice = "Voice", access = "Access", developer = "APIs", diagnostics = "Diagnostics"
        var symbol: String {
            switch self {
            case .general: "slider.horizontal.3"
            case .voice: "waveform"
            case .access: "checkmark.shield"
            case .developer: "key.horizontal"
            case .diagnostics: "waveform.path.ecg"
            }
        }
    }
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width <= 420
            if compact {
                VStack(spacing: 0) {
                    navigation(horizontal: true)
                        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
                    content(horizontalInset: 22)
                }
            } else {
                HStack(spacing: 0) {
                    navigation(horizontal: false, compactSidebar: geometry.size.width <= 580)
                        .frame(width: geometry.size.width <= 580 ? 120 : 143)
                        .padding(.top, 24)
                    content(horizontalInset: geometry.size.width <= 580 ? 19 : 25)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color(nsColor: SidePanelTokens.ink))
        .tint(Color(nsColor: SidePanelTokens.accent))
        .onAppear {
            if permissionSnapshot == nil { permissions = .read() }
            coordinator.refreshComputerUseBrowserSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if permissionSnapshot == nil { permissions = .read() }
            coordinator.refreshComputerUseBrowserSettings()
        }
        .onChange(of: coordinator.preferredSettingsSection) { _, value in section = value }
        .onChange(of: coordinator.selectedSpeechProvider) { _, value in
            if value == .elevenLabs && !coordinator.elevenLabsAccount.hasKey {
                showElevenLabsKeyEditor = true
            }
        }
        .sheet(isPresented: $showElevenLabsKeyEditor) {
            ElevenLabsKeyEditor(account: coordinator.elevenLabsAccount,
                                onSaved: coordinator.selectedElevenLabsVoiceChanged)
        }
        .sheet(isPresented: $showPhononVoicePicker) {
            PhononVoiceSelectionView(selected: coordinator.selectedPhononVoice,
                                      onSelect: coordinator.selectPhononVoice)
        }
    }
    @ViewBuilder private func navigation(horizontal: Bool, compactSidebar: Bool = false) -> some View {
        if horizontal {
            HStack(spacing: 3) {
                ForEach(Section.allCases, id: \.self) { item in
                    sectionButton(item, horizontal: true)
                }
            }.accessibilityElement(children: .contain).accessibilityLabel("Settings sections")
        } else {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Section.allCases, id: \.self) { item in
                    sectionButton(item, horizontal: false, compact: compactSidebar)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .accessibilityElement(children: .contain).accessibilityLabel("Settings sections")
        }
    }
    private func sectionButton(_ item: Section, horizontal: Bool, compact: Bool = false) -> some View {
        SettingsSectionButton(title: item.rawValue, symbol: item.symbol,
            selected: section == item, horizontal: horizontal, compact: compact) { section = item }
    }
    private func content(horizontalInset: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(section.rawValue)
                    .font(.system(size: 21, weight: .medium)).tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                switch section {
                case .general: general
                case .voice: voice
                case .access: access
                case .developer:
                    VStack(alignment: .leading, spacing: 20) {
                        ElevenLabsAPISettings(account: coordinator.elevenLabsAccount,
                            openEditor: { showElevenLabsKeyEditor = true },
                            onRemoval: coordinator.selectedElevenLabsVoiceChanged)
                        Divider()
                        APIConnectionsSettings(store: coordinator.apiConnections,
                                               changesPending: coordinator.apiConfigurationPending)
                    }
                case .diagnostics: diagnostics
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, horizontalInset).padding(.top, 26).padding(.bottom, 24)
            .id(section)
        }.scrollBounceBehavior(.basedOnSize)
    }
    private var general: some View {
        Group {
            VStack(spacing: 0) {
                row("Preferred name") {
                    TextField("Name", text: $coordinator.preferredName)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 160, alignment: .trailing)
                        .accessibilityLabel("Preferred name")
                }
                row("Appearance") {
                    choiceMenu("Appearance", title: coordinator.appearanceChoice.title, selection: $coordinator.appearanceChoice) {
                        ForEach(CompanionAppearance.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            reasoning
            settingsGroup("Shortcuts") {
                row("Hold to talk") { keycaps(["⌘", "⌥"]) }
                row("Toggle listening") { Text("Tap ⌘⌥").foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
                row("Stop interaction") { keycaps(["⌃", "⌥"]) }
                row("Conversation") { keycaps(["⌃", "Space"]) }
                note(coordinator.shortcutStatus.title)
                if !coordinator.responseShortcutRegistered {
                    note("Conversation shortcut unavailable. Use the notch or menu.", warning: true)
                }
                actionRow(coordinator.isRecordingHeld ? "Finish recording" : "Record manually",
                    symbol: coordinator.isRecordingHeld ? "stop.fill" : "mic", action: coordinator.toggleManualRecording)
                DisclosureGroup("Shortcut diagnostics") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(coordinator.shortcutDiagnostics.summary).textSelection(.enabled)
                        note(coordinator.shortcutDiagnostics.lastTransition)
                        actionRow("Restart shortcut monitor", symbol: "arrow.clockwise", action: coordinator.retryShortcut)
                    }.padding(.top, 8)
                }.padding(.top, 10)
            }
        }
    }
    private var reasoning: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("Reasoning")
                Spacer(minLength: 8)
                iconButton("Refresh models", symbol: "arrow.clockwise", action: coordinator.refreshLocalCodexModels)
                    .disabled(coordinator.loadingModelCatalog)
            }
            VStack(alignment: .leading, spacing: 0) {
                row("Model") { modelPicker }
                row("Reasoning") {
                    if coordinator.selectedCodexModel == nil {
                        choiceMenu("Reasoning", title: reasoningTitle, selection: Binding(get: { coordinator.selectedReasoningEffort }, set: coordinator.selectReasoningEffort)) {
                            ForEach(coordinator.codexReasoningOptions, id: \.self) { effort in Text(effort.title).tag(effort) }
                            if !coordinator.codexReasoningOptions.contains(coordinator.selectedReasoningEffort) {
                                Text(coordinator.selectedReasoningEffort.title + " · Unavailable")
                                    .tag(coordinator.selectedReasoningEffort).disabled(true)
                            }
                        }
                            .disabled(!coordinator.canSelectCodexModel || coordinator.codexReasoningOptions.isEmpty)
                    } else {
                        Text(coordinator.currentThinkingSelection.title)
                            .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    }
                }
                if let message = coordinator.modelCatalogMessage { note(message) }
                if let message = coordinator.localModelCatalogMessage { note(message) }
                note("Switching models keeps this chat and draft. The selected model answers your next request.")
                    .help("Codex checks account access when you send.")
                HStack(spacing: 9) {
                    Image(systemName: "person.crop.circle").font(.system(size: 25, weight: .light))
                        .foregroundStyle(Color(nsColor: SidePanelTokens.secondary)).frame(width: 29, height: 29)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Codex account")
                        Text("Sign-in managed by Codex").font(.system(size: 11))
                            .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    }
                    Spacer(minLength: 4)
                    iconButton("Sign in to Companion’s Codex", symbol: "key", action: coordinator.signInToCodex)
                        .disabled(!coordinator.canSelectCodexModel)
                }.padding(.top, 14)
                if let message = coordinator.codexAccountMessage { note(message) }
            }
        }
    }
    private var reasoningTitle: String {
        coordinator.selectedReasoningEffort.title +
            (coordinator.codexReasoningOptions.contains(coordinator.selectedReasoningEffort) ? "" : " · Unavailable")
    }
    private var selectedModelTitle: String {
        switch coordinator.codexModelSelection {
        case .openAI(let id):
            if let model = coordinator.openAICodexModels.first(where: { $0.id == id }) { return model.name + " · Codex" }
            return id + " · Current Codex model"
        case .external(let name):
            if name.hasPrefix("api:") { return coordinator.codexModelLabel }
            if name.hasPrefix("cliproxyapi:") { return "Previous API connection · Configure in APIs" }
            return name + (coordinator.localCodexModels.contains(where: { $0.name == name }) ? " · Ollama" : " · Unavailable")
        }
    }
    private var modelPicker: some View {
        choiceMenu("Reasoning model", title: selectedModelTitle, selection: Binding(get: { coordinator.codexModelSelection }, set: { selection in
            switch selection {
            case .openAI(let model): coordinator.selectOpenAIModel(model)
            case .external(let name): coordinator.selectCodexModel(name)
            }
        })) {
            SwiftUI.Section("Codex") {
                ForEach(coordinator.openAICodexModels) { model in
                    Text(model.name).tag(CodexModelSelection.openAI(model.id))
                }
            }
            if !coordinator.openAICodexModels.contains(where: { $0.id == coordinator.selectedOpenAIModel }) {
                Text(coordinator.selectedOpenAIModel + " · Current Codex model")
                    .tag(CodexModelSelection.openAI(coordinator.selectedOpenAIModel)).disabled(true)
            }
            ForEach(coordinator.apiConnections.connections.filter(\.enabled)) { connection in
                SwiftUI.Section(connection.sourceLabel) {
                    ForEach(connection.models.filter(\.enabled)) { model in
                        Text(model.title).tag(CodexModelSelection.external(APIConnection.selection(connection.id, model: model.id)))
                    }
                }
            }
            if let selected = coordinator.selectedCodexModel,
               !(APIConnection.parseSelection(selected).map { id, model in coordinator.apiConnections.connections.contains { $0.id == id && $0.enabled && $0.models.contains { $0.id == model && $0.enabled } } } ?? coordinator.localCodexModels.contains { $0.name == selected }) {
                Text(selected.hasPrefix("cliproxyapi:") ? "Previous API connection · Configure in APIs" : "Selected model · Unavailable")
                    .tag(CodexModelSelection.external(selected)).disabled(true)
            }
            SwiftUI.Section("Ollama") {
                ForEach(coordinator.localCodexModels) { model in
                    Text(model.name).tag(CodexModelSelection.external(model.name)).disabled(!model.supportsTools)
                }
            }
        }
            .disabled(!coordinator.canSelectCodexModel)
    }
    private var voice: some View {
        Group {
            settingsGroup("Voice input") {
                row("Transcription") {
                    choiceMenu("Transcription engine", title: coordinator.selectedProvider.title, selection: Binding(get: { coordinator.selectedProvider }, set: coordinator.selectTranscriptionProvider)) {
                        ForEach(VoiceProviderChoice.allCases) { Text($0.title).tag($0) }
                    }
                        .disabled(!coordinator.canChangeVoiceSettings)
                }
                if coordinator.selectedProvider.isLocal {
                    note(LocalASRPaths.installed(coordinator.selectedProvider,
                                                 live: coordinator.localLiveTranscription)
                        ? "Private, on-device recognition."
                        : "Model setup required. Run scripts/voice/setup-local-asr.sh from the project.")
                    Toggle("Live transcription", isOn: Binding(
                        get: { coordinator.localLiveTranscription },
                        set: coordinator.setLocalLiveTranscription
                    ))
                    .toggleStyle(.switch)
                    .disabled(!coordinator.canChangeVoiceSettings)
                    .accessibilityHint("Shows provisional words while recording; keeps the selected local model loaded for 30 seconds after transcription")
                    note(coordinator.localLiveTranscription
                        ? "Updates while you speak. The model stays warm for 30 seconds after the last recording."
                        : "Transcribes after you finish speaking; releases memory immediately.")
                } else {
                    note(coordinator.selectedProvider == .gemini
                        ? "Microphone audio streams to Gemini while you speak."
                        : "Audio excerpts are sent to Groq while you speak.")
                }
                if coordinator.selectedProvider.supportsVocabulary {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Label("Vocabulary hints", systemImage: "textformat.abc")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer(minLength: 4)
                            Text("\(LocalASRProvider.terms(coordinator.qwenVocabulary).count)/40")
                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                                .foregroundStyle(.secondary)
                            if !coordinator.qwenVocabulary.isEmpty {
                                Button("Clear") { coordinator.setQwenVocabulary("") }
                                    .buttonStyle(.borderless)
                                    .disabled(!coordinator.canChangeVoiceSettings)
                                    .accessibilityLabel("Clear Qwen vocabulary")
                            }
                        }
                        TextField("e.g. Alex Chen, Acme Studio, São Paulo, Bluetooth",
                                  text: Binding(get: { coordinator.qwenVocabulary },
                                                set: coordinator.setQwenVocabulary), axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.plain)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10)
                                .fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6)))
                            .disabled(!coordinator.canChangeVoiceSettings)
                            .accessibilityLabel("Custom vocabulary for Qwen speech recognition")
                        note("Separate names and technical terms with commas or new lines. Up to 40 terms; saved on this Mac for both Qwen models.")
                    }
                    .padding(.vertical, 6)
                }
                if let warning = coordinator.voiceDisplay.warning { note(warning, warning: true) }
            }
            settingsGroup("Spoken responses") {
                row("Provider") {
                    choiceMenu("Speech provider", title: coordinator.selectedSpeechProvider.title, selection: Binding(get: { coordinator.selectedSpeechProvider }, set: coordinator.selectSpeechProvider)) {
                        ForEach(SpeechProviderChoice.allCases) { Text($0.title).tag($0) }
                    }
                        .disabled(!coordinator.canChangeVoiceSettings)
                }
                if coordinator.selectedSpeechProvider == .phonon {
                    row("Voice") {
                        Button { showPhononVoicePicker = true } label: {
                            SettingsMenuLabel(title: coordinator.selectedPhononVoice.title)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: 160, alignment: .trailing)
                        .help("Choose from all installed Phonon voices")
                        .accessibilityLabel("Choose Phonon voice")
                        .disabled(!coordinator.canChangeVoiceSettings)
                    }
                    note("\(PhononVoice.available.count) installed voices · Search by name or language.")
                }
                if coordinator.selectedSpeechProvider == .elevenLabs {
                    ElevenLabsVoiceSettings(
                        account: coordinator.elevenLabsAccount,
                        canChange: coordinator.canChangeVoiceSettings,
                        onVoiceChange: coordinator.selectedElevenLabsVoiceChanged,
                        onManageKey: { showElevenLabsKeyEditor = true })
                }
                note("Voice requests speak automatically. Typed requests stay silent until you choose Speak.")
                note(coordinator.selectedSpeechProvider == .phonon
                     ? "Phonon runs locally using Core ML. Default and Zoey voices do not send speech text to a service."
                     : "ElevenLabs sends speech text to its service; existing credentials are required.")
                if let warning = coordinator.speechWarning { note(warning, warning: true) }
                if !coordinator.canChangeVoiceSettings { note("Finish or stop current work before changing voice providers.") }
            }
        }
    }
    private var access: some View {
        Group {
            settingsGroup("Context", symbol: "macwindow") {
                row("Window context") {
                    Toggle("Window context", isOn: $coordinator.attachWindowContext)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                note(coordinator.sceneContextMessage)
            }
            settingsGroup("Companion permissions", symbol: "checkmark.shield") {
                permissionRow("Microphone", status: permissions.microphone, action: openMicrophoneSettings)
                permissionRow("Screen Recording", status: permissions.screen, action: coordinator.requestScreenRecording)
                permissionRow("Accessibility", status: permissions.accessibility, action: coordinator.showComputerUsePermissions)
            }
            computerUseSettings
            settingsGroup("Execution access", symbol: "folder.badge.gearshape") {
                note("Commands use granted file and network access. Scratch is shared between chats. Computer-use access is managed separately.")
                actionRow("Add file or folder", symbol: "plus", action: coordinator.addPermission)
                if let error = coordinator.permissionStore.error { note(error, error: true) }
            }
            settingsGroup("This chat · until Companion quits") {
                let grants = coordinator.currentPermissionGrants.filter { if case .chat = $0.scope { true } else { false } }
                if grants.isEmpty { note("No additional access") }
                ForEach(grants) { permissionGrantRow($0) }
            }
            settingsGroup("Always · all chats") {
                let grants = coordinator.currentPermissionGrants.filter { $0.scope == .always }
                if grants.isEmpty { note("No saved access") }
                ForEach(grants) { permissionGrantRow($0) }
            }
        }
    }
    private var computerUseSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("Computer use", symbol: "cursorarrow")
                Spacer(minLength: 8)
                Toggle("Enable computer use", isOn: $coordinator.computerUseEnabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 0) {
                note(coordinator.computerUseStatus)
                if coordinator.computerUseBrowserSettings.openClawSelectable || coordinator.computerUseBrowserSettings.backend == .openClaw {
                    Picker("Browser", selection: Binding(get: { coordinator.computerUseBrowserSettings.backend },
                                                        set: coordinator.selectComputerUseBrowser)) {
                        Text("Current").tag(ComputerUseBrowserBackend.current)
                        Text(coordinator.computerUseBrowserSettings.openClawTitle)
                            .tag(ComputerUseBrowserBackend.openClaw)
                            .disabled(!coordinator.computerUseBrowserSettings.openClawSelectable)
                    }
                    .disabled(!coordinator.canConfigureComputerUse || applicationSnapshot != nil)
                    .padding(.top, 10)
                    note(coordinator.computerUseBrowserSettings.status)
                }
                HStack {
                    Text("Allowed apps")
                    Spacer(minLength: 8)
                    iconButton("Select application", symbol: "plus", action: coordinator.selectComputerUseApp)
                        .disabled(!coordinator.canConfigureComputerUse)
                    iconButton("Reconnect computer use", symbol: "arrow.clockwise", action: coordinator.reconnectComputerUse)
                        .disabled(!coordinator.canConfigureComputerUse)
                }.padding(.top, 10)
                if !allowedApplications.isEmpty {
                    SidePanelPillLayout(spacing: 7) {
                        ForEach(allowedApplications, id: \.self) { identifier in
                            SettingsAppPill(identifier: identifier, enabled: coordinator.canConfigureComputerUse && applicationSnapshot == nil) {
                                guard applicationSnapshot == nil else { return }
                                coordinator.removeComputerUseApp(identifier)
                            }
                        }
                    }.padding(.top, 7)
                }
                note(ComputerUseInstallation.usesUpstream
                     ? (allowedApplications.isEmpty ? "All apps are available through CuaDriver. Select an app to restrict its scope. Native actions request background delivery."
                        : "CuaDriver is restricted to these apps. Native actions request background delivery.")
                     : "Selected apps and macOS permissions are separate. Enabled requests can bring selected apps forward.")
                actionRow("Helper permissions", symbol: "arrow.up.right", action: coordinator.showComputerUsePermissions)
            }
        }
    }
    private func permissionRow(_ title: String, status: SettingsPermissionState.Status, action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(2)
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Image(systemName: status.allowed ? "checkmark" : "minus.circle").font(.system(size: 11, weight: .medium))
                Text(status.title)
            }.foregroundStyle(Color(nsColor: status.allowed ? SidePanelTokens.success : SidePanelTokens.secondary))
                .fixedSize()
            iconButton("Open " + title + " settings", symbol: "arrow.up.right", action: action)
        }.frame(minHeight: 40)
    }
    private func permissionGrantRow(_ grant: ResourcePermissionGrant) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(grant.title).lineLimit(2)
                Text(grant.detail).font(.system(size: 11)).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            iconButton("Remove " + grant.scopeLabel + " access to " + grant.title, symbol: "minus.circle") {
                coordinator.revokePermission(grant.id)
            }.help("Remove this grant; access from another listed grant may remain")
        }.padding(.vertical, 9)
    }
    private var diagnostics: some View {
        Group {
            settingsGroup("Interaction diagnostics") {
                actionRow("Latest interaction trace", symbol: "square.on.square", action: coordinator.copyInteractionTrace)
                actionRow("Diagnostic logs", symbol: "folder", action: coordinator.revealInteractionTrace)
                if coordinator.diagnosticCapture?.state == .capturing {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle")
                        Text("Diagnostic capture active")
                    }.foregroundStyle(Color(nsColor: SidePanelTokens.warning)).padding(.top, 8)
                    actionRow("Stop diagnostic capture", symbol: "stop.fill", action: coordinator.stopDiagnosticCapture)
                } else {
                    actionRow("Capture for 15 minutes", symbol: "record.circle", action: coordinator.startDiagnosticCapture)
                }
                note("Content capture records interaction text and microphone audio. Ordinary diagnostic metadata is separate.")
                actionRow("Export metadata", symbol: "square.and.arrow.down") { coordinator.exportDiagnostics(includeContent: false) }
                actionRow("Export captured content", symbol: "square.and.arrow.down") { coordinator.exportDiagnostics(includeContent: true) }
                HStack {
                    Text("Delete captured content")
                    Spacer(minLength: 8)
                    Button(role: .destructive, action: coordinator.deleteDiagnosticContent) {
                        Image(systemName: "trash").frame(width: 32, height: 32)
                    }.buttonStyle(CompanionIconButtonStyle())
                        .help("Delete captured content").accessibilityLabel("Delete captured content")
                }.foregroundStyle(Color(nsColor: SidePanelTokens.error)).frame(minHeight: 40)
                if let message = coordinator.diagnosticMessage { note(message) }
            }
            settingsGroup("Recovery") {
                actionRow("Reset runtime", symbol: "arrow.counterclockwise", action: coordinator.reset)
                note("Stops current work and releases voice runtimes. Conversation history is retained.")
            }
        }
    }
    /// The menu keeps native selection, checkmarks and keyboard navigation;
    /// only its trigger uses the panel's quiet field material.
    private func choiceMenu<Value: Hashable, Options: View>(_ label: String, title: String,
        selection: Binding<Value>, @ViewBuilder options: () -> Options) -> some View {
        Menu {
            Picker(label, selection: selection, content: options).pickerStyle(.inline).labelsHidden()
        } label: {
            SettingsMenuLabel(title: title)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
        .frame(maxWidth: 160, alignment: .trailing)
        .help(title).accessibilityLabel(label).accessibilityValue(title)
    }
    private func heading(_ title: String, symbol: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)) }
            Text(title)
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
            .accessibilityAddTraits(.isHeader)
    }
    private func settingsGroup<Content: View>(_ title: String, symbol: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(title, symbol: symbol)
            VStack(alignment: .leading, spacing: 0, content: content)
        }
    }
    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).lineLimit(2)
            Spacer(minLength: 4)
            content()
        }.frame(minHeight: 40)
    }
    private func actionRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        row(title) { iconButton(title, symbol: symbol, action: action) }
    }
    private func iconButton(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 32, height: 32) }
            .buttonStyle(CompanionIconButtonStyle()).help(label).accessibilityLabel(label)
    }
    private func note(_ text: String, warning: Bool = false, error: Bool = false) -> some View {
        Text(text).font(.system(size: 11)).lineSpacing(3)
            .foregroundStyle(Color(nsColor: error ? SidePanelTokens.error : warning ? SidePanelTokens.warning : SidePanelTokens.secondary))
            .fixedSize(horizontal: false, vertical: true).padding(.top, 7)
    }
    private func keycaps(_ values: [String]) -> some View {
        HStack(spacing: 3) {
            ForEach(values, id: \.self) { value in
                Text(value).font(.system(size: 11)).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color(nsColor: SidePanelTokens.tint), in: RoundedRectangle(cornerRadius: 4))
            }
        }.accessibilityElement(children: .combine)
    }
    private func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }
}

private struct SettingsMenuLabel: View {
    let title: String
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    var body: some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
        }
        .foregroundStyle(Color(nsColor: enabled ? SidePanelTokens.ink : SidePanelTokens.secondary))
        .padding(.horizontal, 8).frame(height: 26)
        .background(Color(nsColor: SidePanelTokens.soft), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(Color(nsColor: enabled && hovered ? SidePanelTokens.accent : SidePanelTokens.line), lineWidth: 1))
        .opacity(enabled ? 1 : 0.55)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: SidePanelTokens.entranceDuration), value: hovered)
    }
}

private struct SettingsSectionButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let horizontal: Bool
    var compact = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 14)
                if !horizontal { Text(title).lineLimit(1) }
                if !horizontal { Spacer(minLength: 0) }
            }
            .font(.system(size: horizontal || compact ? 11 : 12))
            .foregroundStyle(Color(nsColor: selected || hovered ? SidePanelTokens.ink : SidePanelTokens.secondary))
            .padding(.horizontal, horizontal ? 4 : 8).frame(maxWidth: .infinity, minHeight: 38)
            .background(Color(nsColor: SidePanelTokens.tint).opacity(selected ? 1 : hovered ? 0.6 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).help(title).onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: SidePanelTokens.entranceDuration), value: hovered)
            .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// These are Companion's actual preflight checks, not the helper's TCC state.
/// Reading them never prompts, changes access or starts a capture session.
/// Native rendering fixtures can inject an explicit snapshot without querying TCC.
struct SettingsPermissionState: Equatable, Sendable {
    struct Status: Equatable, Sendable {
        let allowed: Bool
        let title: String
        static let allowed = Status(allowed: true, title: "Allowed")
        static let denied = Status(allowed: false, title: "Not allowed")
    }
    let microphone: Status
    let screen: Status
    let accessibility: Status
    static func read() -> Self {
        let microphone: Status
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphone = .allowed
        case .notDetermined: microphone = .init(allowed: false, title: "Not requested")
        case .restricted: microphone = .init(allowed: false, title: "Restricted")
        default: microphone = .denied
        }
        return .init(microphone: microphone,
                     screen: CGPreflightScreenCaptureAccess() ? .allowed : .denied,
                     accessibility: AXIsProcessTrusted() ? .allowed : .denied)
    }
}

private struct SettingsAppPill: View {
    let identifier: String
    let enabled: Bool
    let onRemove: () -> Void
    private var application: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) }
    private var name: String { application?.deletingPathExtension().lastPathComponent ?? identifier }
    var body: some View {
        SidePanelCapsule(title: name, metadata: "", icon: "app",
            nativeImage: application.map { NSWorkspace.shared.icon(forFile: $0.path) },
            onRemove: enabled ? onRemove : nil, detail: identifier)
    }
}
