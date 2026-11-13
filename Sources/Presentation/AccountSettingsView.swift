import AppKit
import SwiftUI

/// Oko identity and third-party Codex identity are intentionally separate.
struct AccountSettingsView: View {
    @ObservedObject var account: CodexAccountStore
    @State private var page: Page = .overview
    @State private var confirmation: Confirmation?

    private enum Page { case overview, codex, okoSignIn, okoSignUp }
    init(account: CodexAccountStore, showCodexDetails: Bool = false) {
        self.account = account
        _page = State(initialValue: showCodexDetails ? .codex : .overview)
    }
    private enum Confirmation: String, Identifiable {
        case switchAccount, signOut
        var id: String { rawValue }
    }
    private var ink: Color { Color(nsColor: SidePanelTokens.ink) }
    private var secondary: Color { Color(nsColor: SidePanelTokens.secondary) }
    private var line: Color { Color(nsColor: SidePanelTokens.line) }
    private var soft: Color { Color(nsColor: SidePanelTokens.soft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch page {
            case .overview: overview
            case .codex: codexDetails
            case .okoSignIn: okoForm(signUp: false)
            case .okoSignUp: okoForm(signUp: true)
            }
        }
        .foregroundStyle(ink)
        .tint(Color(nsColor: SidePanelTokens.controlTint))
        .frame(maxWidth: 560, alignment: .leading)
        .onAppear { account.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .codexAccountChanged)) { _ in account.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in account.refresh() }
        .confirmationDialog(
            confirmation == .switchAccount ? "Switch Codex account?" : "Sign out of Codex?",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible
        ) {
            if confirmation == .switchAccount {
                Button("Sign out and choose another account") { confirmation = nil; account.signIn(switching: true) }
            } else {
                Button("Sign out", role: .destructive) { confirmation = nil; account.signOut() }
            }
            Button("Cancel", role: .cancel) { confirmation = nil }
        } message: {
            Text("Only \(AppBrand.displayName)'s isolated Codex connection changes. Your normal Codex CLI remains signed in. Finish active work before switching.")
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Your \(AppBrand.displayName) identity is separate from connected services.")
                .font(.system(size: 12)).foregroundStyle(secondary)
            heading(AppBrand.displayName.uppercased())
            pane {
                HStack(spacing: 12) {
                    avatar("person.crop.circle", tint: secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(AppBrand.displayName) account").fontWeight(.semibold)
                        Text("Coming soon · Not configured").font(.system(size: 11)).foregroundStyle(secondary)
                    }
                }
                description("Future cloud features will use this account. The app continues to work locally without one.")
                HStack(spacing: 9) {
                    Button("Sign in") { page = .okoSignIn }.buttonStyle(AccountActionStyle(primary: true))
                    Button("Create account") { page = .okoSignUp }.buttonStyle(AccountActionStyle(primary: false))
                }
                description("Preview only · \(AppBrand.displayName) authentication is not yet configured.")
            }
            heading("CONNECTED INTEGRATIONS")
            pane {
                HStack(spacing: 11) {
                    avatar("chevron.left.forwardslash.chevron.right", tint: ink)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Codex").fontWeight(.semibold)
                        Text("OpenAI · ChatGPT authentication").font(.system(size: 11)).foregroundStyle(secondary)
                    }
                    Spacer(minLength: 5)
                    statusLabel
                }
                if account.requiresSignIn {
                    reconnectControls
                } else if let snapshot = account.snapshot, snapshot.connected {
                    Divider()
                    Text(snapshot.email ?? "Account email unavailable")
                        .font(.system(size: 12)).textSelection(.enabled)
                    Text("\((snapshot.plan ?? "Unknown").capitalized) plan")
                        .font(.system(size: 11)).foregroundStyle(secondary)
                    if let window = snapshot.primary {
                        quotaBar(window)
                    }
                } else if account.snapshot != nil {
                    description("Connect a ChatGPT account to run Codex within \(AppBrand.displayName).")
                } else {
                    description(account.isRefreshing ? "Checking Codex connection…" : "Codex account status has not been loaded.")
                }
                if !account.requiresSignIn {
                    HStack {
                        Button(account.snapshot?.connected == true ? "Manage integration" : "View integration") {
                            page = .codex
                            account.refresh()
                        }.buttonStyle(AccountActionStyle(primary: true))
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(secondary)
                    }
                }
            }
            description("API keys and model providers are managed in APIs, outside your app account.")
        }
    }

    private var codexDetails: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button { page = .overview } label: {
                Label("Account", systemImage: "chevron.left")
            }.buttonStyle(.plain).foregroundStyle(Color(nsColor: SidePanelTokens.accent))
            HStack(spacing: 12) {
                avatar("chevron.left.forwardslash.chevron.right", tint: ink)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Codex").font(.system(size: 21, weight: .medium))
                    Text("OpenAI integration").font(.system(size: 11)).foregroundStyle(secondary)
                }
                Spacer(minLength: 5)
                statusLabel
            }
            if account.requiresSignIn {
                pane { reconnectControls }
            } else if let snapshot = account.snapshot, snapshot.connected {
                heading("ACCOUNT DETAILS")
                pane {
                    detailRow("Email", snapshot.email ?? "Unavailable")
                    detailRow("Subscription", (snapshot.plan ?? "Unknown").capitalized)
                    detailRow("Authentication", snapshot.authType == "chatgpt" ? "ChatGPT" : snapshot.authType ?? "Unknown")
                    detailRow("Environment", "\(AppBrand.displayName) Codex")
                }
                heading("USAGE LIMITS")
                pane {
                    HStack {
                        Text("Codex allowance").fontWeight(.semibold)
                        Spacer(minLength: 8)
                        Button { account.refresh() } label: {
                            if account.isRefreshing { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.clockwise") }
                        }
                        .buttonStyle(.borderless)
                        .help("Refresh account and usage")
                        .accessibilityLabel("Refresh Codex account and usage")
                        .disabled(account.isRefreshing || account.isChangingAccount)
                    }
                    if let primary = snapshot.primary { quotaBar(primary) }
                    if let secondary = snapshot.secondary { quotaBar(secondary) }
                    if snapshot.primary == nil && snapshot.secondary == nil {
                        description("Codex did not return a usage window for this account.")
                    }
                    if let credits = snapshot.credits { detailRow("Credits", credits) }
                    Text("Updated \(snapshot.fetchedAt, style: .time)")
                        .font(.system(size: 10)).foregroundStyle(secondary)
                    if let warning = snapshot.usageWarning { description(warning) }
                }
                heading("USAGE ACTIVITY")
                pane {
                    if let tokens = snapshot.lifetimeTokens {
                        detailRow("Lifetime tokens", tokens.formatted())
                    }
                    detailRow("Daily activity", snapshot.dailyBucketCount.map { "\($0) available buckets" } ?? "Unavailable")
                    description("Usage statistics are provided by Codex for the connected account.")
                }
                heading("CONNECTION")
                pane {
                    HStack(spacing: 10) {
                        Button("Switch account") { confirmation = .switchAccount }
                            .buttonStyle(AccountActionStyle(primary: true))
                        Button("Sign out", role: .destructive) { confirmation = .signOut }
                            .buttonStyle(AccountActionStyle(primary: false))
                    }.disabled(account.isChangingAccount || account.isAwaitingLogin)
                    description("Account switching opens Codex's secure browser sign-in. Local conversation records are not deleted.")
                }
            } else if account.snapshot != nil {
                pane {
                    Text("Codex is not connected").fontWeight(.semibold)
                    description("Sign in to a ChatGPT account through Codex to use it in \(AppBrand.displayName).")
                    Button("Connect with ChatGPT") { account.signIn() }
                        .buttonStyle(AccountActionStyle(primary: true))
                        .disabled(account.isChangingAccount || account.isAwaitingLogin)
                }
            } else {
                pane {
                    Text("Codex account status").fontWeight(.semibold)
                    description(account.isRefreshing ? "Checking your Codex connection…" : "Account details could not be loaded yet.")
                    Button("Retry") { account.refresh() }
                        .buttonStyle(AccountActionStyle(primary: false))
                        .disabled(account.isRefreshing || account.isChangingAccount)
                }
            }
            if !account.requiresSignIn && account.isRefreshing && account.snapshot == nil {
                ProgressView("Reading Codex account…").controlSize(.small)
            }
            if !account.requiresSignIn && account.isAwaitingLogin {
                Label("Waiting for browser sign-in", systemImage: "network")
                    .font(.system(size: 11)).foregroundStyle(secondary)
            }
            if !account.requiresSignIn, let error = account.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(Color(nsColor: SidePanelTokens.error))
                if account.snapshot != nil {
                    description("Last successful account information is retained above and may be outdated.")
                }
            }
            if !account.requiresSignIn, let message = account.message { description(message) }
        }
    }

    @ViewBuilder private var reconnectControls: some View {
        if account.isChangingAccount {
            ProgressView("Opening sign-in…").controlSize(.small)
        } else if account.isAwaitingLogin {
            description("Finish signing in to ChatGPT in your browser. This page will update automatically.")
        } else {
            description(account.error ?? account.message ?? "Sign in to ChatGPT again to restore Codex access.")
            Button("Reconnect to ChatGPT") { account.signIn() }
                .buttonStyle(AccountActionStyle(primary: true))
        }
    }

    private func okoForm(signUp: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { page = .overview } label: { Label("Account", systemImage: "chevron.left") }
                .buttonStyle(.plain).foregroundStyle(Color(nsColor: SidePanelTokens.accent))
            Text(signUp ? "Create \(AppBrand.displayName) account" : "Sign in to \(AppBrand.displayName)")
                .font(.system(size: 19, weight: .medium))
            description("Coming soon · Local features work without this account.")
            pane {
                if signUp { placeholderField("Name", placeholder: "Your name") }
                placeholderField("Email address", placeholder: "you@example.com")
                placeholderField("Password", placeholder: "••••••••")
                Button(signUp ? "Create account" : "Sign in") { }
                    .buttonStyle(AccountActionStyle(primary: true)).disabled(true)
                Button(signUp ? "Already have an account? Sign in" : "Create an account") {
                    page = signUp ? .okoSignIn : .okoSignUp
                }.buttonStyle(.plain)
                    .foregroundStyle(Color(nsColor: SidePanelTokens.accent))
            }
            description("These controls are a nonfunctional preview; no credentials are collected.")
        }
    }

    private func placeholderField(_ label: String, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 11, weight: .medium))
            Text(placeholder).foregroundStyle(secondary).padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(soft, in: RoundedRectangle(cornerRadius: 7))
        }
    }
    private var statusLabel: some View {
        let connected = !account.requiresSignIn && account.snapshot?.connected == true
        let unknown = account.snapshot == nil
        let signingIn = account.isChangingAccount || account.isAwaitingLogin
        let tint = account.requiresSignIn && !signingIn ? Color(nsColor: SidePanelTokens.error) : connected ? .green : secondary
        return HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(account.requiresSignIn ? (signingIn ? "Signing in…" : "Sign-in required") :
                 unknown ? (account.isRefreshing ? "Checking" : "Unknown") : connected ? "Connected" : "Not connected")
        }.font(.system(size: 10, weight: .medium))
            .foregroundStyle(tint)
    }
    private func quotaBar(_ window: CodexAccountSnapshot.Window) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(window.title).fontWeight(.medium)
                Spacer()
                Text("\(Int(window.usedPercent.rounded()))% used").fontWeight(.semibold)
            }.font(.system(size: 11))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(soft)
                    Capsule().fill(Color(nsColor: SidePanelTokens.accent))
                        .frame(width: max(0, geo.size.width * window.usedPercent / 100))
                }
            }.frame(height: 7)
            HStack {
                Text("\(Int((100 - window.usedPercent).rounded()))% remaining")
                Spacer()
                if let reset = window.resetsAt { Text("Resets \(reset, style: .relative)") }
            }.font(.system(size: 10)).foregroundStyle(secondary)
        }
    }
    private func avatar(_ icon: String, tint: Color) -> some View {
        Image(systemName: icon).font(.system(size: 17, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(soft, in: RoundedRectangle(cornerRadius: 10))
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 10, weight: .semibold))
            .foregroundStyle(secondary).accessibilityAddTraits(.isHeader)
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
