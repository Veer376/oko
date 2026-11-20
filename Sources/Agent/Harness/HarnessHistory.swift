import Foundation

/// Owns captured-image provenance alongside the full transcript. Request projection never
/// mutates saved content, guesses from data URLs, or reopens a capture's file.
struct HarnessHistory {
    // Stored:    [user A: words + capture + attached image, answer A, user B: words + capture]
    // Outgoing:  [user A: words + removal marker + attached image, answer A, user B: words + capture]
    // Text-only user C: A and B captures become markers; the attached image still remains.
    // Tool follow-ups: B stays the latest user until C is appended, so all B captures remain.
    // The stored transcript keeps every image. OkoAgentRuntime owns the developer prefix.
    private(set) var stored: [JSONValue] = []
    private var capturedParts: [Int: Set<Int>] = [:]
    private var latestUser: Int?

    mutating func append(_ input: HarnessTurnInput) {
        let index = stored.count
        latestUser = index
        if !input.capturedImageParts.isEmpty { capturedParts[index] = input.capturedImageParts }
        stored.append(input.user)
    }

    mutating func append(_ item: JSONValue) { stored.append(item) }
    mutating func append(contentsOf items: [JSONValue]) { stored.append(contentsOf: items) }

    var requestItems: [JSONValue] {
        var result = stored
        for (index, parts) in capturedParts where index != latestUser {
            guard case .object(var message) = result[index] else { continue }
            message["content"] = .array(result[index]["content"].array.enumerated().map { offset, part in
                guard parts.contains(offset), part["type"].string == "input_image" else { return part }
                return .object(["type": .string("input_text"), "text": .string("[Earlier screenshot removed]")])
            })
            result[index] = .object(message)
        }
        return result
    }
}
