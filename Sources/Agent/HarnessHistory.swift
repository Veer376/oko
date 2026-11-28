import Foundation

/// Owns captured-image and provider-reasoning provenance alongside the full transcript.
/// Request projection never mutates saved content, guesses from data URLs, or reopens files.
struct HarnessHistory {
    // Stored:    [user A + capture, view_image call, its image, answer A, user B + capture, reasoning_O, answer B]
    // Outgoing:  [user A(note), view_image call, (note), answer A, user B + capture, reasoning_O, answer B]
    //   note = "[Earlier screenshot removed. To see it again: view_image <path>]"
    // Only the newest turn carries pixels. An earlier screenshot or viewed image becomes a note that
    // names its file, so the model can ask for it back with `view_image` when a question needs it.
    //
    // Outgoing to "chatgpt":  [..., reasoning_O, answer B]   Outgoing to "cliproxy": [..., reasoning_G, answer A, ...]
    // Switching models mid-chat preserves each provider's own encrypted reasoning without
    // sending foreign encrypted_content blobs (which fail verification across providers).
    private(set) var stored: [JSONValue] = []
    private var capturedParts: [Int: [Int: String]] = [:]
    private var viewedImages: [Int: String] = [:]
    private var reasoningProviders: [Int: String] = [:]
    private var latestUser: Int?

    mutating func append(_ input: HarnessTurnInput) {
        let index = stored.count
        latestUser = index
        if !input.capturedImages.isEmpty { capturedParts[index] = input.capturedImages }
        stored.append(input.user)
    }

    mutating func append(_ item: JSONValue, provider: String? = nil) {
        let index = stored.count
        if let provider, item["type"].string == "reasoning" {
            reasoningProviders[index] = provider
        }
        stored.append(item)
    }

    /// A `view_image` result. `path` is the file it showed; nil when nothing was shown.
    mutating func append(viewedImage output: JSONValue, path: String?) {
        if let path { viewedImages[stored.count] = path }
        stored.append(output)
    }

    mutating func append(contentsOf items: [JSONValue], provider: String? = nil) {
        for item in items { append(item, provider: provider) }
    }

    var requestItems: [JSONValue] { requestItems(forProvider: nil) }

    func requestItems(forProvider targetProvider: String? = nil) -> [JSONValue] {
        var result: [JSONValue] = []
        result.reserveCapacity(stored.count)
        for (index, item) in stored.enumerated() {
            if let targetProvider, let origin = reasoningProviders[index], origin != targetProvider {
                continue
            }
            let earlierTurn = latestUser.map { index < $0 } ?? false
            if index != latestUser, let parts = capturedParts[index], case .object(var message) = item {
                message["content"] = .array(item["content"].array.enumerated().map { offset, part in
                    guard let path = parts[offset], part["type"].string == "input_image" else { return part }
                    return .object(["type": .string("input_text"),
                                    "text": .string(HarnessImageTool.note("Earlier screenshot", path: path))])
                })
                result.append(.object(message))
            } else if earlierTurn, let path = viewedImages[index], case .object(var output) = item {
                output["output"] = .string(HarnessImageTool.note("Image", path: path))
                result.append(.object(output))
            } else {
                result.append(item)
            }
        }
        return result
    }
}
