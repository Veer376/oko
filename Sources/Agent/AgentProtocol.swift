import Foundation

enum AgentError: Error, Equatable {
    case launchFailed
    case serverClosed
    case invalidResponse
    case responseTooLarge
    case timedOut
    case signInRequired
    case localRequestFailed(String)
    /// A rejection or terminal failure reported by the model endpoint.
    case turnFailed(String)
    case interrupted
    case unexpectedRequest(String)

    var userMessage: String {
        switch self {
        case .launchFailed: "\(AppBrand.displayName) could not start the agent runtime."
        case .serverClosed: "The model connection closed unexpectedly. Try again."
        case .invalidResponse: "The model endpoint returned an invalid response."
        case .responseTooLarge: "The response exceeded \(AppBrand.displayName)’s 64 MiB message limit."
        case .timedOut: "\(AppBrand.displayName) did not receive a response in time. Try again."
        case .signInRequired: "Your ChatGPT session needs a fresh sign-in. Reconnect in Settings."
        case .localRequestFailed(let detail): detail
        case .turnFailed(let detail): "Request failed: \(String(detail.prefix(240)))"
        case .interrupted: "Response interrupted."
        case .unexpectedRequest: "The agent requested an operation this client does not implement."
        }
    }
}

enum AgentPhase: Equatable, Sendable {
    case idle, connecting, working, awaitingInput, stopping, completed, interrupted, failed
    var isRunning: Bool { self == .connecting || self == .working || self == .awaitingInput }
}

struct AgentDisplay: Equatable, Sendable {
    var phase: AgentPhase = .idle
    var question = ""
    var answer = ""
    var error: String?
    var threadID: String?
    var queuedQuestions: [String] = []
    var activity: String?
    var sceneSummary: String?
    // The agent assigns this when a queued submission actually becomes current.
    var submissionIdentity: AgentSubmissionIdentity?
    // The exact accepted input, including steering within an existing turn.
    // Presentation must not infer this identity by comparing question text.
    var currentInputID: UUID?
    var isVisible: Bool {
        switch phase {
        case .idle: false
        default: true
        }
    }
    var heading: String {
        switch phase {
        case .idle: "Ready"
        case .connecting: "Connecting"
        case .working: "\(AppBrand.displayName) responding"
        case .awaitingInput: "Input needed"
        case .stopping: "Stopping"
        case .completed: "\(AppBrand.displayName) answered"
        case .interrupted: "Response interrupted"
        case .failed: "Request failed"
        }
    }
}

enum AgentClientEvent: Sendable {
    /// `text` and `itemDelta` for an assistant message carry visible text only: blocks
    /// addressed to the host are removed here and announced as `block`.
    case thread(String), text(String), activity(String)
    /// Structured timeline item payload. Its readers remove blocks with `AgentBlockScanner.scan`.
    case item(turnID: String, value: JSONValue, completed: Bool)
    case itemDelta(turnID: String, itemID: String, kind: String, delta: String)
    case block(AgentBlockEvent)
    case turnStarted(String), turnEnded(id: String, status: String)
    case turnInfo(AgentTurnInfo)
    /// Inputs may now be consumed remotely, even if the acknowledgement is lost.
    case inputSent
}
