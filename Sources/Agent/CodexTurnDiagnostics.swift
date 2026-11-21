import Foundation

/// Why a turn failed, as a fixed label. The first group is Codex's own `codexErrorInfo`
/// values. `client…` labels are failures the app saw itself. Never message text.
enum CodexFailureCategory: String, Codable, Sendable {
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
        switch error as? CodexAgentError {
        case .executableMissing: .clientNotInstalled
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
struct CodexTurnDiagnostic: Codable, Sendable, Equatable {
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
    var failure: CodexFailureCategory?
    var cancelReason: CancelReason?
    var httpStatus: Int?
    var harness: HarnessTurnEvidence?
}

/// A notification from Codex that is not part of the answer. Fixed labels only.
struct CodexSignalDiagnostic: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case error, warning, configWarning, deprecationNotice, modelRerouted, contextCompacted
    }
    let kind: Kind
    var failure: CodexFailureCategory?
    var httpStatus: Int?
    var willRetry: Bool?
}

extension CodexTurnDiagnostic.Tokens {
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

extension CodexTurnDiagnostic.Input {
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

/// Collects what one server turn's notifications say about its cost.
struct CodexTurnUsage {
    private var before: CodexTurnDiagnostic.Tokens?
    private var total: CodexTurnDiagnostic.Tokens?
    private var lastRequest: CodexTurnDiagnostic.Tokens?
    private var largestRequestInput = 0
    private var contextWindow: Int?
    private var usageUpdates = 0
    private var tools = CodexTurnDiagnostic.Tools()
    private var errors = 0
    private var retries = 0
    private var reroutes = 0
    private var compactionItems = 0
    private var compactionNotices = 0
    private var lastFailure: (category: CodexFailureCategory, httpStatus: Int?)?

    /// A `thread/tokenUsage/updated` payload: the last request and the thread total.
    mutating func record(usage: JSONValue) {
        guard let last = CodexTurnDiagnostic.Tokens(usage["last"]),
              let total = CodexTurnDiagnostic.Tokens(usage["total"]) else { return }
        usageUpdates += 1
        // The first report's total already includes its own request.
        if before == nil { before = total.minus(last) }
        self.total = total; lastRequest = last
        largestRequestInput = max(largestRequestInput, last.input)
        if let window = usage["modelContextWindow"].int { contextWindow = window }
    }

    /// Returns true when the item is a context compaction not already reported for this turn.
    mutating func record(itemStarted type: String) -> Bool {
        switch type {
        case "commandExecution": tools.command += 1
        case "mcpToolCall": tools.mcp += 1
        case "dynamicToolCall": tools.dynamic += 1
        case "webSearch": tools.webSearch += 1
        case "fileChange": tools.fileChange += 1
        case "collabAgentToolCall", "imageGeneration", "imageView": break
        case "contextCompaction":
            compactionItems += 1
            return compactionItems > compactionNotices
        default: return false
        }
        tools.total += 1
        return false
    }

    /// The older `thread/compacted` notice. Returns true when no item reported it first.
    mutating func recordCompactionNotice() -> Bool {
        compactionNotices += 1
        return compactionNotices > compactionItems
    }

    mutating func recordReroute() { reroutes += 1 }

    mutating func record(error: JSONValue, willRetry: Bool) -> CodexSignalDiagnostic {
        errors += 1
        if willRetry { retries += 1 }
        let failure = CodexFailureCategory.classify(error)
        lastFailure = failure
        return .init(kind: .error, failure: failure?.category, httpStatus: failure?.httpStatus, willRetry: willRetry)
    }

    /// Writes what was collected. `failure` is the last error seen, which the caller may replace.
    func fill(_ diagnostic: inout CodexTurnDiagnostic) {
        diagnostic.tools = tools
        if let before, let total {
            diagnostic.tokens = total.minus(before)
            diagnostic.threadTotal = total.total
            diagnostic.largestRequestInput = largestRequestInput
        }
        diagnostic.lastRequest = lastRequest
        diagnostic.contextWindow = contextWindow
        diagnostic.usageUpdates = usageUpdates
        diagnostic.errors = errors; diagnostic.retries = retries
        diagnostic.reroutes = reroutes
        diagnostic.compactions = max(compactionItems, compactionNotices)
        diagnostic.failure = lastFailure?.category; diagnostic.httpStatus = lastFailure?.httpStatus
    }
}
