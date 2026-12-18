import AppKit
import SwiftUI

/// Shows the connected ChatGPT account and the Claude API key for Oko.
struct AccountSettingsView: View {
    @ObservedObject var account: AccountStore
    @ObservedObject var claude: ClaudeKeySettings
    @State private var claudeDraft = ""
    @State private var confirmingSignOut = false
    @AppStorage("Harness.planUsageNoticeAcknowledged") private var planNoticeAcknowledged = false
    @State private var showingPlanNotice = false

    private var ink: Color { Color(nsColor: SidePanelTokens.ink) }
    private var secondary: Color { Color(nsColor: SidePanelTokens.secondary) }
    private var line: Color { Color(nsColor: SidePanelTokens.line) }
    private var soft: Color { Color(nsColor: SidePanelTokens.soft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            chatGPTAccount
            claudeAccount
        }
        .foregroundStyle(ink)
        .tint(Color(nsColor: SidePanelTokens.controlTint))
        .frame(maxWidth: 560, alignment: .leading)
        .onAppear { account.refresh(); checkPlanNotice() }
        .onChange(of: account.identityState) { _, _ in checkPlanNotice() }
        .alert("You're using your ChatGPT plan", isPresented: $showingPlanNotice) {
            Button("Got it") { planNoticeAcknowledged = true }
        } message: {
            Text("Eligible AI requests in Oko use your ChatGPT plan. You can manage usage and app limits in ChatGPT Settings.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in account.refresh() }
        .confirmationDialog(
            "Sign out of ChatGPT in \(AppBrand.displayName)?",
            isPresented: $confirmingSignOut,
            titleVisibility: .visible
        ) {
            Button("Sign out", role: .destructive) { confirmingSignOut = false; account.signOut() }
            Button("Cancel", role: .cancel) { confirmingSignOut = false }
        } message: {
            Text("This stops the current answer and signs out of \(AppBrand.displayName)'s ChatGPT connection.")
        }
    }

    private func checkPlanNotice() {
        if account.identityState == .connected, !planNoticeAcknowledged { showingPlanNotice = true }
    }

    private var chatGPTAccount: some View {
        VStack(alignment: .leading, spacing: 18) {
            pane {
                HStack(spacing: 11) {
                    avatar("person.crop.circle", tint: ink)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ChatGPT").fontWeight(.semibold)
                        Text(account.snapshot?.summary.permitsInference == true ? "Using ChatGPT plan" : "Use your ChatGPT plan in \(AppBrand.displayName)")
                            .font(.system(size: 11)).foregroundStyle(secondary)
                    }
                    Spacer()
                    statusLabel
                }
                if let summary = account.snapshot?.summary {
                    if let active = summary.accounts.first(where: { $0.id == summary.activeID }) {
                        detailRow("Account", active.label)
                    }
                    if let model = summary.model { detailRow("Model", model.name) }
                    if summary.signedIn && !summary.permitsInference {
                        description("ChatGPT plan usage is disabled. Continue with ChatGPT to enable it.")
                    }
                }
                if account.isChangingAccount {
                    ProgressView("Updating connection…").controlSize(.small)
                } else if account.isAwaitingLogin {
                    description("Finish signing in to ChatGPT in your browser, then return to \(AppBrand.displayName).")
                    Button("Cancel sign-in") { account.cancelSignIn() }
                        .buttonStyle(AccountActionStyle(primary: false))
                } else {
                    HStack(spacing: 10) {
                        if account.identityState != .connected && account.snapshot?.summary.issue == nil {
                            Button("Continue with ChatGPT") { account.signIn() }
                                .buttonStyle(AccountActionStyle(primary: true))
                        }
                        if let summary = account.snapshot?.summary, !summary.accounts.isEmpty {
                            Menu("Choose account") {
                                ForEach(summary.accounts) { registration in
                                    Button(registration.label) { account.signIn(registrationID: registration.id) }
                                }
                                Divider()
                                Button("Add ChatGPT account or workspace") { account.signIn(adding: true) }
                            }
                            .menuStyle(.borderlessButton).fixedSize()
                        }
                        if account.snapshot?.summary.signedIn == true {
                            Button("Sign out", role: .destructive) { confirmingSignOut = true }
                                .buttonStyle(AccountActionStyle(primary: false))
                        }
                    }
                    description("Connecting an account starts a new chat.")
                }
                if let error = account.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(Color(nsColor: SidePanelTokens.error))
                    Button("Retry connection check") { account.refresh(includeDetails: false) }
                        .buttonStyle(AccountActionStyle(primary: false)).disabled(account.isRefreshing)
                }
                if let message = account.message { description(message) }
            }
            Link("Manage ChatGPT plan usage", destination: URL(string: "https://chatgpt.com/settings/usage")!)
                .font(.system(size: 12))
        }
    }

    private var claudeAccount: some View {
        pane {
            HStack(spacing: 11) {
                avatar("key", tint: ink)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Claude").fontWeight(.semibold)
                    Text(claude.hasKey ? "Using your Anthropic API key" : "Use Claude with your own Anthropic API key")
                        .font(.system(size: 11)).foregroundStyle(secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(claude.hasKey ? Color.green : secondary).frame(width: 6, height: 6)
                    Text(claude.hasKey ? "Key saved" : "No key")
                }.font(.system(size: 10, weight: .medium))
                    .foregroundStyle(claude.hasKey ? Color.green : secondary)
            }
            if claude.hasKey {
                Button("Remove key", role: .destructive) { claude.remove() }
                    .buttonStyle(AccountActionStyle(primary: false))
            } else {
                HStack(spacing: 10) {
                    SecureField("Claude API key", text: $claudeDraft)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12))
                        .onSubmit(saveClaudeKey)
                    Button("Save key", action: saveClaudeKey)
                        .buttonStyle(AccountActionStyle(primary: true))
                        .disabled(claudeDraft.isEmpty || claude.isChecking)
                }
                description("Requests are billed to your Anthropic account. \(AppBrand.displayName) keeps the key in a file only you can read.")
            }
            if claude.isChecking { ProgressView("Checking the key…").controlSize(.small) }
            if let note = claude.note {
                if note.isError {
                    Label(note.text, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(Color(nsColor: SidePanelTokens.error))
                } else {
                    description(note.text)
                }
            }
        }
    }

    private func saveClaudeKey() {
        let key = claudeDraft
        guard !key.isEmpty, !claude.isChecking else { return }
        Task {
            await claude.save(key)
            if claude.hasKey { claudeDraft = "" }
        }
    }

    private var statusLabel: some View {
        let connected = account.identityState == .connected
        let unknown = account.identityState == .unchecked || account.identityState == .checking
        let signingIn = account.isChangingAccount || account.isAwaitingLogin
        let tint = account.requiresSignIn && !signingIn ? Color(nsColor: SidePanelTokens.error) : connected ? .green : secondary
        return HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(account.requiresSignIn ? (signingIn ? "Signing in…" : "Sign-in required") :
                 unknown ? "Checking" : connected ? "Connected" : "Check required")
        }.font(.system(size: 10, weight: .medium))
            .foregroundStyle(tint)
    }
    private func avatar(_ icon: String, tint: Color) -> some View {
        Image(systemName: icon).font(.system(size: 17, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(soft, in: RoundedRectangle(cornerRadius: 10))
    }
    private func description(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).foregroundStyle(secondary).frame(width: 99, alignment: .leading)
            Text(value).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 11))
    }
    private func pane<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(line, lineWidth: 1)
            )
    }
}

/// Draw explicit label and fill contrast, independent of macOS control tint.
private struct AccountActionStyle: ButtonStyle {
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(nsColor: primary ? SidePanelTokens.onInk : SidePanelTokens.ink))
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .background(primary ? Color(nsColor: SidePanelTokens.accent) :
                        Color(nsColor: SidePanelTokens.soft), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7)
                .stroke(primary ? Color.clear : Color(nsColor: SidePanelTokens.line), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}
