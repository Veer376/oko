import Foundation

/// Freeze the image bytes in the user message once. Follow-ups never re-open a
/// screenshot path: the attachment owner may already have pruned the file.
struct HarnessTurnInput {
    // One new role=user message, content in this order (absent parts are omitted):
    //   words -> selected skill bodies -> attachments in their supplied order -> captured scenes
    //   context attachment: [window context text, captured screenshot if available]
    //   image attachment:   [encoded JPEG; original PNG stays on disk for view_image]
    //   captured scene:     [scene metadata text, captured screenshot]
    // Pictures of the screen become <=1024px JPEGs and image attachments <=1280px, once here; staged files are untouched.
    // capturedImages and attachedImages remember content offsets and source file paths for HarnessHistory.
    let user: JSONValue
    let images: [HarnessImageDiagnostic]
    let unavailableScenes: Int
    var hasFocusedField = false
    /// Content offsets of captured screens and the file each was read from, for HarnessHistory.
    var capturedImages: [Int: String] = [:]
    /// Content offsets of user/handoff image attachments and the file each was read from, for HarnessHistory.
    var attachedImages: [Int: String] = [:]
    /// Milliseconds spent JPEG-encoding outgoing images, and their encoded byte count.
    var imageEncodeMS: Int? = nil
    var encodedImageBytes: Int? = nil

    @concurrent static func prepare(prompt: String, scenes: [SceneEvidence], attachments: [AgentAttachment],
                                    skillInstructions: [String] = [],
                                    screenshotMaxPixelSize: Int = HarnessScreenshot.screenMaxPixelSize,
                                    screenshotQuality: Double = HarnessScreenshot.quality) async throws -> Self {
        try Task.checkCancellation()
        func text(_ value: String) -> JSONValue { .object(["type": .string("input_text"), "text": .string(value)]) }
        var images: [HarnessImageDiagnostic] = []
        var encodeMS = 0
        var encodedBytes = 0
        var encodedCount = 0
        func image(_ path: String, source: HarnessImageDiagnostic.Source) throws -> JSONValue {
            try Task.checkCancellation()
            // AttachmentStore and SceneArtifactStore both stage PNGs.
            guard let rawBytes = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
                  rawBytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
                throw AgentError.localRequestFailed("The attached image could not be read. Capture or attach it again.")
            }
            let detail = HarnessImageDiagnostic.Detail.auto
            let started = ContinuousClock.now
            let longSide = source == .attachment ? HarnessScreenshot.maxPixelSize : screenshotMaxPixelSize
            let encoded = try HarnessScreenshot.encode(rawBytes, maxPixelSize: longSide, quality: screenshotQuality)
            let parts = started.duration(to: .now).components
            encodeMS += max(0, Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000))
            encodedBytes += encoded.bytes.count
            encodedCount += 1
            if images.count < HarnessImageDiagnostic.sampleLimit {
                images.append(.init(width: encoded.width, height: encoded.height, source: source, detail: detail))
            }
            return .object(["type": .string("input_image"), "detail": .string(detail.rawValue),
                            "image_url": .string("data:image/jpeg;base64," + encoded.bytes.base64EncodedString())])
        }
        var parts: [JSONValue] = []
        var captured: [Int: String] = [:]
        var attached: [Int: String] = [:]
        if !prompt.isEmpty { parts.append(text(prompt)) }
        parts += skillInstructions.map(text)
        for attachment in attachments {
            if var context = attachment.context {
                let screenshot = context.capturedScreenshot
                // The model receives the image itself, never a reference to a local file.
                context.screenshotPath = nil
                parts.append(text("Captured window context:\n" + context.prettyJSON))
                if let screenshot {
                    captured[parts.count] = screenshot.path
                    parts.append(try image(screenshot.path, source: .window))
                }
            } else if attachment.kind == .image {
                attached[parts.count] = attachment.path
                parts.append(try image(attachment.path, source: .attachment))
            } else {
                throw AgentError.localRequestFailed("This runtime accepts images and window context. Remove the file to send this turn.")
            }
        }
        var unavailableScenes = 0
        for scene in scenes {
            for item in scene.inputItems {
                if let metadata = item["text"].string { parts.append(text(metadata)) }
            }
            switch scene {
            case .captured(let snapshot):
                captured[parts.count] = snapshot.imagePath
                parts.append(try image(snapshot.imagePath, source: .scene))
            case .unavailable: unavailableScenes += 1
            }
        }
        let user = JSONValue.object(["type": .string("message"), "role": .string("user"), "content": .array(parts)])
        try Task.checkCancellation()
        return .init(user: user, images: images, unavailableScenes: unavailableScenes,
                     hasFocusedField: attachments.contains { $0.context?.focusedField.map { !$0.protectedContent } == true },
                     capturedImages: captured,
                     attachedImages: attached,
                     imageEncodeMS: encodedCount > 0 ? encodeMS : nil,
                     encodedImageBytes: encodedCount > 0 ? encodedBytes : nil)
    }

    @concurrent static func body(history: [JSONValue], instructions: String, thread: String,
                                model: String, effort: String?, computerUse: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        let reasoning = effort.map {
            ModelRequest.Reasoning(effort: $0, summary: $0 == AgentReasoningEffort.none.rawValue ? nil : "auto")
        }
        return try ModelRequest(model: model, instructions: instructions, input: history,
            tools: HarnessTools.definitions + (computerUse ? ComputerUseTools.definitions : []), reasoning: reasoning,
            promptCacheKey: thread).encoded()
    }
}
