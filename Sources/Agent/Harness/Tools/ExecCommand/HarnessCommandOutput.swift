import Foundation

/// Adapts Codex rust-v0.157.0's function-tool text header and approximate token budget.
/// Keep typed termination information; a signal, Stop or unknown wait is not an exit code.
struct HarnessCommandOutput: Sendable {
    let text: String
    let status: String
    var exitCode: Int? = nil
    var processID: Int32? = nil
    var durationMS = 0
    var cleanupConfirmed = true
    var truncated = false

    static func notExecuted(_ reason: String, interrupted: Bool = false) -> Self {
        .init(text: "Command not executed: " + reason, status: interrupted ? "interrupted" : "failed")
    }

    init(result: CommandResult, tokens: Int, timeoutMS: Int, networkAllowed: Bool = true) {
        let parts = result.duration.components
        let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        durationMS = Int(seconds * 1000); processID = result.processID
        var lines = [String(format: "Wall time: %.4f seconds", locale: Locale(identifier: "en_US_POSIX"), seconds)]
        switch result.end {
        case .exited(let code):
            exitCode = Int(code); status = code == 0 ? "completed" : "failed"
            lines.append("Process exited with code \(code)")
        case .signalled(let signal): status = "failed"; lines.append("Process terminated by signal \(signal)")
        case .timedOut: status = "failed"; lines.append("Command timed out after \(timeoutMS) milliseconds")
        case .stopped: status = "interrupted"; lines.append(result.processID == nil ? "Command not executed: interrupted before launch" : "aborted by user")
        case .accessRevoked: status = "interrupted"; lines.append(result.processID == nil ? "Command not executed: access changed" : "Command stopped: access changed")
        case .couldNotStart(let failure): status = "failed"; lines.append("Command could not start: \(failure)")
        case .statusUnavailable: status = "failed"; cleanupConfirmed = false; lines.append("Command status unavailable; cleanup could not be confirmed")
        }
        for issue in result.issues {
            switch issue {
            case .signal, .wait: cleanupConfirmed = false
            default: break
            }
            lines.append("Command warning: \(issue)")
        }
        if case .exited(let code) = result.end, code != 0 {
            let output = result.combined.text.lowercased()
            if ["permission denied", "operation not permitted", "read-only file system"].contains(where: output.contains) {
                lines.append("Possibly blocked by the sandbox. To use another path, retry with it in resources. Earlier steps may have run.")
            }
            // The sandbox gives a blocked program no reason; Oko knows the Internet was off for it.
            if !networkAllowed { lines.append("Internet is off for commands. If this needed it, retry with resources.network; Oko asks the user.") }
        }
        let captured = result.combined
        let originalTokens = captured.totalBytes / 4 + (captured.totalBytes % 4 == 0 ? 0 : 1)
        if captured.droppedBytes > 0 || captured.totalBytes > UInt64(tokens * 4) {
            lines.append("Original token count: \(originalTokens) (approximate, from bytes read)")
        }
        lines.append("Output:")
        if captured.droppedBytes > 0 { lines.append("Warning: \(captured.droppedBytes) bytes omitted by the capture limit.") }
        // Raw head/tail remain intact in CommandResult; this is model/timeline presentation only.
        let output = captured.droppedBytes == 0 ? String(decoding: captured.head + captured.tail, as: UTF8.self) :
            String(decoding: captured.head, as: UTF8.self) + "\n[output omitted]\n" + String(decoding: captured.tail, as: UTF8.self)
        truncated = captured.droppedBytes > 0 || output.utf8.count > tokens * 4
        lines.append(Self.truncate(output, bytes: tokens * 4))
        text = lines.joined(separator: "\n")
    }

    private init(text: String, status: String) { self.text = text; self.status = status }

    static func truncate(_ text: String, bytes: Int) -> String {
        let data = Array(text.utf8)
        guard data.count > bytes else { return text }
        var left = min(bytes / 2, data.count), right = max(left, data.count - bytes / 2)
        // Retain complete UTF-8 scalars, including when the requested budget is zero or odd.
        while left > 0 && data[left] & 0xC0 == 0x80 { left -= 1 }
        while right < data.count && data[right] & 0xC0 == 0x80 { right += 1 }
        return "Warning: truncated output\n" + String(decoding: data[..<left], as: UTF8.self) +
            "\n…\((right - left + 3) / 4) tokens truncated…\n" + String(decoding: data[right...], as: UTF8.self)
    }
}
