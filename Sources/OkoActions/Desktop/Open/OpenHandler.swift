import Foundation

/// One record per `open` block that reached the handler. Never the path, the link or a name.
struct OpenDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Allowed and handed to the opener. `opened` says what happened.
        case ran
        /// The rules refused it. `refusal` says why.
        case refused
        /// Past the limit of opens since the turn's latest input.
        case limited
        /// The block belongs to a turn the handler was not told about.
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

extension HostActionOutcome {
    /// A block past the limit of opens per turn, or from a turn that has ended.
    static let notOpened = HostActionOutcome(kind: .open, state: .failed, message: "Not opened")
}

/// Runs `open` for a file, folder, app, web page or Settings pane.
///
/// `OpenTarget` decides what may open. This handler keeps the limit per turn, hands allowed
/// items to the opener and records what happened for the chat and the notch.
@MainActor
final class OpenHandler: OkoActionHandler {
    /// Opens allowed since the turn's latest input, refused ones included, so a runaway answer
    /// cannot fill the screen.
    static let limit = 3
    var actionName: String { OkoActionKind.open.rawValue }

    private let opener: any Opening
    private let ledger: HostActionLedger
    private let rules: OpenRules
    private let diagnostics: DiagnosticStore?
    /// The running turn, and how many blocks it has tried to open since its latest input.
    private var owner: UUID?
    private var count = 0

    init(opener: any Opening = WorkspaceOpener(), ledger: HostActionLedger, rules: OpenRules = .standard,
         diagnostics: DiagnosticStore? = .shared) {
        self.opener = opener; self.ledger = ledger; self.rules = rules; self.diagnostics = diagnostics
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) { owner = identity.id; count = 0 }

    /// A later input may ask for more, so it gets a fresh limit.
    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        guard owner == turn.id else { return }
        count = 0
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        let resolution: Result<OpenTarget, OpenRefusal>
        if let body = Self.resolveActionBody(action) {
            resolution = OpenTarget.resolve(body, rules: rules)
        } else {
            resolution = .failure(.invalidFormat)
        }
        execute(resolution, context: context)
    }

    private static func resolveActionBody(_ action: OkoAction) -> String? {
        let allowedNames: Set<String> = ["path", "target", "url", "with"]
        for arg in action.arguments {
            if let name = arg.name, !allowedNames.contains(name) { return nil }
        }
        let targetValue = action.argument(named: "path", positionalIndex: 0)
            ?? action.argument(named: "target")
            ?? action.argument(named: "url")
        guard let item = targetValue?.stringValue else { return nil }
        if let withValue = action.argument(named: "with", positionalIndex: 1) {
            guard let app = withValue.stringValue else { return nil }
            return "\(item)\nwith: \(app)"
        }
        return item
    }

    private func execute(_ resolution: Result<OpenTarget, OpenRefusal>, context: OkoActionContext) {
        let row = AgentTimelineProjection.identity(context.turnID, context.itemID)
        func record(_ outcome: HostActionOutcome, announce: Bool) {
            ledger.record(outcome, row: row, position: context.position, announce: announce ? context.submission : nil)
        }
        guard owner == context.submission.id else {
            emit(.init(disposition: .otherTurn), context: context.diagnosticContext); record(.notOpened, announce: false); return
        }
        guard count < Self.limit else {
            emit(.init(disposition: .limited), context: context.diagnosticContext); record(.notOpened, announce: false); return
        }
        count += 1
        let target: OpenTarget
        switch resolution {
        case .failure(let refusal):
            emit(.init(disposition: .refused, refusal: refusal), context: context.diagnosticContext)
            record(.init(kind: .open, state: .failed, message: refusal.message), announce: true)
            return
        case .success(let allowed): target = allowed
        }
        let opener = opener, started = Date(), diagnosticContext = context.diagnosticContext
        Task { [weak self] in
            let result = await opener.open(target)
            guard let self else { return }
            var details = OpenDiagnostic(disposition: .ran, kind: .init(target), contentType: target.contentType)
            if case .opened(let app) = result { details.opened = true; details.bundleID = app?.bundleID } else { details.opened = false }
            emit(details, durationMS: Int(Date().timeIntervalSince(started) * 1000), context: diagnosticContext)
            // A result that arrives after a newer request started stays on its row, unannounced.
            record(target.outcome(result), announce: owner == context.submission.id)
        }
    }

    private func emit(_ open: OpenDiagnostic, durationMS: Int? = nil, context: DiagnosticContext? = nil) {
        var details = DiagnosticDetails()
        details.open = open
        details.durationMS = durationMS
        details.outcome = open.opened == true ? .completed : .failed
        diagnostics?.emit("open", subsystem: .control, context: context, details: details)
    }
}

extension OpenRefusal {
    /// What the chat and the notch say when nothing opened.
    var message: String {
        switch self {
        case .empty: "Couldn't open"
        case .severalItems, .invalidFormat: "Use one item followed by an optional with: line"
        case .invalidApplication: "The with: line needs the full path to an installed app"
        case .applicationNotSupported: "Only files, folders and web links can choose an app"
        case .relativePath, .notFound: "Couldn't find it"
        case .unsupportedLink: "Oko doesn't open that kind of link"
        case .applicationOutsideApplications: "Oko opens only installed apps"
        case .runsOrInstalls: "Oko can't open programs, installers or settings files"
        case .notADocument: "Oko doesn't open this kind of file"
        case .noSafeApplication: "Couldn't find an app that can open this file safely"
        case .unsafeApplication: "The chosen app can run files. Choose an editor or viewer"
        }
    }
}

private extension OpenTarget {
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
    var contentType: String? {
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
