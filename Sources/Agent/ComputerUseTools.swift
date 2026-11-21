import Foundation

struct CodexToolOutputFailure: Error, Sendable { let content: JSONValue }

/// Provider schemas and result envelopes stay at the agent boundary. Both
/// runtimes invoke the same bridge with an Oko permission context.
enum ComputerUseTools {
    static let names = ["cua_repl_js", "cua_repl_js_reset"]
    static let reference: Result<String, Error> = Result {
        guard let url = Bundle.main.url(forResource: "API", withExtension: "md") else {
            throw ComputerUseProcessFailure.unavailable
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
    static func schema(reset: Bool) -> JSONValue {
        var fields: [String: JSONValue] = [
            "title": .object(["type": .string("string"), "maxLength": .integer(180),
                "description": .string("Short activity title, such as Looking at Notes. Display only.")])]
        if !reset {
            fields["code"] = .object(["type": .string("string"), "maxLength": .integer(512 * 1024)])
            fields["timeout_ms"] = .object(["type": .string("integer"), "minimum": .integer(1), "maximum": .integer(45000)])
        }
        return .object(["type": .string("object"), "additionalProperties": .bool(false),
            "properties": .object(fields), "required": .array(reset ? [] : [.string("code")])])
    }
    static func description(reset: Bool) -> String {
        reset ? "Clear this turn's JavaScript state and handles. Await cleanup before new work. Previously delivered effects are not undone." :
            "Execute an async JavaScript cell in this turn's native computer-use runtime.\n\n" +
            ((try? reference.get()) ?? "The API reference is unavailable; computer use cannot execute.")
    }
    @MainActor static func tools(_ bridge: ComputerUseBridge) -> [CodexDynamicTool] {
        names.enumerated().map { index, name in
            let reset = index == 1
            return .init(name: name, legacyNames: [reset ? "companion_js_reset" : "companion_js"],
                directAlias: .init(namespace: "cua_repl", name: reset ? "js_reset" : "js"),
                legacyDirectAliases: [.init(namespace: "companion_cua", name: reset ? "js_reset" : "js")],
                description: description(reset: reset), inputSchema: schema(reset: reset),
                runWithContext: { arguments, context in
                    guard let owner = context.permissionContext else { throw ComputerUseProcessFailure.retired }
                    let result = await execute(bridge, reset: reset, arguments: arguments, context: owner,
                                               diagnosticContext: context.diagnosticContext)
                    let items = try content(result, responses: false)
                    if result.failure != nil { throw CodexToolOutputFailure(content: items) }
                    return items
                })
        }
    }
    static var definitions: [JSONValue] {
        names.enumerated().map { index, name in
            .object(["type": .string("function"), "name": .string(name), "strict": .bool(false),
                "description": .string(description(reset: index == 1)), "parameters": schema(reset: index == 1)])
        }
    }
    @MainActor static func execute(_ bridge: ComputerUseBridge, reset: Bool, arguments: JSONValue,
                                   context: ResourcePermissionContext, diagnosticContext: DiagnosticContext?) async -> ScriptCellResult {
        guard (try? reference.get()) != nil else { return .init(failure: .init(.unavailable)) }
        guard case .object(let fields) = arguments,
              Set(fields.keys).isSubset(of: reset ? ["title"] : ["code", "title", "timeout_ms"]),
              fields["title"] == nil || fields["title"]?.string != nil,
              (fields["title"]?.string?.count ?? 0) <= 180 else { return invalid() }
        var timeout: Duration?
        if let value = fields["timeout_ms"] {
            guard case .integer(let ms) = value, (1...45000).contains(ms) else { return invalid() }
            timeout = .milliseconds(ms)
        }
        guard reset || fields["code"]?.string != nil else { return invalid() }
        return await bridge.execute(code: reset ? nil : fields["code"]?.string, timeout: timeout,
                                    context: context, diagnosticContext: diagnosticContext)
    }
    private static func invalid() -> ScriptCellResult {
        .init(failure: .init(.invalidMessage, message: "Invalid computer-use tool arguments. Nothing was dispatched."))
    }
    static func content(_ result: ScriptCellResult, responses: Bool) throws -> JSONValue {
        func text(_ value: String) -> JSONValue {
            .object(["type": .string(responses ? "input_text" : "inputText"), "text": .string(value)])
        }
        var items: [JSONValue] = result.outputs.map {
            switch $0 {
            case .text(let value): return text(value)
            case .image(let image):
                return .object(["type": .string(responses ? "input_image" : "inputImage"),
                    responses ? "image_url" : "imageUrl": .string("data:\(image.mimeType);base64,\(image.data)")])
            }
        }
        var summary = result; summary.outputs = []
        items.append(text(String(decoding: try JSONEncoder().encode(summary), as: UTF8.self)))
        return .array(items)
    }
    static func title(_ arguments: JSONValue, reset: Bool) -> String {
        let title = arguments["title"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? (reset ? "Resetting computer use" : "Using computer") : AgentToolPresentation.label(title)
    }
}
