import AppKit
import Foundation
import Synchronization
@testable import Oko

enum HarnessBenchmarkIssue: String, Error {
    case credentialUnavailable, signInExpired, rateLimited, unsupportedAccount, invalidOutput
    case nativeStartup, nativeProtocol, captureUnavailable, unexpectedTool
    case okoRunning, warmupFailed
}

struct HarnessBenchmarkFailure: Error {
    let issue: HarnessBenchmarkIssue
    let httpStatus: Int?
    let message: String
}

enum HarnessBenchmarkPreflight {
    static let bundleID = "dev.macvoicecompanion.prototype"

    static func requireOkoStopped() throws {
        try check(okoProcessIDs: NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier),
                  currentProcessID: ProcessInfo.processInfo.processIdentifier)
    }

    static func check(okoProcessIDs: [pid_t], currentProcessID: pid_t) throws {
        // XCTest runs inside an Oko host; only that process is safe to exclude.
        guard !okoProcessIDs.contains(where: { $0 != currentProcessID }) else { throw HarnessBenchmarkIssue.okoRunning }
    }
}

/// Test-only, read-only sign-in access. A new snapshot is loaded for every direct request.
/// No credential is passed to the native child; Codex owns its ordinary sign-in lifecycle.
final class HarnessBenchmarkCredential: ModelAuthorizing, Sendable {
    private struct AuthFile: Decodable {
        struct Tokens: Decodable { let access_token: String; let account_id: String? }
        let tokens: Tokens
    }

    let home: URL
    private let secrets = Mutex<Set<String>>([])
    static let endpoint = URL(string: "https://chatgpt.com/backend-api/codex/responses")!

    init(home: URL) { self.home = home }

    private func readForLiveRun() throws -> ModelAuthorization {
        guard ProcessInfo.processInfo.environment["OKO_HARNESS_BENCHMARK"] == "live" else { throw HarnessBenchmarkIssue.credentialUnavailable }
        let file = home.appendingPathComponent("auth.json")
        guard file.resolvingSymlinksInPath() == file.standardizedFileURL,
              let data = try? Data(contentsOf: file),
              let auth = try? JSONDecoder().decode(AuthFile.self, from: data),
              !auth.tokens.access_token.isEmpty else {
            throw HarnessBenchmarkIssue.credentialUnavailable
        }
        let token = auth.tokens.access_token
        secrets.withLock { $0.insert(token); if let account = auth.tokens.account_id { $0.insert(account) } }
        // Only the ordinary ChatGPT host is covered; do not guess an enterprise/residency route.
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { throw HarnessBenchmarkIssue.credentialUnavailable }
        var claims = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        claims += String(repeating: "=", count: (4 - claims.count % 4) % 4)
        guard let bytes = Data(base64Encoded: claims), let jwt = try? JSONDecoder().decode(JSONValue.self, from: bytes) else {
            throw HarnessBenchmarkIssue.credentialUnavailable
        }
        let accountClaims = jwt["https://api.openai.com/auth"]
        guard ["plus", "pro"].contains(accountClaims["chatgpt_plan_type"].string ?? ""),
              accountClaims["chatgpt_account_is_fedramp"] != .bool(true) else { throw HarnessBenchmarkIssue.unsupportedAccount }
        guard let account = auth.tokens.account_id ?? accountClaims["chatgpt_account_id"].string, !account.isEmpty else {
            throw HarnessBenchmarkIssue.credentialUnavailable
        }
        secrets.withLock { $0.insert(account) }
        if let expires = jwt["exp"].int, Date() >= Date(timeIntervalSince1970: Double(expires)) { throw HarnessBenchmarkIssue.signInExpired }
        return .init(endpoint: Self.endpoint, headers: ["Authorization": "Bearer \(token)", "ChatGPT-Account-ID": account])
    }

    func authorization() async throws -> ModelAuthorization {
        do { return try readForLiveRun() }
        catch HarnessBenchmarkIssue.signInExpired { throw ModelError.signInExpired }
        catch { throw ModelError.failed(code: (error as? HarnessBenchmarkIssue)?.rawValue ?? "credentialUnavailable",
                                       message: "Oko sign-in is unavailable for this direct request.") }
    }

    func sanitize(_ string: String) -> String {
        // The child can rotate sign-in during its own request. Refresh only our in-memory
        // redaction snapshot before exporting its error; this never refreshes sign-in.
        _ = try? readForLiveRun()
        return secrets.withLock { values in
            guard !values.isEmpty else { return "[message withheld: sign-in unavailable]" }
            return Self.sanitize(string, secrets: values)
        }
    }

    static func sanitize(_ string: String, secrets: Set<String>) -> String {
        var text = string
        for secret in secrets.sorted(by: { $0.count > $1.count }) where !secret.isEmpty {
            text = text.replacingOccurrences(of: secret, with: "[redacted]")
        }
        return DiagnosticRedactor().redact(text)
            .replacingOccurrences(of: #"(?i)[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#, with: "[email]", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b"#, with: "[id]", options: .regularExpression)
            .replacingOccurrences(of: #"/Users/[^\s"\\]+"#, with: "[path]", options: .regularExpression)
    }
}

/// The same stdio transport, initialize identity, thread inputs and turn RPC as CodexClient.
/// The measuring child uses its existing Oko sign-in; the capture child is anonymous.
struct HarnessBenchmarkCodex {
    struct Turn {
        let thread: String
        var id: String? = nil
        var firstTextMS: Double? = nil
        var completedMS: Double? = nil
        var dispatchedMS: Double? = nil
        var acknowledgedMS: Double? = nil
        var firstReasoningMS: Double? = nil
        var usage: ModelUsage? = nil
        var outcome = "failed"
        var error: String? = nil
        var message: String? = nil
        var httpStatus: Int? = nil
        var encounteredRetry = false
    }

    private let transport: CodexTransport
    private let generation: UUID
    private let provider: String
    private var inbound: AsyncThrowingStream<Data, Error>.Iterator
    private var nextID = 1
    private(set) var approachingRateLimit = false

    /// Added to every benchmark's Codex: no analytics or feedback, and commands may only read the
    /// workspace and the minimal system paths, with no network.
    static let restrictions = ["-c", "analytics.enabled=false", "-c", "feedback.enabled=false",
        "-c", "default_permissions=\"harness-benchmark\"",
        // Codex splits -c paths on dots; quoted map keys belong inside the TOML value.
        "-c", "permissions.harness-benchmark={filesystem={\":minimal\"=\"read\",\":workspace_roots\"=\"read\"},network={enabled=false}}"]

    static func launch(_ settings: CodexRuntimeSettings, childHome: URL, capture: Bool) async throws -> Self {
        if !capture { try HarnessBenchmarkPreflight.requireOkoStopped() }
        let transport = CodexTransport(), generation = UUID()
        let stream = try await transport.open(settings, generation: generation)
        var client = Self(transport: transport, generation: generation, provider: capture ? "harness_capture" : "openai",
                          inbound: stream.makeAsyncIterator())
        do {
            let initialized = try await client.rpc("initialize", [
                "clientInfo": .object(["name": .string("oko"), "title": .string(AppBrand.displayName), "version": .string("0.3.0")]),
                "capabilities": .object(["experimentalApi": .bool(true)])
            ])
            guard initialized["userAgent"].string?.range(of: #"/0\.157\.0(?:\s|$)"#, options: .regularExpression) != nil,
                  let home = initialized["codexHome"].string,
                  URL(fileURLWithPath: home).resolvingSymlinksInPath() == childHome.resolvingSymlinksInPath() else {
                throw HarnessBenchmarkIssue.nativeStartup
            }
            try await transport.send(.init(method: "initialized"), generation: generation)
            if !capture {
                let account = try await client.rpc("account/read", ["refreshToken": .bool(false)])
                guard account["account"] != .null else { throw HarnessBenchmarkIssue.signInExpired }
                let models = try await client.rpc("model/list", [:])
                guard models["data"].array.contains(where: { $0["model"].string == settings.openAIModel || $0["id"].string == settings.openAIModel }) else {
                    throw HarnessBenchmarkIssue.nativeStartup
                }
            }
            return client
        } catch {
            await client.close()
            throw error
        }
    }

    func close() async { await transport.close(generation: generation) }

    mutating func prepare(workspace: URL, tools: [CodexDynamicTool]) async throws -> String {
        let thread = try await rpc("thread/start", [
            "cwd": .string(workspace.path), "approvalPolicy": .string("never"), "permissions": .string("harness-benchmark"),
            "model": .string(CodexRuntimeSettings.model), "modelProvider": .string(provider),
            "developerInstructions": .string(try AgentPrompts.instructions(workspace: workspace, hostActions: AgentPrompts.hostActions)),
            "dynamicTools": .array(CodexDynamicTool.definitions(tools)), "ephemeral": .bool(true)
        ])
        guard let id = thread["thread"]["id"].string, thread["activePermissionProfile"]["id"].string == "harness-benchmark" else {
            throw HarnessBenchmarkFailure(issue: .nativeProtocol, httpStatus: nil,
                                          message: "thread/start did not return a thread with the benchmark permission profile.")
        }
        return id
    }

    mutating func run(thread: String, input: [JSONValue]) async throws -> Turn {
        let watchdog = timeout(); defer { watchdog.cancel() }
        let started = Self.now
        var turn = Turn(thread: thread), phases: [String: String] = [:], firstByItem: [String: Double] = [:]
        let id = allocateID()
        let params: [String: JSONValue] = ["threadId": .string(thread), "input": .array(input),
            "model": .string(CodexRuntimeSettings.model), "effort": .string("low"), "serviceTierForTurn": .string("default"),
            "clientUserMessageId": .null, "approvalPolicy": .string("never"), "permissions": .string("harness-benchmark")]
        turn.dispatchedMS = (Self.now - started) * 1000
        try await transport.send(.init(id: id, method: "turn/start", params: .object(params)), generation: generation)
        var terminal = false, interruptSent = false
        while !terminal || turn.acknowledgedMS == nil {
            let (packet, observed) = try await receive()
            let offset = (observed - started) * 1000
            if packet.id == id && packet.method == nil {
                if let error = packet.error {
                    turn.error = "nativeProtocol"
                    turn.message = error["message"].string ?? "Codex rejected turn/start."
                    turn.httpStatus = CodexFailureCategory.classify(error)?.httpStatus
                    return turn
                }
                guard let acknowledged = packet.result?["turn"]["id"].string, turn.id == nil || turn.id == acknowledged else {
                    turn.error = "nativeProtocol"; turn.message = "Codex returned an invalid turn acknowledgement."
                    return turn
                }
                turn.id = acknowledged; turn.acknowledgedMS = offset
                continue
            }
            guard let method = packet.method, let params = packet.params, params["threadId"].string == thread,
                  let notificationTurn = params["turnId"].string ?? params["turn"]["id"].string,
                  turn.id == nil || turn.id == notificationTurn else { continue }
            turn.id = notificationTurn
            let item = params["item"], type = item["type"].string, itemID = params["itemId"].string ?? item["id"].string ?? "message"
            if let phase = item["phase"].string { phases[itemID] = phase }
            if type == "reasoning" || method.hasPrefix("item/reasoning/"), turn.firstReasoningMS == nil { turn.firstReasoningMS = offset }
            if ["commandExecution", "fileChange", "webSearch", "mcpToolCall", "dynamicToolCall", "imageGeneration"].contains(type ?? "") {
                turn.outcome = "toolUsing"
                if !interruptSent && !terminal {
                    interruptSent = true
                    try await transport.send(.init(id: allocateID(), method: "turn/interrupt", params: .object([
                        "threadId": .string(thread), "turnId": .string(notificationTurn)
                    ])), generation: generation)
                }
            }
            if method == "item/agentMessage/delta", let delta = params["delta"].string,
               !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, firstByItem[itemID] == nil { firstByItem[itemID] = offset }
            if method == "thread/tokenUsage/updated", let usage = CodexTurnDiagnostic.Tokens(params["tokenUsage"]["last"]) {
                turn.usage = .init(inputTokens: usage.input, cachedInputTokens: usage.cachedInput, reasoningTokens: usage.reasoningOutput, outputTokens: usage.output)
            }
            if method == "error" {
                if params["willRetry"] == .bool(true) { turn.encounteredRetry = true }
                if let error = CodexFailureCategory.classify(params["error"]) {
                    turn.error = error.category == .unauthorized ? "signInExpired" : error.category.rawValue
                    turn.httpStatus = error.httpStatus
                    turn.message = params["error"]["message"].string
                    if error.category == .unauthorized || error.httpStatus == 401 { return turn }
                    if [.usageLimitExceeded, .rateLimitExceeded].contains(error.category) || error.httpStatus == 429 { approachingRateLimit = true }
                }
            }
            if method == "turn/completed" {
                terminal = true
                turn.completedMS = offset
                if let error = CodexFailureCategory.classify(params["turn"]["error"]) {
                    if [.usageLimitExceeded, .rateLimitExceeded].contains(error.category) || error.httpStatus == 429 { approachingRateLimit = true }
                    turn.error = error.category == .unauthorized ? "signInExpired" : error.category.rawValue
                    turn.httpStatus = error.httpStatus
                    turn.message = params["turn"]["error"]["message"].string
                }
                if turn.outcome != "toolUsing", params["turn"]["status"].string == "completed" { turn.outcome = "completed" }
            }
        }
        turn.firstTextMS = firstByItem.filter { phases[$0.key] != "commentary" }.values.min()
        if turn.outcome == "completed" && (turn.firstTextMS == nil || turn.encounteredRetry) {
            turn.outcome = "failed"; turn.error = turn.encounteredRetry ? "nativeRetry" : "noAnswerDelta"
            turn.message = turn.message ?? (turn.encounteredRetry ? "Codex retried this sample." : "No answer text delta was received.")
        } else if turn.outcome == "failed", turn.message == nil {
            turn.message = "Codex did not complete this turn."
        }
        return turn
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private mutating func allocateID() -> CodexRequestID { defer { nextID += 1 }; return .integer(nextID) }

    private mutating func rpc(_ method: String, _ fields: [String: JSONValue]) async throws -> JSONValue { try await rpc(method, .object(fields)) }

    private mutating func rpc(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        let watchdog = timeout(); defer { watchdog.cancel() }
        let id = allocateID()
        try await transport.send(.init(id: id, method: method, params: params), generation: generation)
        while true {
            let (packet, _) = try await receive()
            if packet.id == id && packet.method == nil {
                if let error = packet.error {
                    throw HarnessBenchmarkFailure(issue: .nativeProtocol, httpStatus: CodexFailureCategory.classify(error)?.httpStatus,
                                                  message: error["message"].string ?? "Codex rejected the request.")
                }
                guard let result = packet.result else {
                    throw HarnessBenchmarkFailure(issue: .nativeProtocol, httpStatus: nil,
                                                  message: "Codex returned no result for \(method).")
                }
                return result
            }
        }
    }

    private mutating func receive() async throws -> (CodexPacket, TimeInterval) {
        while let bytes = try await inbound.next() {
            let time = Self.now
            try Task.checkCancellation()
            let packet = try JSONDecoder().decode(CodexPacket.self, from: bytes)
            if let method = packet.method, let id = packet.id {
                // Test host never grants a tool call, escalation, or token refresh.
                try await transport.send(.init(id: id, error: .object(["code": .integer(-32601), "message": .string("Benchmark does not grant requests.")])), generation: generation)
                if method == "account/chatgptAuthTokens/refresh" { throw HarnessBenchmarkIssue.signInExpired }
                continue
            }
            if packet.method == "account/rateLimits/updated" {
                let quota = packet.params?["rateLimits"] ?? .null
                for name in ["primary", "secondary"] {
                    switch quota[name]["usedPercent"] {
                    case .integer(let percent) where percent >= 90: approachingRateLimit = true
                    case .number(let percent) where percent >= 90: approachingRateLimit = true
                    default: break
                    }
                }
            }
            return (packet, time)
        }
        try Task.checkCancellation()
        throw HarnessBenchmarkFailure(issue: .nativeProtocol, httpStatus: nil,
                                      message: "Codex closed its output before the next protocol packet.")
    }

    private func timeout() -> Task<Void, Never> {
        Task { [transport, generation] in
            do { try await Task.sleep(for: .seconds(90)) } catch { return }
            guard !Task.isCancelled else { return }
            await transport.close(generation: generation)
        }
    }
}
