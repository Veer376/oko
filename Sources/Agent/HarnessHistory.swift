import Foundation

/// Owns captured-image and provider-reasoning provenance alongside the full transcript.
/// Request projection never mutates saved content, guesses from data URLs, or reopens files.
struct HarnessHistory {
    // Stored:    [user A + capture, reasoning_G, answer A, user B + capture, reasoning_O, answer B]
    // Outgoing to "chatgpt":  [user A(marker), answer A, user B(marker), reasoning_O, answer B]
    // Outgoing to "cliproxy": [user A(marker), reasoning_G, answer A, user B(marker), answer B]
    // Switching models mid-chat preserves each provider's own encrypted reasoning without
    // sending foreign encrypted_content blobs (which fail verification across providers).
    private(set) var stored: [JSONValue] = []
    private var capturedParts: [Int: Set<Int>] = [:]
    private var reasoningProviders: [Int: String] = [:]
    private var latestUser: Int?

    mutating func append(_ input: HarnessTurnInput) {
        let index = stored.count
        latestUser = index
        if !input.capturedImageParts.isEmpty { capturedParts[index] = input.capturedImageParts }
        stored.append(input.user)
    }

    mutating func append(_ item: JSONValue, provider: String? = nil) {
        let index = stored.count
        if let provider, item["type"].string == "reasoning" {
            reasoningProviders[index] = provider
        }
        stored.append(item)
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
            if index != latestUser, let parts = capturedParts[index], case .object(var message) = item {
                message["content"] = .array(item["content"].array.enumerated().map { offset, part in
                    guard parts.contains(offset), part["type"].string == "input_image" else { return part }
                    return .object(["type": .string("input_text"), "text": .string("[Earlier screenshot removed]")])
                })
                result.append(.object(message))
            } else {
                result.append(item)
            }
        }
        return result
    }
}
