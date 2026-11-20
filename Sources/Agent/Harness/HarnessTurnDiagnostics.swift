import Foundation
import Synchronization

/// One harness model request: what was sent, how it travelled and what it cost.
/// Counts, milliseconds and fixed labels only. No content, model names or identifiers.
struct ModelCallDiagnostic: Codable, Sendable, Equatable {
    /// 1 for a turn's first request. Each tool-loop step adds one.
    var index = 1
    /// From the start of the harness run, on the same clock as firstAnswerMS.
    var startedAtTurnMS: Int?
    /// Prior tool results included in this request, including earlier turns.
    var toolResults: Int?
    var requestBytes = 0
    /// Every history item sent, earlier turns included.
    var inputItems = 0
    /// Every image sent, earlier turns' screenshots included, and their base64 characters.
    var images = 0
    var imageBytes = 0
    var connection: ModelConnection?
    /// Milliseconds after the request was handed to the client.
    var connectedMS: Int?
    var createdMS: Int?
    var firstTextMS: Int?
    var finishedMS: Int?
    /// As OpenAI reported them when the response completed.
    var tokens: CodexTurnDiagnostic.Tokens?
    var unsupportedFunctionCalls: Int?
    var functionCalls = 0
    var webSearches = 0
    var retries: Int?
}

/// Measures one harness turn: each model request as `harnessModelCall`, and the turn as
/// `turnSummary` in the shape Codex turns use, so diagnostics read both runtimes alike.
struct HarnessTurnDiagnostics {
    /// Written by the client's connection callback, which runs off the main actor.
    final class ConnectionStamp: Sendable {
        private let value = Mutex<(connection: ModelConnection, at: ContinuousClock.Instant)?>(nil)
        func record(_ connection: ModelConnection) { value.withLock { $0 = (connection, .now) } }
        var current: (connection: ModelConnection, at: ContinuousClock.Instant)? { value.withLock { $0 } }
    }

    private let diagnostics: DiagnosticStore?
    private let context: DiagnosticContext?
    private let started: ContinuousClock.Instant
    private var summary = CodexTurnDiagnostic()
    var evidence = HarnessTurnEvidence()
    private var configuration: CodexLatencyDiagnostic?
    private var calls = 0
    private var call: ModelCallDiagnostic?
    private var callStarted: ContinuousClock.Instant?
    private var stamp: ConnectionStamp?

    init(diagnostics: DiagnosticStore?, context: DiagnosticContext?, started: ContinuousClock.Instant = .now) {
        self.diagnostics = diagnostics; self.context = context; self.started = started
    }

    /// The effective selection, after the configuration provider returns.
    mutating func configured(model: String, effort: String?) {
        let known = ["gpt-6-luna", "gpt-6-sol", "gpt-6-astra"]
        configuration = .init(model: known.contains(model) ? model : "openai-native",
                              effort: effort.flatMap { CodexReasoningEffort(rawValue: $0).diagnosticValue })
    }

    /// The current input, counted once even when later requests resend history.
    mutating func prepared(_ input: HarnessTurnInput, skills: Int) {
        evidence.unavailableScenes = input.unavailableScenes
        evidence.images = input.images
        summary.input.messages += 1
        summary.input.skills += skills
        for part in input.user["content"].array {
            switch part["type"].string {
            case "input_text": summary.input.textBytes += part["text"].string?.utf8.count ?? 0
            case "input_image":
                summary.input.images += 1
                summary.input.imageBytes += Self.decodedSize(part["image_url"].string ?? "")
            default: break
            }
        }
    }

    /// Starts measuring one request. The returned stamp belongs in the request's connection callback.
    mutating func begin(history: [JSONValue], body: Data) -> ConnectionStamp {
        let now = ContinuousClock.now
        if summary.preparationMS == nil { summary.preparationMS = Self.milliseconds(started, now) }
        calls += 1
        var results = 0
        var next = ModelCallDiagnostic(index: calls, startedAtTurnMS: Self.milliseconds(started, now),
                                       requestBytes: body.count, inputItems: history.count)
        for item in history {
            if item["type"].string == "function_call_output" { results += 1 }
            for part in item["content"].array where part["type"].string == "input_image" {
                next.images += 1
                next.imageBytes += part["image_url"].string?.utf8.count ?? 0
            }
        }
        next.toolResults = results
        next.unsupportedFunctionCalls = 0
        next.retries = 0
        let stamp = ConnectionStamp()
        call = next; callStarted = now; self.stamp = stamp
        return stamp
    }

    mutating func observe(_ event: ModelEvent) {
        guard var current = call, let begun = callStarted else { return }
        switch event {
        case .retrying(let retry):
            current.retries = retry.attempt; summary.retries += 1
            diagnostics?.emit("harnessModelRetry", subsystem: .codex, context: context,
                details: .init(outcome: .started, code: retry.code, durationMS: retry.delayMS, modelCall: current))
        case .started: current.createdMS = current.createdMS ?? Self.milliseconds(begun, .now)
        case .textDelta: current.firstTextMS = current.firstTextMS ?? Self.milliseconds(begun, .now)
        case .item(.functionCall(_, let name, _, _)):
            current.functionCalls += 1; summary.tools.total += 1
            if name == HarnessCommandTool.name { summary.tools.command += 1 }
            else { current.unsupportedFunctionCalls = (current.unsupportedFunctionCalls ?? 0) + 1 }
        case .item(.webSearch):
            current.webSearches += 1; summary.tools.total += 1; summary.tools.webSearch += 1
        case .finished(let usage):
            current.tokens = CodexTurnDiagnostic.Tokens(usage)
            if let tokens = current.tokens { add(tokens) }
        case .item, .webSearchProgress: break
        }
        call = current
    }

    /// The first answer text the person sees.
    mutating func answered() {
        if summary.firstAnswerMS == nil { summary.firstAnswerMS = Self.milliseconds(started, .now) }
    }

    /// Records the open request, if there is one.
    mutating func endCall(_ outcome: DiagnosticOutcome) {
        guard var current = call, let begun = callStarted else { return }
        if let connected = stamp?.current {
            current.connection = connected.connection
            current.connectedMS = Self.milliseconds(begun, connected.at)
        }
        let finished = Self.milliseconds(begun, .now)
        current.finishedMS = finished
        if outcome == .failed { summary.errors += 1 }
        call = nil; callStarted = nil; stamp = nil
        diagnostics?.emit("harnessModelCall", subsystem: .codex, context: context,
                          details: .init(outcome: outcome, durationMS: finished, modelCall: current))
    }

    /// Records the turn once, on whichever path ends it.
    mutating func summarize(_ outcome: DiagnosticOutcome, error: Error? = nil) {
        if call != nil { endCall(outcome) }
        var turn = summary
        turn.harness = evidence
        var transportCode: Int?
        if outcome == .failed, let error, let failure = Self.failure(error) {
            turn.failure = failure.category; turn.httpStatus = failure.httpStatus
            if case ModelError.transport(let code) = error { transportCode = code }
        }
        diagnostics?.emit("turnSummary", subsystem: .codex, context: context,
                          details: .init(outcome: outcome, code: transportCode, durationMS: Self.milliseconds(started, .now),
                                         codex: configuration, turn: turn))
    }

    private mutating func add(_ tokens: CodexTurnDiagnostic.Tokens) {
        var total = summary.tokens ?? .init()
        total.input += tokens.input; total.cachedInput += tokens.cachedInput
        total.output += tokens.output; total.reasoningOutput += tokens.reasoningOutput; total.total += tokens.total
        // A partial sum would look like a complete turn count. Keep unknown if any call omitted it.
        if summary.usageUpdates == 0 { total.cacheWriteInput = tokens.cacheWriteInput }
        else if let previous = total.cacheWriteInput, let written = tokens.cacheWriteInput {
            total.cacheWriteInput = previous + written
        } else { total.cacheWriteInput = nil }
        summary.tokens = total
        summary.lastRequest = tokens
        summary.largestRequestInput = max(summary.largestRequestInput ?? 0, tokens.input)
        summary.usageUpdates += 1
    }

    /// Fixed labels for a failed turn. Message text never leaves the error.
    static func failure(_ error: Error) -> (category: CodexFailureCategory, httpStatus: Int?)? {
        if let auth = error as? ChatGPTAuthError {
            switch auth {
            case .signInRequired: return (.clientSignInRequired, nil)
            case .network: return (.httpConnectionFailed, nil)
            case .timedOut: return (.clientTimedOut, nil)
            case .server(let status, _): return (.clientRequestRejected, status)
            default: return (.clientRequestFailed, nil)
            }
        }
        return switch error as? ModelError {
        case .rateLimited: (.rateLimitExceeded, nil)
        case .signInExpired: (.unauthorized, nil)
        case .http(let status, _):
            (status == 401 || status == 403 ? .unauthorized : status == 400 ? .badRequest
             : status >= 500 ? .internalServerError : .uncategorized, status)
        case .failed(let code, _): (code == "subscription_sharing_usage_limit_exceeded" ? .usageLimitExceeded : .uncategorized, nil)
        case .incomplete: (.other, nil)
        case .streamEndedEarly: (.responseStreamDisconnected, nil)
        case .transport: (.httpConnectionFailed, nil)
        case .invalidResponse, .malformedEvent: (.clientInvalidResponse, nil)
        case .authorizationNotConfigured: (.clientSignInRequired, nil)
        case nil: CodexFailureCategory.client(error).map { ($0, nil) }
        }
    }

    /// Bytes behind a base64 data URL, without decoding it.
    private static func decodedSize(_ url: String) -> Int {
        guard let comma = url.firstIndex(of: ",") else { return 0 }
        let payload = url[url.index(after: comma)...]
        let padding = payload.reversed().prefix(while: { $0 == "=" }).count
        return max(0, payload.utf8.count / 4 * 3 - padding)
    }

    private static func milliseconds(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) -> Int {
        let parts = from.duration(to: to).components
        return max(0, Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000))
    }
}

extension CodexTurnDiagnostic.Tokens {
    /// Nil when OpenAI reported no usage. The total is input plus output, as OpenAI counts it.
    init?(_ usage: ModelUsage) {
        guard usage.inputTokens != nil || usage.outputTokens != nil else { return nil }
        let input = usage.inputTokens ?? 0, output = usage.outputTokens ?? 0
        self.init(input: input, cachedInput: usage.cachedInputTokens ?? 0, output: output,
                  reasoningOutput: usage.reasoningTokens ?? 0, total: input + output,
                  cacheWriteInput: usage.cacheWriteInputTokens)
    }
}
