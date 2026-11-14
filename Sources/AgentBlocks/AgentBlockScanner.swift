import Foundation

/// A fenced block the agent addressed to the host: ```` ```oko <kind> <options> ````.
struct AgentBlock: Equatable, Sendable {
    /// The word after `oko`, for example `insert_here`. Empty when the fence names none.
    var kind: String
    /// `key=value` words after the kind. A bare word has an empty value.
    var options: [String: String] = [:]
    /// The lines between the fences, exactly as written, without the final line break.
    var body = ""
    /// False when the message ended before the closing fence.
    var closed = true
}

/// Separates assistant text into what the user may see and the blocks meant for the host.
///
/// It knows the fence syntax and nothing about kinds. Fences follow CommonMark, so this
/// scanner and the Markdown renderer agree on where a code block starts and ends:
/// - An opener is a line of up to three spaces, then three or more backticks or tildes,
///   then an info string. The block is addressed to the host when the first word is `oko`.
/// - A closer is a line of the same character, at least as long as the opener, and nothing else.
/// - An ordinary code fence passes through as text, so an `oko` example inside one is not a block.
/// - Quotes and lists are not parsed. A fence line that starts with `>` or a list marker is text.
///
/// Feeding a message in pieces gives the same result as scanning it whole, however it is cut.
/// Text is released as soon as it cannot be part of a fence line, and is never taken back.
struct AgentBlockScanner {
    enum Output: Equatable {
        /// Safe to show and speak.
        case text(String)
        /// An `oko` fence opened. Its body follows as `.block` when the fence closes.
        case opened(kind: String, options: [String: String])
        case block(AgentBlock)
    }

    private struct Open {
        var marker: Unicode.Scalar
        var length: Int
        var indent: Int
        var kind: String
        var options: [String: String]
        var body = String.UnicodeScalarView()
        var hasLines = false
    }
    private enum Mode {
        case text
        case code(marker: Unicode.Scalar, length: Int)
        case block(Open)
    }
    private var mode = Mode.text
    /// The current unfinished line. Scalars, not characters: a chunk boundary can fall
    /// inside a grapheme, and the result must not depend on where it falls.
    private var line: [Unicode.Scalar] = []
    /// How many scalars of `line` have already been released as text.
    private var released = 0

    mutating func feed(_ chunk: String) -> [Output] {
        var sink = Sink()
        for scalar in chunk.unicodeScalars {
            if scalar == "\n" { endLine(terminated: true, into: &sink) } else { line.append(scalar) }
        }
        releasePartialLine(into: &sink)
        return sink.finished()
    }

    /// The message ended. A block still open is returned with `closed` false.
    mutating func finish() -> [Output] {
        var sink = Sink()
        if !line.isEmpty { endLine(terminated: false, into: &sink) }
        if case .block(let open) = mode { sink.append(.block(Self.block(open, closed: false))) }
        mode = .text
        return sink.finished()
    }

    static func scan(_ whole: String) -> (visible: String, blocks: [AgentBlock]) {
        // Text outside a block is never altered, and no block exists without this word.
        guard whole.range(of: "oko", options: .literal) != nil else { return (whole, []) }
        var scanner = Self(), visible = "", blocks: [AgentBlock] = []
        for output in scanner.feed(whole) + scanner.finish() {
            switch output {
            case .text(let text): visible += text
            case .opened: break
            case .block(let block): blocks.append(block)
            }
        }
        return (visible, blocks)
    }

    private mutating func endLine(terminated: Bool, into sink: inout Sink) {
        defer { line.removeAll(keepingCapacity: true); released = 0 }
        switch mode {
        case .text:
            // A line with released text was already judged unable to be a fence.
            if released == 0, let fence = Fence(line) {
                if let (kind, options) = fence.agentBlock {
                    mode = .block(.init(marker: fence.marker, length: fence.length, indent: fence.indent,
                                        kind: kind, options: options))
                    sink.append(.opened(kind: kind, options: options))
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
                mode = .text
                sink.append(.block(Self.block(open, closed: true)))
                return
            }
            // As in CommonMark, the opener's indentation is removed from each body line.
            var start = 0
            while start < open.indent, start < line.count, line[start] == " " { start += 1 }
            if open.hasLines { open.body.append("\n") }
            open.body.append(contentsOf: line[start...])
            open.hasLines = true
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

    private static func block(_ open: Open, closed: Bool) -> AgentBlock {
        .init(kind: open.kind, options: open.options, body: String(open.body), closed: closed)
    }

    /// Collects one call's outputs, joining adjacent text into one piece.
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
            // A backtick fence cannot have a backtick in its info string; that is inline code.
            if marker == "`", rest.contains("`") { return nil }
            info = Array(rest)
        }

        func closes(marker: Unicode.Scalar, length: Int) -> Bool {
            self.marker == marker && self.length >= length && info.isEmpty
        }

        /// The kind and options when the info string starts with the word `oko`.
        var agentBlock: (kind: String, options: [String: String])? {
            let words = info.split(whereSeparator: Self.isBlank).map { String(String.UnicodeScalarView($0)) }
            guard words.first == "oko" else { return nil }
            var options: [String: String] = [:]
            for word in words.dropFirst(2) {
                let parts = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard !parts[0].isEmpty else { continue }
                options[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
            }
            return (words.count > 1 ? words[1] : "", options)
        }

        /// Whether an unfinished line could still become a fence line.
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
}
