import SwiftUI

/// One company's API key in Settings → Account: whether one is saved, a field to add it, and
/// a button to remove it.
struct ProviderKeyPane: View {
    @ObservedObject var key: ProviderKeySettings
    @State private var draft = ""

    private var provider: KeyedProvider { key.provider }
    private var secondary: Color { Color(nsColor: SidePanelTokens.secondary) }

    var body: some View {
        AccountPane {
            HStack(spacing: 11) {
                AccountAvatar(symbol: "key")
                VStack(alignment: .leading, spacing: 4) {
                    Text(provider.name).fontWeight(.semibold)
                    Text(key.hasKey ? "Using your \(provider.company) API key" : "Use \(provider.name) with your own API key")
                        .font(.system(size: 11)).foregroundStyle(secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(key.hasKey ? Color.green : secondary).frame(width: 6, height: 6)
                    Text(key.hasKey ? "Key saved" : "No key")
                }.font(.system(size: 10, weight: .medium))
                    .foregroundStyle(key.hasKey ? Color.green : secondary)
            }
            if key.hasKey {
                Button("Remove key", role: .destructive) { key.remove() }
                    .buttonStyle(AccountActionStyle(primary: false))
            } else {
                HStack(spacing: 10) {
                    SecretField(prompt: "\(provider.name) API key", text: $draft, color: SidePanelTokens.ink,
                                promptColor: SidePanelTokens.secondary.withAlphaComponent(0.6), onSubmit: save)
                        .padding(.horizontal, 9).frame(height: 30)
                        .background(Color(nsColor: SidePanelTokens.soft), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color(nsColor: SidePanelTokens.line), lineWidth: 1))
                    Button("Save key", action: save)
                        .buttonStyle(AccountActionStyle(primary: true))
                        .disabled(draft.isEmpty || key.isChecking)
                }
                AccountNote("\(provider.company) bills you for what you use. \(AppBrand.displayName) keeps the key in a file only you can read.")
                Link("Get a key", destination: provider.keyPage).font(.system(size: 12))
            }
            if let rule = provider.rule { AccountNote(rule) }
            if key.isChecking { ProgressView("Checking the key…").controlSize(.small) }
            if let note = key.note {
                if note.isError {
                    Label(note.text, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(Color(nsColor: SidePanelTokens.error))
                } else {
                    AccountNote(note.text)
                }
            }
        }
    }

    private func save() {
        guard !draft.isEmpty, !key.isChecking else { return }
        Task {
            await key.save(draft)
            if key.hasKey { draft = "" }
        }
    }
}
