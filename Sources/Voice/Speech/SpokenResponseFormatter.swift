import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// A turn-owned Markdown-to-speech stream. The UI keeps the original answer.
///
/// Output is append-only. Incomplete constructs and the last word are held back
/// until whitespace or completion (a terminal dot can still become a domain).
/// A pipe-bearing line waits so that a table header can acquire its separator.
/// Once ordinary words on a line have been spoken, later pipes on that line
/// stay prose: speech cannot retract an already spoken prospective header.
/// This is deliberately conservative lookahead, not a complete Markdown editor.
struct SpokenResponseFormatter {
    static let maximumInputCharacters = 6_000

    private let preservingTags: Set<String>
    private var source = ""
    private var emitted = ""
    private var proseLines = Set<Int>()
    private var finished = false
    /// Content-free diagnostic: a future Markdown interpretation contradicted
    /// text already spoken. The remainder is represented by one truthful cue.
    private(set) var usedConservativeFallback = false

    init(preservingTags: Set<String> = []) {
        self.preservingTags = preservingTags
    }

    mutating func append(_ delta: String) -> String {
        guard !finished, !delta.isEmpty, source.count < Self.maximumInputCharacters else { return "" }
        source += delta.prefix(Self.maximumInputCharacters - source.count)
        return update(final: false)
    }

    mutating func complete() -> String {
        guard !finished else { return "" }
        finished = true
        return update(final: true)
    }

    private mutating func update(final: Bool) -> String {
        guard !usedConservativeFallback else { return "" }
        let stable = stableSource(final: final)
        let rendered = Renderer.render(stable.text, final: final, preservingTags: preservingTags)
        // The stability gate prevents Markdown from rewriting emitted text.
        // Keep the check at the boundary as a last defence against replay.
        guard rendered.hasPrefix(emitted) else {
            // A provisional block newline can temporarily disappear while its
            // closing delimiter arrives. It carries no new spoken content.
            if emitted.hasPrefix(rendered), emitted.dropFirst(rendered.count).allSatisfy(\.isWhitespace) {
                return ""
            }
            usedConservativeFallback = true
            return "\nSee the rest of the response in the conversation.\n"
        }
        let delta = String(rendered.dropFirst(emitted.count))
        emitted = rendered
        proseLines.formUnion(stable.proseLines)
        return delta
    }

    private func stableSource(final: Bool) -> (text: String, proseLines: Set<Int>) {
        let characters = Array(source)
        let lines = source.components(separatedBy: "\n")
        var safeEnd = characters.count
        var protectedLines = proseLines
        var offset = 0
        var fence: (Character, Int)?
        var displayMath: String?
        var tableHeader: Int?
        var inTable = false

        for (number, line) in lines.enumerated() {
            let isLast = number == lines.count - 1
            let trimmed = Self.blockContent(line)
            let fenceRun = Self.fenceRun(line)
            if let active = fence {
                if let run = fenceRun, run.0 == active.0, run.1 >= active.1,
                   trimmed.dropFirst(run.1).trimmingCharacters(in: .whitespaces).isEmpty {
                    fence = nil
                }
                offset += line.count + 1
                continue
            }
            if let run = fenceRun {
                fence = run
                offset += line.count + 1
                continue
            }
            if let marker = displayMath {
                if trimmed.contains(marker) { displayMath = nil }
                offset += line.count + 1
                continue
            }
            if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                let marker = trimmed.hasPrefix("$$") ? "$$" : "\\]"
                if !trimmed.dropFirst(2).contains(marker) { displayMath = marker }
                offset += line.count + 1
                continue
            }
            if let header = tableHeader {
                if isLast && !final {
                    safeEnd = min(safeEnd, header)
                } else if Self.isTableSeparator(line) {
                    inTable = true
                    tableHeader = nil
                } else {
                    tableHeader = nil
                }
            }
            if inTable {
                if trimmed.isEmpty || !line.contains("|") { inTable = false }
                else if isLast && !final { safeEnd = min(safeEnd, offset) }
            }
            if !inTable, line.contains("|"), !protectedLines.contains(number) {
                if isLast && !final { safeEnd = min(safeEnd, offset) }
                else { tableHeader = offset }
            }

            if isLast && !final && !trimmed.isEmpty && !inTable {
                if Self.isPotentialBlockPrefix(line) {
                    safeEnd = min(safeEnd, offset)
                } else if !protectedLines.contains(number) && !line.contains("|") {
                    if line.contains(where: \.isWhitespace) {
                        protectedLines.insert(number)
                    } else {
                        safeEnd = min(safeEnd, offset)
                    }
                }
            }
            offset += line.count + 1
        }
        if !final {
            // A token might still become a URL, an entity, or a decimal. Do not
            // expose it until whitespace terminates it. Newlines remain intact.
            if safeEnd > 0, !characters[safeEnd - 1].isWhitespace {
                while safeEnd > 0 && !characters[safeEnd - 1].isWhitespace { safeEnd -= 1 }
            }
            // Trim tokens before checking inline syntax: trimming after a
            // closing backtick could otherwise expose half of an inline node.
            safeEnd = min(safeEnd, Self.inlineStableEnd(characters, limit: safeEnd, preservingTags: preservingTags))
            // Withholding an inline opener can leave only a list marker behind
            // ("1. **unfinished"). Classify the retained line again before cmark
            // can publish it as prose and later reinterpret it as a list.
            let lineStart = characters[..<safeEnd].lastIndex(of: "\n").map { $0 + 1 } ?? 0
            if Self.isPotentialBlockPrefix(String(characters[lineStart..<safeEnd])) {
                safeEnd = lineStart
            }
        }
        var raw = String(characters.prefix(safeEnd))
        // Suppress late table reinterpretation after this line has been spoken.
        raw = raw.components(separatedBy: "\n").enumerated().map { number, line in
            protectedLines.contains(number) ? Self.escapeUnescapedPipes(line) : line
        }.joined(separator: "\n")
        if final { raw = Self.finishIncompleteInline(raw, preservingTags: preservingTags) }
        raw = Self.replaceDisplayMath(raw)
        raw = MathMarkdown.project(raw, replacement: { _ in "the equation in the conversation" })
        return (raw, protectedLines)
    }

    private static func isPotentialBlockPrefix(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespaces)
        if value.isEmpty { return true }
        if value.allSatisfy({ "`~#>*+-".contains($0) }) { return true }
        if value.allSatisfy({ $0.isNumber || $0 == "." || $0 == ")" }) { return true }
        return false
    }

    private static func fenceRun(_ line: String) -> (Character, Int)? {
        let leading = line.prefix(while: { $0 == " " }).count
        guard leading <= 3 else { return nil }
        let body = line.dropFirst(leading)
        guard let marker = body.first, marker == "`" || marker == "~" else { return nil }
        let count = body.prefix(while: { $0 == marker }).count
        return count >= 3 ? (marker, count) : nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        var value = blockContent(line)
        if value.hasPrefix("|") { value.removeFirst() }
        if value.hasSuffix("|") { value.removeLast() }
        let cells = value.split(separator: "|", omittingEmptySubsequences: false)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let text = cell.trimmingCharacters(in: .whitespaces)
            let dashes = text.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !dashes.isEmpty && dashes.allSatisfy({ $0 == "-" })
        }
    }

    /// Quote markers belong to the container, not its table separator or blank line.
    private static func blockContent(_ line: String) -> String {
        var value = line.trimmingCharacters(in: .whitespaces)
        while value.hasPrefix(">") {
            value.removeFirst()
            value = value.trimmingCharacters(in: .whitespaces)
        }
        return value
    }

    private static func escapeUnescapedPipes(_ line: String) -> String {
        var result = ""
        var escaped = false
        var codeDelimiter = 0
        let chars = Array(line)
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if char == "`" && !escaped {
                var end = index
                while end < chars.count && chars[end] == "`" { end += 1 }
                let count = end - index
                if codeDelimiter == 0 { codeDelimiter = count }
                else if codeDelimiter == count { codeDelimiter = 0 }
                result += String(chars[index..<end])
                index = end
                continue
            }
            if char == "|" && !escaped && codeDelimiter == 0 { result += "\\" }
            result.append(char)
            escaped = char == "\\" && !escaped
            index += 1
        }
        return result
    }

    /// Find unresolved inline openers without attempting to implement Markdown.
    /// Complete constructs are still interpreted by cmark, including nesting.
    private static func inlineStableEnd(_ chars: [Character], limit: Int, preservingTags: Set<String>) -> Int {
        var index = 0
        var fence: (Character, Int)?
        while index < limit {
            let char = chars[index]
            let atLineStart = index == 0 || chars[index - 1] == "\n"
            if atLineStart {
                var first = index
                while first < limit && chars[first] == " " && first - index < 4 { first += 1 }
                if first < limit, chars[first] == "`" || chars[first] == "~" {
                    let marker = chars[first]
                    var end = first
                    while end < limit && chars[end] == marker { end += 1 }
                    if end - first >= 3 {
                        if let active = fence {
                            if marker == active.0 && end - first >= active.1 { fence = nil }
                        } else { fence = (marker, end - first) }
                        while index < limit && chars[index] != "\n" { index += 1 }
                        continue
                    }
                }
            }
            if fence != nil { index += 1; continue }
            // Hold possible inline math until its closer or line boundary. This
            // includes currency while streaming: $2 could still become $2+2$.
            if char == "$", index + 1 < limit, !chars[index + 1].isWhitespace,
               chars[index + 1] != "$", (index == 0 || chars[index - 1] != "$") {
                if let end = inlineMathEnd(chars, from: index + 1, closer: ["$"], limit: limit) {
                    index = end; continue
                }
                if !chars[index..<limit].contains("\n") { return index }
            }
            if char == "\\", index + 1 < limit, chars[index + 1] == "(" {
                if let end = inlineMathEnd(chars, from: index + 2, closer: ["\\", ")"], limit: limit) {
                    index = end; continue
                }
                if !chars[index..<limit].contains("\n") { return index }
            }
            if char == "\\" { index += 2; continue }
            if char == "`" {
                var end = index
                while end < limit && chars[end] == "`" { end += 1 }
                let count = end - index
                var closing = end
                var found = false
                while closing < limit {
                    if chars[closing] == "`" {
                        var next = closing
                        while next < limit && chars[next] == "`" { next += 1 }
                        if next - closing == count { index = next; found = true; break }
                        closing = next
                    } else { closing += 1 }
                }
                if !found { return index }
                continue
            }
            if char == "[" || (char == "!" && index + 1 < limit && chars[index + 1] == "[") {
                if char == "[", let tag = preservingTags.first(where: {
                    !$0.isEmpty && chars[index..<limit].starts(with: $0)
                }) {
                    index += tag.count
                    continue
                }
                let opening = char == "!" ? index + 1 : index
                guard let close = balancedEnd(chars, from: opening, opening: "[", closing: "]", limit: limit) else { return index }
                if close >= limit { return index }
                if chars[close] == "(" {
                    guard let end = balancedEnd(chars, from: close, opening: "(", closing: ")", limit: limit) else { return index }
                    index = end; continue
                }
                if chars[close] == "[" {
                    guard let end = balancedEnd(chars, from: close, opening: "[", closing: "]", limit: limit) else { return index }
                    index = end; continue
                }
                // A reference link can resolve from a later definition. Hold it
                // until the paragraph is closed, rather than speaking brackets.
                guard let newline = chars[close..<limit].firstIndex(of: "\n") else { return index }
                index = newline; continue
            }
            if char == "<" {
                if index + 1 >= limit { return index }
                if chars[index + 1].isLetter || "!/?".contains(chars[index + 1]) {
                    guard let end = chars[(index + 1)..<limit].firstIndex(of: ">") else { return index }
                    index = end + 1; continue
                }
            }
            if char == "&", index + 1 < limit, chars[index + 1].isLetter || chars[index + 1] == "#" {
                var end = index + 1
                while end < limit && (chars[end].isLetter || chars[end].isNumber || chars[end] == "#") { end += 1 }
                if end == limit { return index }
            }
            if char == "*" || char == "_" || char == "~" {
                var end = index
                while end < limit && chars[end] == char { end += 1 }
                let count = end - index
                let opens = end < limit && !chars[end].isWhitespace &&
                    (char != "_" || index == 0 || chars[index - 1].isWhitespace || chars[index - 1].isPunctuation)
                if opens, char != "~" || count >= 2 {
                    var close = end
                    var found = false
                    while close < limit {
                        if chars[close] == char {
                            var next = close
                            while next < limit && chars[next] == char { next += 1 }
                            if next - close >= count { index = next; found = true; break }
                            close = next
                        } else { close += 1 }
                    }
                    if !found { return index }
                    continue
                }
            }
            index += 1
        }
        return limit
    }

    private static func balancedEnd(_ chars: [Character], from: Int, opening: Character,
                                    closing: Character, limit: Int) -> Int? {
        var depth = 0
        var escaped = false
        for index in from..<limit {
            if escaped { escaped = false; continue }
            if chars[index] == "\\" { escaped = true; continue }
            if chars[index] == opening { depth += 1 }
            if chars[index] == closing { depth -= 1; if depth == 0 { return index + 1 } }
        }
        return nil
    }

    private static func inlineMathEnd(_ chars: [Character], from start: Int, closer: [Character], limit: Int) -> Int? {
        var index = start
        while index + closer.count <= limit {
            if chars[index] == "\n" { return nil }
            if chars[index..<(index + closer.count)].elementsEqual(closer) {
                if closer == ["$"], index == start || chars[index - 1].isWhitespace ||
                    (index + 1 < limit && (chars[index + 1].isNumber || chars[index + 1] == "$")) { return nil }
                return index + closer.count
            }
            index += chars[index] == "\\" ? 2 : 1
        }
        return nil
    }

    private static func finishIncompleteInline(_ raw: String, preservingTags: Set<String>) -> String {
        let chars = Array(raw)
        let boundary = inlineStableEnd(chars, limit: chars.count, preservingTags: preservingTags)
        guard boundary < chars.count else { return raw }
        let prefix = String(chars.prefix(boundary))
        let suffix = Array(chars[boundary...])
        guard let marker = suffix.first else { return raw }
        switch marker {
        case "$" where suffix.dropFirst().first?.isNumber != true &&
            suffix.contains(where: { "^\\=+".contains($0) }):
            return prefix + "the equation in the conversation"
        case "\\" where suffix.starts(with: ["\\", "("]):
            return prefix + "the equation in the conversation"
        case "`": return prefix + "See the code in the conversation."
        case "~" where suffix.starts(with: ["~", "~"]): return prefix
        case "*", "_":
            let content = suffix.drop(while: { $0 == marker })
            if content.first?.isLetter == true,
               boundary == 0 || chars[boundary - 1].isWhitespace || chars[boundary - 1].isPunctuation {
                return prefix + String(content)
            }
            return raw
        case "[", "!":
            let opening = marker == "!" ? 1 : 0
            if opening < suffix.count,
               let end = balancedEnd(suffix, from: opening, opening: "[", closing: "]", limit: suffix.count),
               end < suffix.count, suffix[end] == "(" || suffix[end] == "[" {
                let label = String(suffix[(opening + 1)..<(end - 1)])
                return prefix + (marker == "!" ? "Image: " : "") + label
            }
            return raw // The text renderer unwraps an unfinished plain label.
        case "<":
            let fragment = String(suffix).lowercased()
            let tags = ["script", "style", "div", "span", "em", "strong", "!--", "img", "br", "code"]
            if tags.contains(where: { name in
                ["<" + name, "</" + name].contains { tag in
                    guard fragment.hasPrefix(tag) else { return false }
                    let rest = fragment.dropFirst(tag.count)
                    return rest.isEmpty || rest.first?.isWhitespace == true || rest.first == "/"
                }
            }) { return prefix }
            return raw
        case "&":
            let candidate = String(suffix) + ";"
            let decoded = Renderer.render(candidate, final: true, preservingTags: preservingTags)
            return decoded == candidate ? raw : prefix + decoded
        default: return raw
        }
    }

    private static func replaceDisplayMath(_ source: String) -> String {
        var lines = source.components(separatedBy: "\n")
        var active: String?
        for index in lines.indices {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if let marker = active {
                lines[index] = ""
                if trimmed.contains(marker) { active = nil }
            } else if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                let marker = trimmed.hasPrefix("$$") ? "$$" : "\\]"
                if !trimmed.dropFirst(2).contains(marker) { active = marker }
                lines[index] = "See the equation in the conversation."
            }
        }
        return lines.joined(separator: "\n")
    }

    private struct Renderer {
        private let sourceLines: [String]
        private let preservingTags: Set<String>
        private let final: Bool
        private var suppressedHTML: String?

        static func render(_ source: String, final: Bool, preservingTags: Set<String>) -> String {
            guard !source.isEmpty, let document = parse(source) else { return "" }
            defer { cmark_node_free(document) }
            var renderer = Renderer(sourceLines: source.components(separatedBy: "\n"), preservingTags: preservingTags, final: final)
            var result = renderer.children(document)
            result = clean(result)
            // AST paragraphs are closed provisionally while streaming. Only
            // publish their final newline when the source actually has one.
            if !source.hasSuffix("\n") {
                while result.hasSuffix("\n") { result.removeLast() }
            }
            while result.hasSuffix(" ") { result.removeLast() }
            return result
        }

        private static func parse(_ text: String) -> UnsafeMutablePointer<cmark_node>? {
            cmark_gfm_core_extensions_ensure_registered()
            guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE) else { return nil }
            defer { cmark_parser_free(parser) }
            for name in ["table", "strikethrough", "autolink", "tasklist"] {
                if let ext = cmark_find_syntax_extension(name) { _ = cmark_parser_attach_syntax_extension(parser, ext) }
            }
            text.withCString { cmark_parser_feed(parser, $0, text.utf8.count) }
            return cmark_parser_finish(parser)
        }

        private mutating func children(_ node: UnsafeMutablePointer<cmark_node>) -> String {
            var output = ""
            var child = cmark_node_first_child(node)
            while let current = child {
                var rendered = render(current)
                // File descriptions supply an article, but surrounding prose
                // may already supply it across an inline-code boundary.
                if output.lowercased().hasSuffix("the "), rendered.hasPrefix("the ") {
                    rendered.removeFirst(4)
                }
                output += rendered
                child = cmark_node_next(current)
            }
            return output
        }

        private mutating func render(_ node: UnsafeMutablePointer<cmark_node>) -> String {
            let kind = String(cString: cmark_node_get_type_string(node))
            if kind == "html_inline" {
                let html = literal(node).lowercased()
                if html.range(of: #"^<br(?:\s|/?>)"#, options: .regularExpression) != nil { return "\n" }
                if html.range(of: #"^<\s*(script|style)(?:\s|>)"#, options: .regularExpression) != nil {
                    suppressedHTML = html.contains("script") ? "script" : "style"
                    return " "
                } else if let name = suppressedHTML, html.contains("</\(name)") { suppressedHTML = nil }
                return ""
            }
            if suppressedHTML != nil { return "" }
            switch kind {
            case "document", "block_quote", "emph", "strong", "custom_inline", "custom_block":
                return children(node)
            case "paragraph", "heading": return children(node) + "\n"
            case "text": return spokenText(literal(node))
            case "softbreak", "linebreak": return "\n"
            case "code_block": return "See the code in the conversation.\n"
            case "code":
                let code = literal(node)
                let preceding = cmark_node_previous(node).map { literal($0) } ?? ""
                let fileContext = preceding.range(of: #"(?i)\b(file|saved?|created?|download|open|read)\b"#,
                                                  options: .regularExpression) != nil
                if let file = Self.fileSpeech(code, explicit: true, allowUnknown: fileContext) { return file }
                if code.count <= 64, !code.contains("\n"),
                   cmark_node_get_start_line(node) == cmark_node_get_end_line(node),
                   code.range(of: #"[{};=]|\s{2,}"#, options: .regularExpression) == nil {
                    return code
                }
                return "See the code in the conversation."
            case "strikethrough": return ""
            case "link":
                let rawLabel = literalChildren(node)
                if let file = Self.fileSpeech(rawLabel, explicit: true, allowUnknown: true) {
                    return file + ", linked in the conversation"
                }
                let label = children(node)
                let url = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
                if Self.isBareURL(label) || label == url { return "the link in the conversation" }
                return label
            case "image":
                let alt = children(node).trimmingCharacters(in: .whitespacesAndNewlines)
                return alt.isEmpty ? "See the image in the conversation." : "Image: \(alt)"
            case "list":
                var output = ""
                var child = cmark_node_first_child(node)
                var number = cmark_node_get_list_start(node)
                let ordered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
                while let item = child {
                    if ordered { output += "\(number). " }
                    output += render(item)
                    number += 1
                    child = cmark_node_next(item)
                }
                return output
            case "item":
                // cmark's task extension misses some items nested in quotes.
                // Check the item's exact raw list marker before consuming the
                // parsed prefix: an escaped \[x] is ordinary literal text.
                if let state = unextendedTaskState(node),
                   let paragraph = cmark_node_first_child(node),
                   let text = cmark_node_first_child(paragraph),
                   String(cString: cmark_node_get_type_string(text)) == "text" {
                    let value = literal(text)
                    if value.hasPrefix("[x]") || value.hasPrefix("[X]") || value.hasPrefix("[ ]") {
                        let remainder = String(value.dropFirst(3).drop(while: { $0 == " " || $0 == "\t" }))
                        // The AST belongs to this render and is freed afterward.
                        _ = remainder.withCString { cmark_node_set_literal(text, $0) }
                        return (state ? "Completed. " : "Not completed. ") + children(node)
                    }
                }
                return children(node)
            case "tasklist":
                return (cmark_gfm_extensions_get_tasklist_item_checked(node) ? "Completed. " : "Not completed. ") + children(node)
            case "table": return table(node)
            case "html_block": return htmlBlock(literal(node))
            case "thematic_break", "footnote_definition", "footnote_reference": return ""
            default: return children(node)
            }
        }

        private mutating func table(_ node: UnsafeMutablePointer<cmark_node>) -> String {
            // A trailing table may still grow. Do not narrate any cells until
            // its block closes or input completes; a larger table needs one cue.
            if !final, cmark_node_next(node) == nil {
                let endLine = Int(cmark_node_get_end_line(node))
                let followingLines = sourceLines.dropFirst(endLine)
                guard followingLines.dropLast().contains(where: {
                    SpokenResponseFormatter.blockContent($0).isEmpty
                }) else { return "" }
            }
            let columns = Int(cmark_gfm_extensions_get_table_columns(node))
            var rows = [[String]]()
            var row = cmark_node_first_child(node)
            while let current = row {
                var cells = [String]()
                var cell = cmark_node_first_child(current)
                while let currentCell = cell {
                    cells.append(children(currentCell).trimmingCharacters(in: .whitespacesAndNewlines))
                    cell = cmark_node_next(currentCell)
                }
                rows.append(cells)
                row = cmark_node_next(current)
            }
            guard let headers = rows.first else { return "" }
            // Include the visible header row; Markdown's separator is not a row.
            guard rows.count * columns <= 6 else { return "See the table in the conversation.\n" }
            return rows.dropFirst().map { cells in
                cells.enumerated().map { index, value in
                    let header = index < headers.count ? headers[index] : ""
                    return header.isEmpty ? value : "\(header): \(value)"
                }.joined(separator: ". ") + ".\n"
            }.joined()
        }

        private mutating func htmlBlock(_ html: String) -> String {
            let stripped = html
                .replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?(?:</\1\s*>|$)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?is)<!--.*?(?:-->|$)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)<(?:br|/p|/div|/li|/h[1-6])\b[^>]*>"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
            guard let document = Self.parse(stripped) else { return "" }
            defer { cmark_node_free(document) }
            var nested = Renderer(sourceLines: stripped.components(separatedBy: "\n"), preservingTags: preservingTags, final: final)
            return nested.children(document)
        }

        private func unextendedTaskState(_ item: UnsafeMutablePointer<cmark_node>) -> Bool? {
            let line = Int(cmark_node_get_start_line(item)) - 1
            let column = Int(cmark_node_get_start_column(item)) - 1
            guard sourceLines.indices.contains(line), column >= 0 else { return nil }
            let bytes = Array(sourceLines[line].utf8)
            guard column < bytes.count else { return nil }
            let raw = String(decoding: bytes.dropFirst(column), as: UTF8.self)
            guard let expression = try? NSRegularExpression(
                pattern: #"^(?:[-+*]|[0-9]{1,9}[.)])[ \t]+\[([ xX])\](?:[ \t]+|$)"#),
                  let match = expression.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
                  let stateRange = Range(match.range(at: 1), in: raw) else { return nil }
            return raw[stateRange] != " "
        }

        private func literal(_ node: UnsafeMutablePointer<cmark_node>) -> String {
            cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
        }

        private func literalChildren(_ node: UnsafeMutablePointer<cmark_node>) -> String {
            var value = "", child = cmark_node_first_child(node)
            while let current = child {
                value += literal(current) + literalChildren(current)
                child = cmark_node_next(current)
            }
            return value
        }

        private static let fileTypes = [
            "md": "Markdown", "markdown": "Markdown", "pdf": "PDF", "json": "JSON",
            "swift": "Swift", "txt": "text", "yaml": "YAML", "yml": "YAML",
            "toml": "TOML", "py": "Python", "js": "JavaScript", "ts": "TypeScript",
            "tsx": "TSX", "jsx": "JSX", "html": "HTML", "css": "CSS", "csv": "CSV",
            "xml": "XML", "png": "PNG", "jpg": "JPEG", "jpeg": "JPEG",
            "docx": "Word", "xlsx": "Excel", "pptx": "PowerPoint", "sh": "shell"
        ]

        /// Only standalone references are adapted. Commands and expressions do
        /// not become file references just because they contain a filename.
        private static func fileSpeech(_ source: String, explicit: Bool, allowUnknown: Bool = false) -> String? {
            guard !source.isEmpty, source == source.trimmingCharacters(in: .whitespacesAndNewlines),
                  !source.contains("\n"), !source.contains("://"), !source.contains("@"),
                  !source.contains(where: { "`{};=|<>\"".contains($0) }) else { return nil }
            var path = source, line: String?
            if let range = path.range(of: #":[0-9]+$"#, options: .regularExpression) {
                line = String(path[range].dropFirst()); path.removeSubrange(range)
            }
            let absolute = path.hasPrefix("/") || path.hasPrefix("~/")
            let directory = path.hasSuffix("/") || (absolute && !(path.split(separator: "/").last?.contains(".") ?? true))
            let components = path.split(separator: "/").map(String.init)
            guard let last = components.last, last != ".", last != ".." else { return nil }
            // Spaces are supported in explicitly marked absolute paths, not in
            // command-like strings such as `python scripts/run.py`.
            guard absolute || !path.contains(where: \.isWhitespace) else { return nil }
            guard !path.contains(":"), !path.contains("\\") else { return nil }
            func readable(_ value: String) -> String? {
                guard value.range(of: #"^[A-Za-z][A-Za-z0-9 ._-]*$"#, options: .regularExpression) != nil else { return nil }
                return value.replacingOccurrences(of: #"[._-]+"#, with: " ", options: .regularExpression)
                    .replacingOccurrences(of: #"\bv([0-9]+)\b"#, with: "v $1", options: .regularExpression)
            }
            if directory {
                guard absolute || explicit else { return nil }
                let name = readable(last)
                return "the " + (name.map { $0 + " folder" } ?? "folder") +
                    (absolute && components.count > 2 ? ". See the full path in the conversation" : "")
            }
            guard let dot = last.lastIndex(of: "."), dot != last.startIndex else { return nil }
            let name = String(last[..<dot]), ext = String(last[last.index(after: dot)...])
            guard !ext.isEmpty, ext.count <= 10, ext.allSatisfy(\.isLetter),
                  let spokenName = readable(name) else { return nil }
            let type: String
            if let known = fileTypes[ext.lowercased()] { type = known }
            else {
                // Unknown suffixes are ambiguous in prose (domains, identifiers).
                guard allowUnknown || path.contains("/"), !["com", "org", "net", "io", "dev", "app"].contains(ext.lowercased()) else { return nil }
                type = "dot " + ext.uppercased().map(String.init).joined(separator: " ")
            }
            var result = "the " + spokenName + " " + type + " file"
            if let line { result = "line " + line + " of " + result }
            if components.count > 1, let parent = readable(components[components.count - 2]), parent != "~" {
                result += " in the " + parent + " folder"
            }
            if absolute { result += ". See the full path in the conversation" }
            return result
        }

        private static func fileReferences(_ source: String) -> String {
            // Token boundaries deliberately exclude URLs, emails and expressions.
            let pattern = #"(?<![\w@./\\])(?:~/|/|(?:\.{1,2}/))?[A-Za-z0-9_/-]+(?:\.[A-Za-z][A-Za-z0-9]*)(?::[0-9]+)?(?![\w@/\\]|\.[\w])|(?<![\w@./\\])(?:~/|/)[A-Za-z0-9_/-]+/(?![\w/])"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return source }
            var result = source
            for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).reversed() {
                guard let range = Range(match.range, in: result),
                      var replacement = fileSpeech(String(result[range]), explicit: false) else { continue }
                if result[..<range.lowerBound].lowercased().hasSuffix("the "), replacement.hasPrefix("the ") {
                    replacement.removeFirst(4)
                }
                result.replaceSubrange(range, with: replacement)
            }
            return result
        }

        private func spokenText(_ text: String) -> String {
            // Preserve only exact provider-declared tokens already present in
            // the answer. Original string spans avoid placeholder collisions.
            var cursor = text.startIndex
            var output = ""
            while cursor < text.endIndex {
                let next = preservingTags.compactMap { tag -> Range<String.Index>? in
                    guard !tag.isEmpty else { return nil }
                    return text.range(of: tag, range: cursor..<text.endIndex)
                }.min { $0.lowerBound < $1.lowerBound }
                guard let next else {
                    output += spokenPlainText(String(text[cursor...]))
                    break
                }
                output += spokenPlainText(String(text[cursor..<next.lowerBound]))
                output += text[next]
                cursor = next.upperBound
            }
            return output
        }

        private func spokenPlainText(_ text: String) -> String {
            // Autolink recognizes common schemes; explicitly cover remaining
            // bare URLs without modifying numbers, dates, operators, or IDs.
            let references = text
                .replacingOccurrences(of: #"\[\^[^\]]+\]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\]\[[^\]]*\]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[([^\]]+)\](?:\[[^\]]*\])?"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"[\[\]]"#, with: "", options: .regularExpression)
            var linked = references.replacingOccurrences(
                of: #"(?i)\b(?:https?://|www\.)[^\s<>]+"#,
                with: "the link in the conversation", options: .regularExpression)
            linked = Self.fileReferences(linked)
            for (arrow, spoken) in [("<=>", "if and only if"), ("<->", "bidirectional arrow"),
                                     ("->", "then"), ("<-", "left arrow"), ("=>", "implies")] {
                linked = linked.replacingOccurrences(of: arrow, with: " " + spoken + " ")
            }
            var output = ""
            for character in linked {
                // Some arrows have Unicode emoji properties. Give them a
                // spoken meaning before the decorative-emoji filter runs.
                if let scalar = character.unicodeScalars.first,
                   let arrow = Self.spokenArrows[Character(String(scalar))] {
                    output += " " + arrow + " "
                    continue
                }
                let scalars = character.unicodeScalars
                if scalars.contains(where: { $0.value == 0x20E3 }),
                   let value = scalars.first,
                   (value.value >= 0x30 && value.value <= 0x39) || value.value == 0x23 || value.value == 0x2A {
                    output.unicodeScalars.append(value)
                    continue
                }
                if scalars.contains(where: { [0x2705, 0x2611, 0x2714].contains($0.value) }) { output += "Completed. "; continue }
                if scalars.contains(where: { [0x274C, 0x274E, 0x2716].contains($0.value) }) { output += "Failed. "; continue }
                if scalars.contains(where: { $0.value == 0x26A0 }) { output += "Warning. "; continue }
                // Work in Characters, so a skin tone/ZWJ/variation selector never
                // survives independently. ASCII digits and operators stay literal.
                let emoji = scalars.contains { $0.properties.isEmojiPresentation ||
                    ($0.properties.isEmoji && $0.value > 0x7F) }
                if !emoji { output.append(character) }
            }
            return output
        }

        private static let spokenArrows: [Character: String] = [
            "→": "then", "←": "left arrow", "↔": "bidirectional arrow",
            "⇒": "implies", "⇐": "is implied by", "⇔": "if and only if",
            "↑": "up arrow", "↓": "down arrow", "↗": "up right arrow",
            "↘": "down right arrow", "↙": "down left arrow", "↖": "up left arrow"
        ]

        private static func isBareURL(_ text: String) -> Bool {
            let lower = text.lowercased()
            return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") || lower.hasPrefix("mailto:")
        }

        private static func clean(_ text: String) -> String {
            var output = text
                .replacingOccurrences(of: #"[^\S\n]+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)
            while output.hasPrefix("\n") || output.hasPrefix(" ") { output.removeFirst() }
            return output
        }
    }
}
