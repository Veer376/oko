import Foundation

enum CodexAgentError: Error, Equatable {
    case executableMissing
    case launchFailed
    case serverClosed
    case invalidResponse
    case timedOut
    case turnFailed(String)
    case interrupted
    case unexpectedRequest(String)

    var userMessage: String {
        switch self {
        case .executableMissing: "Codex CLI not installed. Check Companion settings."
        case .launchFailed: "Codex could not start. Check your installation."
        case .serverClosed: "Codex exited unexpectedly. Try again."
        case .invalidResponse: "Codex returned an invalid response."
        case .timedOut: "Codex did not respond in time. Try again."
        case .turnFailed(let detail): "Codex failed: \(String(detail.prefix(240)))"
        case .interrupted: "Codex response interrupted."
        case .unexpectedRequest: "Codex requested an operation this client does not implement."
        }
    }
}

enum CodexAgentPhase: Equatable, Sendable {
    case idle, connecting, working, awaitingApproval, stopping, completed, interrupted, failed
    var isRunning: Bool { self == .connecting || self == .working || self == .awaitingApproval }
}

struct CodexAgentDisplay: Equatable, Sendable {
    var phase: CodexAgentPhase = .idle
    var question = ""
    var answer = ""
    var error: String?
    var threadID: String?
    var queuedQuestions: [String] = []
    var activity: String?
    var sceneSummary: String?
    // The agent assigns this when a queued submission actually becomes current.
    var submissionIdentity: CodexSubmissionIdentity?
    var isVisible: Bool {
        switch phase {
        case .idle: false
        default: true
        }
    }
    var heading: String {
        switch phase {
        case .idle: "Ready"
        case .connecting: "Connecting to Codex"
        case .working: "Codex responding"
        case .awaitingApproval: "Access needed"
        case .stopping: "Stopping Codex"
        case .completed: "Codex answered"
        case .interrupted: "Response interrupted"
        case .failed: "Codex unavailable"
        }
    }
}


/// Handles partial UTF-8 bytes and several JSON lines in a single pipe read.
/// A large line is rejected rather than growing an unbounded buffer.
struct CodexLineFramer {
    private(set) var pending = Data()
    static let maximumLineLength = 2 * 1024 * 1024

    mutating func append(_ bytes: Data) throws -> [Data] {
        pending.append(bytes)
        var completed = [Data]()
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = pending.prefix(upTo: newline)
            guard line.count <= Self.maximumLineLength else { throw CodexAgentError.invalidResponse }
            if !line.isEmpty { completed.append(Data(line)) }
            pending.removeSubrange(...newline)
        }
        guard pending.count <= Self.maximumLineLength else { throw CodexAgentError.invalidResponse }
        return completed
    }
}
