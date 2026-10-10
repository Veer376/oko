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
        case .unexpectedRequest: "Codex requested an operation disabled in M2."
        }
    }
}

enum CodexAgentPhase: Equatable, Sendable {
    case idle, connecting, working, completed, interrupted, failed
}

struct CodexAgentDisplay: Equatable, Sendable {
    var phase: CodexAgentPhase = .idle
    var question = ""
    var answer = ""
    var error: String?
    var threadID: String?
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
        case .completed: "Codex answered"
        case .interrupted: "Response interrupted"
        case .failed: "Codex unavailable"
        }
    }
}

enum CodexWire {
    enum Message {
        case response(id: Int, result: [String: Any]?, error: String?)
        case delta(threadID: String, turnID: String, text: String)
        case messageCompleted(threadID: String, turnID: String, text: String)
        case turnCompleted(threadID: String, turnID: String, status: String, error: String?)
        case serverError(threadID: String?, turnID: String?, text: String)
        case serverRequest(id: Int, method: String)
        case forbiddenTool(threadID: String, turnID: String, type: String)
        case ignored
    }

    static func request(id: Int, method: String, params: [String: Any]) -> [String: Any] {
        ["id": id, "method": method, "params": params]
    }

    static func encode(_ object: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else { throw CodexAgentError.invalidResponse }
        var result = try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed])
        result.append(0x0A)
        return result
    }

    static func parse(_ line: Data) throws -> Message {
        guard let root = try JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw CodexAgentError.invalidResponse
        }
        let method = root["method"] as? String
        if let id = root["id"] as? Int {
            if let method { return .serverRequest(id: id, method: method) }
            let error = root["error"] as? [String: Any]
            return .response(
                id: id,
                result: root["result"] as? [String: Any],
                error: error?["message"] as? String
            )
        }
        guard let method, let params = root["params"] as? [String: Any] else { return .ignored }
        let thread = params["threadId"] as? String ?? ""
        let turn = params["turnId"] as? String ?? ""
        switch method {
        case "item/agentMessage/delta":
            let delta = (params["delta"] as? String)
                ?? ((params["delta"] as? [String: Any])?["text"] as? String)
                ?? ""
            return .delta(threadID: thread, turnID: turn, text: delta)
        case "item/completed":
            if let item = params["item"] as? [String: Any],
               item["type"] as? String == "agentMessage" {
                return .messageCompleted(
                    threadID: thread, turnID: turn, text: item["text"] as? String ?? ""
                )
            }
        case "item/started", "item/updated":
            if let item = params["item"] as? [String: Any],
               let type = item["type"] as? String,
               ["commandExecution", "fileChange", "mcpToolCall", "webSearch", "dynamicToolCall"].contains(type) {
                return .forbiddenTool(threadID: thread, turnID: turn, type: type)
            }
        case "turn/completed":
            if let completed = params["turn"] as? [String: Any] {
                let error = completed["error"] as? [String: Any]
                return .turnCompleted(
                    threadID: thread,
                    turnID: completed["id"] as? String ?? turn,
                    status: completed["status"] as? String ?? "failed",
                    error: error?["message"] as? String
                )
            }
        case "error":
            let error = params["error"] as? [String: Any]
            return .serverError(threadID: thread, turnID: turn, text: error?["message"] as? String ?? "Unknown Codex error")
        default: break
        }
        return .ignored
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
