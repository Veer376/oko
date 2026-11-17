import Foundation

struct HarnessFunctionCall: Sendable {
    let id: String
    let name: String
    let arguments: String

    func response(_ text: String) -> CodexJSON {
        .object(["type": .string("function_call_output"), "call_id": .string(id), "output": .string(text)])
    }
}

/// One registration point. Hosted tools have no local executor.
enum HarnessTools {
    static let definitions: [CodexJSON] = [HarnessCommandTool.definition, .object(["type": .string("web_search")])]
}
