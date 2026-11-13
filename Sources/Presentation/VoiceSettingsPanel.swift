import SwiftUI

/// A focused Voice settings surface. All durable state remains on AppCoordinator;
/// these controls are merely presentation, not a second provider configuration.
struct VoiceSettingsPanel: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var account: ElevenLabsAccount
    let openPhononVoices: () -> Void
    let manageElevenLabsKey: () -> Void

    @State private var showElevenLabsVoices = false

    init(coordinator: AppCoordinator, openPhononVoices: @escaping () -> Void,
         manageElevenLabsKey: @escaping () -> Void) {
        self.coordinator = coordinator
        self.account = coordinator.elevenLabsAccount
        self.openPhononVoices = openPhononVoices
        self.manageElevenLabsKey = manageElevenLabsKey
    }

    private var onDevice: Bool { coordinator.selectedProvider.isLocal }
    private var elevenLabs: Bool { coordinator.selectedSpeechProvider == .elevenLabs }
    private var canChange: Bool { coordinator.canChangeVoiceSettings }

    var body: some View {
        VStack(alignment: .leading, spacing: 25) {
            Text("Choose how \(AppBrand.displayName) listens and responds.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 11) {
                sectionHeading("Listening", detail: "Voice input")
                settingsCard {
                    settingRow("Transcription",
                               hint: onDevice ? "Private, on-device recognition" : "Cloud speech recognition") {
                        selectionMenu(
                            title: coordinator.selectedProvider.title,
                            accessibilityLabel: "Transcription model"
                        ) {
                            ForEach(VoiceProviderChoice.allCases) { provider in
                                Button(provider.title) { coordinator.selectTranscriptionProvider(provider) }
                            }
                        }
                        .disabled(!canChange)
                    }
                    if onDevice {
                        cardDivider
                        settingRow("Live transcription",
                                   hint: coordinator.localLiveTranscription
                                    ? "Updates as you speak · model stays ready for 30 seconds"
                                    : "Transcribes when recording ends · releases memory sooner") {
                            Toggle("Live transcription", isOn: Binding(
                                get: { coordinator.localLiveTranscription },
                                set: coordinator.setLocalLiveTranscription
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(!canChange)
                            .accessibilityHint("Shows provisional words and keeps the local model warm briefly")
                        }
                    }
                    if coordinator.selectedProvider.supportsVocabulary {
                        cardDivider
                        vocabularyHints
                    }
                }
                if onDevice && !LocalASRPaths.installed(coordinator.selectedProvider,
                                                        live: coordinator.localLiveTranscription) {
                    helpLine("Model setup required. Run scripts/voice/setup-local-asr.sh.", warning: true)
                }
                if let warning = coordinator.voiceDisplay.warning {
                    helpLine(warning, warning: true)
                }
            }

            VStack(alignment: .leading, spacing: 11) {
                sectionHeading("Speaking", detail: "Spoken responses")
                settingsCard {
                    settingRow("Voice engine",
                               hint: elevenLabs ? "ElevenLabs · Cloud synthesis" : "Phonon · Private, on-device") {
                        selectionMenu(
                            title: coordinator.selectedSpeechProvider.title,
                            accessibilityLabel: "Speech provider"
                        ) {
                            ForEach(SpeechProviderChoice.allCases) { provider in
                                Button(provider.title) { coordinator.selectSpeechProvider(provider) }
                            }
                        }
                        .disabled(!canChange)
                    }
                    cardDivider
                    settingRow("Voice", hint: voiceHint) {
                        Button {
                            if elevenLabs { showElevenLabsVoices = true }
                            else { openPhononVoices() }
                        } label: {
                            menuLabel(voiceName)
                        }
                        .buttonStyle(.plain)
                        .disabled(!canChange || (elevenLabs && !account.hasKey))
                        .accessibilityLabel("Choose \(elevenLabs ? "ElevenLabs" : "Phonon") voice")
                        .help(elevenLabs ? "Browse ElevenLabs voices" : "Browse and preview Phonon voices")
                    }
                    if elevenLabs {
                        cardDivider
                        settingRow("API connection",
                                   hint: account.hasKey ? "Stored securely in macOS Keychain" : "Add a key to use ElevenLabs") {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(account.hasKey ? Color.green : Color.orange)
                                    .frame(width: 6, height: 6)
                                Text(account.hasKey ? "Key saved" : "Not set")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Button(account.hasKey ? "Manage" : "Add key", action: manageElevenLabsKey)
                                    .buttonStyle(.borderless)
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                    }
                }
                if elevenLabs, let message = account.message {
                    helpLine(message, warning: true)
                }
                if let warning = coordinator.speechWarning {
                    helpLine(warning, warning: true)
                }
                if !canChange {
                    helpLine("Finish or stop the current interaction before changing voices.")
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                Text("Voice requests speak automatically. Typed replies stay silent until you choose Speak.")
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.secondary)
            .padding(.top, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.65)).frame(height: 1) }
        }
        .sheet(isPresented: $showElevenLabsVoices) {
            ElevenLabsVoiceSelectionView(account: account, canChange: canChange) { id in
                account.selectVoice(id)
                coordinator.selectedElevenLabsVoiceChanged()
            }
        }
        .task(id: account.hasKey) {
            if elevenLabs && account.hasKey && account.voices.isEmpty {
                await account.refreshVoices()
            }
        }
    }

    private var voiceName: String {
        guard elevenLabs else { return coordinator.selectedPhononVoice.title }
        return account.voices.first(where: { $0.id == account.selectedVoiceID })?.name
            ?? "Current voice"
    }

    private var voiceHint: String {
        if elevenLabs {
            return account.hasKey ? "Choose from the voices on your account" : "An API key is required"
        }
        return "\(PhononVoice.available.count) curated voices · local previews"
    }

    private func sectionHeading(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 10)
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.8)))
    }

    private var cardDivider: some View {
        Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.65))
            .frame(height: 1).padding(.horizontal, 15)
    }

    private func settingRow<Content: View>(_ title: String, hint: String,
                                           @ViewBuilder control: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Text(hint).font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 58)
        .padding(.horizontal, 15)
        .padding(.vertical, 6)
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 9) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .foregroundStyle(.primary)
        .padding(.horizontal, 11)
        .frame(width: 186, height: 34)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(Color(nsColor: .separatorColor)))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }

    private func selectionMenu<Content: View>(
        title: String, accessibilityLabel: String,
        @ViewBuilder items: () -> Content
    ) -> some View {
        Menu(content: items) {
            menuLabel(title)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(title)
    }

    private var vocabularyHints: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("Vocabulary hints").font(.system(size: 12, weight: .medium))
                Spacer()
                Text("\(LocalASRProvider.terms(coordinator.qwenVocabulary).count)/40")
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                if !coordinator.qwenVocabulary.isEmpty {
                    Button("Clear") { coordinator.setQwenVocabulary("") }
                        .buttonStyle(.borderless)
                        .disabled(!canChange)
                }
            }
            TextField("Names and technical terms, separated by commas",
                      text: Binding(get: { coordinator.qwenVocabulary },
                                    set: coordinator.setQwenVocabulary), axis: .vertical)
                .lineLimit(2...3)
                .textFieldStyle(.roundedBorder)
                .disabled(!canChange)
                .accessibilityLabel("Custom vocabulary for Qwen speech recognition")
            Text("Saved for both Qwen models · maximum 40 terms")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(15)
    }

    private func helpLine(_ text: String, warning: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(warning ? Color.orange : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
