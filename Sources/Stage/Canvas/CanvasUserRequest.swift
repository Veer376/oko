import Foundation

/// Something a person asked for by pressing a control on a canvas, checked before the app acts on it.
/// The page's word is not taken for it: a canvas is drawn from text the model wrote.
///
///   {type: "ask", canvasId: "c1", text: "  Why is it slower?  "}  ──►  .ask(canvasID: "c1", text: "Why is it slower?")
///   {type: "ask", canvasId: "c1", text: "   "}                    ──►  refused: askEmpty
///   {type: "openLink", url: "https://example.com/a?b=1"}          ──►  .openLink(https://example.com/a?b=1)
///   {type: "openLink", url: "javascript:alert(1)"}                ──►  refused: linkScheme
///   {type: "openLink", url: "https:///a"}                         ──►  refused: linkHost
///   {type: "openLink", url: "https://a.example@b.example/"}       ──►  refused: linkSignIn
enum CanvasUserRequest: Equatable, Sendable {
    /// A follow-up question for Oko, already trimmed and within `maximumAskLength`.
    case ask(canvasID: String, text: String)
    /// A web address to open in the person's default browser.
    case openLink(URL)

    /// Why a request was not acted on. Carries no part of the question or address.
    enum Refusal: String, Error, Equatable, Sendable {
        /// A field is missing or is not text.
        case malformed
        case askEmpty
        case askTooLong
        /// The address does not parse as a URL.
        case linkUnreadable
        /// Anything but `http` or `https`, including an address with no scheme at all.
        case linkScheme
        case linkHost
        /// A name or password before the host (`https://bank.example@other.example/`), which can
        /// make an address read as one site while it goes to another.
        case linkSignIn
    }

    static let maximumAskLength = 500

    /// Reads an `ask` or `openLink` message from the page; nil when `message` is neither.
    static func read(_ message: [String: Any]) -> Result<CanvasUserRequest, Refusal>? {
        switch message["type"] as? String {
        case "ask":
            guard let canvasID = message["canvasId"] as? String, let text = message["text"] as? String else {
                return .failure(.malformed)
            }
            return askText(text).map { .ask(canvasID: canvasID, text: $0) }
        case "openLink":
            guard let address = message["url"] as? String else { return .failure(.malformed) }
            return linkDestination(address).map { .openLink($0) }
        default:
            return nil
        }
    }

    /// The question to submit: surrounding whitespace removed, and at most `maximumAskLength` characters.
    /// A longer one is refused whole. Cutting it would send Oko a question the person never read
    /// on the button they pressed, and one that may stop mid-sentence and mean something else.
    static func askText(_ raw: String) -> Result<String, Refusal> {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.askEmpty) }
        guard text.count <= maximumAskLength else { return .failure(.askTooLong) }
        return .success(text)
    }

    /// The address to hand to the browser: `http` or `https` with a host, no sign-in part, and nothing else.
    /// Surrounding whitespace is ignored. A scheme that would start another app or reach a
    /// local file never passes, whatever the page showed the person before they pressed Open.
    static func linkDestination(_ address: String) -> Result<URL, Refusal> {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return .failure(.linkUnreadable) }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .failure(.linkScheme)
        }
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return .failure(.linkHost) }
        guard url.user == nil, url.password == nil else { return .failure(.linkSignIn) }
        return .success(url)
    }
}
