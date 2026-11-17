import Foundation

/// Freeze the image bytes in the user message once. Follow-ups never re-open a
/// screenshot path: the attachment owner may already have pruned the file.
struct HarnessTurnInput {
    let user: CodexJSON

    @concurrent static func prepare(prompt: String, scenes: [SceneEvidence], attachments: [CodexAttachment],
                                    style: ResponseStyleContext, skillInstructions: [String] = []) async throws -> Self {
        try Task.checkCancellation()
        func text(_ value: String) -> CodexJSON { .object(["type": .string("input_text"), "text": .string(value)]) }
        func image(_ path: String) throws -> CodexJSON {
            try Task.checkCancellation()
            // AttachmentStore and SceneArtifactStore both stage PNGs.
            guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
                  bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
                throw CodexAgentError.localRequestFailed("The attached image could not be read. Capture or attach it again.")
            }
            return .object(["type": .string("input_image"), "detail": .string("auto"),
                            "image_url": .string("data:image/png;base64," + bytes.base64EncodedString())])
        }
        var parts = [text(try AgentInstructions.responseText(for: style))]
        if !prompt.isEmpty { parts.append(text(prompt)) }
        parts += skillInstructions.map(text)
        for attachment in attachments {
            if var context = attachment.context {
                let screenshot = context.capturedScreenshot
                // The model receives the image itself, never a reference to a local file.
                context.screenshotPath = nil
                parts.append(text("Captured window context:\n" + context.prettyJSON))
                if let screenshot { parts.append(try image(screenshot.path)) }
            } else if attachment.kind == .image {
                parts.append(try image(attachment.path))
            } else {
                throw CodexAgentError.localRequestFailed("This runtime accepts images and window context. Remove the file to send this turn.")
            }
        }
        for scene in scenes {
            for item in scene.inputItems {
                if let metadata = item["text"].string { parts.append(text(metadata)) }
            }
            if case .captured(let snapshot) = scene { parts.append(try image(snapshot.imagePath)) }
        }
        let user = CodexJSON.object(["type": .string("message"), "role": .string("user"), "content": .array(parts)])
        try Task.checkCancellation()
        return .init(user: user)
    }

    @concurrent static func body(history: [CodexJSON], instructions: String, thread: String,
                                model: String, effort: String?) async throws -> Data {
        try Task.checkCancellation()
        return try ModelRequest(model: model, instructions: instructions, input: history,
            tools: HarnessTools.definitions, reasoning: effort.map { .init(effort: $0) },
            promptCacheKey: thread).encoded()
    }
}
