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
final class CopyToClipboardHandler: AgentBlockHandler {
    let kind = HostActionKind.copyToClipboard.rawValue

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

    func turnStarted(_ identity: CodexSubmissionIdentity) { owner = identity.id; tried = false }

    /// A later input may ask for something else to be copied.
    func turnSteered(_ turn: CodexSubmissionIdentity, by input: CodexSubmissionIdentity) {
        guard owner == turn.id else { return }
        tried = false
    }

    func run(_ block: AgentBlock, context: AgentBlockContext) {
        let row = CodexTimelineProjection.identity(context.turnID, context.itemID)
        func record(_ outcome: HostActionOutcome, announce: Bool) {
            ledger.record(outcome, row: row, position: context.position, announce: announce ? context.submission : nil)
        }
        guard owner == context.submission.id else {
            emit(.init(disposition: .otherTurn), context: context.diagnosticContext); record(.notCopied, announce: false); return
        }
        guard !tried else { emit(.init(disposition: .limited), context: context.diagnosticContext); record(.notCopied, announce: false); return }
        tried = true
        let options = Set(block.options.keys)
        let files = options == ["files"] || options == ["file"]
        let resolution: Result<ClipboardContent, ClipboardRefusal> = options.isEmpty || files
            ? ClipboardContent.resolve(block.body, files: files, rules: rules) : .failure(.invalidFormat)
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
