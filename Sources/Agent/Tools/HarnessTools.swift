import Foundation

struct HarnessFunctionCall: Sendable {
    let id: String
    let name: String
    let arguments: String

    func response(_ text: String) -> JSONValue {
        .object(["type": .string("function_call_output"), "call_id": .string(id), "output": .string(text)])
    }
}

/// One registration point. Hosted tools have no local executor.
enum HarnessTools {
    static let definitions: [JSONValue] = [HarnessCommandTool.definition, HarnessCommandJobTool.definition, HarnessImageTool.definition,
        HarnessClipboardTool.definition, HarnessOpenTool.definition, .object(["type": .string("web_search")])]
    /// The tools that act on the Mac itself and run through `HarnessHostTools`.
    static let hostToolNames: Set<String> = [HarnessClipboardTool.name, HarnessOpenTool.name]
}
