import Foundation
import Synchronization

/// One harness model request: what was sent, how it travelled and what it cost.
/// Counts, milliseconds and fixed labels only. No content, model names or identifiers.
struct ModelCallDiagnostic: Codable, Sendable, Equatable {
    /// Exact UTF-8 bytes sent by part; OpenAI does not split tokens by part.
    struct Composition: Codable, Sendable, Equatable {
        var instructionsBytes = 0
        var historyTextBytes = 0
        var screenshotBytes = 0
        var commandOutputBytes = 0
    }
    /// One web search inside this model call, in milliseconds from the call's start.
    struct WebSearchInterval: Codable, Sendable, Equatable {
        var startedMS: Int
        var finishedMS: Int?
    }
    /// ChatGPT plan usage reported in HTTP response headers, when present.
    struct PlanUsage: Codable, Sendable, Equatable {
        var primaryUsedPercent: Double?
        var secondaryUsedPercent: Double?
    }

    /// 1 for a turn's first request. Each tool-loop step adds one.
    var index = 1
    /// From the start of the harness run, on the same clock as firstAnswerMS.
    var startedAtTurnMS: Int?
    /// Prior tool results included in this request, including earlier turns.
    var toolResults: Int?
    var requestBytes = 0
    var composition: Composition?
    /// Every history item sent, earlier turns included.
    var inputItems = 0
    /// Every image sent, earlier turns' screenshots included, and their base64 characters.
    var images = 0
    var imageBytes = 0
    var connection: ModelConnection?
    /// Milliseconds after the request was handed to the client.
    var connectedMS: Int?
    /// Local transport send completion. On a socket this does not confirm delivery to OpenAI.
    var sentMS: Int?
    var createdMS: Int?
    var firstTextMS: Int?
    var lastTextMS: Int?
    var finishedMS: Int?
    /// Socket observations remain separate if the client falls back to HTTP.
    var socketTiming: ModelSocketTiming?
    /// As OpenAI reported them when the response completed.
    var tokens: AgentTurnDiagnostic.Tokens?
    var planUsage: PlanUsage?
    var unsupportedFunctionCalls: Int?
    var functionCalls = 0
    var webSearches = 0
    var webSearchIntervals: [WebSearchInterval]?
    var retries: Int?
}

/// Measures one harness turn: each model request as `harnessModelCall`, and the turn as
/// `turnSummary` in the format shared with historical turn records.
struct HarnessTurnDiagnostics {
    /// Written by the client's transport callbacks, which run off the main actor.
    final class ConnectionStamp: Sendable {
        struct State: Sendable {
            var connection: (connection: ModelConnection, at: ContinuousClock.Instant)?
            var sentAt: ContinuousClock.Instant?
            var planUsage: ModelCallDiagnostic.PlanUsage?
            var socketTiming: ModelSocketTiming?
        }
        private let value = Mutex<State>(.init())
        private let started: ContinuousClock.Instant
        init(started: ContinuousClock.Instant) { self.started = started }

        func record(_ connection: ModelConnection) {
            value.withLock {
                $0.connection = (connection, .now)
                $0.sentAt = nil
                if connection.transport == .socket { $0.socketTiming = nil }
            }
        }
        func recordSent() { value.withLock { $0.sentAt = .now } }
        func recordPlanUsage(_ usage: ModelCallDiagnostic.PlanUsage) { value.withLock { $0.planUsage = usage } }
        func recordSocketTiming(_ observation: ModelSocketTiming.Observation) {
            value.withLock {
                var timing = $0.socketTiming ?? .init()
                timing.record(observation) { HarnessTurnDiagnostics.milliseconds(started, $0) }
                $0.socketTiming = timing
            }
        }
        var snapshot: State { value.withLock { $0 } }
    }

    private let diagnostics: DiagnosticStore?
    private let context: DiagnosticContext?
    private let started: ContinuousClock.Instant
    private var summary = AgentTurnDiagnostic()
    var evidence = HarnessTurnEvidence()
    private var configuration: AgentLatencyDiagnostic?
    private var calls = 0
    private var call: ModelCallDiagnostic?
    private var callStarted: ContinuousClock.Instant?
    private var stamp: ConnectionStamp?
    private var activeWebSearches: [String: Int] = [:]
    private var webSearchIntervals: [ModelCallDiagnostic.WebSearchInterval] = []

    var currentCallIndex: Int { calls }

    init(diagnostics: DiagnosticStore?, context: DiagnosticContext?, started: ContinuousClock.Instant = .now) {
        self.diagnostics = diagnostics; self.context = context; self.started = started
    }

    /// Public OpenAI model pattern (`gpt-` followed by a version and an optional family).
    /// Non-matching or custom strings fall back to `"openai-native"` so private names never enter the journal.
    static func diagnosticModel(_ model: String) -> String {
        guard model.utf8.count <= 32,
              model.wholeMatch(of: /^gpt-[0-9]+(?:\.[0-9]+)?(?:-[a-z][a-z0-9]{0,15})?$/) != nil else {
            return "openai-native"
        }
        return model
    }

    /// The effective selection, after the configuration provider returns.
    mutating func configured(model: String, effort: String?) {
        configuration = .init(model: Self.diagnosticModel(model),
                              effort: effort.flatMap { AgentReasoningEffort(rawValue: $0).diagnosticValue })
    }

    /// The current input, counted once even when later requests resend history.
    mutating func prepared(_ input: HarnessTurnInput, skills: Int) {
        evidence.unavailableScenes = input.unavailableScenes
        evidence.images = input.images
        summary.imageEncodeMS = input.imageEncodeMS
        summary.encodedImageBytes = input.encodedImageBytes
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

    /// Time spent serializing the first model request body, in milliseconds.
    mutating func requestBuilt(durationMS: Int) {
        if summary.requestBuildMS == nil { summary.requestBuildMS = max(0, durationMS) }
    }

    /// Starts measuring one request. The returned stamp belongs in the request's connection callback.
    mutating func begin(history: [JSONValue], instructions: String = "", body: Data) -> ConnectionStamp {
        let now = ContinuousClock.now
        if summary.preparationMS == nil { summary.preparationMS = Self.milliseconds(started, now) }
        calls += 1
        var results = 0
        var composition = ModelCallDiagnostic.Composition(instructionsBytes: instructions.utf8.count)
        var next = ModelCallDiagnostic(index: calls, startedAtTurnMS: Self.milliseconds(started, now),
                                       requestBytes: body.count, inputItems: history.count)
        for item in history {
            let type = item["type"].string
            let role = item["role"].string
            if type == "function_call_output" {
                results += 1
                composition.commandOutputBytes += item["output"].string?.utf8.count ?? 0
                for part in item["output"].array where part["type"].string == "input_image" {
                    let bytes = part["image_url"].string?.utf8.count ?? 0
                    next.images += 1
                    next.imageBytes += bytes
                    composition.screenshotBytes += bytes
                }
                continue
            }
            if role == "developer" {
                for part in item["content"].array {
                    composition.instructionsBytes += part["text"].string?.utf8.count ?? 0
                }
                continue
            }
            if type == "function_call" {
                composition.historyTextBytes += (item["arguments"].string?.utf8.count ?? 0) + (item["name"].string?.utf8.count ?? 0)
                continue
            }
            if type == "reasoning" {
                composition.historyTextBytes += item["encrypted_content"].string?.utf8.count ?? 0
                continue
            }
            for part in item["content"].array {
                switch part["type"].string {
                case "input_image":
                    let bytes = part["image_url"].string?.utf8.count ?? 0
                    next.images += 1
                    next.imageBytes += bytes
                    composition.screenshotBytes += bytes
                case "input_text", "output_text":
                    composition.historyTextBytes += part["text"].string?.utf8.count ?? 0
                default: break
                }
            }
        }
        next.composition = composition
        next.toolResults = results
        next.unsupportedFunctionCalls = 0
        next.retries = 0
        let stamp = ConnectionStamp(started: now)
        call = next; callStarted = now; self.stamp = stamp
        activeWebSearches = [:]; webSearchIntervals = []
        return stamp
    }

    mutating func observe(_ event: ModelEvent) {
        guard var current = call, let begun = callStarted else { return }
        switch event {
        case .retrying(let retry):
            current.retries = retry.attempt; summary.retries += 1
            diagnostics?.emit("harnessModelRetry", subsystem: .agent, context: context,
                details: .init(outcome: .started, code: retry.code, durationMS: retry.delayMS, modelCall: current))
        case .started: current.createdMS = current.createdMS ?? Self.milliseconds(begun, .now)
        case .textDelta:
            let elapsed = Self.milliseconds(begun, .now)
            current.firstTextMS = current.firstTextMS ?? elapsed
            current.lastTextMS = elapsed
        case .webSearchProgress(let search):
            if activeWebSearches[search.id] == nil {
                activeWebSearches[search.id] = webSearchIntervals.count
                webSearchIntervals.append(.init(startedMS: Self.milliseconds(begun, .now), finishedMS: nil))
            }
        case .item(.functionCall(_, let name, _, _)):
            current.functionCalls += 1; summary.tools.total += 1
            if name == HarnessCommandTool.name { summary.tools.command += 1 }
            else if ComputerUseTools.names.contains(name) || name == HarnessImageTool.name || HarnessTools.hostToolNames.contains(name) { summary.tools.dynamic += 1 }
            else { current.unsupportedFunctionCalls = (current.unsupportedFunctionCalls ?? 0) + 1 }
        case .item(.webSearch(let search, _)):
            let elapsed = Self.milliseconds(begun, .now)
            if let index = activeWebSearches[search.id] {
                webSearchIntervals[index].finishedMS = elapsed
            } else {
                activeWebSearches[search.id] = webSearchIntervals.count
                webSearchIntervals.append(.init(startedMS: elapsed, finishedMS: elapsed))
            }
            current.webSearches += 1; summary.tools.total += 1; summary.tools.webSearch += 1
        case .finished(let usage):
            current.tokens = AgentTurnDiagnostic.Tokens(usage)
            if let tokens = current.tokens { add(tokens) }
        case .item: break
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
        let observed = stamp?.snapshot
        if let connected = observed?.connection {
            current.connection = connected.connection
            current.connectedMS = Self.milliseconds(begun, connected.at)
        }
        if let sentAt = observed?.sentAt {
            current.sentMS = Self.milliseconds(begun, sentAt)
        }
        current.planUsage = observed?.planUsage
        current.socketTiming = observed?.socketTiming
        if !webSearchIntervals.isEmpty {
            current.webSearchIntervals = webSearchIntervals
        }
        let finished = Self.milliseconds(begun, .now)
        current.finishedMS = finished
        if outcome == .failed { summary.errors += 1 }
        call = nil; callStarted = nil; stamp = nil
        activeWebSearches = [:]; webSearchIntervals = []
        diagnostics?.emit("harnessModelCall", subsystem: .agent, context: context,
                          details: .init(outcome: outcome, durationMS: finished, modelCall: current))
    }

    /// Records the turn once, on whichever path ends it.
    mutating func summarize(_ outcome: DiagnosticOutcome, error: Error? = nil, cancelReason: AgentTurnDiagnostic.CancelReason? = nil) {
        if call != nil { endCall(outcome) }
        var turn = summary
        turn.harness = evidence
        if outcome == .cancelled { turn.cancelReason = cancelReason }
        var transportCode: Int?
        if outcome == .failed, let error, let failure = Self.failure(error) {
            turn.failure = failure.category; turn.httpStatus = failure.httpStatus
            if case ModelError.transport(let code) = error { transportCode = code }
        }
        diagnostics?.emit("turnSummary", subsystem: .agent, context: context,
                          details: .init(outcome: outcome, code: transportCode, durationMS: Self.milliseconds(started, .now),
                                         agent: configuration, turn: turn))
    }

    private mutating func add(_ tokens: AgentTurnDiagnostic.Tokens) {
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
    static func failure(_ error: Error) -> (category: AgentFailureCategory, httpStatus: Int?)? {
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
        case nil: AgentFailureCategory.client(error).map { ($0, nil) }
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

extension AgentTurnDiagnostic.Tokens {
    /// Nil when OpenAI reported no usage. The total is input plus output, as OpenAI counts it.
    init?(_ usage: ModelUsage) {
        guard usage.inputTokens != nil || usage.outputTokens != nil else { return nil }
        let input = usage.inputTokens ?? 0, output = usage.outputTokens ?? 0
        self.init(input: input, cachedInput: usage.cachedInputTokens ?? 0, output: output,
                  reasoningOutput: usage.reasoningTokens ?? 0, total: input + output,
                  cacheWriteInput: usage.cacheWriteInputTokens)
    }
}
