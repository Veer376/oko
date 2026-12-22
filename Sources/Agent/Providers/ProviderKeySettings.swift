import Combine
import Foundation

/// What Settings and the first start show and do for one company's API key. A key is checked
/// with the company before it is saved; one it refuses is not stored. When the check brings no
/// answer the key is saved anyway and the note says so, so a request shows the real result later.
@MainActor
final class ProviderKeySettings: ObservableObject, Identifiable {
    struct Note: Equatable {
        let text: String
        let isError: Bool
    }

    let provider: KeyedProvider
    @Published private(set) var hasKey: Bool
    @Published private(set) var isChecking = false
    @Published private(set) var note: Note?

    private let store: ProviderKeyStore
    private let onChange: () -> Void

    init(_ provider: KeyedProvider, directory: URL = ProviderKeyStore.directory, onChange: @escaping () -> Void) {
        self.provider = provider
        store = ProviderKeyStore(provider, directory: directory)
        self.onChange = onChange
        hasKey = store.hasKey
    }

    func save(_ key: String) async {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ProviderKeyStore.isPlausible(key) else {
            note = .init(text: "That doesn’t look like an API key. Copy it again.", isError: true)
            return
        }
        isChecking = true; note = nil
        let result = await provider.check(key)
        isChecking = false
        if result == .rejected {
            note = .init(text: "\(provider.name) didn’t accept this key. Copy it again.", isError: true)
            return
        }
        do { try store.save(key) } catch {
            note = .init(text: "Oko couldn’t save the key.", isError: true)
            return
        }
        hasKey = true
        note = .init(text: result == .accepted ? "Key saved. \(provider.name) models are in General → Model."
                     : "Key saved, but Oko couldn’t check it with \(provider.company).", isError: false)
        onChange()
    }

    func remove() {
        do { try store.remove() } catch {
            note = .init(text: "Oko couldn’t remove the key.", isError: true)
            return
        }
        hasKey = false
        note = .init(text: "Key removed.", isError: false)
        onChange()
    }
}
