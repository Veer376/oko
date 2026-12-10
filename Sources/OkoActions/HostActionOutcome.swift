import Foundation

/// The app that received an action's result. The notch draws it as that app's icon.
struct HostActionApplication: Equatable, Sendable {
    var name: String
    var bundleID: String
    var processID: Int32
    /// The process's launch date, in the form the notch matches against the running app.
    var launchedAt: String
}

extension HostActionApplication {
    init(_ source: WindowContextSource) {
        self.init(name: source.application, bundleID: source.bundleID, processID: source.processID,
                  launchedAt: source.processLaunchedAt)
    }
}

/// What the host acted on: an `oko` action, or the `open` and `clipboard` tools. The raw values are
/// stored in saved chats, so a saved "Opened" or "Copied" line keeps its kind.
enum HostActionKind: String, Sendable {
    case insertHere = "insert_here", click, typeText = "type_text", pressKey = "press_key", pointCursor = "point_cursor"
    case open, copy = "copy_to_clipboard"
    case remember, forget

    init?(_ action: OkoActionKind) {
        switch action {
        case .insertHere: self = .insertHere
        case .remember: self = .remember
        case .forget: self = .forget
        case .quickClick: self = .click
        case .quickTypeText: self = .typeText
        case .quickPressKey: self = .pressKey
        case .pointCursor: self = .pointCursor
        default: return nil
        }
    }
}

/// What the host did with one block or host tool. The chat shows a block's outcome on its message,
/// and the notch may announce either. Set by the app, never by the agent.
struct HostActionOutcome: Equatable, Sendable {
    enum State: String, Sendable {
        case done
        /// Done, but the host could not confirm the result.
        case unconfirmed
        case failed
    }
    var kind: HostActionKind
    var state: State
    /// Short words for the chat, such as "Inserted in Mail".
    var message: String
    var application: HostActionApplication? = nil
}
