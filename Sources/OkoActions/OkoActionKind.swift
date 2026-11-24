// File: OkoActionKind.swift
// Single source of truth for every action the agent can emit inside an ```oko block.
// Runtime prompt context (`host_actions`), handler registration, and outcome cues all read here.

/// Every action Oko can execute from an ```oko block.
enum OkoActionKind: String, CaseIterable, Sendable {
    enum Category: Equatable, Sendable {
        /// Live narration and screen-pinned overlay marks paced by `StagePacer`.
        case stage
        /// Actions executed directly against the user's macOS desktop or clipboard.
        case desktop
    }

    // Desktop actions
    case insertHere = "insert_here"
    case open
    case copyToClipboard = "copy_to_clipboard"
    case pointOnScreen = "point_on_screen"
    case quickClick = "click"
    case quickTypeText = "type_text"
    case quickPressKey = "press_key"

    // Stage actions (live narration + screen marks + canvases)
    case say
    case ring
    case frame
    case arrow
    case pointCursor = "point_cursor"
    case point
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
    case add
    case remove

    var category: Category {
        switch self {
        case .say, .ring, .frame, .arrow, .pointCursor, .point, .dot, .highlight, .line, .text, .waitFor, .clear,
             .canvas, .card, .chart, .diagram, .html, .add, .remove:
            return .stage
        case .insertHere, .open, .copyToClipboard, .pointOnScreen, .quickClick, .quickTypeText, .quickPressKey:
            return .desktop
        }
    }

    static var stageCases: [OkoActionKind] {
        allCases.filter { $0.category == .stage }
    }

    static var desktopCases: [OkoActionKind] {
        allCases.filter { $0.category == .desktop }
    }
}
