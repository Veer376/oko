// File: OkoActionPresentation.swift
// Single extensible presentation registry mapping every `OkoActionKind`, `StageMark`,
// `ReleasedCanvasStatement`, and `HostEventOrigin` into human-readable notch timeline copy,
// canonical bespoke icon symbols, canvas coalescing keys, and execution-synced ledger state.

import Foundation
import IslandCore

/// High-level semantic group used to title Working Block 2 (`Guided` / `Presented` / `Worked`).
enum OkoTimelineCategory: Equatable, Sendable {
    case guidance
    case canvas
    case desktop
}

/// Pure presentation descriptor for a single `oko` action in the notch timeline and compact wing.
struct OkoActionPresentation: Equatable, Sendable {
    let symbol: String
    let liveTitle: String
    let settledTitle: String
    let compactWingTitle: String
    let coalesceKey: String?
    let category: OkoTimelineCategory
    let silent: Bool
    /// The title was made from an id, because the call named none. It never replaces a title that was given.
    var titleIsGuess = false

    // MARK: - Stage Marks

    static func forStageMark(_ mark: StageMark) -> OkoActionPresentation {
        switch mark {
        case .ring(_, _, _, _, let label):
            return .init(
                symbol: "pencil.tip",
                liveTitle: label.map { "Circling \($0)" } ?? "Circling on screen",
                settledTitle: label.map { "Circled \($0)" } ?? "Circled on screen",
                compactWingTitle: "Drawing",
                coalesceKey: nil,
                category: .guidance,
                silent: false
            )
        case .frame(_, _, _, _, let label):
            return .init(
                symbol: "pencil.tip",
                liveTitle: label.map { "Framing \($0)" } ?? "Framing region",
                settledTitle: label.map { "Framed \($0)" } ?? "Framed region",
                compactWingTitle: "Drawing",
                coalesceKey: nil,
                category: .guidance,
                silent: false
            )
        case .highlight(_, _, _, _, let label):
            return .init(
                symbol: "pencil.tip",
                liveTitle: label.map { "Highlighting \($0)" } ?? "Highlighting on screen",
                settledTitle: label.map { "Highlighted \($0)" } ?? "Highlighted on screen",
                compactWingTitle: "Drawing",
                coalesceKey: nil,
                category: .guidance,
                silent: false
            )
        case .arrow(_, _, _, _, let label):
            return .init(
                symbol: "pencil.tip",
                liveTitle: label.map { "Pointing to \($0)" } ?? "Drawing arrow",
                settledTitle: label.map { "Pointed to \($0)" } ?? "Drew arrow",
                compactWingTitle: "Drawing",
                coalesceKey: nil,
                category: .guidance,
                silent: false
            )
        case .line(_, _, _, _, _, let label):
            return .init(
                symbol: "pencil.tip",
                liveTitle: label.map { "Underlining \($0)" } ?? "Drawing line",
                settledTitle: label.map { "Underlined \($0)" } ?? "Drew line",
                compactWingTitle: "Drawing",
                coalesceKey: nil,
                category: .guidance,
                silent: false
            )
        case .point(_, _, let label), .cursor(_, _, let label):
            return .init(
                symbol: "cursorarrow",
                liveTitle: label.map { "Pointing to \($0)" } ?? "Pointing on screen",
                settledTitle: label.map { "Pointed to \($0)" } ?? "Pointed on screen",
                compactWingTitle: "Pointing",
                coalesceKey: nil,
                category: .guidance,
                silent: false
            )
        case .text(_, _, let content, _):
            let clipped = Self.clip(content, limit: 34)
            return .init(
                symbol: "pencil.tip",
                liveTitle: "Annotating “\(clipped)”",
                settledTitle: "Annotated “\(clipped)”",
                compactWingTitle: "Drawing",
                coalesceKey: nil,
                category: .guidance,
                silent: false
            )
        case .waitFor(let spec):
            return forWaitSpec(spec)
        case .clear:
            return .init(
                symbol: "pencil.tip",
                liveTitle: "",
                settledTitle: "",
                compactWingTitle: "",
                coalesceKey: nil,
                category: .guidance,
                silent: true
            )
        }
    }

    static func forWaitSpec(_ spec: StageWaitSpec) -> OkoActionPresentation {
        let live: String
        let settled: String
        if let label = spec.label, !label.isEmpty {
            live = "Waiting for \(label)"
            settled = label
        } else {
            switch spec.event {
            case .click:
                live = "Waiting for your click"
                settled = "Clicked"
            case .key:
                let keys = spec.keys ?? "key"
                live = "Waiting for \(keys)"
                settled = "Pressed \(keys)"
            case .appSwitch:
                let app = spec.app ?? "app"
                live = "Waiting for \(app)"
                settled = "Switched to \(app)"
            case .submit:
                live = "Waiting for submit"
                settled = "Submitted"
            }
        }
        return .init(
            symbol: "wait.cursor",
            liveTitle: live,
            settledTitle: settled,
            compactWingTitle: spec.label ?? "Waiting for you",
            coalesceKey: "wait:\(spec.id)",
            category: .guidance,
            silent: false
        )
    }

    // MARK: - Canvas Statements (Coalesced to 1 Row per Canvas)

    static func forCanvasStatement(_ statement: ReleasedCanvasStatement) -> OkoActionPresentation {
        if statement.actionName == "clear" {
            return .init(
                symbol: "rectangle.3.group",
                liveTitle: "",
                settledTitle: "",
                compactWingTitle: "",
                coalesceKey: nil,
                category: .canvas,
                silent: true
            )
        }
        let canvasID = (statement.canvasID?.isEmpty == false) ? statement.canvasID! : "default"
        let given = cleanCanvasTitle(statement.title)
        let displayTitle = given ?? prettifyCanvasID(canvasID)
        return .init(
            symbol: "rectangle.3.group",
            liveTitle: displayTitle.map { "Presenting \($0)" } ?? "Presenting canvas",
            settledTitle: displayTitle.map { "Presented \($0)" } ?? "Presented canvas",
            compactWingTitle: "Presenting",
            coalesceKey: "canvas:\(canvasID)",
            category: .canvas,
            silent: false,
            titleIsGuess: given == nil
        )
    }

    // MARK: - Desktop Actions

    static func forDesktopAction(_ kind: OkoActionKind, action: OkoAction?) -> OkoActionPresentation {
        switch kind {
        case .quickClick:
            let label = action?.argument(named: "label")?.stringValue
                ?? action?.argument(named: "target")?.stringValue
            let clean = label.map { clip($0, limit: 32) }
            return .init(
                symbol: "cursorarrow.click",
                liveTitle: clean.map { "Clicking \($0)" } ?? "Clicking on screen",
                settledTitle: clean.map { "Clicked \($0)" } ?? "Clicked on screen",
                compactWingTitle: "Clicking",
                coalesceKey: nil,
                category: .desktop,
                silent: false
            )
        case .quickTypeText:
            let text = action?.argument(named: "text", positionalIndex: 0)?.stringValue
            let clean = text.flatMap { $0.isEmpty ? nil : clip($0, limit: 28) }
            return .init(
                symbol: "keyboard",
                liveTitle: clean.map { "Typing “\($0)”" } ?? "Typing text",
                settledTitle: clean.map { "Typed “\($0)”" } ?? "Typed text",
                compactWingTitle: "Typing",
                coalesceKey: nil,
                category: .desktop,
                silent: false
            )
        case .quickPressKey:
            let keys = action?.argument(named: "keys", positionalIndex: 0)?.stringValue
                ?? action?.argument(named: "key", positionalIndex: 0)?.stringValue
            let clean = keys.flatMap { $0.isEmpty ? nil : $0 }
            return .init(
                symbol: "command",
                liveTitle: clean.map { "Pressing \($0)" } ?? "Pressing shortcut",
                settledTitle: clean.map { "Pressed \($0)" } ?? "Pressed shortcut",
                compactWingTitle: "Pressing key",
                coalesceKey: nil,
                category: .desktop,
                silent: false
            )
        case .remember:
            // What was kept, not the memory's label: the user's check on saves made without asking.
            let saved = action?.argument(named: "add")?.stringValue ?? action?.argument(named: "text")?.stringValue
            let line = saved.map { MemoryActionHandler.firstLine($0, limit: 40) }.flatMap { $0.isEmpty ? nil : $0 }
            return .init(
                symbol: "bookmark",
                liveTitle: "Remembering",
                settledTitle: line.map { "Remembered: \($0)" } ?? "Remembered",
                compactWingTitle: "Remembering",
                coalesceKey: nil,
                category: .desktop,
                silent: false
            )
        case .forget:
            let name = action?.argument(named: "name", positionalIndex: 0)?.stringValue
            let clean = name.flatMap { $0.isEmpty ? nil : clip($0, limit: 32) }
            return .init(
                symbol: "bookmark.slash",
                liveTitle: "Forgetting",
                settledTitle: clean.map { "Forgot \($0)" } ?? "Forgot",
                compactWingTitle: "Forgetting",
                coalesceKey: nil,
                category: .desktop,
                silent: false
            )
        case .insertHere, .say, .clear:
            // `insert_here` renders as `IslandDraftCard`; `say` stays prose; `clear` stays silent.
            return .init(
                symbol: "gearshape",
                liveTitle: "",
                settledTitle: "",
                compactWingTitle: "",
                coalesceKey: nil,
                category: .desktop,
                silent: true
            )
        default:
            return .init(
                symbol: "gearshape",
                liveTitle: "",
                settledTitle: "",
                compactWingTitle: "",
                coalesceKey: nil,
                category: .desktop,
                silent: true
            )
        }
    }

    // MARK: - User Action Echo Parsing (`<host_event>`)

    static func userAction(from event: HostEventOrigin, rawText: String) -> IslandUserAction {
        if let parsed = parseHostEventJSON(rawText) {
            return parsed
        }
        if event.kind == .commandFinished { return IslandUserAction(verb: event.summary, origin: .command) }
        return userActionFromSummary(event.summary)
    }

    static func userAction(fromRawHostEvent rawText: String, fallbackSummary: String) -> IslandUserAction {
        if let parsed = parseHostEventJSON(rawText) {
            return parsed
        }
        return userActionFromSummary(fallbackSummary)
    }

    private static func parseHostEventJSON(_ rawText: String) -> IslandUserAction? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<host_event "),
              let headerEnd = trimmed.firstIndex(of: ">") else { return nil }
        let bodyStart = trimmed.index(after: headerEnd)
        let bodyEnd = trimmed.range(of: "</host_event>", options: .backwards)?.lowerBound ?? trimmed.endIndex
        let body = trimmed[bodyStart..<bodyEnd].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = body.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        if trimmed[..<headerEnd].contains("kind=\"\(HostEventKind.commandFinished.rawValue)\"") {
            return commandFinished(json)
        }

        let rawEvent = json["event"].string?.lowercased()
        let appName = friendlyAppName(json["app"].string)
        let label = json["label"].string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let keys = json["keys"].string?.trimmingCharacters(in: .whitespacesAndNewlines)

        switch rawEvent {
        case "click":
            return IslandUserAction(verb: "Clicked", target: label?.isEmpty == false ? label : nil, appName: appName)
        case "key":
            return IslandUserAction(verb: "Pressed", target: keys ?? label, appName: appName)
        case "app_switch":
            return IslandUserAction(verb: "Switched to", target: appName ?? label, appName: nil)
        case "submit":
            return IslandUserAction(verb: "Submitted", target: label?.isEmpty == false ? label : nil, appName: appName)
        default:
            if let summary = json["summary"].string, !summary.isEmpty {
                return userActionFromSummary(summary, appName: appName)
            }
            return nil
        }
    }

    /// One job reads as its outcome and description ("Finished" · "Building the app"); several read as the summary.
    ///
    ///     {"jobs":[{"status":"timed_out","description":"Building the app",…}],"summary":"…"}
    ///         → IslandUserAction(verb: "Timed out", target: "Building the app", origin: .command)
    private static func commandFinished(_ json: JSONValue) -> IslandUserAction {
        let jobs = json["jobs"].array
        if jobs.count == 1, let status = jobs[0]["status"].string {
            let verb = status == "timed_out" ? "Timed out" : status.prefix(1).uppercased() + status.dropFirst()
            let description = jobs[0]["description"].string?.trimmingCharacters(in: .whitespacesAndNewlines)
            return IslandUserAction(verb: verb, target: description?.isEmpty == false ? description : nil, origin: .command)
        }
        let summary = json["summary"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return IslandUserAction(verb: summary.isEmpty ? "Background commands ended" : summary, origin: .command)
    }

    private static func userActionFromSummary(_ summary: String, appName: String? = nil) -> IslandUserAction {
        let clean = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["Clicked ", "Pressed ", "Switched to ", "Submitted ", "Opened "]
        for prefix in prefixes where clean.hasPrefix(prefix) {
            let verb = String(prefix.dropLast())
            let target = String(clean.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return IslandUserAction(verb: verb, target: target.isEmpty ? nil : target, appName: appName)
        }
        return IslandUserAction(verb: clean.isEmpty ? "Completed step" : clean, target: nil, appName: appName)
    }

    private static func friendlyAppName(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.contains(".") {
            let last = raw.split(separator: ".").last.map(String.init) ?? raw
            return last.isEmpty ? raw : last
        }
        return raw
    }

    static func cleanCanvasTitle(_ title: String?) -> String? {
        guard let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return clip(trimmed, limit: 36)
    }

    static func prettifyCanvasID(_ id: String) -> String? {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "default" else { return nil }
        let spaced = trimmed.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return clip(spaced.prefix(1).uppercased() + spaced.dropFirst(), limit: 32)
    }

    private static func clip(_ text: String, limit: Int) -> String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if singleLine.count <= limit { return singleLine }
        return String(singleLine.prefix(max(1, limit - 1))) + "…"
    }
}

/// Execution-synced ledger of `oko` actions and kept canvases per turn.
/// Enforces:
/// 1. At most one step is `"inProgress"` at a time (strict in-progress-only animation).
/// 2. Canvas statements (`canvas`, `card`, `chart`, `diagram`, `html`, `image`, `add`) coalesce
///    into a single row per canvas ID.
/// 3. Working Block 2 auto-collapses to `"Presented"` / `"Guided"` / `"Worked"` on settle,
///    and stays expanded only on `.failed`.
@MainActor
final class OkoTimelineLedger {
    private struct StepEntry {
        let id: String
        var liveTitle: String
        var settledTitle: String
        var symbol: String
        var status: String
        let coalesceKey: String?
        let category: OkoTimelineCategory

        var workActivity: IslandWorkActivity {
            IslandWorkActivity(
                id: id,
                title: status == "inProgress" ? liveTitle : settledTitle,
                symbol: symbol,
                status: status
            )
        }
    }

    private struct TurnRecord {
        var status: IslandActivityBlock.Status = .working
        var steps: [StepEntry] = []
        var keptCanvases: [IslandCanvasRef] = []
    }

    private var turns: [String: TurnRecord] = [:]
    private var activeTurnKey: String?

    func beginTurn(_ turnKey: String) {
        if let previous = activeTurnKey, previous != turnKey {
            settleTurn(previous, status: .completed)
        }
        activeTurnKey = turnKey
    }

    func recordStep(turnKey: String, id: String, presentation: OkoActionPresentation, status: String = "inProgress") {
        guard !presentation.silent else { return }
        var record = turns[turnKey] ?? TurnRecord()
        if status == "inProgress" {
            record.status = .working
            // Strict rule 4: only the single currently active step animates.
            for idx in record.steps.indices where record.steps[idx].status == "inProgress" {
                if presentation.coalesceKey == nil || record.steps[idx].coalesceKey != presentation.coalesceKey {
                    record.steps[idx].status = "completed"
                }
            }
        } else if status == "failed" {
            record.status = .failed
        }

        if let key = presentation.coalesceKey,
           let existingIdx = record.steps.firstIndex(where: { $0.coalesceKey == key }) {
            // One row for each canvas. A later part brings no title of its own, so the row keeps the one it has.
            if !presentation.liveTitle.isEmpty, !presentation.titleIsGuess {
                record.steps[existingIdx].liveTitle = presentation.liveTitle
                record.steps[existingIdx].settledTitle = presentation.settledTitle
            }
            record.steps[existingIdx].symbol = presentation.symbol
            record.steps[existingIdx].status = status
        } else {
            record.steps.append(StepEntry(
                id: id,
                liveTitle: presentation.liveTitle,
                settledTitle: presentation.settledTitle,
                symbol: presentation.symbol,
                status: status,
                coalesceKey: presentation.coalesceKey,
                category: presentation.category
            ))
        }
        turns[turnKey] = record
        activeTurnKey = turnKey
    }

    func settleStep(turnKey: String, coalesceKey: String, status: String = "completed") {
        guard var record = turns[turnKey] else { return }
        for idx in record.steps.indices where record.steps[idx].coalesceKey == coalesceKey {
            record.steps[idx].status = status
        }
        turns[turnKey] = record
    }

    func recordKeptCanvas(turnKey: String, id: String, title: String) {
        var record = turns[turnKey] ?? TurnRecord()
        if let idx = record.keptCanvases.firstIndex(where: { $0.id == id }) {
            record.keptCanvases[idx] = IslandCanvasRef(id: id, title: title)
        } else {
            record.keptCanvases.append(IslandCanvasRef(id: id, title: title))
        }
        turns[turnKey] = record
    }

    func removeKeptCanvas(id: String) {
        for key in Array(turns.keys) {
            turns[key]?.keptCanvases.removeAll { $0.id == id }
        }
    }

    func settleTurn(_ turnKey: String, status: IslandActivityBlock.Status = .completed) {
        guard var record = turns[turnKey] else { return }
        if record.status != .failed || status == .failed {
            record.status = status
        }
        for idx in record.steps.indices where record.steps[idx].status == "inProgress" {
            record.steps[idx].status = status == .failed ? "failed" : "completed"
        }
        turns[turnKey] = record
        if activeTurnKey == turnKey { activeTurnKey = nil }
    }

    func settleActiveTurn(status: IslandActivityBlock.Status = .completed) {
        guard let activeTurnKey else { return }
        settleTurn(activeTurnKey, status: status)
    }

    func clear() {
        turns.removeAll()
        activeTurnKey = nil
    }

    func blocksByTurn() -> [String: IslandActivityBlock] {
        var result: [String: IslandActivityBlock] = [:]
        for (key, record) in turns where !record.steps.isEmpty {
            let titles = Self.blockTitles(for: record.steps)
            result[key] = IslandActivityBlock(
                id: "activity:\(key):oko",
                status: record.status,
                items: record.steps.map(\.workActivity),
                activeTitle: titles.active,
                settledTitle: titles.settled
            )
        }
        return result
    }

    func keptCanvasesByTurn() -> [String: [IslandCanvasRef]] {
        var result: [String: [IslandCanvasRef]] = [:]
        for (key, record) in turns where !record.keptCanvases.isEmpty {
            result[key] = record.keptCanvases
        }
        return result
    }

    private static func blockTitles(for steps: [StepEntry]) -> (active: String, settled: String) {
        let categories = Set(steps.map(\.category))
        if categories == [.canvas] {
            return ("Presenting", "Presented")
        }
        if categories.contains(.guidance) {
            return ("Guiding", "Guided")
        }
        return ("Working", "Worked")
    }
}
