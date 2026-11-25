import Foundation

/// Rewrites `image()`, `html()`, and `add()` DSL statements before they reach `WKWebView` so
/// every local path, screen capture ref, or provenance-allowed `https://` URL is mapped to a
/// session-scoped `oko-canvas://app/media/<32-hex-token>` URL in `CanvasMediaStore`.
///
/// Flow:
///   raw DSL statement ──► OkoActionParser.parse
///     ├─ image(src, crop?) ──► register(src, crop) ──► re-serialize with token URL
///     └─ html/add(text)    ──► HTML tokenizer (skips <pre>/<code>/comments)
///                              ├─ <img src=...>          ──► HTML-unescape ──► register ──► rewrite
///                              └─ <image (xlink:)?href=> ──► HTML-unescape ──► register ──► rewrite
enum CanvasMediaRewriter {
    /// Sentinel token URL used when an `image()` source is rejected by provenance or path guards,
    /// allowing the renderer to show a clean `alt` fallback card without touching the network.
    static let unavailableURL = "oko-canvas://app/media/00000000000000000000000000000000"

    @MainActor
    static func rewrite(_ raw: String, using store: CanvasMediaStore) -> String {
        guard case .success(let actions) = OkoActionParser.parse(raw), actions.count == 1 else {
            return raw
        }
        let action = actions[0]
        switch action.name {
        case "image":
            return rewriteImageAction(action, raw: raw, store: store)
        case "html", "add":
            return rewriteHTMLAction(action, raw: raw, store: store)
        default:
            return raw
        }
    }

    @MainActor
    private static func rewriteImageAction(_ action: OkoAction, raw: String, store: CanvasMediaStore) -> String {
        guard let src = action.argument(named: "src")?.stringValue else { return raw }
        if isMediaTokenURL(src) { return raw }

        let crop = action.argument(named: "crop")?.numberArrayValue
        let rewritten = store.register(rawSource: src, crop: crop)?.absoluteString ?? unavailableURL

        var updated = action
        var replaced = false
        for i in updated.arguments.indices {
            if updated.arguments[i].name == "src" {
                updated.arguments[i].value = .string(rewritten)
                replaced = true
                break
            }
        }
        guard replaced else { return raw }
        return serialize(updated)
    }

    @MainActor
    private static func rewriteHTMLAction(_ action: OkoAction, raw: String, store: CanvasMediaStore) -> String {
        guard let text = action.argument(named: "text")?.stringValue else { return raw }
        let (rewrittenText, changed) = rewriteHTMLMarkup(text) { rawURL in
            if isMediaTokenURL(rawURL) { return rawURL }
            return store.register(rawSource: rawURL, crop: nil)?.absoluteString
        }
        guard changed else { return raw }

        var updated = action
        for i in updated.arguments.indices {
            if updated.arguments[i].name == "text" {
                updated.arguments[i].value = .string(rewrittenText)
                break
            }
        }
        return serialize(updated)
    }

    static func isMediaTokenURL(_ value: String) -> Bool {
        let prefix = "oko-canvas://app/media/"
        guard value.hasPrefix(prefix) else { return false }
        let token = value.dropFirst(prefix.count)
        guard token.count == 32 else { return false }
        return token.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// Lightweight state-machine HTML tokenizer that rewrites `src` on `<img>` and
    /// `href`/`xlink:href` on `<image>` while skipping comments and `<pre>`/`<code>`/`<script>`/`<style>`.
    static func rewriteHTMLMarkup(
        _ html: String,
        resolve: (String) -> String?
    ) -> (html: String, changed: Bool) {
        let scalars = Array(html.unicodeScalars)
        let n = scalars.count
        var i = 0
        var out = ""
        out.reserveCapacity(html.count)
        var changed = false

        var skipTagEnd: String? = nil

        func matchCI(_ idx: Int, _ literal: String) -> Bool {
            let lit = Array(literal.unicodeScalars)
            guard idx + lit.count <= n else { return false }
            for k in 0..<lit.count {
                let a = scalars[idx + k]
                let b = lit[k]
                let al = (a.value >= 65 && a.value <= 90) ? UnicodeScalar(a.value + 32)! : a
                let bl = (b.value >= 65 && b.value <= 90) ? UnicodeScalar(b.value + 32)! : b
                if al != bl { return false }
            }
            return true
        }

        func isASCIIAlpha(_ s: UnicodeScalar) -> Bool {
            (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122)
        }

        func isTagNameChar(_ s: UnicodeScalar) -> Bool {
            isASCIIAlpha(s) || (s.value >= 48 && s.value <= 57) || s == "-" || s == ":" || s == "_"
        }

        func isSpace(_ s: UnicodeScalar) -> Bool {
            s == " " || s == "\t" || s == "\n" || s == "\r" || s == "\u{0C}"
        }

        while i < n {
            if let endTag = skipTagEnd {
                if scalars[i] == "<", i + 1 < n, scalars[i + 1] == "/", matchCI(i + 2, endTag) {
                    let after = i + 2 + endTag.unicodeScalars.count
                    if after < n, (scalars[after] == ">" || isSpace(scalars[after])) {
                        skipTagEnd = nil
                    }
                }
                out.unicodeScalars.append(scalars[i])
                i += 1
                continue
            }

            // HTML comment: <!-- ... -->
            if matchCI(i, "<!--") {
                var j = i + 4
                while j < n, !matchCI(j, "-->") { j += 1 }
                let end = min(n, j + 3)
                for k in i..<end { out.unicodeScalars.append(scalars[k]) }
                i = end
                continue
            }

            guard scalars[i] == "<" else {
                out.unicodeScalars.append(scalars[i])
                i += 1
                continue
            }

            // Closing tag or non-element (< followed by non-alpha)
            if i + 1 >= n || !isASCIIAlpha(scalars[i + 1]) {
                out.unicodeScalars.append(scalars[i])
                i += 1
                continue
            }

            let tagStart = i
            var j = i + 1
            while j < n, isTagNameChar(scalars[j]) { j += 1 }
            let rawTagName = String(String.UnicodeScalarView(scalars[(i + 1)..<j]))
            let tagLower = rawTagName.lowercased()
            let localTag: String
            if let colon = tagLower.lastIndex(of: ":") {
                localTag = String(tagLower[tagLower.index(after: colon)...])
            } else {
                localTag = tagLower
            }

            // Find end of start tag, respecting quoted attribute values.
            var k = j
            var quote: UnicodeScalar? = nil
            while k < n {
                let c = scalars[k]
                if let q = quote {
                    if c == q { quote = nil }
                } else {
                    if c == "\"" || c == "'" { quote = c }
                    else if c == ">" { break }
                }
                k += 1
            }
            guard k < n, scalars[k] == ">" else {
                // Unterminated tag: emit verbatim.
                for idx in tagStart..<n { out.unicodeScalars.append(scalars[idx]) }
                break
            }
            let tagEnd = k // index of '>'

            if ["pre", "code", "script", "style"].contains(localTag) {
                for idx in tagStart...tagEnd { out.unicodeScalars.append(scalars[idx]) }
                // Only enter skip mode if not self-closing.
                let isSelfClosing = tagEnd > tagStart && scalars[tagEnd - 1] == "/"
                if !isSelfClosing { skipTagEnd = localTag }
                i = tagEnd + 1
                continue
            }

            guard localTag == "img" || localTag == "image" else {
                for idx in tagStart...tagEnd { out.unicodeScalars.append(scalars[idx]) }
                i = tagEnd + 1
                continue
            }

            // Parse attributes inside <img ...> or <image ...>.
            var tagOut = "<" + rawTagName
            var p = j
            var selfClosing = false
            while p < tagEnd {
                while p < tagEnd, isSpace(scalars[p]) { p += 1 }
                if p >= tagEnd { break }
                if scalars[p] == "/" {
                    if p + 1 == tagEnd {
                        selfClosing = true
                        break
                    }
                    // HTML5 treats `/` between attributes as a separator (e.g. `<img/src=...>`).
                    p += 1
                    continue
                }

                let nameStart = p
                while p < tagEnd, !isSpace(scalars[p]), scalars[p] != "=", scalars[p] != "/" { p += 1 }
                let attrName = String(String.UnicodeScalarView(scalars[nameStart..<p]))
                let attrLower = attrName.lowercased()

                while p < tagEnd, isSpace(scalars[p]) { p += 1 }
                var hasValue = false
                var attrValue = ""
                if p < tagEnd, scalars[p] == "=" {
                    hasValue = true
                    p += 1
                    while p < tagEnd, isSpace(scalars[p]) { p += 1 }
                    if p < tagEnd, (scalars[p] == "\"" || scalars[p] == "'") {
                        let q = scalars[p]
                        p += 1
                        let vStart = p
                        while p < tagEnd, scalars[p] != q { p += 1 }
                        attrValue = String(String.UnicodeScalarView(scalars[vStart..<p]))
                        if p < tagEnd, scalars[p] == q { p += 1 }
                    } else {
                        let vStart = p
                        while p < tagEnd, !isSpace(scalars[p]) {
                            // Unquoted value stops before trailing `/>`
                            if scalars[p] == "/", p + 1 == tagEnd { break }
                            p += 1
                        }
                        attrValue = String(String.UnicodeScalarView(scalars[vStart..<p]))
                    }
                }

                let isTargetAttr =
                    (localTag == "img" && attrLower == "src") ||
                    (localTag == "image" && (attrLower == "href" || attrLower == "xlink:href"))

                if isTargetAttr, hasValue {
                    let decoded = htmlUnescape(attrValue).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let replacement = resolve(decoded) {
                        if replacement != decoded { changed = true }
                        tagOut.append(" ")
                        tagOut.append(attrName)
                        tagOut.append("=\"")
                        tagOut.append(htmlAttrEscape(replacement))
                        tagOut.append("\"")
                    } else {
                        // Drop unauthorized/invalid source attribute so html.js removes the element cleanly.
                        changed = true
                    }
                } else {
                    tagOut.append(" ")
                    tagOut.append(attrName)
                    if hasValue {
                        tagOut.append("=\"")
                        tagOut.append(htmlAttrEscape(htmlUnescape(attrValue)))
                        tagOut.append("\"")
                    }
                }
            }
            if selfClosing { tagOut.append(" /") }
            tagOut.append(">")
            out.append(tagOut)
            i = tagEnd + 1
        }

        return (out, changed)
    }

    static func htmlUnescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            if scalars[i] == "&" {
                var j = i + 1
                while j < scalars.count, j - i <= 12, scalars[j] != ";", scalars[j] != "&" { j += 1 }
                if j < scalars.count, scalars[j] == ";" {
                    let entity = String(String.UnicodeScalarView(scalars[(i + 1)..<j]))
                    if let decoded = decodeEntity(entity) {
                        out.append(decoded)
                        i = j + 1
                        continue
                    }
                }
            }
            out.unicodeScalars.append(scalars[i])
            i += 1
        }
        return out
    }

    private static func decodeEntity(_ entity: String) -> String? {
        switch entity.lowercased() {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X"),
               let code = UInt32(entity.dropFirst(2), radix: 16),
               let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            if entity.hasPrefix("#"),
               let code = UInt32(entity.dropFirst(1), radix: 10),
               let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            return nil
        }
    }

    private static func htmlAttrEscape(_ value: String) -> String {
        var out = ""
        out.reserveCapacity(value.count)
        for ch in value {
            switch ch {
            case "&": out.append("&amp;")
            case "\"": out.append("&quot;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            default: out.append(ch)
            }
        }
        return out
    }

    static func serialize(_ action: OkoAction) -> String {
        let parts = action.arguments.map { arg -> String in
            let rendered = serializeValue(arg.value)
            if let name = arg.name {
                return "\(name): \(rendered)"
            }
            return rendered
        }
        return "\(action.name)(\(parts.joined(separator: ", ")))"
    }

    private static func serializeValue(_ value: OkoActionValue) -> String {
        switch value {
        case .integer(let v):
            return String(v)
        case .string(let s):
            return quoteDSLString(s)
        case .number(let d):
            if d.isFinite, d.rounded() == d, abs(d) < Double(Int.max) {
                return String(Int(d))
            }
            return String(d)
        case .bool(let b):
            return b ? "true" : "false"
        case .numberArray(let arr):
            let items = arr.map { d -> String in
                if d.isFinite, d.rounded() == d, abs(d) < Double(Int.max) {
                    return String(Int(d))
                }
                return String(d)
            }
            return "[\(items.joined(separator: ", "))]"
        case .stringArray(let arr):
            return "[\(arr.map(quoteDSLString).joined(separator: ", "))]"
        }
    }

    private static func quoteDSLString(_ s: String) -> String {
        var out = "\""
        out.reserveCapacity(s.count + 2)
        for ch in s {
            switch ch {
            case "\\": out.append("\\\\")
            case "\"": out.append("\\\"")
            case "\n": out.append("\\n")
            case "\r": out.append("\\r")
            case "\t": out.append("\\t")
            default: out.append(ch)
            }
        }
        out.append("\"")
        return out
    }
}
