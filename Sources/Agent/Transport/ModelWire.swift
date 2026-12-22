import Foundation

/// The request and stream format a model endpoint speaks. The harness always builds an
/// OpenAI Responses request and consumes `ModelEvent`s; a wire adapts both at the edge:
///
///   Responses body ──requestBody──► endpoint ──bytes──► decoder ──► [ModelEvent]
///   .responses:      unchanged                          ModelStreamParser
///   .claudeMessages: ClaudeRequest (Messages API)       ClaudeStreamParser
enum ModelWire: Sendable, Equatable {
    case responses
    case claudeMessages

    func requestBody(_ responsesBody: Data) throws -> Data {
        switch self {
        case .responses: responsesBody
        case .claudeMessages: try ClaudeRequest.messagesBody(fromResponses: responsesBody)
        }
    }

    func makeDecoder() -> any ModelEventDecoding {
        switch self {
        case .responses: ModelStreamParser()
        case .claudeMessages: ClaudeStreamParser()
        }
    }
}

/// Turns stream bytes into harness events. One frame can complete several events.
protocol ModelEventDecoding {
    var finished: Bool { get }
    mutating func decode(_ byte: UInt8, record: ((JSONValue) -> Void)?) throws -> [ModelEvent]
    func end() throws
}

extension ModelStreamParser: ModelEventDecoding {
    mutating func decode(_ byte: UInt8, record: ((JSONValue) -> Void)?) throws -> [ModelEvent] {
        try append(byte, record: record).map { [$0] } ?? []
    }
}
