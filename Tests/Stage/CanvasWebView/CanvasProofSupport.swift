import Foundation
@testable import Oko

/// Where a parsed statement goes in native Oko: canvas statements to the web view, marks at named
/// canvas places to Oko's pen, sentences to the voice. Screen drawings at screen points and desktop
/// actions are outside this proof.
enum CanvasRoute: Equatable {
    case canvas
    case mark(kind: String, at: String, label: String?)
    case speech
    case other

    init(_ action: OkoAction) {
        let on = action.argument(named: "on")?.stringValue
        switch action.name {
        case "say":
            self = .speech
        case "canvas", "card", "chart", "diagram", "html", "add", "circle":
            self = .canvas
        case "text", "line", "arrow", "dot", "clear":
            let from = action.argument(named: "from")?.stringValue, to = action.argument(named: "to")?.stringValue
            let at = action.argument(named: "at")?.stringValue
            self = on != nil || (from != nil && to != nil) || (action.name == "dot" && at != nil) ? .canvas : .other
        case "ring", "highlight", "point_cursor":
            if let at = action.argument(named: "at")?.stringValue {
                self = .mark(kind: action.name, at: at, label: action.argument(named: "label")?.stringValue)
            } else {
                self = .other
            }
        default:
            self = .other
        }
    }
}

/// The oko statements of one recorded answer, with when each arrived.
struct RecordedAnswer {
    struct Statement {
        let raw: String
        let ms: Double
    }

    let task: String
    let statements: [Statement]

    static let run = "evals/visual-formats/runs/2026-11-24-all51-html-sol/answers"

    init(task: String, repository: URL) throws {
        struct File: Decodable {
            struct Event: Decodable {
                let type: String
                let ms: Double?
                let raw: String?
                let source: String?
            }
            let events: [Event]
        }
        let url = repository.appendingPathComponent("\(Self.run)/\(task)-html-1.json")
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        self.task = task
        statements = file.events.compactMap { e in
            guard e.type == "statement", (e.source ?? "answer") == "answer", let raw = e.raw else { return nil }
            return Statement(raw: raw, ms: e.ms ?? 0)
        }
    }

    /// The statement and its route, parsed by Oko's own parser.
    func parsed() throws -> [(statement: Statement, action: OkoAction, route: CanvasRoute)] {
        try statements.map { s in
            guard case .success(let actions) = OkoActionParser.parse(s.raw), let action = actions.first else {
                throw CanvasWebView.Failure.unexpected("OkoActionParser rejected \(s.raw.prefix(60))")
            }
            return (s, action, CanvasRoute(action))
        }
    }
}

/// Writes each test's measurements as JSON into OKO_CANVAS_PROOF_RESULT.
enum ProofResults {
    static var directory: URL? {
        ProcessInfo.processInfo.environment["OKO_CANVAS_PROOF_RESULT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func write(_ name: String, _ value: some Encodable) throws {
        guard let directory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        try encoder.encode(value).write(to: directory.appendingPathComponent("\(name)-\(stamp).json"))
    }

    static func save(_ data: Data, as name: String) throws {
        guard let directory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name))
    }
}

/// Median and range of a list of milliseconds.
struct Spread: Codable, Sendable {
    let n: Int
    let median: Double
    let min: Double
    let max: Double

    init(_ values: [Double]) {
        let sorted = values.sorted()
        n = sorted.count
        median = sorted.isEmpty ? 0 : (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        min = sorted.first ?? 0
        max = sorted.last ?? 0
    }
}
