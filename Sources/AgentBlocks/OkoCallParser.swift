import Foundation

/// A single typed value parsed from a bare ```` ```oko ```` call block.
enum OkoCallValue: Equatable, Sendable {
    case integer(Int)
    case number(Double)
    case string(String)
    case bool(Bool)

    var intValue: Int? {
        switch self {
        case .integer(let v): return v
        case .number(let d) where d.isFinite && d.rounded() == d && d >= Double(Int.min) && d <= Double(Int.max):
            return Int(d)
        default: return nil
        }
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
}

/// One argument inside a function call, either named (`x: 420`) or positional (`420`).
struct OkoCallArgument: Equatable, Sendable {
    var name: String?
    var value: OkoCallValue
}

/// One parsed function call from a bare ```` ```oko ```` block.
struct OkoCall: Equatable, Sendable {
    var name: String
    var arguments: [OkoCallArgument]

    func argument(named name: String, positionalIndex: Int? = nil) -> OkoCallValue? {
        if let match = arguments.first(where: { $0.name == name }) {
            return match.value
        }
        if let index = positionalIndex, index >= 0, index < arguments.count, arguments[index].name == nil {
            return arguments[index].value
        }
        return nil
    }
}

enum OkoCallParseError: Error, Equatable, Sendable {
    case emptyBlock
    case invalidSyntax(line: Int, reason: String)
}

/// Deterministic, zero-eval parser for bare ```` ```oko ```` call blocks:
/// ```oko
/// point_on_screen(x: 420, y: 310, label: "Enable Screen Access")
/// ```
enum OkoCallParser {
    static func parse(_ body: String) -> Result<[OkoCall], OkoCallParseError> {
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var calls: [OkoCall] = []
        for (idx, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("//") { continue }
            switch parseLine(trimmed, lineNumber: idx + 1) {
            case .success(let call): calls.append(call)
            case .failure(let error): return .failure(error)
            }
        }
        guard !calls.isEmpty else { return .failure(.emptyBlock) }
        return .success(calls)
    }

    private static func parseLine(_ line: String, lineNumber: Int) -> Result<OkoCall, OkoCallParseError> {
        var cursor = Cursor(line)
        cursor.skipWhitespace()
        guard let name = cursor.readIdentifier(), !name.isEmpty else {
            return .failure(.invalidSyntax(line: lineNumber, reason: "Expected function name"))
        }
        cursor.skipWhitespace()
        guard cursor.consume("(") else {
            return .failure(.invalidSyntax(line: lineNumber, reason: "Expected '(' after \(name)"))
        }

        var args: [OkoCallArgument] = []
        cursor.skipWhitespace()
        if !cursor.consume(")") {
            while true {
                cursor.skipWhitespace()
                let saved = cursor
                var argName: String?
                if let ident = cursor.readIdentifier() {
                    cursor.skipWhitespace()
                    if cursor.consume(":") {
                        argName = ident
                        cursor.skipWhitespace()
                    } else {
                        // Not a named parameter; backtrack and parse as a literal (e.g., true/false).
                        cursor = saved
                    }
                }
                guard let value = cursor.readValue() else {
                    return .failure(.invalidSyntax(line: lineNumber, reason: "Invalid argument value"))
                }
                args.append(.init(name: argName, value: value))
                cursor.skipWhitespace()
                if cursor.consume(")") { break }
                guard cursor.consume(",") else {
                    return .failure(.invalidSyntax(line: lineNumber, reason: "Expected ',' or ')'"))
                }
            }
        }

        cursor.skipWhitespace()
        _ = cursor.consume(";")
        cursor.skipWhitespace()
        guard cursor.isAtEnd else {
            return .failure(.invalidSyntax(line: lineNumber, reason: "Unexpected trailing characters"))
        }
        return .success(.init(name: name, arguments: args))
    }

    private struct Cursor {
        private let scalars: [Unicode.Scalar]
        private var index = 0

        init(_ text: String) { self.scalars = Array(text.unicodeScalars) }
        var isAtEnd: Bool { index >= scalars.count }
        private var current: Unicode.Scalar? { isAtEnd ? nil : scalars[index] }

        mutating func skipWhitespace() {
            while let s = current, s == " " || s == "\t" || s == "\r" { index += 1 }
        }

        mutating func consume(_ expected: Unicode.Scalar) -> Bool {
            guard current == expected else { return false }
            index += 1
            return true
        }

        mutating func readIdentifier() -> String? {
            guard let first = current, Self.isIdentStart(first) else { return nil }
            let start = index
            index += 1
            while let s = current, Self.isIdentContinue(s) { index += 1 }
            return String(String.UnicodeScalarView(scalars[start..<index]))
        }

        mutating func readValue() -> OkoCallValue? {
            guard let first = current else { return nil }
            if first == "\"" { return readString().map(OkoCallValue.string) }
            if first == "-" || Self.isDigit(first) { return readNumber() }
            if Self.isIdentStart(first) {
                let saved = index
                if let ident = readIdentifier() {
                    if ident == "true" { return .bool(true) }
                    if ident == "false" { return .bool(false) }
                }
                index = saved
                return nil
            }
            return nil
        }

        private mutating func readString() -> String? {
            guard consume("\"") else { return nil }
            var out = String.UnicodeScalarView()
            while let s = current {
                index += 1
                if s == "\"" { return String(out) }
                if s == "\\" {
                    guard let escaped = current else { return nil }
                    index += 1
                    switch escaped {
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    default: out.append(escaped)
                    }
                } else {
                    out.append(s)
                }
            }
            return nil
        }

        private mutating func readNumber() -> OkoCallValue? {
            let start = index
            if current == "-" { index += 1 }
            let digitsStart = index
            while let s = current, Self.isDigit(s) { index += 1 }
            guard index > digitsStart else { index = start; return nil }
            var isFloat = false
            if current == "." {
                isFloat = true
                index += 1
                let fracStart = index
                while let s = current, Self.isDigit(s) { index += 1 }
                guard index > fracStart else { index = start; return nil }
            }
            let text = String(String.UnicodeScalarView(scalars[start..<index]))
            if isFloat {
                guard let value = Double(text), value.isFinite else { return nil }
                return .number(value)
            }
            guard let value = Int(text) else { return nil }
            return .integer(value)
        }

        private static func isIdentStart(_ s: Unicode.Scalar) -> Bool {
            (s >= "a" && s <= "z") || (s >= "A" && s <= "Z") || s == "_"
        }
        private static func isIdentContinue(_ s: Unicode.Scalar) -> Bool {
            isIdentStart(s) || isDigit(s)
        }
        private static func isDigit(_ s: Unicode.Scalar) -> Bool {
            s >= "0" && s <= "9"
        }
    }
}

/// Handles one named function inside a bare ```` ```oko ```` call block.
@MainActor
protocol OkoCallActionHandler: AnyObject {
    var callName: String { get }
    func turnStarted(_ identity: AgentSubmissionIdentity)
    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity)
    func run(_ call: OkoCall, context: AgentBlockContext)
}

extension OkoCallActionHandler {
    func turnStarted(_ identity: AgentSubmissionIdentity) {}
    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {}
}

/// Claims bare ```` ```oko ```` fences (`kind == ""`) in `AgentBlockRouter` and dispatches
/// parsed function calls to registered `OkoCallActionHandler` instances.
@MainActor
final class OkoCallBlockHandler: AgentBlockHandler {
    let kind = ""
    private var handlers: [String: any OkoCallActionHandler] = [:]
    private let diagnostics: DiagnosticStore?

    init(diagnostics: DiagnosticStore? = .shared) {
        self.diagnostics = diagnostics
    }

    func register(_ handler: any OkoCallActionHandler) {
        handlers[handler.callName] = handler
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) {
        for handler in handlers.values { handler.turnStarted(identity) }
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        for handler in handlers.values { handler.turnSteered(turn, by: input) }
    }

    func run(_ block: AgentBlock, context: AgentBlockContext) {
        guard block.closed else { return }
        switch OkoCallParser.parse(block.body) {
        case .failure:
            var details = DiagnosticDetails(outcome: .rejected)
            details.agentBlock = .init(block, position: context.position, disposition: .forwarded)
            diagnostics?.emit("okoCallBlockRejected", subsystem: .agent, context: context.diagnosticContext, details: details)
        case .success(let calls):
            for call in calls {
                guard let handler = handlers[call.name] else {
                    var details = DiagnosticDetails()
                    details.agentBlock = .init(block, position: context.position, disposition: .unknownKind)
                    diagnostics?.emit("okoCallUnhandled", subsystem: .agent, context: context.diagnosticContext, details: details)
                    continue
                }
                handler.run(call, context: context)
            }
        }
    }
}
