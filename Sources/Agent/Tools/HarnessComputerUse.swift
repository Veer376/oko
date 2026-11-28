import Foundation

struct HarnessComputerUseOutput {
    let response: JSONValue
    let item: JSONValue
    let cleanupConfirmed: Bool
    let hasImages: Bool
}

/// Responses function output supports text and image blocks. Keep the actual
/// pixels in model history; the native timeline carries a bounded description.
enum HarnessComputerUse {
    @MainActor static func execute(_ call: HarnessFunctionCall, bridge: ComputerUseBridge?,
                                    context: ResourcePermissionContext, diagnostic: DiagnosticContext?,
                                    refusal: String?, began: (JSONValue) -> Void) async -> HarnessComputerUseOutput {
        let reset = call.name == ComputerUseTools.names[1]
        let arguments = call.arguments.utf8.count <= 600 * 1024
            ? (try? JSONDecoder().decode(JSONValue.self, from: Data(call.arguments.utf8))) : nil
        let result: ScriptCellResult
        if let refusal {
            result = .init(failure: .init(.stopped, message: refusal + ". Nothing was dispatched."))
        } else if let bridge, let arguments {
            began(item(call, arguments: arguments, result: nil))
            result = await ComputerUseTools.execute(bridge, reset: reset, arguments: arguments,
                                                   context: context, diagnosticContext: diagnostic)
        } else {
            result = .init(failure: .init(.unavailable, message: "Computer use or its arguments are unavailable. Nothing was dispatched."))
        }
        let hasImages = result.outputs.contains { if case .image = $0 { return true }; return false }
        let blocks = (try? ComputerUseTools.content(result, responses: true)) ?? .array([])
        return .init(response: .object(["type": .string("function_call_output"), "call_id": .string(call.id), "output": blocks]),
                     item: item(call, arguments: arguments ?? .null, result: result),
                     cleanupConfirmed: result.failure?.reason != .cleanupUnconfirmed,
                     hasImages: hasImages)
    }

    private static func item(_ call: HarnessFunctionCall, arguments: JSONValue, result: ScriptCellResult?) -> JSONValue {
        var fields: [String: JSONValue] = ["type": .string("dynamicToolCall"), "id": .string(call.id),
            "tool": .string(call.name), "arguments": arguments,
            "status": .string(result == nil ? "inProgress" : result?.failure?.reason == .stopped ? "interrupted" : result?.failure == nil ? "completed" : "failed")]
        if var result {
            result.outputs = result.outputs.map {
                if case .image(let image) = $0 { return .text("Image: \(image.width) × \(image.height) \(image.mimeType)") }
                return $0
            }
            fields["success"] = .bool(result.failure == nil)
            fields["contentItems"] = try? ComputerUseTools.content(result, responses: false)
        }
        return .object(fields)
    }
}
