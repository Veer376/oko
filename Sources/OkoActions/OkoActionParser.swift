// File: OkoActionParser.swift
// Deterministic, zero-eval parser turning ```oko block text into typed `OkoAction` calls
// with scalar, string (including triple-quoted), boolean, string-array, and number-array values.

import Foundation

/// A single typed value parsed from an ```oko action call.
enum OkoActionValue: Equatable, Sendable {
    case integer(Int)
    case number(Double)
    case string(String)
    case bool(Bool)
    case stringArray([String])
    case numberArray([Double])

    var intValue: Int? {
        switch self {
        case .integer(let v): return v
        case .number(let d) where d.isFinite && d.rounded() == d && d >= Double(Int.min) && d <= Double(Int.max):
            return Int(d)
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .integer(let v): return Double(v)
        case .number(let d) where d.isFinite: return d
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

    var stringArrayValue: [String]? {
        if case .stringArray(let values) = self { return values }
        return nil
    }

    var numberArrayValue: [Double]? {
        if case .numberArray(let values) = self { return values }
        return nil
    }

    var intArrayValue: [Int]? {
        guard case .numberArray(let values) = self else { return nil }
        var ints: [Int] = []
        ints.reserveCapacity(values.count)
        for d in values {
            guard d.isFinite, d.rounded() == d, d >= Double(Int.min), d <= Double(Int.max) else { return nil }
            ints.append(Int(d))
        }
        return ints
    }
}

/// One argument inside an action call, either named (`x: 420`) or positional (`420`).
struct OkoActionArgument: Equatable, Sendable {
    var name: String?
    var value: OkoActionValue
}

/// One parsed action call from an ```oko block.
struct OkoAction: Equatable, Sendable {
    var name: String
    var arguments: [OkoActionArgument]
    var rawText: String = ""

    static func == (lhs: OkoAction, rhs: OkoAction) -> Bool {
        lhs.name == rhs.name && lhs.arguments == rhs.arguments
    }

    var kind: OkoActionKind? { OkoActionKind(rawValue: name) }

    func argument(named name: String, positionalIndex: Int? = nil) -> OkoActionValue? {
        if let match = arguments.first(where: { $0.name == name }) {
            return match.value
        }
        if let index = positionalIndex, index >= 0, index < arguments.count, arguments[index].name == nil {
            return arguments[index].value
        }
        return nil
    }
}

/// One in-flight (incomplete) action call whose final string or triple-quoted argument is still streaming.
struct OkoPartialAction: Equatable, Sendable {
    var name: String
    var arguments: [OkoActionArgument]
    var incompleteArgument: String?
}

enum OkoActionParseError: Error, Equatable, Sendable {
    case emptyBlock
    case invalidSyntax(line: Int, reason: String)
}

/// Deterministic parser for ```oko action call statements:
/// ```oko
/// say("Here is the toggle.")
/// ring(x: 420, y: 310, w: 180, h: 48, label: "Screen Access")
/// insert_here(text: """
/// Hi Priya,
///
/// Thanks for the notes.
/// """, replace: "all")
/// ```
enum OkoActionParser {
    static func parse(_ body: String) -> Result<[OkoAction], OkoActionParseError> {
        var cursor = Cursor(body)
        var actions: [OkoAction] = []
        while true {
            cursor.skipWhitespaceAndComments()
            if cursor.isAtEnd { break }
            switch parseAction(&cursor) {
            case .success(let action): actions.append(action)
            case .failure(let error): return .failure(error)
            }
        }
        guard !actions.isEmpty else { return .failure(.emptyBlock) }
        return .success(actions)
    }

    /// Parses an in-flight statement whose final string or triple-quoted argument is still streaming.
    /// Matches `parsePartialStatement` in `Design/present/canvas/spec.js`.
    static func parsePartial(_ raw: String) -> OkoPartialAction? {
        if case .success = parse(raw) { return nil }
        var cursor = Cursor(raw)
        cursor.skipWhitespaceAndComments()
        guard let name = cursor.readIdentifier(), !name.isEmpty else { return nil }
        cursor.skipInlineWhitespace()
        guard cursor.consume("(") else { return nil }

        var args: [OkoActionArgument] = []
        while true {
            cursor.skipWhitespaceAndComments()
            if cursor.isAtEnd || cursor.consume(")") { return nil }
            let saved = cursor
            var argName: String?
            if let ident = cursor.readIdentifier() {
                cursor.skipInlineWhitespace()
                if cursor.consume(":") {
                    argName = ident
                    cursor.skipWhitespaceAndComments()
                } else {
                    cursor = saved
                }
            }
            if cursor.isAtEnd { return nil }
            let beforeValue = cursor
            if let value = cursor.readValue() {
                args.append(.init(name: argName, value: value))
                cursor.skipWhitespaceAndComments()
                if cursor.isAtEnd {
                    return OkoPartialAction(name: name, arguments: args, incompleteArgument: nil)
                }
                if cursor.consume(")") { return nil }
                guard cursor.consume(",") else { return nil }
                continue
            }
            cursor = beforeValue
            if let partialString = cursor.readPartialStringToEnd() {
                args.append(.init(name: argName, value: .string(partialString)))
                return OkoPartialAction(name: name, arguments: args, incompleteArgument: argName)
            }
            return nil
        }
    }

    private static func parseAction(_ cursor: inout Cursor) -> Result<OkoAction, OkoActionParseError> {
        let startLine = cursor.line
        let startOffset = cursor.offset
        guard let name = cursor.readIdentifier(), !name.isEmpty else {
            return .failure(.invalidSyntax(line: startLine, reason: "Expected function name"))
        }
        cursor.skipInlineWhitespace()
        guard cursor.consume("(") else {
            return .failure(.invalidSyntax(line: cursor.line, reason: "Expected '(' after \(name)"))
        }

        var args: [OkoActionArgument] = []
        cursor.skipWhitespaceAndComments()
        if !cursor.consume(")") {
            while true {
                cursor.skipWhitespaceAndComments()
                let saved = cursor
                var argName: String?
                if let ident = cursor.readIdentifier() {
                    cursor.skipInlineWhitespace()
                    if cursor.consume(":") {
                        argName = ident
                        cursor.skipWhitespaceAndComments()
                    } else {
                        cursor = saved
                    }
                }
                let wasTriple = cursor.isTripleQuoteStart
                guard let value = cursor.readValue() else {
                    return .failure(.invalidSyntax(line: cursor.line, reason: "Invalid argument value"))
                }
                args.append(.init(name: argName, value: value))
                let afterValue = cursor
                cursor.skipWhitespaceAndComments()
                if cursor.consume(")") { break }
                if wasTriple && (cursor.isAtEnd || (cursor.line > afterValue.line && cursor.looksLikeStatementStart())) {
                    cursor = afterValue
                    break
                }
                guard cursor.consume(",") else {
                    return .failure(.invalidSyntax(line: cursor.line, reason: "Expected ',' or ')'"))
                }
                cursor.skipWhitespaceAndComments()
                if cursor.consume(")") { break }
            }
        }
        let endOffset = cursor.offset

        cursor.skipInlineWhitespace()
        _ = cursor.consume(";")
        cursor.skipInlineWhitespace()
        if !cursor.isAtEnd && !cursor.isAtLineEndOrComment {
            return .failure(.invalidSyntax(line: cursor.line, reason: "Unexpected trailing characters"))
        }
        let raw = cursor.slice(from: startOffset, to: endOffset)
        return .success(.init(name: name, arguments: args, rawText: raw))
    }

    private struct Cursor {
        private let scalars: [Unicode.Scalar]
        private var index = 0
        private(set) var line = 1

        init(_ text: String) { self.scalars = Array(text.unicodeScalars) }
        var offset: Int { index }
        var isAtEnd: Bool { index >= scalars.count }
        var isTripleQuoteStart: Bool { current == "\"" && peek(1) == "\"" && peek(2) == "\"" }
        func looksLikeStatementStart() -> Bool {
            var copy = self
            guard copy.readIdentifier() != nil else { return false }
            copy.skipInlineWhitespace()
            return copy.current == "("
        }
        func slice(from start: Int, to end: Int) -> String {
            let clampedStart = max(0, min(start, scalars.count))
            let clampedEnd = max(clampedStart, min(end, scalars.count))
            return String(String.UnicodeScalarView(scalars[clampedStart..<clampedEnd]))
        }
        private var current: Unicode.Scalar? { isAtEnd ? nil : scalars[index] }
        private func peek(_ offset: Int) -> Unicode.Scalar? {
            let target = index + offset
            return target < scalars.count ? scalars[target] : nil
        }

        var isAtLineEndOrComment: Bool {
            guard let s = current else { return true }
            if s == "\n" || s == "\r" { return true }
            return s == "/" && peek(1) == "/"
        }

        mutating func skipInlineWhitespace() {
            while let s = current, s == " " || s == "\t" || s == "\r" { index += 1 }
        }

        mutating func skipWhitespaceAndComments() {
            while let s = current {
                if s == " " || s == "\t" || s == "\r" {
                    index += 1
                } else if s == "\n" {
                    index += 1
                    line += 1
                } else if s == "/" && peek(1) == "/" {
                    index += 2
                    while let c = current, c != "\n" { index += 1 }
                } else {
                    break
                }
            }
        }

        mutating func consume(_ expected: Unicode.Scalar) -> Bool {
            guard current == expected else { return false }
            index += 1
            if expected == "\n" { line += 1 }
            return true
        }

        mutating func readIdentifier() -> String? {
            guard let first = current, Self.isIdentStart(first) else { return nil }
            let start = index
            index += 1
            while let s = current, Self.isIdentContinue(s) { index += 1 }
            return String(String.UnicodeScalarView(scalars[start..<index]))
        }

        mutating func readValue() -> OkoActionValue? {
            guard let first = current else { return nil }
            if first == "\"" {
                if peek(1) == "\"" && peek(2) == "\"" {
                    return readTripleQuotedString().map(OkoActionValue.string)
                }
                return readString().map(OkoActionValue.string)
            }
            if first == "[" { return readArray() }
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

        private mutating func readArray() -> OkoActionValue? {
            guard consume("[") else { return nil }
            skipWhitespaceAndComments()
            if consume("]") { return .stringArray([]) }
            if let first = current, first == "-" || Self.isDigit(first) {
                var numbers: [Double] = []
                while true {
                    skipWhitespaceAndComments()
                    guard let value = readNumber(), let double = value.doubleValue else { return nil }
                    numbers.append(double)
                    skipWhitespaceAndComments()
                    if consume("]") { return .numberArray(numbers) }
                    guard consume(",") else { return nil }
                    skipWhitespaceAndComments()
                    if consume("]") { return .numberArray(numbers) }
                }
            }
            var items: [String] = []
            while true {
                skipWhitespaceAndComments()
                guard let item = (current == "\"" && peek(1) == "\"" && peek(2) == "\"")
                    ? readTripleQuotedString() : readString() else { return nil }
                items.append(item)
                skipWhitespaceAndComments()
                if consume("]") { return .stringArray(items) }
                guard consume(",") else { return nil }
                skipWhitespaceAndComments()
                if consume("]") { return .stringArray(items) }
            }
        }

        private mutating func readTripleQuotedString() -> String? {
            guard current == "\"", peek(1) == "\"", peek(2) == "\"" else { return nil }
            index += 3
            if current == "\r" && peek(1) == "\n" {
                index += 2
                line += 1
            } else if current == "\n" {
                index += 1
                line += 1
            }
            var out: [Unicode.Scalar] = []
            while let s = current {
                if s == "\"" && peek(1) == "\"" && peek(2) == "\"" {
                    index += 3
                    if out.last == "\n" {
                        out.removeLast()
                        if out.last == "\r" { out.removeLast() }
                    }
                    return String(String.UnicodeScalarView(out))
                }
                index += 1
                if s == "\n" { line += 1 }
                out.append(s)
            }
            return nil
        }

        mutating func readPartialStringToEnd() -> String? {
            guard current == "\"" else { return nil }
            if peek(1) == "\"" && peek(2) == "\"" {
                index += 3
                if current == "\r" && peek(1) == "\n" {
                    index += 2
                } else if current == "\n" {
                    index += 1
                }
                return String(String.UnicodeScalarView(scalars[index...]))
            }
            index += 1
            var out = String.UnicodeScalarView()
            while let s = current {
                index += 1
                if s == "\\" {
                    guard let escaped = current else { break }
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
            return String(out)
        }

        private mutating func readString() -> String? {
            guard consume("\"") else { return nil }
            var out = String.UnicodeScalarView()
            while let s = current {
                if s == "\n" { return nil }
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

        private mutating func readNumber() -> OkoActionValue? {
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
