import AppKit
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

/// Settings bind to the existing coordinator, not copied preferences or a
/// second service container. Runtime-affecting choices use guarded actions.
struct CompanionSettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var section = Section.general
    init(coordinator: AppCoordinator, initialSection: Section = .general) {
        self.coordinator = coordinator
        _section = State(initialValue: initialSection)
    }
    enum Section: String, CaseIterable { case general = "General", voice = "Voice", access = "Access", diagnostics = "Diagnostics" }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: 20, weight: .medium))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 32, height: 32) }
                    .help("Close settings").accessibilityLabel("Close settings").keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
            Picker("Settings section", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).controlSize(.small).labelsHidden().padding(.horizontal, 20).padding(.bottom, 12)
            Form {
                switch section { case .general: general; case .voice: voice; case .access: access; case .diagnostics: diagnostics }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
        }
        .font(.system(size: 12)).buttonStyle(.borderless)
        .foregroundStyle(Color(nsColor: IslandDesignTokens.text))
        .background(Color(nsColor: IslandDesignTokens.canvas))
        .tint(Color(nsColor: IslandDesignTokens.accent))
        .frame(minWidth: 320, idealWidth: 420, maxWidth: 520, minHeight: 360, idealHeight: 520, maxHeight: 620)
        .onChange(of: coordinator.preferredSettingsSection) { _, value in section = value }
    }
    private var general: some View {
        Group {
            SwiftUI.Section("Appearance") {
                TextField("Preferred name", text: $coordinator.preferredName)
                Picker("Appearance", selection: $coordinator.appearanceChoice) { ForEach(CompanionAppearance.allCases) { Text($0.title).tag($0) } }
            }
            SwiftUI.Section("Reasoning") {
                Picker("Model", selection: Binding(get: { coordinator.codexModelSelection }, set: { selection in
                    switch selection {
                    case .openAI(let model): coordinator.selectOpenAIModel(model)
                    case .external(let name): coordinator.selectCodexModel(name)
                    }
                })) {
                    ForEach(coordinator.openAICodexModels) { model in
                        Text(model.name + " · Codex").tag(CodexModelSelection.openAI(model.id))
                    }
                    if !coordinator.openAICodexModels.contains(where: { $0.id == coordinator.selectedOpenAIModel }) {
                        Text(coordinator.selectedOpenAIModel + " · Current Codex model")
                            .tag(CodexModelSelection.openAI(coordinator.selectedOpenAIModel)).disabled(true)
                    }
                    if coordinator.proxyConfigured || coordinator.selectedCodexModel == CodexRuntimeSettings.proxySelection {
                        Text(coordinator.proxyConfigured ? "Gemini · Local proxy" : "Gemini · Proxy unavailable")
                            .tag(CodexModelSelection.external(CodexRuntimeSettings.proxySelection)).disabled(!coordinator.proxyConfigured)
                    }
                    if let selected = coordinator.selectedCodexModel, selected != CodexRuntimeSettings.proxySelection,
                       !coordinator.localCodexModels.contains(where: { $0.name == selected }) {
                        Text(selected + " · Unavailable").tag(CodexModelSelection.external(selected)).disabled(true)
                    }
                    ForEach(coordinator.localCodexModels) { model in Text(model.name + " · Ollama").tag(CodexModelSelection.external(model.name)).disabled(!model.supportsTools) }
                }.disabled(!coordinator.canSelectCodexModel)
                if coordinator.selectedCodexModel == nil {
                    Picker("Reasoning", selection: Binding(get: { coordinator.selectedReasoningEffort }, set: coordinator.selectReasoningEffort)) {
                        ForEach(coordinator.codexReasoningOptions, id: \.self) { effort in Text(effort.title).tag(effort) }
                        if !coordinator.codexReasoningOptions.contains(coordinator.selectedReasoningEffort) {
                            Text(coordinator.selectedReasoningEffort.title + " · Unavailable")
                                .tag(coordinator.selectedReasoningEffort).disabled(true)
                        }
                    }.disabled(!coordinator.canSelectCodexModel || coordinator.codexReasoningOptions.isEmpty)
                } else {
                    LabeledContent("Reasoning", value: coordinator.selectedCodexModel == CodexRuntimeSettings.proxySelection ? "Minimal" : "Off")
                }
                Button(action: coordinator.refreshLocalCodexModels) { Image(systemName: "arrow.clockwise").frame(width: 32, height: 32) }
                    .help("Refresh models").accessibilityLabel("Refresh models").disabled(coordinator.loadingModelCatalog)
                if let message = coordinator.modelCatalogMessage { Text(message).foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
                if let message = coordinator.localModelCatalogMessage { Text(message).foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
                Text("Model changes select that model’s conversation. Existing chats and drafts stay in history.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                Text("Reasoning changes apply to your next request. Codex checks account access when you send.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                Button("Sign in to Companion’s Codex", action: coordinator.signInToCodex).disabled(!coordinator.canSelectCodexModel)
                if let message = coordinator.codexAccountMessage { Text(message).foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
            }
            SwiftUI.Section("Shortcuts") {
                LabeledContent("Hold to talk", value: "⌘⌥ · release to send")
                LabeledContent("Toggle listening", value: "Tap ⌘⌥ · again to send")
                LabeledContent("Stop interaction", value: "⌃⌥")
                LabeledContent("Conversation", value: "⌃Space")
                Text(coordinator.shortcutStatus.title).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                if !coordinator.responseShortcutRegistered { Text("Conversation shortcut unavailable. Use the notch or menu.").foregroundStyle(Color(nsColor: IslandDesignTokens.warning)) }
                Button(coordinator.isRecordingHeld ? "Finish recording" : "Start recording manually", action: coordinator.toggleManualRecording)
                DisclosureGroup("Shortcut diagnostics") {
                    Text(coordinator.shortcutDiagnostics.summary).textSelection(.enabled)
                    Text(coordinator.shortcutDiagnostics.lastTransition).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    Button("Restart shortcut monitor", action: coordinator.retryShortcut)
                }
            }
        }
    }
    private var voice: some View {
        Group {
            SwiftUI.Section("Transcription") {
                Picker("Engine", selection: Binding(get: { coordinator.selectedProvider }, set: coordinator.selectTranscriptionProvider)) {
                    ForEach(VoiceProviderChoice.allCases) { Text($0.title).tag($0) }
                }.disabled(!coordinator.canChangeVoiceSettings)
                Text(coordinator.selectedProvider == .moonshine ? "Moonshine processes speech locally using its installed model." : coordinator.selectedProvider == .gemini ? "Microphone audio streams to Gemini while you speak." : "Audio excerpts are sent to Groq while you speak.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                if let warning = coordinator.voiceDisplay.warning { Text(warning).foregroundStyle(Color(nsColor: IslandDesignTokens.warning)) }
            }
            SwiftUI.Section("Spoken responses") {
                Picker("Provider", selection: Binding(get: { coordinator.selectedSpeechProvider }, set: coordinator.selectSpeechProvider)) {
                    ForEach(SpeechProviderChoice.allCases) { Text($0.title).tag($0) }
                }.disabled(!coordinator.canChangeVoiceSettings)
                if coordinator.selectedSpeechProvider == .kokoro {
                    Picker("Voice", selection: Binding(get: { coordinator.selectedKokoroVoice }, set: coordinator.selectVoice)) {
                        ForEach(KokoroVoice.allCases) { Text($0.title).tag($0) }
                    }.disabled(!coordinator.canChangeVoiceSettings)
                }
                Text("Voice requests speak automatically. Typed requests stay silent until you choose Speak. Local providers require their existing runtime and cached model.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                if let warning = coordinator.speechWarning { Text(warning).foregroundStyle(Color(nsColor: IslandDesignTokens.warning)) }
                if !coordinator.canChangeVoiceSettings { Text("Finish or stop current work before changing voice providers.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
            }
        }
    }
    private var access: some View {
        Group {
            SwiftUI.Section("Window context") {
                Toggle("Capture context for voice", isOn: $coordinator.attachWindowContext)
                Text(coordinator.sceneContextMessage).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                Button("Context Accessibility settings…", action: coordinator.showComputerUsePermissions)
                Button("Screen Recording settings…", action: coordinator.requestScreenRecording)
            }
            SwiftUI.Section("Computer use") {
                Toggle("Enable computer use", isOn: $coordinator.computerUseEnabled)
                Text(coordinator.computerUseStatus).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                ForEach(coordinator.computerUseApps, id: \.self) { identifier in
                    HStack {
                        Text(identifier).lineLimit(2)
                        Spacer()
                        Button { coordinator.removeComputerUseApp(identifier) } label: { Image(systemName: "minus.circle").frame(width: 32, height: 32) }
                            .help("Remove application").accessibilityLabel("Remove " + identifier).disabled(!coordinator.canConfigureComputerUse)
                    }
                }
                Button("Select application…", action: coordinator.selectComputerUseApp).disabled(!coordinator.canConfigureComputerUse)
                Button("Reconnect", action: coordinator.reconnectComputerUse).disabled(!coordinator.canConfigureComputerUse)
                Button("Helper permissions…", action: coordinator.showComputerUsePermissions)
                Text(ComputerUseInstallation.usesUpstream
                     ? (coordinator.computerUseApps.isEmpty ? "All applications are available through CuaDriver. Select an app to restrict the scope. Native actions request background delivery."
                        : "CuaDriver is restricted to the selected apps. Native actions request background delivery.")
                     : "Selected apps and macOS permissions are separate. Enabled requests can bring selected apps forward.")
                    .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
            }
            SwiftUI.Section("Execution access") {
                Text("Commands run within granted file and network access. Scratch is shared between chats. Computer-use access is managed separately above.")
                    .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                Button("Add file or folder…", action: coordinator.addPermission)
                if let error = coordinator.permissionStore.error {
                    Text(error).foregroundStyle(Color(nsColor: IslandDesignTokens.warning))
                }
            }
            SwiftUI.Section("This chat · until Companion quits") {
                let grants = coordinator.currentPermissionGrants.filter { if case .chat = $0.scope { true } else { false } }
                if grants.isEmpty { Text("No additional access").foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
                ForEach(grants) { permissionGrantRow($0) }
            }
            SwiftUI.Section("Always · all chats") {
                let grants = coordinator.currentPermissionGrants.filter { $0.scope == .always }
                if grants.isEmpty { Text("No saved access").foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
                ForEach(grants) { permissionGrantRow($0) }
            }
        }
    }
    private func permissionGrantRow(_ grant: ResourcePermissionGrant) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(grant.title)
                Text(grant.detail).foregroundStyle(Color(nsColor: SidePanelTokens.secondary)).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button { coordinator.revokePermission(grant.id) } label: { Image(systemName: "minus.circle").frame(width: 32, height: 32) }
                .help("Remove this grant; access from another listed grant may remain")
                .accessibilityLabel("Remove " + grant.scopeLabel + " access to " + grant.title)
        }
    }
    private var diagnostics: some View {
        Group {
            SwiftUI.Section("Interaction diagnostics") {
                Button("Copy latest interaction trace", action: coordinator.copyInteractionTrace)
                Button("Reveal diagnostic logs", action: coordinator.revealInteractionTrace)
                if coordinator.diagnosticCapture?.state == .capturing {
                    Label("Diagnostic capture active", systemImage: "record.circle").foregroundStyle(Color(nsColor: IslandDesignTokens.warning))
                    Button("Stop diagnostic capture", action: coordinator.stopDiagnosticCapture)
                } else { Button("Start diagnostic capture (15 minutes)", action: coordinator.startDiagnosticCapture) }
                Text("Starting content capture records interaction text and microphone audio. Ordinary diagnostic metadata is separate.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                Button("Export metadata") { coordinator.exportDiagnostics(includeContent: false) }
                Button("Export captured content") { coordinator.exportDiagnostics(includeContent: true) }
                Button("Delete captured content", role: .destructive, action: coordinator.deleteDiagnosticContent)
                if let message = coordinator.diagnosticMessage { Text(message).foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
            }
            SwiftUI.Section("Recovery") {
                Button("Reset runtime", action: coordinator.reset)
                Text("Stops current work and releases voice runtimes. Conversation history is retained.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
            }
        }
    }
}
