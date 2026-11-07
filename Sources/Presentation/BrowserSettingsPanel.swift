import AppKit
import SwiftUI

/// Browser pairing is an explicit decision made in Settings. It never reads
/// extension tokens from Chrome's private profile or the clipboard.
struct BrowserSettingsPanel: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var token = ""
    @State private var configured = false
    @State private var requireApproval = BrowserConnectionSecretStore.requiresTabApproval()
    @State private var statusMessage: String?
    @State private var showRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "globe").font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color(nsColor: SidePanelTokens.accent))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Playwright Extension").font(.headline)
                        Text("Chrome profile · Aryaveer (Default)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label(requireApproval ? "Manual approval" : (configured ? "Token saved" : "Approval needed"),
                          systemImage: "checkmark.shield")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Text("Connect Companion to your existing Chrome through Microsoft's official Playwright Extension. No isolated profile is required.")
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                Label("Choose which tab Companion can use", systemImage: "hand.raised")
                    .font(.system(size: 13, weight: .semibold))
                Toggle("Ask me to approve a tab in Chrome", isOn: $requireApproval)
                    .onChange(of: requireApproval) { _, required in
                        BrowserConnectionSecretStore.setRequiresTabApproval(required)
                        coordinator.reconnectComputerUse()
                    }
                    .accessibilityIdentifier("browser-require-tab-approval")
                Text("Recommended. The official Playwright extension shows an “Allow & select” picker when Companion connects. You choose the existing tab. No token is needed.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Choose a tab in Chrome") {
                    if coordinator.requestBrowserTabAccess() {
                        statusMessage = "Connection requested. In Chrome, choose a tab and click Allow & select."
                    } else {
                        statusMessage = "Enable Computer Use and start a Companion turn to choose a tab."
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!BrowserConnectionSecretStore.runtimeReady || !coordinator.computerUseEnabled)
                .accessibilityIdentifier("browser-choose-tab")
                Text("You can also ask Companion to use an existing Chrome tab. Manage approved tabs or disconnect clients in the Playwright extension's status page.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 9) {
                Text("Optional automatic reconnection token").font(.system(size: 12, weight: .semibold))
                SecureField(configured ? "Enter a new token to replace the saved one" : "Paste your Playwright extension token", text: $token)
                    .textFieldStyle(.roundedBorder)
                    .privacySensitive()
                    .accessibilityLabel("Playwright extension connection token")
                    .onSubmit(saveToken)
                Text("Only used when “Ask me to approve a tab” is off. A token bypasses the extension's connection approval dialog. It is stored in macOS Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(configured ? "Replace token" : "Save token", action: saveToken)
                        .buttonStyle(.borderedProminent)
                        .disabled(BrowserConnectionSecretStore.canonicalToken(token) == nil)
                    if configured {
                        Button("Remove token", role: .destructive) { showRemoval = true }
                    }
                    Spacer()
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 12))

            if let statusMessage {
                Text(statusMessage).font(.caption)
                    .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    .accessibilityIdentifier("browser-connection-status")
            }

            VStack(alignment: .leading, spacing: 7) {
                Label("Connection scope", systemImage: "hand.raised")
                    .font(.system(size: 12, weight: .semibold))
                Text("Approved tabs may contain signed-in sessions. The extension manages the connection and tab groups; this panel does not enforce website permissions.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Removing a saved token prevents new token-authenticated connections. It does not revoke an already-approved browser session until that session is disconnected.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: refresh)
        .confirmationDialog("Remove Playwright connection token?", isPresented: $showRemoval) {
            Button("Remove token", role: .destructive) { removeToken() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The token will be deleted from macOS Keychain. Existing browser sessions should be disconnected separately.")
        }
    }

    private func refresh() {
        requireApproval = BrowserConnectionSecretStore.requiresTabApproval()
        do {
            configured = try BrowserConnectionSecretStore().readToken() != nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func saveToken() {
        do {
            try BrowserConnectionSecretStore().saveToken(token)
            token = ""
            configured = true
            statusMessage = BrowserConnectionSecretStore.runtimeReady
                ? (requireApproval
                    ? "Token saved, but manual tab approval remains enabled."
                    : "Token saved. Companion can use it for the next connection.")
                : "Token saved. The Playwright-enabled runtime must be installed for browser pairing. Ordinary native CUA remains available."
            coordinator.reconnectComputerUse()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func removeToken() {
        do {
            try BrowserConnectionSecretStore().deleteToken()
            token = ""
            configured = false
            statusMessage = "Saved token removed. Disconnect any existing browser session to revoke its current access."
            coordinator.reconnectComputerUse()
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
