import SwiftUI

/// The same managed ElevenLabs account is shared by Voice and the APIs tab.
/// The key never enters SwiftUI persistence or gets displayed after saving.
struct ElevenLabsVoiceSettings: View {
    @ObservedObject var account: ElevenLabsAccount
    let canChange: Bool
    let onVoiceChange: () -> Void
    let onManageKey: () -> Void
    @State private var showVoiceBrowser = false

    private var selectedVoiceName: String {
        account.voices.first(where: { $0.id == account.selectedVoiceID })?.name
            ?? "Current voice"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(account.hasKey ? "ElevenLabs connected" : "ElevenLabs API key required",
                      systemImage: account.hasKey ? "checkmark.shield" : "key")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button(account.hasKey ? "Manage key" : "Add API key", action: onManageKey)
                    .disabled(!canChange)
            }
            if account.hasKey {
                HStack {
                    Text("Voice").font(.system(size: 12))
                    Spacer()
                    Button { showVoiceBrowser = true } label: {
                        HStack(spacing: 8) {
                            Text(selectedVoiceName).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(.system(size: 12))
                        .frame(maxWidth: 225, alignment: .trailing)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Choose ElevenLabs voice")
                    .disabled(!canChange)
                }
                if account.voices.isEmpty {
                    Text("Open Voice to load the voices available to your ElevenLabs account.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message = account.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: account.hasKey) {
            if account.hasKey && account.voices.isEmpty { await account.refreshVoices() }
        }
        .sheet(isPresented: $showVoiceBrowser) {
            ElevenLabsVoiceSelectionView(account: account, canChange: canChange) { id in
                account.selectVoice(id)
                onVoiceChange()
            }
        }
    }
}

/// Mirrors Phonon's searchable selection sheet, but intentionally never
/// synthesizes or previews ElevenLabs audio (metadata requests only).
struct ElevenLabsVoiceSelectionView: View {
    @ObservedObject var account: ElevenLabsAccount
    let canChange: Bool
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    static func matching(_ voices: [ElevenLabsVoice], query: String) -> [ElevenLabsVoice] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return voices }
        return voices.filter { $0.name.localizedStandardContains(term) }
    }

    private var filtered: [ElevenLabsVoice] {
        Self.matching(account.voices, query: search)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ElevenLabs voices").font(.title3.weight(.semibold))
                    Text("\(account.voices.count) voices available to your account")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search voices by name", text: $search)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search ElevenLabs voices")
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear voice search")
                }
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))

            HStack(spacing: 8) {
                Text("Select a voice without generating audio.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await account.refreshVoices() }
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain)
                    .help("Refresh ElevenLabs voices")
                    .accessibilityLabel("Refresh ElevenLabs voice list")
                    .disabled(account.loadingVoices || !account.hasKey)
                if account.loadingVoices { ProgressView().controlSize(.small) }
            }

            if let message = account.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if !filtered.isEmpty {
                        Text("Available voices · \(filtered.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                        ForEach(filtered) { voice in
                            Button {
                                guard canChange else { return }
                                onSelect(voice.id)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Text(voice.name).font(.system(size: 13, weight: .medium))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if voice.id == account.selectedVoiceID {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.tint)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .background(voice.id == account.selectedVoiceID
                                            ? Color.accentColor.opacity(0.10) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canChange)
                            .accessibilityLabel("Select ElevenLabs voice \(voice.name)")
                            .accessibilityAddTraits(voice.id == account.selectedVoiceID
                                                    ? .isSelected : [])
                        }
                    } else {
                        Text(account.loadingVoices ? "Loading voices…" :
                             (search.isEmpty ? "No voices loaded. Refresh the list or check your API key."
                                             : "No matching voices."))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(5)
            }
        }
        .padding(20)
        .frame(width: 510, height: 580)
        .task {
            if account.hasKey && account.voices.isEmpty {
                await account.refreshVoices()
            }
        }
    }
}

struct ElevenLabsAPISettings: View {
    @ObservedObject var account: ElevenLabsAccount
    var openEditor: () -> Void
    var onRemoval: () -> Void
    @State private var confirmRemoval = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ElevenLabs").font(.headline)
                    Text("Text-to-speech · \(account.hasKey ? "Key saved securely in Keychain" : "No API key saved")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(account.hasKey ? "Change key" : "Add key", action: openEditor)
                    .accessibilityLabel(account.hasKey ? "Replace ElevenLabs API key" : "Add ElevenLabs API key")
            }
            if account.hasKey {
                HStack {
                    Button("Refresh voices") { Task { await account.refreshVoices() } }
                        .disabled(account.loadingVoices)
                    if account.loadingVoices { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Remove key", role: .destructive) { confirmRemoval = true }
                }
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
            Text("The API key is never displayed after saving. Removing it disables ElevenLabs speech, but leaves Phonon and other API connections intact.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 12))
        .confirmationDialog("Remove ElevenLabs API key?", isPresented: $confirmRemoval) {
            Button("Remove key", role: .destructive) {
                do { try account.removeKey(); onRemoval(); failure = nil }
                catch { failure = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The credential will be deleted from macOS Keychain.")
        }
    }
}

struct ElevenLabsKeyEditor: View {
    @ObservedObject var account: ElevenLabsAccount
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: "key.fill").font(.title2)
                Text(account.hasKey ? "Replace ElevenLabs API key" : "Connect ElevenLabs")
                    .font(.title3.weight(.semibold))
            }
            Text("Enter the API key from your ElevenLabs account. It will be stored in macOS Keychain, not in application preferences or the project.")
                .foregroundStyle(.secondary)
            SecureField("ElevenLabs API key", text: $key)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("New ElevenLabs API key")
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save API key") {
                    do {
                        try account.saveKey(key)
                        key = ""
                        onSaved()
                        dismiss()
                        Task { await account.refreshVoices() }
                    } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 410)
    }
}
