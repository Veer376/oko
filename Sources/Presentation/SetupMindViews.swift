import IslandUI
import SwiftUI

/// The ways to give Oko a mind: a key or the ChatGPT account, as three equal tiles. The fastest
/// one is edged with setup's light and wears it as a pill.
struct SetupWays: View {
    let keys: [ProviderKeySettings]
    @ObservedObject var account: AccountStore
    let enterKey: (ProviderKeySettings) -> Void
    let connectChatGPT: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(keys.filter(\.provider.isFastest)) { keyTile($0) }
            chatGPT
            ForEach(keys.filter { !$0.provider.isFastest }) { keyTile($0) }
        }
    }

    private func keyTile(_ key: ProviderKeySettings) -> some View {
        Button { enterKey(key) } label: { SetupWayLabel(title: "\(key.provider.name) key", caption: "Paid by use") }
            .buttonStyle(SetupWayStyle(pill: key.provider.isFastest ? "Fastest" : nil))
    }

    /// Accounts Oko already knows are offered by name; without one, the tile opens the browser.
    @ViewBuilder private var chatGPT: some View {
        let checking = account.identityState == .unchecked || account.identityState == .checking
        let label = SetupWayLabel(title: "ChatGPT", caption: checking ? "Checking…" : "Uses your plan")
        let accounts = account.snapshot?.summary.accounts ?? []
        Group {
            if accounts.isEmpty {
                Button(action: connectChatGPT) { label }
            } else {
                Menu {
                    ForEach(accounts) { known in
                        Button(known.label) { account.signIn(registrationID: known.id) }
                    }
                    Divider()
                    Button("Add ChatGPT account or workspace") { account.signIn(adding: true) }
                } label: { label }
                    .menuStyle(.button).menuIndicator(.hidden)
            }
        }
        .buttonStyle(SetupWayStyle())
        .disabled(checking || account.isChangingAccount)
    }
}

private struct SetupWayLabel: View {
    let title: String
    let caption: String
    var body: some View {
        VStack(spacing: 3) {
            Text(title).font(SignatureTypography.font(size: 14.5, weight: .medium))
            Text(caption).font(SignatureTypography.font(size: 11.5)).opacity(0.62)
        }
        .lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 10)
    }
}

/// Owns its colors: the notch stays nonactivating, so a native bezel would look inactive.
private struct SetupWayStyle: ButtonStyle {
    var pill: String?
    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration, pill: pill) }

    private struct Tile: View {
        let configuration: ButtonStyleConfiguration
        let pill: String?
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
            let rest = pill == nil ? 0.09 : 0.15
            configuration.label
                .contentShape(shape)
                .background(.white.opacity(hovered && enabled ? rest + 0.08 : rest), in: shape)
                .overlay {
                    if pill == nil { shape.strokeBorder(.white.opacity(0.1), lineWidth: 1) }
                    else { shape.strokeBorder(SetupLight.gradient, lineWidth: 1.5) }
                }
                .overlay(alignment: .top) {
                    if let pill {
                        Text(pill).font(SignatureTypography.font(size: 11, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(SetupLight.gradient, in: Capsule())
                            .offset(y: -10)
                    }
                }
                .opacity(enabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
                .onHover { hovered = $0 }
                .animation(reduced ? nil : SignatureMotion.arrive(0.18), value: hovered)
                .animation(reduced ? nil : SignatureMotion.spring(0.3), value: configuration.isPressed)
        }
    }
}

/// The warm-to-cool light of the setup download line.
private enum SetupLight {
    static let gradient = LinearGradient(
        colors: [IslandDesignTokens.signatureDownloadWarm, IslandDesignTokens.signatureDownloadRose,
                 IslandDesignTokens.signatureDownloadViolet, IslandDesignTokens.signatureDownloadCool].map { Color(nsColor: $0) },
        startPoint: .leading, endPoint: .trailing)
}

/// Pastes one company's key into the card. The words above it come from the card.
struct SetupKeyEntry: View {
    let provider: KeyedProvider
    let busy: Bool
    let use: (String) -> Void
    let openKeyPage: () -> Void
    let back: () -> Void
    /// The panel takes the keyboard only while this field is on the card.
    let takeKeyboard: (Bool) -> Void
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                SecretField(prompt: "Paste your \(provider.name) key", text: $draft, color: .white,
                            promptColor: .white.withAlphaComponent(0.45), fontSize: 13, takesFocus: true, onSubmit: submit)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
                Button(action: submit) { Text("Use this key").padding(.horizontal, 12).padding(.vertical, 6) }
                    .buttonStyle(SignatureButtonStyle(.solid, cornerRadius: 16))
                    .disabled(draft.isEmpty || busy)
            }
            HStack(spacing: 24) {
                Button("Where do I get one?", action: openKeyPage)
                Button("Back", action: back).disabled(busy)
            }
            .buttonStyle(.plain).font(SignatureTypography.font(size: 12.5)).foregroundStyle(.white.opacity(0.7))
        }
        .onAppear { takeKeyboard(true) }
        .onDisappear { takeKeyboard(false) }
    }

    private func submit() {
        guard !draft.isEmpty, !busy else { return }
        use(draft)
        draft = ""
    }
}
