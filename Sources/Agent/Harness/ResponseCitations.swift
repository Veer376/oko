import Foundation

/// Source links are display metadata; raw Responses items remain unchanged in history.
enum ResponseCitations {
    static func display(_ item: JSONValue) -> String? {
        var hasLinks = false
        let parts = item["content"].array.filter { $0["type"].string == "output_text" }.map { part -> String in
            let text = part["text"].string ?? ""
            let scalars = Array(text.unicodeScalars)
            var insertions: [Int: [String]] = [:], fallback: [String] = []
            var seen = Set<String>()
            for annotation in part["annotations"].array where annotation["type"].string == "url_citation" {
                guard let address = annotation["url"].string, let url = URL(string: address),
                      ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
                      url.user == nil, url.password == nil, seen.insert(address + ":" + String(annotation["end_index"].modelInteger ?? -1)).inserted else { continue }
                hasLinks = true
                let label = String(seen.count)
                let safeURL = url.absoluteString.replacingOccurrences(of: ">", with: "%3E").replacingOccurrences(of: "<", with: "%3C")
                let link = " [\(label)](<\(safeURL)>)"
                if let start = annotation["start_index"].modelInteger, let end = annotation["end_index"].modelInteger,
                   start >= 0, end >= start, end <= scalars.count {
                    insertions[end, default: []].append(link)
                } else { fallback.append(link.trimmingCharacters(in: .whitespaces)) }
            }
            var rendered = "", filter = CitationMarkerFilter()
            for index in 0...scalars.count {
                if let links = insertions[index] { rendered += links.joined() }
                if index < scalars.count { rendered += filter.feed(String(scalars[index])) }
            }
            if !fallback.isEmpty { rendered += "\n\nSources: " + fallback.joined(separator: " · ") }
            return rendered
        }
        return hasLinks ? AgentBlockScanner.scan(parts.joined()).visible : nil
    }
}

/// Suppress provider citation markers even when a marker straddles SSE chunks.
struct CitationMarkerFilter {
    private var inside = false
    mutating func feed(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            if scalar.value == 0xE200 { inside = true }
            else if scalar.value == 0xE201 { inside = false }
            else if !inside { result.unicodeScalars.append(scalar) }
        }
        return result
    }
    static func visible(_ text: String) -> String { var filter = Self(); return filter.feed(text) }
}
