import Foundation

/// Why a turn failed, as a fixed label. The first group is Codex's own `codexErrorInfo`
/// values. `client…` labels are failures the app saw itself. Never message text.
enum AgentFailureCategory: String, Codable, Sendable {
    case contextWindowExceeded, sessionBudgetExceeded, usageLimitExceeded, rateLimitExceeded
    case serverOverloaded, cyberPolicy, misalignmentPolicyViolation, internalServerError
    case unauthorized, badRequest, threadRollbackFailed, sandboxError, other
    case httpConnectionFailed, responseStreamConnectionFailed, responseStreamDisconnected
    case responseTooManyFailedAttempts, activeTurnNotSteerable
    /// The server gave an error with no category.
    case uncategorized
    /// The server gave a category this build does not know.
    case unrecognized
    case clientNotInstalled, clientLaunchFailed, clientServerClosed, clientInvalidResponse
    case clientTimedOut, clientSignInRequired, clientRequestFailed, clientRequestRejected
    case clientUnexpectedRequest

    private static let named: Set<String> = [
        "contextWindowExceeded", "sessionBudgetExceeded", "usageLimitExceeded", "rateLimitExceeded",
        "serverOverloaded", "cyberPolicy", "misalignmentPolicyViolation", "internalServerError",
        "unauthorized", "badRequest", "threadRollbackFailed", "sandboxError", "other"
    ]
    /// Categories that arrive as an object, some with an HTTP status inside.
    private static let nested = [
        "httpConnectionFailed", "responseStreamConnectionFailed", "responseStreamDisconnected",
        "responseTooManyFailedAttempts", "activeTurnNotSteerable"
    ]

    /// Reads a Codex `TurnError`. Nil when there is no error.
    static func classify(_ error: JSONValue) -> (category: Self, httpStatus: Int?)? {
        guard error != .null else { return nil }
        let info = error["codexErrorInfo"]
        if let name = info.string {
            return (named.contains(name) ? Self(rawValue: name) ?? .unrecognized : .unrecognized, nil)
        }
        guard case .object = info else { return (.uncategorized, nil) }
        for name in nested where info[name] != .null {
            return (Self(rawValue: name) ?? .unrecognized, info[name]["httpStatusCode"].int)
        }
        return (.unrecognized, nil)
    }

    /// A failure the app saw without a server error to classify. Nil for a stop.
    static func client(_ error: Error) -> Self? {
        switch error as? AgentError {
        case .launchFailed: .clientLaunchFailed
        case .serverClosed: .clientServerClosed
        case .invalidResponse, .responseTooLarge: .clientInvalidResponse
        case .timedOut: .clientTimedOut
        case .signInRequired: .clientSignInRequired
        case .localRequestFailed: .clientRequestFailed
        // Thrown here only for a rejected request. A failed turn carries its own error.
        case .turnFailed: .clientRequestRejected
        case .unexpectedRequest: .clientUnexpectedRequest
        case .interrupted, nil: nil
        }
    }
}

/// What one agent turn cost and how it ended: counts, sizes and fixed labels only.
/// No prompt or answer text, model names, paths or server identifiers.
struct AgentTurnDiagnostic: Codable, Sendable, Equatable {
    /// Token counts as Codex reports them.
    struct Tokens: Codable, Sendable, Equatable {
        var input = 0
        var cachedInput = 0
        var output = 0
        var reasoningOutput = 0
        var total = 0
        /// Harness cache writes, if reported. Absent in older diagnostics and Codex records.
        var cacheWriteInput: Int? = nil
    }
    /// What the app sent, summed over the turn's first message and any added to it.
    struct Input: Codable, Sendable, Equatable {
        var messages = 0
        var textBytes = 0
        var images = 0
        var imageBytes = 0
        var skills = 0
    }
    /// Tool items the agent started. `total` also counts types with no field of their own.
    struct Tools: Codable, Sendable, Equatable {
        var total = 0
        var command = 0
        var mcp = 0
        var dynamic = 0
        var webSearch = 0
        var fileChange = 0
    }
    var input = Input()
    var tools = Tools()
    /// This turn's usage: the thread total at its end, less the total before its first request.
    var tokens: Tokens?
    /// The latest model request. Its input is the size of the context that was sent.
    var lastRequest: Tokens?
    var largestRequestInput: Int?
    var threadTotal: Int?
    var contextWindow: Int?
    /// Usage reports received during the turn.
    var usageUpdates = 0
    enum CancelReason: String, Codable, Sendable {
        case userStop, newTurn, accessRevoked, error
    }
    /// From the start of the run to sending the turn: connection, thread and model checks.
    var preparationMS: Int?
    /// Subset of preparation spent encoding captured screenshots to JPEG, and total encoded bytes.
    var imageEncodeMS: Int?
    var encodedImageBytes: Int?
    /// Subset of preparation spent serializing the first model request body.
    var requestBuildMS: Int?
    /// From the start of the run to the first answer text.
    var firstAnswerMS: Int?
    var errors = 0
    /// Errors Codex said it would retry.
    var retries = 0
    var warnings = 0
    var compactions = 0
    var reroutes = 0
    var failure: AgentFailureCategory?
    var cancelReason: CancelReason?
    var httpStatus: Int?
    var harness: HarnessTurnEvidence?
}

/// A notification from Codex that is not part of the answer. Fixed labels only.
struct AgentSignalDiagnostic: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case error, warning, configWarning, deprecationNotice, modelRerouted, contextCompacted
    }
    let kind: Kind
    var failure: AgentFailureCategory?
    var httpStatus: Int?
    var willRetry: Bool?
}

extension AgentTurnDiagnostic.Tokens {
    /// Nil unless the value is a Codex `TokenUsageBreakdown`.
    init?(_ value: JSONValue) {
        guard let total = value["totalTokens"].int else { return nil }
        self.init(input: value["inputTokens"].int ?? 0, cachedInput: value["cachedInputTokens"].int ?? 0,
                  output: value["outputTokens"].int ?? 0, reasoningOutput: value["reasoningOutputTokens"].int ?? 0,
                  total: total)
    }

    /// Field by field, never below zero.
    func minus(_ other: Self) -> Self {
        .init(input: max(0, input - other.input), cachedInput: max(0, cachedInput - other.cachedInput),
              output: max(0, output - other.output), reasoningOutput: max(0, reasoningOutput - other.reasoningOutput),
              total: max(0, total - other.total))
    }
}

extension AgentTurnDiagnostic.Input {
    /// Adds one message's input items. Reads sizes only: text length and image file size.
    mutating func add(_ items: [JSONValue]) {
        messages += 1
        for item in items {
            switch item["type"].string {
            case "text": textBytes += item["text"].string?.utf8.count ?? 0
            case "localImage":
                images += 1
                if let path = item["path"].string,
                   let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber {
                    imageBytes += size.intValue
                }
            case "skill": skills += 1
            default: break
            }
        }
    }
}
