import Combine
import Foundation

/// What Settings shows and does for the Claude API key. A key is checked with Anthropic before
/// it is saved; one the API refuses is not stored. When the check cannot reach Anthropic the
/// key is saved anyway and the note says so, so a request shows the real result later.
@MainActor
final class ClaudeKeySettings: ObservableObject {
    struct Note: Equatable {
        let text: String
        let isError: Bool
    }

    @Published private(set) var hasKey: Bool
    @Published private(set) var isChecking = false
    @Published private(set) var note: Note?

    private let store: ClaudeAPIKeyStore
    private let check: (String) async -> ClaudeAPI.KeyCheck
    private let onChange: () -> Void

    init(store: ClaudeAPIKeyStore, check: @escaping (String) async -> ClaudeAPI.KeyCheck = { await ClaudeAPI.check(key: $0) },
         onChange: @escaping () -> Void) {
        self.store = store
        self.check = check
        self.onChange = onChange
        hasKey = store.hasKey
    }

    func save(_ key: String) async {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ClaudeAPIKeyStore.isPlausible(key) else {
            note = .init(text: "That doesn't look like an API key. Copy it again from the Claude Console.", isError: true)
            return
        }
        isChecking = true; note = nil
        let result = await check(key)
        isChecking = false
        if result == .rejected {
            note = .init(text: "Claude didn't accept this key. Check it in the Claude Console.", isError: true)
            return
        }
        do { try store.save(key) } catch {
            note = .init(text: "Oko couldn't save the key.", isError: true)
            return
        }
        hasKey = true
        note = .init(text: result == .accepted ? "Key saved. Choose a Claude model in General → Model."
                     : "Key saved, but Oko couldn't reach Anthropic to check it.", isError: false)
        onChange()
    }

    func remove() {
        do { try store.remove() } catch {
            note = .init(text: "Oko couldn't remove the key.", isError: true)
            return
        }
        hasKey = false
        note = .init(text: "Key removed. Claude models are no longer offered.", isError: false)
        onChange()
    }
}
