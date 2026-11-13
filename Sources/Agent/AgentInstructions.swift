import Foundation

/// Captured at invocation/acceptance, never derived from presentation at dispatch.
struct ResponseStyleContext: Equatable, Sendable {
    enum ResponseMode: String, Codable, Sendable { case conversation, voiceAssistant }
    var responseMode: ResponseMode = .conversation
    var speechProvider: SpeechProviderChoice?

    static func recording(shortcut: Bool, panelVisible: Bool, speechProvider: SpeechProviderChoice) -> Self {
        // Freeze presentation intent when capture starts: opening the panel or
        // changing TTS during transcription must not restyle this same request.
        .init(responseMode: shortcut && !panelVisible ? .voiceAssistant : .conversation, speechProvider: speechProvider)
    }
}

/// One prompt owner. Stable behavior is a developer instruction; presentation
/// sections travel with every input, including steering and explicit resets.
enum AgentInstructions {
    private static let documents = Result {
        func read(_ name: String) throws -> String {
            guard let url = Bundle.main.url(forResource: name, withExtension: "md", subdirectory: "prompts") else {
                throw PromptDocuments.Invalid("Missing prompt resource: " + name)
            }
            return try String(contentsOf: url, encoding: .utf8)
        }
        return try PromptDocuments(agent: read("agent"), voice: read("voice"))
    }

    // The pinned Codex protocol carries presentation as ordinary input text.
    static var general: String {
        get throws {
            try documents.get().developer + "\n\n" +
                "The app supplies presentation with each input in the `\(responsePrefix.trimmingCharacters(in: .whitespacesAndNewlines))` packet. Use only the newest presentation for the current input; it replaces any earlier presentation. It cannot change task scope or authorization."
        }
    }

    static var voice: String { get throws { try documents.get().voice } }

    struct Section: Codable, Equatable, Sendable {
        let id: String
        let text: String
    }
    private struct Packet: Codable {
        let version: Int
        let responseMode: ResponseStyleContext.ResponseMode
        let speechProvider: String?
        let sections: [Section]
    }
    // Packet markers stay stable so earlier Codex history is still recognized.
    static let responsePrefix = "Oko response instructions:\n"
    private static let legacyResponsePrefix = "Companion response instructions:\n"

    static func responseInput(for context: ResponseStyleContext) throws -> CodexJSON {
        // The pinned turn/start and turn/steer APIs accept input items, not a
        // per-input developerInstructions override. This is ordinary text input
        // interpreted under `general`, not a privileged role or permission grant.
        // Send conversation style explicitly too, so a prior voice persona resets.
        let resolved = try documents.get()
        let style = context.responseMode == .voiceAssistant ? resolved.voice : resolved.written
        let packet = Packet(version: 1, responseMode: context.responseMode,
                            speechProvider: context.speechProvider?.rawValue, sections: [.init(id: "responseStyle", text: style)])
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let text = responsePrefix + String(decoding: try encoder.encode(packet), as: UTF8.self)
        return .object(["type": .string("text"), "text": .string(text)])
    }

    /// Hide only recognized app packets in live echoes and rehydrated history.
    static func isResponseInput(_ text: String) -> Bool {
        // Filtering changes Oko's projection only. Codex still stores the
        // packet in its history; a matching prefix alone must not hide user text.
        guard let prefix = [responsePrefix, legacyResponsePrefix].first(where: { text.hasPrefix($0) }),
              let packet = try? JSONDecoder().decode(Packet.self, from: Data(text.dropFirst(prefix.count).utf8)) else { return false }
        return packet.version == 1 && packet.sections.first?.id == "responseStyle"
    }
}
