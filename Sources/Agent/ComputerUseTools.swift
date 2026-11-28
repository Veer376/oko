import Foundation

/// Provider schemas and result envelopes stay at the agent boundary.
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
                let encoded = responses ? modelImage(image) : image
                return .object(["type": .string(responses ? "input_image" : "inputImage"),
                    responses ? "image_url" : "imageUrl": .string("data:\(encoded.mimeType);base64,\(encoded.data)")])
            }
        }
        var summary = result; summary.outputs = []
        items.append(text(String(decoding: try JSONEncoder().encode(summary), as: UTF8.self)))
        return .array(items)
    }
    /// Compress driver PNGs to JPEG at the exact pixel dimensions the driver bound to `capture_id`.
    private static func modelImage(_ image: ScriptImage) -> ScriptImage {
        guard image.mimeType == "image/png",
              let raw = Data(base64Encoded: image.data),
              let jpeg = try? HarnessScreenshot.encode(raw, maxPixelSize: nil),
              jpeg.width == image.width, jpeg.height == image.height else { return image }
        return .init(data: jpeg.bytes.base64EncodedString(), width: jpeg.width, height: jpeg.height, mimeType: "image/jpeg")
    }
    static func title(_ arguments: JSONValue, reset: Bool) -> String {
        let title = arguments["title"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? (reset ? "Resetting computer use" : "Using computer") : AgentToolPresentation.label(title)
    }
}
