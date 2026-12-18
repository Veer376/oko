import Foundation

/// Owns image and provider-reasoning provenance alongside the full transcript.
/// Request projection never mutates saved content, guesses from data URLs, or reopens files.
struct HarnessHistory {
    // Stored:    [user A + capture/attachment, view_image call, its image, answer A, user B + capture, reasoning_O, answer B]
    // Outgoing:  [user A(note), view_image call, (note), answer A, user B + capture, reasoning_O, answer B]
    //   screenshot note = "[Earlier screenshot removed. To see it again: view_image <path>]"
    //   attachment note = "[Earlier attached image removed. To see it again: view_image <path>]"
    // Only the newest turn carries pixels. Earlier screenshots, attached images, and viewed images become
    // notes naming their files, so the model can ask for them back with `view_image` when a question needs them.
    //
    // Outgoing to "chatgpt":  [..., reasoning_O, answer B]   Outgoing to "cliproxy": [..., reasoning_G, answer A, ...]
    // Switching models mid-chat preserves each provider's own encrypted reasoning without
    // sending foreign encrypted_content blobs (which fail verification across providers).
    // A reasoning item may name its provider itself ({type: reasoning, provider: "claude"}),
    // which keeps it with that provider after a saved chat is reopened.
    private(set) var stored: [JSONValue] = []
    private var capturedParts: [Int: [Int: String]] = [:]
    private var attachedParts: [Int: [Int: String]] = [:]
    private var viewedImages: [Int: String] = [:]
    private var computerUseImages: Set<Int> = []
    private var reasoningProviders: [Int: String] = [:]
    private var latestUser: Int?

    init() {}

    init(stored: [JSONValue], capturedParts: [Int: Set<Int>], latestUser: Int?) {
        self.stored = stored
        self.capturedParts = capturedParts.mapValues { indices in
            Dictionary(uniqueKeysWithValues: indices.map { ($0, "") })
        }
        self.latestUser = latestUser
    }

    mutating func append(_ input: HarnessTurnInput) {
        let index = stored.count
        latestUser = index
        if !input.capturedImages.isEmpty { capturedParts[index] = input.capturedImages }
        if !input.attachedImages.isEmpty { attachedParts[index] = input.attachedImages }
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

    /// A computer-use tool output. Only the latest screenshot output in the active turn carries pixels;
    /// superseded screenshots within the turn and all screenshots from earlier turns become compact notes.
    mutating func append(computerUse output: JSONValue, hasImages: Bool) {
        if hasImages { computerUseImages.insert(stored.count) }
        stored.append(output)
    }

    mutating func append(contentsOf items: [JSONValue], provider: String? = nil) {
        for item in items { append(item, provider: provider) }
    }

    var requestItems: [JSONValue] { requestItems(forProvider: nil) }

    private static func taggedProvider(_ item: JSONValue) -> String? {
        item["type"].string == "reasoning" ? item["provider"].string : nil
    }

    func requestItems(forProvider targetProvider: String? = nil) -> [JSONValue] {
        let latestCurrentTurnComputerUseImage = computerUseImages
            .filter { index in latestUser.map { index > $0 } ?? true }
            .max()
        var result: [JSONValue] = []
        result.reserveCapacity(stored.count)
        for (index, item) in stored.enumerated() {
            if let targetProvider, let origin = reasoningProviders[index] ?? Self.taggedProvider(item), origin != targetProvider {
                continue
            }
            let earlierTurn = latestUser.map { index < $0 } ?? false
            if index != latestUser, (capturedParts[index] != nil || attachedParts[index] != nil), case .object(var message) = item {
                let captures = capturedParts[index] ?? [:]
                let attachments = attachedParts[index] ?? [:]
                message["content"] = .array(item["content"].array.enumerated().map { offset, part in
                    guard part["type"].string == "input_image" else { return part }
                    if let path = captures[offset] {
                        return .object(["type": .string("input_text"),
                                        "text": .string(HarnessImageTool.note("Earlier screenshot", path: path))])
                    }
                    if let path = attachments[offset] {
                        return .object(["type": .string("input_text"),
                                        "text": .string(HarnessImageTool.note("Earlier attached image", path: path))])
                    }
                    return part
                })
                result.append(.object(message))
            } else if earlierTurn, let path = viewedImages[index], case .object(var output) = item {
                output["output"] = .string(HarnessImageTool.note("Image", path: path))
                result.append(.object(output))
            } else if computerUseImages.contains(index),
                      earlierTurn || index != latestCurrentTurnComputerUseImage,
                      case .object(var output) = item {
                let note = earlierTurn
                    ? "[Earlier computer-use screenshot omitted. Take a fresh look if you need to see the screen again.]"
                    : "[Superseded computer-use screenshot omitted. Take a fresh look if needed.]"
                output["output"] = .array(item["output"].array.map { part in
                    guard part["type"].string == "input_image" else { return part }
                    return .object(["type": .string("input_text"), "text": .string(note)])
                })
                result.append(.object(output))
            } else {
                result.append(item)
            }
        }
        return result
    }
}
