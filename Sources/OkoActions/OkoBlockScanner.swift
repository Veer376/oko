// File: OkoBlockScanner.swift
// Incrementally separates streamed assistant text from fenced ```oko action blocks without
// depending on chunk boundaries, and frames each completed action call as soon as its
// statement finishes.

import Foundation

/// A fenced ```oko block addressed to the host.
struct OkoBlock: Equatable, Sendable {
    /// The lines between the fences, exactly as written, without the final line break.
    var body = ""
    /// False when the message ended before the closing fence.
    var closed = true
}

/// Separates assistant text into visible text and ```oko action blocks.
///
/// Fences follow CommonMark:
/// - An opener is a line of up to three spaces, three or more backticks or tildes,
///   and the bare info word `oko`.
/// - A closer is a line of the same character, at least as long as the opener, and nothing else.
/// - An ordinary code fence passes through as text, so an `oko` example inside one is not a block.
///
/// Feeding a message in arbitrary pieces produces the exact same output as scanning it whole.
struct OkoBlockScanner {
    enum Output: Equatable {
        /// Safe to show and speak.
        case text(String)
        /// An ```oko fence opened.
        case opened
        /// One complete action call statement inside an open ```oko block.
        case blockCall(String)
        /// An in-flight incomplete action call statement (only emitted when `emitPartialCalls == true`).
        case partialCall(String)
        /// The closing fence arrived (or the stream ended inside the block).
        case block(OkoBlock)
    }

    /// Opt-in flag to emit `.partialCall` updates while multiline calls are still streaming.
    var emitPartialCalls = false

    private struct Open {
        var marker: Unicode.Scalar
        var length: Int
        var indent: Int
        var body = String.UnicodeScalarView()
        var hasLines = false
        var callFramer = ActionCallFramer()
    }
    private enum Mode {
        case text
        case code(marker: Unicode.Scalar, length: Int)
        case block(Open)
    }
    private var mode = Mode.text
    /// The current unfinished line in Unicode scalars so chunk cuts never split graphemes.
    private var line: [Unicode.Scalar] = []
    /// How many scalars of `line` have already been released as visible text.
    private var released = 0

    mutating func feed(_ chunk: String) -> [Output] {
        var sink = Sink()
        for scalar in chunk.unicodeScalars {
            if scalar == "\n" { endLine(terminated: true, into: &sink) } else { line.append(scalar) }
        }
        releasePartialLine(into: &sink)
        return sink.finished()
    }

    /// The message ended. Any still-open block is returned with `closed == false`.
    mutating func finish() -> [Output] {
        var sink = Sink()
        if !line.isEmpty { endLine(terminated: false, into: &sink) }
        if case .block(var open) = mode {
            for rawCall in open.callFramer.finish() {
                sink.append(.blockCall(rawCall))
            }
            sink.append(.block(Self.block(open, closed: false)))
        }
        mode = .text
        return sink.finished()
    }

    static func scan(_ whole: String) -> (visible: String, blocks: [OkoBlock]) {
        guard whole.range(of: "oko", options: .literal) != nil else { return (whole, []) }
        var scanner = Self(), visible = "", blocks: [OkoBlock] = []
        for output in scanner.feed(whole) + scanner.finish() {
            switch output {
            case .text(let text): visible += text
            case .opened, .blockCall, .partialCall: break
            case .block(let block): blocks.append(block)
            }
        }
        return (visible, blocks)
    }

    private mutating func endLine(terminated: Bool, into sink: inout Sink) {
        defer { line.removeAll(keepingCapacity: true); released = 0 }
        switch mode {
        case .text:
            if released == 0, let fence = Fence(line) {
                if fence.isOkoBlock {
                    mode = .block(.init(marker: fence.marker, length: fence.length, indent: fence.indent))
                    sink.append(.opened)
                    return
                }
                mode = .code(marker: fence.marker, length: fence.length)
            }
            sink.text(line[released...], lineBreak: terminated)
        case .code(let marker, let length):
            if let fence = Fence(line), fence.closes(marker: marker, length: length) { mode = .text }
            sink.text(line[released...], lineBreak: terminated)
        case .block(var open):
            if let fence = Fence(line), fence.closes(marker: open.marker, length: open.length) {
                for rawCall in open.callFramer.finish() {
                    sink.append(.blockCall(rawCall))
                }
                mode = .text
                sink.append(.block(Self.block(open, closed: true)))
                return
            }
            // As in CommonMark, strip up to the opener's indentation from each body line.
            var start = 0
            while start < open.indent, start < line.count, line[start] == " " { start += 1 }
            let bodyLine = line[start...]
            if open.hasLines { open.body.append("\n") }
            open.body.append(contentsOf: bodyLine)
            open.hasLines = true
            for rawCall in open.callFramer.feedLine(bodyLine) {
                sink.append(.blockCall(rawCall))
            }
            if emitPartialCalls, let partial = open.callFramer.currentPartialCall {
                sink.append(.partialCall(partial))
            }
            mode = .block(open)
        }
    }

    private mutating func releasePartialLine(into sink: inout Sink) {
        guard released < line.count else { return }
        switch mode {
        case .block: return
        case .text: if released == 0, Fence.mayStart(line) { return }
        case .code: break
        }
        sink.text(line[released...], lineBreak: false)
        released = line.count
    }

    private static func block(_ open: Open, closed: Bool) -> OkoBlock {
        .init(body: String(open.body), closed: closed)
    }

    private struct Sink {
        private var outputs: [Output] = []
        private var pending = String.UnicodeScalarView()
        mutating func text(_ scalars: ArraySlice<Unicode.Scalar>, lineBreak: Bool) {
            pending.append(contentsOf: scalars)
            if lineBreak { pending.append("\n") }
        }
        mutating func append(_ output: Output) { flush(); outputs.append(output) }
        mutating func finished() -> [Output] { flush(); return outputs }
        private mutating func flush() {
            guard !pending.isEmpty else { return }
            outputs.append(.text(String(pending))); pending = .init()
        }
    }

    /// A complete fence line. `mayStart` must stay true for every prefix of a line this accepts.
    private struct Fence {
        var marker: Unicode.Scalar
        var length: Int
        var indent: Int
        var info: [Unicode.Scalar]

        init?(_ line: [Unicode.Scalar]) {
            var index = 0
            while index < line.count, index < 3, line[index] == " " { index += 1 }
            guard index < line.count, line[index] == "`" || line[index] == "~" else { return nil }
            indent = index; marker = line[index]
            while index < line.count, line[index] == marker { index += 1 }
            length = index - indent
            guard length >= 3 else { return nil }
            var rest = line[index...]
            while let first = rest.first, Self.isBlank(first) { rest.removeFirst() }
            while let last = rest.last, Self.isBlank(last) { rest.removeLast() }
            if marker == "`", rest.contains("`") { return nil }
            info = Array(rest)
        }

        func closes(marker: Unicode.Scalar, length: Int) -> Bool {
            self.marker == marker && self.length >= length && info.isEmpty
        }

        /// True only when the fence info string is the bare word `oko`.
        var isOkoBlock: Bool {
            let words = info.split(whereSeparator: Self.isBlank).map { String(String.UnicodeScalarView($0)) }
            return words.count == 1 && words[0] == "oko"
        }

        static func mayStart(_ line: [Unicode.Scalar]) -> Bool {
            var index = 0
            while index < line.count, index < 3, line[index] == " " { index += 1 }
            guard index < line.count else { return true }
            let marker = line[index], start = index
            guard marker == "`" || marker == "~" else { return false }
            while index < line.count, line[index] == marker { index += 1 }
            if index == line.count { return true }
            guard index - start >= 3 else { return false }
            return marker == "~" || !line[index...].contains("`")
        }

        private static func isBlank(_ scalar: Unicode.Scalar) -> Bool { scalar == " " || scalar == "\t" || scalar == "\r" }
    }

    /// Tracks single/triple quotes and parenthesis balance across lines of an ```oko block
    /// so multiline calls stay intact while completed calls emit immediately.
    private struct ActionCallFramer {
        private var buffer: [Unicode.Scalar] = []
        private var inString = false
        private var inTripleString = false
        private var escaping = false
        private var parenDepth = 0
        private var sawOpenParen = false
        /// Set when a line ends right after closing `"""` while still inside one open `(`.
        /// If the next non-blank/non-comment line starts a new statement (`ident(`), the
        /// previous statement closes implicitly instead of swallowing the rest of the block.
        private var awaitingCloseAfterTriple = false

        mutating func feedLine(_ line: ArraySlice<Unicode.Scalar>) -> [String] {
            var emitted: [String] = []
            let scalars = Array(line)
            if awaitingCloseAfterTriple {
                if Self.isBlankOrComment(scalars) {
                    buffer.append("\n")
                    return emitted
                }
                awaitingCloseAfterTriple = false
                if Self.startsNewStatement(scalars) {
                    parenDepth = 0
                    flush(into: &emitted)
                }
            }
            var closedTripleOnLine = false
            var i = 0
            while i < scalars.count {
                let s = scalars[i]
                if inTripleString {
                    buffer.append(s)
                    if s == "\"", i + 2 < scalars.count, scalars[i + 1] == "\"", scalars[i + 2] == "\"" {
                        buffer.append(scalars[i + 1])
                        buffer.append(scalars[i + 2])
                        inTripleString = false
                        closedTripleOnLine = true
                        i += 3
                        continue
                    }
                    i += 1
                    continue
                }
                if inString {
                    buffer.append(s)
                    if escaping {
                        escaping = false
                    } else if s == "\\" {
                        escaping = true
                    } else if s == "\"" {
                        inString = false
                    }
                    i += 1
                    continue
                }
                if s == "/", i + 1 < scalars.count, scalars[i + 1] == "/" {
                    break
                }
                if s != " " && s != "\t" && s != "\r" {
                    closedTripleOnLine = false
                }
                if s == "\"" {
                    if i + 2 < scalars.count, scalars[i + 1] == "\"", scalars[i + 2] == "\"" {
                        buffer.append(s)
                        buffer.append(scalars[i + 1])
                        buffer.append(scalars[i + 2])
                        inTripleString = true
                        i += 3
                        continue
                    }
                    buffer.append(s)
                    inString = true
                    i += 1
                    continue
                }
                if s == "(" {
                    parenDepth += 1
                    sawOpenParen = true
                    buffer.append(s)
                    i += 1
                    continue
                }
                if s == ")" {
                    if parenDepth > 0 { parenDepth -= 1 }
                    buffer.append(s)
                    i += 1
                    continue
                }
                if s == ";", sawOpenParen, parenDepth == 0 {
                    flush(into: &emitted)
                    i += 1
                    continue
                }
                buffer.append(s)
                i += 1
            }
            if inTripleString {
                buffer.append("\n")
            } else if sawOpenParen && parenDepth == 0 {
                flush(into: &emitted)
            } else if closedTripleOnLine && sawOpenParen && parenDepth == 1 {
                awaitingCloseAfterTriple = true
                buffer.append("\n")
            } else if !buffer.isEmpty {
                buffer.append("\n")
            }
            return emitted
        }

        mutating func finish() -> [String] {
            var emitted: [String] = []
            if awaitingCloseAfterTriple {
                awaitingCloseAfterTriple = false
                parenDepth = 0
                flush(into: &emitted)
            }
            return emitted
        }

        var currentPartialCall: String? {
            guard sawOpenParen && (parenDepth > 0 || inTripleString || inString) else { return nil }
            let raw = String(String.UnicodeScalarView(buffer)).trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? nil : raw
        }

        private mutating func flush(into emitted: inout [String]) {
            let raw = String(String.UnicodeScalarView(buffer)).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeAll(keepingCapacity: true)
            sawOpenParen = false
            awaitingCloseAfterTriple = false
            if !raw.isEmpty { emitted.append(raw) }
        }

        private static func isBlankOrComment(_ scalars: [Unicode.Scalar]) -> Bool {
            var i = 0
            while i < scalars.count, scalars[i] == " " || scalars[i] == "\t" || scalars[i] == "\r" { i += 1 }
            if i >= scalars.count { return true }
            return scalars[i] == "/" && i + 1 < scalars.count && scalars[i + 1] == "/"
        }

        private static func startsNewStatement(_ scalars: [Unicode.Scalar]) -> Bool {
            var i = 0
            while i < scalars.count, scalars[i] == " " || scalars[i] == "\t" || scalars[i] == "\r" { i += 1 }
            guard i < scalars.count, isIdentStart(scalars[i]) else { return false }
            i += 1
            while i < scalars.count, isIdentContinue(scalars[i]) { i += 1 }
            while i < scalars.count, scalars[i] == " " || scalars[i] == "\t" || scalars[i] == "\r" { i += 1 }
            return i < scalars.count && scalars[i] == "("
        }

        private static func isIdentStart(_ s: Unicode.Scalar) -> Bool {
            (s >= "a" && s <= "z") || (s >= "A" && s <= "Z") || s == "_"
        }

        private static func isIdentContinue(_ s: Unicode.Scalar) -> Bool {
            isIdentStart(s) || (s >= "0" && s <= "9")
        }
    }
}
