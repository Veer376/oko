import Foundation

/// The ledger retains the event tail. A resident job can also answer larger output reads.
struct BackgroundCommandJob: Codable, Sendable {
    enum Status: String, Codable {
        case running, finished, failed, stopped, lost
        case timedOut = "timed_out"
        case couldNotStart = "could not start"

        var title: String {
            switch self {
            case .timedOut: "Timed out"
            case .couldNotStart: "Could not start"
            default: rawValue.capitalized
            }
        }
    }

    let id: Int
    let conversation: UUID
    let command: String
    let description: String
    var status = Status.running
    var reason: String?
    var exitCode: Int?
    var signal: Int?
    var seconds: Double = 0
    var outputTail = ""
    var reported = false
    var capture: CommandOutput?

    private enum CodingKeys: String, CodingKey {
        case id, conversation, command, description, status, reason, exitCode, signal, seconds, outputTail, reported
    }

    mutating func finish(_ result: CommandResult, quitting: Bool, stoppedByAgent: Bool) {
        seconds = result.duration / .seconds(1)
        capture = result.combined
        outputTail = result.combined.latest(bytes: 4_000, wholeLines: true)
        if quitting {
            status = .lost
            reason = "Oko quit"
            return
        }
        reported = stoppedByAgent
        switch result.end {
        case .exited(let code):
            status = code == 0 ? .finished : .failed
            exitCode = Int(code)
        case .signalled(let number):
            status = .failed
            signal = Int(number)
        case .timedOut: status = .timedOut
        case .stopped: status = .stopped; reason = "Stopped by the agent"
        case .accessRevoked: status = .stopped; reason = "Access changed"
        case .couldNotStart(let failure):
            status = .couldNotStart
            switch failure {
            case .busy: reason = "The runner is busy"
            case .shutDown: reason = "The runner closed"
            case .invalidRequest: reason = "Invalid command or working directory"
            case .programUnavailable: reason = "Program unavailable"
            case .system(let code): reason = "System error \(code)"
            }
        case .statusUnavailable: status = .failed; reason = "Exit status unavailable"
        }
        if !result.issues.isEmpty {
            reason = ([reason].compactMap { $0 } + result.issues.map { "Command warning: \($0)" }).joined(separator: ". ")
        }
    }

    var statusLine: String {
        var detail = "Job \(id) (\(description)): \(status.rawValue)"
        if let exitCode { detail += " (exit code \(exitCode))" }
        if let signal { detail += " (signal \(signal))" }
        if let reason { detail += ". " + reason }
        return detail
    }

    func reply(bytes: Int, liveOutput: CommandOutput? = nil) -> HarnessCommandOutput {
        let saved = Data(outputTail.utf8)
        let output = liveOutput ?? capture ?? CommandOutput(head: saved, tail: Data(), totalBytes: UInt64(saved.count))
        return .init(text: statusLine + "\nOutput:\n" + output.latest(bytes: bytes), status: "completed", exitCode: exitCode)
    }

    var summary: String {
        let label = description.contains(command) ? status.title : "\(status.title): \(description)"
        return reason.map { "\(label) (\($0))" } ?? label
    }

    var eventPayload: JSONValue {
        var fields: [String: JSONValue] = [
            "job": .integer(id), "description": .string(description), "command": .string(command),
            "status": .string(status.rawValue), "seconds": .number(seconds), "output_tail": .string(outputTail)
        ]
        if let exitCode { fields["exit_code"] = .integer(exitCode) }
        if let signal { fields["signal"] = .integer(signal) }
        return .object(fields)
    }
}
