import Foundation

/// Redaction is best effort for user content. Ordinary metadata never accepts text.
struct DiagnosticRedactor: Sendable {
    var secrets: [String] = []

    func redact(_ input: String) -> String {
        var output = input
        for secret in secrets where !secret.isEmpty {
            output = output.replacingOccurrences(of: secret, with: "[REDACTED]")
        }
        let patterns = [
            #"(?i)(authorization[\"']?\s*[:=]\s*[\"']?)([^\r\n]+)"#,
            #"(?i)((?:api[_-]?key|access[_-]?token|refresh[_-]?token|password|client[_-]?secret)\s*[\"']?\s*[:=]\s*[\"']?)([^\s\"'&,}]+)"#,
            #"\b(?:sk-[A-Za-z0-9_-]{12,}|AIza[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)\b"#,
            #"(?i)([?&](?:key|token|code|secret)=)([^&#\s]+)"#
        ]
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            output = regex.stringByReplacingMatches(in: output,
                range: NSRange(output.startIndex..., in: output),
                withTemplate: index == 2 ? "[REDACTED]" : "$1[REDACTED]")
        }
        // Suppress credential material that cannot be safely treated as individual fields.
        if output.contains("-----BEGIN ") { return "[OMITTED credential material]" }
        return output
    }
}

/// Assemble bounded logical stderr lines before sanitizing. Split UTF-8 and secrets
/// never get persisted as unredacted chunk fragments; an oversized line is discarded.
final class DiagnosticStderrReader: @unchecked Sendable {
    private var pending = Data()
    private var discarding = false
    private var atLineStart = true
    private let maximum = 65_536
    private let store: DiagnosticStore?
    private let context: DiagnosticContext
    private var permit: DiagnosticStderrPermit?
    private let redactor: DiagnosticRedactor
    init(store: DiagnosticStore?, context: DiagnosticContext, redactor: DiagnosticRedactor = .init()) {
        self.store = store; self.context = context; self.redactor = redactor
    }

    func append(_ data: Data) {
        store?.emit("stderrReceived", subsystem: .process, context: context,
                    details: .init(byteCount: data.count))
        let active = store?.stderrPermit(context)
        if active != permit {
            if !pending.isEmpty { store?.omitContent(bytes: pending.count, expectedCaptureID: permit?.captureID) }
            pending.removeAll(keepingCapacity: true)
            // A suffix cannot be sanitized without the prefix from the old permit.
            discarding = !atLineStart; permit = active
        }
        guard active != nil else {
            if let last = data.last { atLineStart = last == 10 }
            return
        }
        for byte in data {
            if byte == 10 {
                if !discarding { writeLine() }
                pending.removeAll(keepingCapacity: true); discarding = false; atLineStart = true
            } else {
                atLineStart = false
                if !discarding {
                    if pending.count < maximum { pending.append(byte) }
                    else { pending.removeAll(keepingCapacity: true); discarding = true; store?.omitContent(bytes: maximum + 1, expectedCaptureID: permit?.captureID) }
                }
            }
        }
    }
    func finish() { if !discarding, !pending.isEmpty { writeLine() }; pending.removeAll() }
    private func writeLine() {
        guard let text = String(data: pending, encoding: .utf8) else { store?.omitContent(bytes: pending.count, expectedCaptureID: permit?.captureID); return }
        guard let permit else { return }
        store?.content(redactor.redact(text), kind: .stderr, context: context, expectedCaptureID: permit.captureID, stderrPermit: permit)
    }
}

enum DiagnosticContentKind: String, Codable, Sendable {
    case prompt, transcript, agentDelta, agentFinal, rpcError, stderr, toolCall, toolResult
}
struct DiagnosticStderrPermit: Equatable, Sendable {
    let captureID: UUID
    let revision: UInt64
}
