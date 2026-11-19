import Foundation

/// A stateless HTTP Responses request. The caller owns the input history and cache key.
struct ModelRequest: Encodable, Sendable, Equatable {
    struct Reasoning: Encodable, Sendable, Equatable {
        var effort: String
        var summary: String? = nil
    }

    var model: String
    var instructions: String
    var input: [JSONValue]
    var tools: [JSONValue]? = nil
    var reasoning: Reasoning?
    var promptCacheKey: String? = nil
    var parallelToolCalls = false
    var toolChoice = "auto"
    let store = false
    let stream = true
    let include = ["reasoning.encrypted_content"]

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
