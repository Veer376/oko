import Foundation

/// Static-only allowlist sanitizer for SVG documents served to Oko's canvas web view.
///
/// Pipeline:
///   raw UTF-8 bytes ──► size/DTD/ENTITY pre-scan ──► XMLParser (namespaces on, external entities off)
///                   ──► static SVG allowlist + xlink:href normalization + safe inline style filter
///                   ──► XML-escaped serialization (UTF-8 `image/svg+xml`)
///
/// Scripts, `<foreignObject>`, `<style>`, `<a>`, `<image>`, SMIL animations, external `href`/`url()`
/// references, DTDs, and entity declarations are rejected or stripped before WebKit ever sees the bytes.
enum CanvasSVGSanitizer {
    static let maxInputBytes = 2 * 1024 * 1024
    static let maxUseElements = 64
    static let maxNestingDepth = 32

    enum Failure: Error, Equatable, Sendable {
        case tooLarge
        case invalidEncoding
        case forbiddenDTD
        case malformedXML
        case missingRootSVG
        case depthExceeded
        case useLimitExceeded
    }

    private static let svgNamespace = "http://www.w3.org/2000/svg"

    private static let allowedElements: Set<String> = [
        "svg", "g", "defs", "symbol", "use",
        "path", "rect", "circle", "ellipse", "line", "polyline", "polygon",
        "text", "tspan", "textPath",
        "linearGradient", "radialGradient", "stop",
        "clipPath", "mask", "pattern", "title", "desc", "marker",
        "filter", "feGaussianBlur", "feOffset", "feMerge", "feMergeNode", "feColorMatrix", "feDropShadow",
    ]

    private static let hrefElements: Set<String> = [
        "use", "linearGradient", "radialGradient", "pattern", "textPath",
    ]

    private static let paintOrRefAttributes: Set<String> = [
        "fill", "stroke", "clip-path", "mask", "filter",
        "marker-start", "marker-mid", "marker-end",
    ]

    private static let allowedStyleProperties: Set<String> = [
        "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "stroke-dasharray",
        "opacity", "fill-opacity", "stroke-opacity",
        "font-family", "font-size", "font-weight", "font-style", "text-anchor",
        "display", "visibility",
    ]

    /// Safe non-event attributes allowed on static SVG elements (matched by local name).
    private static let allowedAttributes: Set<String> = [
        "id", "class", "viewBox", "width", "height", "x", "y", "x1", "y1", "x2", "y2",
        "cx", "cy", "r", "rx", "ry", "dx", "dy", "d", "points", "pathLength",
        "transform", "preserveAspectRatio", "overflow",
        "fill", "fill-opacity", "fill-rule", "clip-rule",
        "stroke", "stroke-width", "stroke-opacity", "stroke-linecap", "stroke-linejoin",
        "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset",
        "opacity", "color", "display", "visibility", "vector-effect", "paint-order",
        "font-family", "font-size", "font-weight", "font-style", "letter-spacing",
        "text-anchor", "dominant-baseline", "alignment-baseline", "text-decoration",
        "offset", "stop-color", "stop-opacity",
        "gradientUnits", "gradientTransform", "spreadMethod", "fx", "fy", "fr",
        "patternUnits", "patternContentUnits", "patternTransform",
        "clipPathUnits", "maskUnits", "maskContentUnits", "clip-path", "mask", "filter",
        "markerWidth", "markerHeight", "refX", "refY", "orient", "markerUnits",
        "marker-start", "marker-mid", "marker-end",
        "filterUnits", "primitiveUnits", "stdDeviation", "in", "in2", "result",
        "type", "values", "flood-color", "flood-opacity",
        "startOffset", "method", "spacing",
        "role", "aria-label", "aria-hidden",
    ]

    static func sanitize(_ rawData: Data) throws -> Data {
        guard !rawData.isEmpty, rawData.count <= maxInputBytes else {
            throw Failure.tooLarge
        }
        // Strip optional UTF-8 BOM before scanning and parsing.
        let data: Data
        if rawData.count >= 3, rawData[0] == 0xEF, rawData[1] == 0xBB, rawData[2] == 0xBF {
            data = rawData.dropFirst(3)
        } else {
            data = rawData
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw Failure.invalidEncoding
        }

        // Pre-scan raw bytes to reject DTD / ENTITY declarations before XMLParser sees them.
        let upper = text.uppercased()
        for forbidden in ["<!DOCTYPE", "<!ENTITY", "<!ELEMENT", "<!ATTLIST"] {
            if upper.contains(forbidden) {
                throw Failure.forbiddenDTD
            }
        }

        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.delegate = delegate

        let ok = parser.parse()
        if let failure = delegate.failure {
            throw failure
        }
        guard ok else {
            throw Failure.malformedXML
        }
        guard delegate.emittedRootSVG else {
            throw Failure.missingRootSVG
        }
        return Data(delegate.output.utf8)
    }

    private static func isSafeFragment(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#"), trimmed.count > 1 else { return false }
        return trimmed.dropFirst().allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")
        }
    }

    private static func isSafePaintOrRef(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("\\") || lower.contains("@") || lower.contains("expression(") || lower.contains("javascript:") {
            return false
        }
        if lower.contains("url(") {
            guard lower.hasPrefix("url("), trimmed.hasSuffix(")") else { return false }
            let inner = String(trimmed.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            let unquoted: String
            if (inner.hasPrefix("\"") && inner.hasSuffix("\"")) || (inner.hasPrefix("'") && inner.hasSuffix("'")) {
                unquoted = String(inner.dropFirst().dropLast())
            } else {
                unquoted = inner
            }
            return isSafeFragment(unquoted)
        }
        return true
    }

    private static func sanitizeInlineStyle(_ style: String) -> String? {
        var kept: [String] = []
        for decl in style.split(separator: ";") {
            let parts = decl.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let prop = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard allowedStyleProperties.contains(prop), !val.isEmpty else { continue }
            let lower = val.lowercased()
            if lower.contains("url(") || lower.contains("@") || lower.contains("expression") || lower.contains("\\") {
                continue
            }
            kept.append("\(prop):\(val)")
        }
        return kept.isEmpty ? nil : kept.joined(separator: ";")
    }

    private static func xmlEscape(_ text: String, isAttribute: Bool) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"" where isAttribute: out.append("&quot;")
            case "'" where isAttribute: out.append("&#39;")
            default: out.append(ch)
            }
        }
        return out
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var output = ""
        var emittedRootSVG = false
        var failure: Failure?

        private var depth = 0
        private var skipDepth = 0
        private var useCount = 0

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            if skipDepth > 0 {
                skipDepth += 1
                return
            }

            let nsOK = namespaceURI == nil || namespaceURI == "" || namespaceURI == CanvasSVGSanitizer.svgNamespace
            guard nsOK, CanvasSVGSanitizer.allowedElements.contains(elementName) else {
                skipDepth = 1
                return
            }

            depth += 1
            if depth > CanvasSVGSanitizer.maxNestingDepth {
                failure = .depthExceeded
                parser.abortParsing()
                return
            }

            if elementName == "use" {
                useCount += 1
                if useCount > CanvasSVGSanitizer.maxUseElements {
                    failure = .useLimitExceeded
                    parser.abortParsing()
                    return
                }
            }

            if depth == 1 {
                guard elementName == "svg" else {
                    failure = .missingRootSVG
                    parser.abortParsing()
                    return
                }
                emittedRootSVG = true
            }

            output.append("<")
            output.append(elementName)
            if depth == 1 {
                output.append(" xmlns=\"http://www.w3.org/2000/svg\"")
            }

            var emittedHref = false
            // Sort keys for deterministic output.
            for key in attributeDict.keys.sorted() {
                guard let rawValue = attributeDict[key] else { continue }
                let localName: String
                if let colon = key.lastIndex(of: ":") {
                    localName = String(key[key.index(after: colon)...])
                } else {
                    localName = key
                }
                let lowerLocal = localName.lowercased()
                if lowerLocal.hasPrefix("on") || lowerLocal == "xmlns" || key.lowercased().hasPrefix("xmlns:") {
                    continue
                }

                // Normalize href and xlink:href onto plain `href`, restricted to `#id` fragments.
                if lowerLocal == "href" {
                    guard !emittedHref,
                          CanvasSVGSanitizer.hrefElements.contains(elementName),
                          CanvasSVGSanitizer.isSafeFragment(rawValue) else { continue }
                    emittedHref = true
                    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    output.append(" href=\"")
                    output.append(CanvasSVGSanitizer.xmlEscape(trimmed, isAttribute: true))
                    output.append("\"")
                    continue
                }

                if lowerLocal == "style" {
                    if let clean = CanvasSVGSanitizer.sanitizeInlineStyle(rawValue) {
                        output.append(" style=\"")
                        output.append(CanvasSVGSanitizer.xmlEscape(clean, isAttribute: true))
                        output.append("\"")
                    }
                    continue
                }

                guard CanvasSVGSanitizer.allowedAttributes.contains(localName) else { continue }

                if CanvasSVGSanitizer.paintOrRefAttributes.contains(lowerLocal),
                   !CanvasSVGSanitizer.isSafePaintOrRef(rawValue) {
                    continue
                }

                output.append(" ")
                output.append(localName)
                output.append("=\"")
                output.append(CanvasSVGSanitizer.xmlEscape(rawValue, isAttribute: true))
                output.append("\"")
            }

            output.append(">")
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard skipDepth == 0 else { return }
            output.append(CanvasSVGSanitizer.xmlEscape(string, isAttribute: false))
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            if skipDepth > 0 {
                skipDepth -= 1
                return
            }
            output.append("</")
            output.append(elementName)
            output.append(">")
            depth = max(0, depth - 1)
        }
    }
}
