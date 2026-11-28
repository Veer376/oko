import Foundation

/// Lets the model look at one image file on the Mac. The reply carries the pixels, never a file reference.
///
///     view_image {"path": "~/Desktop/chart.png"}
///         file readable ──► [input_image: at most 1280 px JPEG, "Image: 1280 × 832"]
///         missing, too large, not an image ──► one plain sentence saying so
///
/// A viewed image rides in the chat for the rest of its turn only; `HarnessHistory` swaps it
/// for a note with its path on later turns, the same way it treats a turn's screenshot.
enum HarnessImageTool {
    static let name = "view_image"
    static let maximumFileBytes = 64 * 1024 * 1024 // A screenshot or photo, not a volume image.

    static let definition: JSONValue = .object(["type": .string("function"), "name": .string(name), "strict": .bool(false),
        "description": .string("Shows you an image file on this Mac."),
        "parameters": .object(["type": .string("object"), "required": .array([.string("path")]),
            "additionalProperties": .bool(false), "properties": .object([
                "path": .object(["type": .string("string"), "description": .string("Absolute path, or one starting with ~.")])])])])

    struct Output: Sendable {
        let response: JSONValue
        /// Timeline row: `imageView` when the image was shown.
        let item: JSONValue?
        /// The file the model was shown, when it was shown.
        let path: String?
    }

    /// The history note that stands in for an image on later turns. It names the tool so the model can ask again.
    static func note(_ what: String, path: String) -> String {
        "[\(what) removed. To see it again: \(name) \(path)]"
    }

    @concurrent static func run(_ call: HarnessFunctionCall, workspace: URL, refusal: String? = nil) async -> Output {
        func failed(_ message: String) -> Output { .init(response: call.response(message), item: nil, path: nil) }
        if let refusal { return failed("Not shown: \(refusal).") }
        guard let data = call.arguments.data(using: .utf8),
              let fields = try? JSONDecoder().decode(JSONValue.self, from: data),
              let raw = fields["path"].string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, !raw.contains("\0") else {
            return failed("view_image needs one argument: path.")
        }
        let expanded = (raw as NSString).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : workspace.appendingPathComponent(expanded)
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true else { return failed("No image file is at that path. It may have been cleaned up.") }
        guard (values?.fileSize ?? 0) <= maximumFileBytes else { return failed("That file is too large to show.") }
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
              let image = try? HarnessScreenshot.encode(bytes) else {
            return failed("That file could not be read as an image.")
        }
        let path = url.standardizedFileURL.path
        let blocks: [JSONValue] = [
            .object(["type": .string("input_image"), "detail": .string(HarnessImageDiagnostic.Detail.auto.rawValue),
                     "image_url": .string("data:image/jpeg;base64," + image.bytes.base64EncodedString())]),
            .object(["type": .string("input_text"), "text": .string("Image: \(image.width) × \(image.height)")])]
        return .init(
            response: .object(["type": .string("function_call_output"), "call_id": .string(call.id), "output": .array(blocks)]),
            item: .object(["type": .string("imageView"), "id": .string(call.id), "path": .string(path)]),
            path: path)
    }
}
