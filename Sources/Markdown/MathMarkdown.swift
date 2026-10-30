import Foundation
import cmark_gfm

/// A presentation-only projection. Stored messages, Copy and speech retain their source.
/// Math is transported to MarkdownUI's image hooks by a private, local-only URL.
struct MarkdownFormula: Hashable, Sendable {
    let latex: String
    let display: Bool
    static let scheme = "companion-math"
    var url: URL {
        let payload = Data(latex.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return URL(string: "\(Self.scheme)://\(display ? "display" : "inline")/\(payload)")!
    }
    init(latex: String, display: Bool) { self.latex = latex; self.display = display }
    init?(url: URL) {
        guard url.scheme == Self.scheme, ["display", "inline"].contains(url.host ?? ""),
              url.query == nil, url.fragment == nil, url.user == nil, url.port == nil,
              url.path.utf8.count <= 5_464 else { return nil }
        var payload = String(url.path.dropFirst()).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload), data.count <= 4_096,
              let latex = String(data: data, encoding: .utf8), !latex.isEmpty else { return nil }
        self.init(latex: latex, display: url.host == "display")
    }
    var withinRenderLimits: Bool {
        guard latex.utf8.count <= 4_096 else { return false }
        var depth = 0, commands = 0
        var escaped = false
        for character in latex {
            if escaped { escaped = false; continue }
            if character == "\\" { commands += 1; escaped = true }
            if character == "{" { depth += 1 }
            if character == "}" { depth = max(0, depth - 1) }
            if depth > 64 { return false }
        }
        return commands <= 128
    }
}

enum MathMarkdown {
    /// Recognizes complete $…$, $$…$$, \(…\), and \[…\]. Code, links,
    /// HTML and reference destinations are protected using CommonMark source ranges.
    /// Unfinished streaming input stays source text until the closer arrives.
    /// Speech supplies a plain-text replacement, sharing recognition without
    /// generating presentation image URLs or invoking a math renderer.
    static func project(_ source: String, canRender: (MarkdownFormula, Bool) -> Bool = { _, _ in true },
                        replacement mathReplacement: ((MarkdownFormula) -> String)? = nil) -> String {
        guard source.contains("$") || source.contains("\\(") || source.contains("\\[") else { return source }
        let bytes = Array(source.utf8)
        let protected = protectedBytes(source, bytes: bytes)
        var escaped = [Bool](repeating: false, count: bytes.count)
        var slashRun = 0
        for (index, byte) in bytes.enumerated() {
            escaped[index] = slashRun % 2 == 1
            slashRun = byte == 92 ? slashRun + 1 : 0
        }
        var result: [UInt8] = []; result.reserveCapacity(bytes.count)
        var i = 0, lineStart = 0
        func whitespace(_ byte: UInt8) -> Bool { [9, 10, 13, 32].contains(byte) }
        while i < bytes.count {
            let start = i
            // Track original-source lines only through consumed bytes. Repeated
            // equations or backslashes on one long line must not rescan its prefix.
            defer { if let newline = bytes[start..<i].lastIndex(of: 10) { lineStart = newline + 1 } }
            guard !protected[i], !escaped[i] else { result.append(bytes[i]); i += 1; continue }
            var opener: [UInt8] = [], closer: [UInt8] = [], display = false
            if bytes[i] == 36 {
                display = i + 1 < bytes.count && bytes[i + 1] == 36
                opener = display ? [36, 36] : [36]; closer = opener
                // Dollar runs and whitespace-opened dollars are literal prose.
                if i > 0 && bytes[i - 1] == 36 || i + opener.count >= bytes.count ||
                    bytes[i + opener.count] == 36 || (!display && whitespace(bytes[i + 1])) {
                    result.append(bytes[i]); i += 1; continue
                }
            } else if bytes[i] == 92, i + 1 < bytes.count, [40, 91].contains(bytes[i + 1]) {
                display = bytes[i + 1] == 91
                opener = [92, bytes[i + 1]]; closer = [92, display ? 93 : 41]
            } else { result.append(bytes[i]); i += 1; continue }
            let contentStart = i + opener.count
            var end = contentStart
            var found = false
            while end + closer.count <= bytes.count, end - contentStart <= 4_096 {
                if !display && bytes[end] == 10 { break }
                if protected[end] { break }
                if !escaped[end], bytes[end..<(end + closer.count)].elementsEqual(closer) {
                    if closer == [36], (end == contentStart || whitespace(bytes[end - 1]) ||
                        (end + 1 < bytes.count && (48...57).contains(bytes[end + 1])) ||
                        (end + 1 < bytes.count && bytes[end + 1] == 36)) {
                        break
                    }
                    found = true; break
                }
                end += 1
            }
            guard found else {
                if display || opener.first == 92 {
                    result.append(contentsOf: bytes[i...]); break
                }
                result.append(bytes[i]); i += 1; continue
            }
            var latex = String(decoding: bytes[contentStart..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            // Container prefixes are short. A longer prefix is prose for sizing;
            // copying an entire long line per equation would be quadratic work.
            let prefix = start - lineStart <= 256 ? String(decoding: bytes[lineStart..<start], as: UTF8.self) : nil
            if let prefix, prefix.range(of: #"^ {0,3}(> ?)+\s*$"#, options: .regularExpression) != nil {
                latex = latex.replacingOccurrences(of: #"(?m)^ {0,3}(> ?)+"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !latex.isEmpty else { result.append(contentsOf: bytes[start..<(end + closer.count)]); i = end + closer.count; continue }
            let formula = MarkdownFormula(latex: latex, display: display)
            let after = end + closer.count
            let tailBound = min(bytes.count, after + 256)
            let newline = bytes[after..<tailBound].firstIndex(of: 10)
            let lineEnd = newline ?? tailBound
            let suffix = String(decoding: bytes[after..<lineEnd], as: UTF8.self)
            let standalone = prefix?.range(of: #"^[ \t]*(> ?)*([-+*] |[0-9]+[.)] )?[ \t]*$"#,
                                          options: .regularExpression) != nil &&
                (newline != nil || tailBound == bytes.count) && suffix.trimmingCharacters(in: .whitespaces).isEmpty
            let replacement: String
            if let mathReplacement {
                result.append(contentsOf: mathReplacement(formula).utf8)
                i = end + closer.count
                continue
            } else if formula.withinRenderLimits && canRender(formula, standalone) {
                replacement = "![Equation](\(formula.url.absoluteString))"
            } else {
                // A valid Markdown code span keeps unsupported TeX visible instead of
                // silently displaying a blank image or interpreting its punctuation.
                let run = latex.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
                let fence = String(repeating: "`", count: run + 1)
                replacement = (display ? "Equation source: " : "") + fence + " " + latex.replacingOccurrences(of: "\n", with: " ") + " " + fence
            }
            result.append(contentsOf: replacement.utf8)
            i = end + closer.count
        }
        return String(decoding: result, as: UTF8.self)
    }

    private static func protectedBytes(_ source: String, bytes: [UInt8]) -> [Bool] {
        var protected = [Bool](repeating: false, count: bytes.count)
        var lines = [0]
        for (index, byte) in bytes.enumerated() where byte == 10 { lines.append(index + 1) }
        func offset(_ line: Int32, _ column: Int32) -> Int {
            guard line > 0, Int(line) <= lines.count else { return bytes.count }
            return min(bytes.count, lines[Int(line) - 1] + max(0, Int(column) - 1))
        }
        func protect(_ range: Range<Int>) {
            for index in range where protected.indices.contains(index) { protected[index] = true }
        }
        if let document = source.withCString({ cmark_parse_document($0, bytes.count, CMARK_OPT_DEFAULT) }) {
            defer { cmark_node_free(document) }
            func visit(_ node: UnsafeMutablePointer<cmark_node>) {
                let type = String(cString: cmark_node_get_type_string(node))
                if ["code", "code_block", "html_inline", "html_block", "link", "image"].contains(type) {
                    let start = offset(cmark_node_get_start_line(node), cmark_node_get_start_column(node))
                    let end = min(bytes.count, offset(cmark_node_get_end_line(node), cmark_node_get_end_column(node)) + 1)
                    if start < end { protect(start..<end) }
                    return
                }
                var child = cmark_node_first_child(node)
                while let current = child { visit(current); child = cmark_node_next(current) }
            }
            visit(document)
        }
        // Reference definitions do not survive into the CommonMark AST.
        for (index, start) in lines.enumerated() {
            let end = index + 1 < lines.count ? lines[index + 1] : bytes.count
            let line = String(decoding: bytes[start..<end], as: UTF8.self)
            if line.range(of: #"^ {0,3}\[[^\]]+\]:"#, options: .regularExpression) != nil { protect(start..<end) }
        }
        return protected
    }
}
