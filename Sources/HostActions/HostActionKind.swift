/// The actions the agent can ask Oko to carry out by ending an answer with an `oko` block.
/// The prompt advertises exactly these kinds, and the app registers one handler for each.
enum HostActionKind: String, CaseIterable, Sendable {
    case insertHere = "insert_here"
    case open
    case copyToClipboard = "copy_to_clipboard"
    case pointOnScreen = "point_on_screen"
    case quickClick = "click"
    case quickTypeText = "type_text"
    case quickPressKey = "press_key"
}
