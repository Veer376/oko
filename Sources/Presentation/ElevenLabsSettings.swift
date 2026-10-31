import SwiftUI

/// The same managed ElevenLabs account is shared by Voice and the APIs tab.
/// The key never enters SwiftUI persistence or gets displayed after saving.
struct ElevenLabsVoiceSettings: View {
    @ObservedObject var account: ElevenLabsAccount
    let canChange: Bool
    let onVoiceChange: () -> Void
    let onManageKey: () -> Void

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
                    Picker("ElevenLabs voice", selection: Binding(
                        get: { account.selectedVoiceID },
                        set: { id in onVoiceChange(); account.selectVoice(id) }
                    )) {
                        if !account.voices.contains(where: { $0.id == account.selectedVoiceID }) {
                            Text("Current voice · \(account.selectedVoiceID)").tag(account.selectedVoiceID)
                        }
                        ForEach(account.voices) { voice in
                            Text(voice.name).tag(voice.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 225)
                    .disabled(!canChange || account.voices.isEmpty)
                }
                HStack {
                    Button {
                        Task { await account.refreshVoices() }
                    } label: {
                        Label("Refresh voices", systemImage: "arrow.clockwise")
                    }
                    .disabled(account.loadingVoices)
                    if account.loadingVoices { ProgressView().controlSize(.small) }
                }
                if account.voices.isEmpty {
                    Text("Refresh to load the voices available to your ElevenLabs account.")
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
