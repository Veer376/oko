import AppKit
import SwiftUI

/// Browser pairing is an explicit decision made in Settings. It never reads
/// extension tokens from Chrome's private profile or the clipboard.
struct BrowserSettingsPanel: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var token = ""
    @State private var configured = false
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
                    Label(configured ? "Token saved" : "Not configured",
                          systemImage: configured ? "checkmark.circle" : "circle.dotted")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Text("Connect Companion to your existing Chrome through Microsoft's official Playwright Extension. No isolated profile is required.")
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 9) {
                Text("Extension connection token").font(.system(size: 12, weight: .semibold))
                SecureField(configured ? "Enter a new token to replace the saved one" : "Paste your Playwright extension token", text: $token)
                    .textFieldStyle(.roundedBorder)
                    .privacySensitive()
                    .accessibilityLabel("Playwright extension connection token")
                    .onSubmit(saveToken)
                Text("Copy the token from the Playwright Extension in Chrome. You can paste either the token or its PLAYWRIGHT_MCP_EXTENSION_TOKEN=… line. Only the token is stored in macOS Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(configured ? "Replace token" : "Save token & connect", action: saveToken)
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
                Text("This token can authorize browser automation, including signed-in sessions. Companion still needs a matching tab and an active computer-use session. Saving a token does not by itself verify a live connection.")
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
                ? "Token saved. Companion will use it at the next computer-use session; a successful browser operation confirms pairing."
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
