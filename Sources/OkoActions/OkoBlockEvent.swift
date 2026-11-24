// File: OkoBlockEvent.swift
// Lifecycle events and diagnostic records emitted as ```oko blocks open, stream actions,
// and close inside a live assistant message.

import Foundation

/// What kind of message an ```oko block appeared in. Only an answer may act.
enum OkoBlockSource: String, Codable, Equatable, Sendable {
    case answer, commentary, asynchronous
    /// The message's metadata had not arrived, so it could not be told apart from commentary.
    case unclassified
}

/// One announcement about an ```oko block in a live message. Each stage is announced once.
struct OkoBlockEvent: Equatable, Sendable {
    enum Stage: Equatable, Sendable {
        /// The ```oko fence opened; no body has been buffered yet.
        case opened
        /// One in-flight partial action call streamed before its closing `)` arrived.
        case partialCall(index: Int)
        /// One complete action call streamed before the closing fence arrived.
        case call(index: Int)
        /// The fence closed, or the message ended inside it (`block.closed` is false).
        case finished
    }
    var turnID: String
    var itemID: String
    /// The block's index among the ```oko blocks of its message.
    var position: Int
    var stage: Stage
    var source: OkoBlockSource
    var block: OkoBlock
}

/// One record per finished ```oko block: what happened to it without storing body text.
struct OkoBlockDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Passed to the action router.
        case forwarded
        case commentary, asynchronous, unclassified
        /// The turn was stopping or had ended.
        case stopped
        case otherTurn
        /// The message ended inside the block.
        case unterminated
        /// Forwarded, but no handler is registered for the action name.
        case unknownAction
    }
    var disposition: Disposition
    var position: Int
    var closed: Bool
    var bodyCharacters: Int

    init(_ block: OkoBlock, position: Int, disposition: Disposition) {
        self.disposition = disposition
        self.position = position
        self.closed = block.closed
        self.bodyCharacters = block.body.count
    }
}
