import AppKit

/// One record per `copy_to_clipboard` block that reached the handler. Never the text or a path.
struct CopyToClipboardDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Allowed and written. `written` says whether the clipboard took it.
        case ran
        /// The rules refused it. `refusal` says why.
        case refused
        /// Not the first block since the turn's latest input.
        case limited
        /// The block belongs to a turn the handler was not told about.
        case otherTurn
    }
    enum Content: String, Codable, Sendable { case text, files }
    var disposition: Disposition
    var content: Content? = nil
    var refusal: ClipboardRefusal? = nil
    /// Characters of text, or the number of files.
    var count: Int? = nil
    var written: Bool? = nil
}

extension HostActionOutcome {
    static let couldNotCopy = HostActionOutcome(kind: .copyToClipboard, state: .failed, message: "Couldn't copy")
    /// A later block of the same input, or a block from a turn that has ended.
    static let notCopied = HostActionOutcome(kind: .copyToClipboard, state: .failed, message: "Not copied")
}

/// Runs `copy_to_clipboard`: puts text, or files the user can paste as attachments, on the
/// clipboard. It replaces what was there and leaves it for clipboard history, unlike
/// `insert_here`, which restores the clipboard after its paste.
@MainActor
final class CopyToClipboardHandler: OkoActionHandler {
    var actionName: String { OkoActionKind.copyToClipboard.rawValue }

    private let pasteboard: NSPasteboard
    private let ledger: HostActionLedger
    private let rules: ClipboardRules
    private let diagnostics: DiagnosticStore?
    /// The running turn, and whether a block has tried to copy since its latest input.
    /// The clipboard holds one thing, so a second block would only replace the first.
    private var owner: UUID?
    private var tried = false

    init(pasteboard: NSPasteboard = .general, ledger: HostActionLedger, rules: ClipboardRules = .standard,
         diagnostics: DiagnosticStore? = .shared) {
        self.pasteboard = pasteboard; self.ledger = ledger; self.rules = rules; self.diagnostics = diagnostics
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) { owner = identity.id; tried = false }

    /// A later input may ask for something else to be copied.
    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        guard owner == turn.id else { return }
        tried = false
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        let parsed = Self.resolveAction(action, rules: rules)
        execute(parsed.resolution, files: parsed.files, context: context)
    }

    private static func resolveAction(_ action: OkoAction, rules: ClipboardRules) -> (resolution: Result<ClipboardContent, ClipboardRefusal>, files: Bool) {
        let allowedNames: Set<String> = ["text", "files", "file"]
        for arg in action.arguments {
            if let name = arg.name, !allowedNames.contains(name) { return (.failure(.invalidFormat), false) }
        }
        let filesArg = action.argument(named: "files") ?? action.argument(named: "file")
        let textArg = action.argument(named: "text", positionalIndex: filesArg == nil ? 0 : nil)
        if let filesArg {
            guard textArg == nil else { return (.failure(.invalidFormat), true) }
            let paths: [String]
            if let array = filesArg.stringArrayValue {
                paths = array
            } else if let single = filesArg.stringValue {
                paths = [single]
            } else {
                return (.failure(.invalidFormat), true)
            }
            return (ClipboardContent.resolve(paths.joined(separator: "\n"), files: true, rules: rules), true)
        }
        guard let text = textArg?.stringValue else { return (.failure(.invalidFormat), false) }
        return (ClipboardContent.resolve(text, files: false, rules: rules), false)
    }

    private func execute(_ resolution: Result<ClipboardContent, ClipboardRefusal>, files: Bool, context: OkoActionContext) {
        let row = AgentTimelineProjection.identity(context.turnID, context.itemID)
        func record(_ outcome: HostActionOutcome, announce: Bool) {
            ledger.record(outcome, row: row, position: context.position, announce: announce ? context.submission : nil)
        }
        guard owner == context.submission.id else {
            emit(.init(disposition: .otherTurn), context: context.diagnosticContext); record(.notCopied, announce: false); return
        }
        guard !tried else { emit(.init(disposition: .limited), context: context.diagnosticContext); record(.notCopied, announce: false); return }
        tried = true
        switch resolution {
        case .failure(let refusal):
            emit(.init(disposition: .refused, content: files ? .files : .text, refusal: refusal), context: context.diagnosticContext)
            record(.init(kind: .copyToClipboard, state: .failed, message: refusal.message), announce: true)
        case .success(let content):
            let written = switch content {
            case .text(let text): ClipboardCopy.write(text, to: pasteboard)
            case .files(let urls): ClipboardCopy.write(files: urls, to: pasteboard)
            }
            emit(.init(disposition: .ran, content: .init(content), count: content.count, written: written), context: context.diagnosticContext)
            record(written ? .init(kind: .copyToClipboard, state: .done, message: content.message) : .couldNotCopy,
                   announce: true)
        }
    }

    private func emit(_ copy: CopyToClipboardDiagnostic, context: DiagnosticContext? = nil) {
        var details = DiagnosticDetails()
        details.copyToClipboard = copy
        details.outcome = copy.written == true ? .completed : .failed
        diagnostics?.emit("copyToClipboard", subsystem: .control, context: context, details: details)
    }
}

extension ClipboardRefusal {
    /// What the chat and the notch say when nothing was copied.
    var message: String {
        switch self {
        case .empty, .invalidFormat: "Couldn't copy"
        case .tooManyFiles: "Oko copies up to \(ClipboardContent.fileLimit) files at a time"
        case .notAPath, .relativePath, .notFound: "Couldn't find it"
        case .protected: "\(AppBrand.displayName)'s own data and login files are protected"
        }
    }
}

private extension ClipboardContent {
    /// The chat line, naming a single file so the user knows what they will paste.
    var message: String {
        switch self {
        case .text: "Copied text"
        case .files(let urls) where urls.count == 1: "Copied \(urls[0].lastPathComponent)"
        case .files(let urls): "Copied \(urls.count) items"
        }
    }

    var count: Int {
        switch self {
        case .text(let text): text.count
        case .files(let urls): urls.count
        }
    }
}

private extension CopyToClipboardDiagnostic.Content {
    init(_ content: ClipboardContent) {
        switch content {
        case .text: self = .text
        case .files: self = .files
        }
    }
}
