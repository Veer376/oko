import Foundation

enum CodexAgentError: Error, Equatable {
    case executableMissing
    case launchFailed
    case serverClosed
    case invalidResponse
    case responseTooLarge
    case timedOut
    case signInRequired
    case localRequestFailed(String)
    /// A rejection or terminal failure reported by the Codex server.
    case turnFailed(String)
    case interrupted
    case unexpectedRequest(String)

    var userMessage: String {
        switch self {
        case .executableMissing: "Codex CLI not installed. Check \(AppBrand.displayName) settings."
        case .launchFailed: "Codex could not start. Check your installation."
        case .serverClosed: "Codex exited unexpectedly. Try again."
        case .invalidResponse: "Codex returned an invalid response."
        case .responseTooLarge: "Codex returned a response larger than \(AppBrand.displayName)’s 64 MiB message limit."
        case .timedOut: "Codex did not respond in time. Try again."
        case .signInRequired: "Your Codex session needs a fresh sign-in. Reconnect to ChatGPT in Settings."
        case .localRequestFailed(let detail): detail
        case .turnFailed(let detail): "Codex failed: \(String(detail.prefix(240)))"
        case .interrupted: "Codex response interrupted."
        case .unexpectedRequest: "Codex requested an operation this client does not implement."
        }
    }
}

enum CodexAgentPhase: Equatable, Sendable {
    case idle, connecting, working, awaitingInput, stopping, completed, interrupted, failed
    var isRunning: Bool { self == .connecting || self == .working || self == .awaitingInput }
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
        case .connecting: "Connecting to Codex"
        case .working: "Codex responding"
        case .awaitingInput: "Input needed"
        case .stopping: "Stopping Codex"
        case .completed: "Codex answered"
        case .interrupted: "Response interrupted"
        case .failed: "Request failed"
        }
    }
}


/// Frames newline-delimited RPC, including inline image results and image-bearing
/// history pages. Keep a finite per-message limit; scan each incoming byte once.
struct CodexLineFramer {
    private(set) var pending = Data()
    static let maximumLineLength = 64 * 1024 * 1024
    private let limit: Int
    private var scannedBytes = 0

    init(limit: Int = Self.maximumLineLength) { self.limit = limit }

    mutating func append(_ bytes: Data) throws -> [Data] {
        pending.append(bytes)
        var completed = [Data]()
        var scanStart = pending.index(pending.startIndex, offsetBy: scannedBytes)
        while let newline = pending[scanStart...].firstIndex(of: 0x0A) {
            let line = pending.prefix(upTo: newline)
            guard line.count <= limit else { throw CodexAgentError.responseTooLarge }
            if !line.isEmpty { completed.append(Data(line)) }
            pending.removeSubrange(...newline)
            scanStart = pending.startIndex
        }
        guard pending.count <= limit else { throw CodexAgentError.responseTooLarge }
        scannedBytes = pending.count
        return completed
    }
}
