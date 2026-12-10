// File: OkoActionKind.swift
// Single source of truth for every action the agent can emit inside an ```oko block.
// Runtime prompt context (`host_actions`), handler registration, and outcome cues all read here.

/// Every action Oko can execute from an ```oko block.
enum OkoActionKind: String, CaseIterable, Sendable {
    enum Category: Equatable, Sendable {
        /// Live narration and screen-pinned overlay marks paced by `StagePacer`.
        case stage
        /// Actions executed directly against the user's macOS desktop. Opening and the clipboard are
        /// function tools of the harness (`open`, `clipboard`), not `oko` actions.
        case desktop
    }

    // Desktop actions
    case insertHere = "insert_here"
    case quickClick = "click"
    case quickTypeText = "type_text"
    case quickPressKey = "press_key"

    // Stage actions (live narration + screen marks + canvases)
    case say
    case ring
    case frame
    case arrow
    case pointCursor = "point_cursor"
    case dot
    case highlight
    case line
    case text
    case waitFor = "wait_for"
    case clear
    case canvas
    case card
    case chart
    case diagram
    case html
    case image
    case add

    // Memory actions: run by the host like desktop actions, on the agent's own memory files
    case remember
    case forget

    var category: Category {
        switch self {
        case .say, .ring, .frame, .arrow, .pointCursor, .dot, .highlight, .line, .text, .waitFor, .clear,
             .canvas, .card, .chart, .diagram, .html, .image, .add:
            return .stage
        case .insertHere, .quickClick, .quickTypeText, .quickPressKey, .remember, .forget:
            return .desktop
        }
    }

    /// Calls the parser and the stage still accept but the prompt no longer offers, so an answer that
    /// uses one is drawn rather than refused: `frame` is now `ring`, and a picture is an `<img>` in `html()`.
    static let retired: Set<OkoActionKind> = [.frame, .image]

    static var stageCases: [OkoActionKind] {
        allCases.filter { $0.category == .stage }
    }

    static var desktopCases: [OkoActionKind] {
        allCases.filter { $0.category == .desktop }
    }
}
