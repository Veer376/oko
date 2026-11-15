import Foundation

/// What kind of message a block was written in. Only an answer may act.
enum AgentBlockSource: String, Codable, Equatable, Sendable {
    case answer, commentary, asynchronous
    /// The message's metadata had not arrived, so it could not be told apart from commentary.
    case unclassified
}

/// One announcement about a block in a live message. Each stage of a block is announced once.
struct AgentBlockEvent: Equatable, Sendable {
    enum Stage: String, Equatable, Sendable {
        /// The fence opened. `block` carries the kind and options, with no body yet.
        case opened
        /// The fence closed, or the message ended inside it (`block.closed` is false).
        case finished
    }
    var turnID: String
    var itemID: String
    /// The block's index among the blocks of its message.
    var position: Int
    var stage: Stage
    var source: AgentBlockSource
    var block: AgentBlock
}

/// One record per finished block: what it was and what happened to it.
/// The body and option values are never recorded.
struct AgentBlockDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Passed to the router.
        case forwarded
        case commentary, asynchronous, unclassified
        /// The turn was stopping or had ended.
        case stopped
        case otherTurn
        /// The message ended inside the block.
        case unterminated
        /// Forwarded, but no handler is registered for the kind.
        case unknownKind
    }
    var kind: String
    var disposition: Disposition
    var position: Int
    var closed: Bool
    var bodyCharacters: Int
    var optionKeys: [String]

    init(_ block: AgentBlock, position: Int, disposition: Disposition) {
        kind = Self.identifier(block.kind) ?? (block.kind.isEmpty ? "none" : "other")
        self.disposition = disposition; self.position = position; closed = block.closed
        bodyCharacters = block.body.count
        optionKeys = Array(block.options.keys.compactMap(Self.identifier).sorted().prefix(8))
    }

    /// Agent-written words are recorded only when they are short lowercase identifiers.
    private static func identifier(_ word: String) -> String? {
        let scalars = word.unicodeScalars
        guard let first = scalars.first, ("a"..."z").contains(first), scalars.count <= 32,
              scalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }) else { return nil }
        return word
    }
}
