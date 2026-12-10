import Foundation

/// Opens a file, folder, app, web page or System Settings pane in front of the person.
///
///     open {"target":"Safari"}                             ──► "Opened Safari."
///     open {"target":"~/Downloads"}                        ──► "Opened Downloads in Finder."
///     open {"target":"https://withoko.com"}   words: "open withoko.com" ──► opens, no card
///     open {"target":"https://www.youtube.com/watch?v=…"}  words don't name it
///          ──► card "Open youtube.com?" ──► Allow once / Always ──► "Opened youtube.com in Chrome."
///                                       └─► Not now ──► "The user chose Not now, so youtube.com was not opened. …"
///     open {"target":"~/Downloads/setup.pkg"}              ──► "Not opened: … This is a safety rule; …"
///
/// Only a website can ask, and only when the person's own words this turn don't name its site: the address is
/// the one thing an open sends off the Mac. Apps, folders, documents and Settings panes open without a card,
/// and `OpenTarget` refuses programs, installers, profiles and file launchers before anything opens.
enum HarnessOpenTool {
    static let name = "open"
    /// Opens since the person's latest words, refused ones included, so a runaway answer cannot fill the screen.
    static let limit = 3

    static let definition: JSONValue = .object(["type": .string("function"), "name": .string(name), "strict": .bool(false),
        "description": .string("Opens a file, folder, app, web page or System Settings pane in front of the user. Programs, installers and profiles are refused."),
        "parameters": .object(["type": .string("object"), "required": .array([.string("target")]),
            "additionalProperties": .bool(false), "properties": .object([
                "target": .object(["type": .string("string"), "description": .string(
                    "A path (absolute or starting with ~), an installed app's name, an http or https address, or an x-apple.systempreferences: link.")]),
                "with": .object(["type": .string("string"), "description": .string(
                    "The app to open a file, folder or web page in, when the user chose one: its name or full path.")])])])])

    // MARK: Asking

    /// The site to ask about, or nil when the target opens without a card.
    static func siteToAsk(_ target: OpenTarget, words: String) -> ResourcePermissionResource? {
        guard case .web(let url, _) = target, let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        guard !isLoopback(host), !names(host, in: words) else { return nil }
        return try? .website(host)
    }

    /// This Mac: nothing in the address leaves it.
    static func isLoopback(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return host == "localhost" || host.hasSuffix(".localhost") || host == "::1" || host.hasPrefix("127.")
    }

    /// Whether the person's words name the site: its whole host, or the name it is registered under
    /// ("youtube" in www.youtube.com, "swift" in docs.swift.org, "bbc" in bbc.co.uk). A spoken
    /// "with oko dot com" names withoko.com, so a longer name also matches with spaces removed.
    static func names(_ host: String, in words: String) -> Bool {
        let said = words.lowercased()
        var host = host.lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if said.contains(host) { return true }
        let label = registeredName(host)
        guard !label.isEmpty else { return false }
        let spoken = said.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if spoken.contains(label) { return true }
        let squashed = String(said.filter { $0.isLetter || $0.isNumber })
        return label.count >= 4 && squashed.contains(label.filter { $0.isLetter || $0.isNumber })
    }

    /// The label a site is registered under: the one before its top-level domain, or before a
    /// country's second level such as `co.uk`. An address made of numbers has none.
    static func registeredName(_ host: String) -> String {
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 2, !labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return labels.count == 1 ? host : "" }
        let secondLevel: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu"]
        if labels.count >= 3, secondLevel.contains(labels[labels.count - 2]), labels.last?.count == 2 {
            return labels[labels.count - 3]
        }
        return labels[labels.count - 2]
    }

    // MARK: Running

    @MainActor static func run(_ call: HarnessFunctionCall, tools: HarnessHostTools, turn: inout HarnessHostTools.Turn,
                               refusal: String?, onWait: () -> Void, onStart: (JSONValue) -> Void) async -> HarnessHostTools.Output {
        func finish(_ text: String, status: String = "failed", title: String = "Not opened",
                    outcome: HostActionOutcome? = nil, declined: Bool = false) -> HarnessHostTools.Output {
            .init(response: call.response(text), item: HarnessHostTools.item(call, status: status, title: title, outcome: outcome),
                  outcome: outcome, declined: declined)
        }
        func emit(_ open: OpenDiagnostic, durationMS: Int? = nil) {
            var details = DiagnosticDetails()
            details.open = open; details.durationMS = durationMS
            details.outcome = open.opened == true ? .completed : .failed
            tools.diagnostics?.emit("open", subsystem: .control, context: turn.diagnosticContext, details: details)
        }
        if let refusal { return finish(refusal) }
        guard let fields = HarnessHostTools.fields(call), Set(fields.keys).isSubset(of: ["target", "with"]),
              let item = fields["target"]?.string, fields["with"].map({ $0.string != nil }) ?? true else {
            return finish("open takes target and, optionally, with, both strings.")
        }
        guard turn.opens < limit else {
            emit(.init(disposition: .limited))
            return finish("Not opened: \(AppBrand.displayName) opens at most \(limit) items per request.")
        }
        turn.opens += 1
        let body = fields["with"]?.string.map { "\(item)\nwith: \($0)" } ?? item
        let target: OpenTarget
        switch OpenTarget.resolve(body, rules: tools.openRules) {
        case .failure(let refusal):
            emit(.init(disposition: .refused, refusal: refusal))
            return finish("Not opened: \(refusal.message)." + (refusal.isSafetyRule ? " This is a safety rule; don't work around it, for example by copying or converting the file." : ""),
                          outcome: .init(kind: .open, state: .failed, message: refusal.message))
        case .success(let allowed): target = allowed
        }
        if let site = siteToAsk(target, words: turn.words) {
            switch await turn.consent.ask(site, address: target.url.absoluteString, onWait: onWait) {
            case .allowed: break
            case .notNow:
                emit(.init(disposition: .declined, kind: .web))
                return finish("The user chose Not now, so \(site.path) was not opened. Don't open it another way; say what you couldn't do.",
                              title: "Not opened: you chose Not now", declined: true)
            case .unanswered(let why):
                emit(.init(disposition: .unanswered, kind: .web))
                return finish("\(site.path) was not opened: \(why) This was not a refusal; the user can ask again.")
            case .cancelled:
                return finish("Interrupted by user.", status: "interrupted", title: "Stopped")
            }
        }
        onStart(HarnessHostTools.item(call, status: "inProgress", title: "Opening \(target.name)"))
        let started = Date()
        let result = await tools.opener.open(target)
        var details = OpenDiagnostic(disposition: .ran, kind: .init(target), contentType: target.contentType)
        if case .opened(let app) = result { details.opened = true; details.bundleID = app?.bundleID } else { details.opened = false }
        emit(details, durationMS: Int(Date().timeIntervalSince(started) * 1000))
        let outcome = target.outcome(result)
        return finish(outcome.state == .done ? outcome.message + "." : outcome.message + ": macOS couldn't open it, or no app could.",
                      status: outcome.state == .done ? "completed" : "failed", title: outcome.message, outcome: outcome)
    }
}

/// One record per `open` call that reached the tool's rules. Never the path, the link or a name.
struct OpenDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Allowed and handed to the opener. `opened` says what happened.
        case ran
        /// The rules refused it. `refusal` says why.
        case refused
        /// Past the limit of opens since the person's latest words.
        case limited
        /// The person chose Not now on the card.
        case declined
        /// The card timed out or could not be shown.
        case unanswered
        /// Recorded by the earlier `oko` action for a block from another turn.
        case otherTurn
    }
    enum Kind: String, Codable, Sendable { case web, settings, application, folder, document }
    var disposition: Disposition
    var kind: Kind? = nil
    var refusal: OpenRefusal? = nil
    /// A file's type identifier, such as `com.adobe.pdf`.
    var contentType: String? = nil
    var opened: Bool? = nil
    /// The app that took it.
    var bundleID: String? = nil
}

extension OpenRefusal {
    /// What the chat, the notch and the model are told when nothing opened.
    var message: String {
        switch self {
        case .empty: "Nothing to open"
        case .severalItems, .invalidFormat: "Give one target, and the app in with"
        case .invalidApplication: "with needs an installed app's name or full path"
        case .applicationNotSupported: "Only files, folders and web links can choose an app"
        case .relativePath, .notFound: "Couldn't find it"
        case .unsupportedLink: "\(AppBrand.displayName) doesn't open that kind of link"
        case .applicationOutsideApplications: "\(AppBrand.displayName) opens only installed apps"
        case .runsOrInstalls: "\(AppBrand.displayName) can't open programs, installers or settings files"
        case .notADocument: "\(AppBrand.displayName) doesn't open this kind of file"
        case .noSafeApplication: "Couldn't find an app that can open this file safely"
        case .unsafeApplication: "The chosen app can run files. Choose an editor or viewer"
        }
    }

    /// A refusal that protects the person, as opposed to a target that wasn't found or was written wrong.
    var isSafetyRule: Bool {
        switch self {
        case .runsOrInstalls, .unsafeApplication, .applicationOutsideApplications, .unsupportedLink, .notADocument, .noSafeApplication: true
        default: false
        }
    }
}

extension OpenTarget {
    /// The item as the chat names it: a file's name, a page's host, an app's name.
    var name: String {
        switch self {
        case .web(let url, _): url.host ?? url.absoluteString
        case .settings: "System Settings"
        case .application(let url): url.deletingPathExtension().lastPathComponent
        case .folder(let url, _), .document(let url, _): url.lastPathComponent
        }
    }

    /// A file's type identifier, for diagnostics.
    fileprivate var contentType: String? {
        switch self {
        case .web, .settings: nil
        case .application(let url), .folder(let url, _), .document(let url, _):
            (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier
        }
    }

    func outcome(_ result: OpenResult) -> HostActionOutcome {
        guard case .opened(let app) = result else {
            return .init(kind: .open, state: .failed, message: "Couldn't open \(name)")
        }
        let message = switch self {
        case .application, .settings: "Opened \(app?.name ?? name)"
        case .web, .folder, .document: app.map { "Opened \(name) in \($0.name)" } ?? "Opened \(name)"
        }
        return .init(kind: .open, state: .done, message: message, application: app)
    }
}

private extension OpenDiagnostic.Kind {
    init(_ target: OpenTarget) {
        switch target {
        case .web: self = .web
        case .settings: self = .settings
        case .application: self = .application
        case .folder: self = .folder
        case .document: self = .document
        }
    }
}
