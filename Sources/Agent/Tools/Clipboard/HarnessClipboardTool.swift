import AppKit

/// Reads or replaces the person's clipboard: two actions in one tool.
///
///     clipboard {"action":"save","text":"ls -a"}              ──► "Copied text to the clipboard."
///     clipboard {"action":"save","files":["~/Report.pdf"]}    ──► "Copied Report.pdf to the clipboard."
///     clipboard {"action":"get"} ──► card "Read your clipboard?" ──► Allow once / Always ──► "Clipboard text:\n…"
///                                                               └─► Not now ──► "The user chose Not now …"
///
/// Saving never asks: it only replaces what is on the clipboard, and nothing leaves the Mac until the
/// person pastes it. It stays in clipboard history, unlike `insert_here`'s paste, which restores the
/// clipboard. Reading always asks unless the person chose Always, because the clipboard often holds a
/// password or a code copied from somewhere else. An item a password manager marks as concealed is
/// never read, and no card is shown for it.
enum HarnessClipboardTool {
    static let name = "clipboard"
    /// Characters of text one read returns; the rest is cut and counted.
    static let textLimit = 20_000
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static let definition: JSONValue = .object(["type": .string("function"), "name": .string(name), "strict": .bool(false),
        "description": .string("Reads or replaces the user's clipboard. get returns the copied text, or the paths of copied files. save is copying, as ⌘C does: it puts text, or up to \(ClipboardContent.fileLimit) files or folders, on the clipboard for the user to paste; pasted files attach, as when copied in Finder."),
        "parameters": .object(["type": .string("object"), "required": .array([.string("action")]),
            "additionalProperties": .bool(false), "properties": .object([
                "action": .object(["type": .string("string"), "enum": .array([.string("get"), .string("save")])]),
                "text": .object(["type": .string("string"), "description": .string("For save: the exact text to copy.")]),
                "files": .object(["type": .string("array"), "items": .object(["type": .string("string")]),
                    "description": .string("For save: paths of files or folders, absolute or starting with ~.")])])])])

    enum Request: Equatable { case get, save(ClipboardContent) }

    /// What a read found.
    enum Reading: Equatable {
        case text(String), files([String]), empty
        /// Something other than text or files, such as an image.
        case other
        /// Marked by its app as a password or other secret.
        case concealed
    }

    /// The arguments as a request, or the words that tell the model what was wrong.
    static func parse(_ call: HarnessFunctionCall, rules: ClipboardRules) -> Result<Request, ParseFailure> {
        guard let fields = HarnessHostTools.fields(call), Set(fields.keys).isSubset(of: ["action", "text", "files"]) else {
            return .failure(.init(message: "clipboard takes action (get or save), and for save either text or files."))
        }
        switch fields["action"]?.string {
        case "get":
            guard fields["text"] == nil, fields["files"] == nil else { return .failure(.init(message: "get takes no text or files.")) }
            return .success(.get)
        case "save":
            // A single path as a string is accepted as one file.
            let paths: [String]? = fields["files"].map { value in value.string.map { [$0] } ?? value.array.compactMap(\.string) }
            switch (fields["text"]?.string, paths) {
            case (let text?, nil):
                return ClipboardContent.resolve(text, files: false, rules: rules).map(Request.save).mapError { .init($0) }
            case (nil, let paths?) where !paths.isEmpty:
                return ClipboardContent.resolve(paths.joined(separator: "\n"), files: true, rules: rules).map(Request.save).mapError { .init($0) }
            default:
                return .failure(.init(message: "save takes either text or files, not both and not neither."))
            }
        default:
            return .failure(.init(message: "action must be get or save."))
        }
    }

    struct ParseFailure: Error, Equatable {
        let message: String
        var refusal: ClipboardRefusal?
        init(message: String) { self.message = message }
        init(_ refusal: ClipboardRefusal) {
            self.refusal = refusal
            message = refusal.message + (refusal == .protected ? ". Don't work around it." : ".")
        }
    }

    @MainActor static func read(_ pasteboard: NSPasteboard) -> Reading {
        let types = pasteboard.types ?? []
        if types.contains(concealedType) { return .concealed }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return .files(urls.map(\.path))
        }
        if let text = pasteboard.string(forType: .string), !text.isEmpty { return .text(text) }
        return types.isEmpty ? .empty : .other
    }

    /// What the model is told a read found.
    static func describe(_ reading: Reading) -> String {
        switch reading {
        case .text(let text) where text.count > textLimit:
            "Clipboard text (the first \(textLimit) characters; \(text.count - textLimit) more were cut):\n" + text.prefix(textLimit)
        case .text(let text): "Clipboard text:\n" + text
        case .files(let paths): "Files on the clipboard:\n" + paths.joined(separator: "\n")
        case .empty: "The clipboard is empty."
        case .other: "The clipboard holds something other than text or files, such as an image, which this tool can't read."
        case .concealed: "The clipboard holds something its app marked as private, such as a password. \(AppBrand.displayName) doesn't read it; ask the user to paste what you need."
        }
    }

    @MainActor static func run(_ call: HarnessFunctionCall, tools: HarnessHostTools, turn: HarnessHostTools.Turn,
                               refusal: String?, onWait: () -> Void, onStart: (JSONValue) -> Void) async -> HarnessHostTools.Output {
        func finish(_ text: String, status: String = "failed", title: String,
                    outcome: HostActionOutcome? = nil, declined: Bool = false) -> HarnessHostTools.Output {
            .init(response: call.response(text), item: HarnessHostTools.item(call, status: status, title: title, outcome: outcome),
                  outcome: outcome, declined: declined)
        }
        if let refusal { return finish(refusal, title: "Clipboard not used") }
        switch parse(call, rules: tools.clipboardRules) {
        case .failure(let failure):
            if let refusal = failure.refusal {
                emitSave(.init(disposition: .refused, refusal: refusal), tools: tools, turn: turn)
                return finish("Not copied: " + failure.message, title: "Not copied",
                              outcome: .init(kind: .copy, state: .failed, message: refusal.message))
            }
            return finish(failure.message, title: "Clipboard not used")
        case .success(.save(let content)):
            onStart(HarnessHostTools.item(call, status: "inProgress", title: "Copying"))
            let written = switch content {
            case .text(let text): ClipboardCopy.write(text, to: tools.pasteboard)
            case .files(let urls): ClipboardCopy.write(files: urls, to: tools.pasteboard)
            }
            emitSave(.init(disposition: .ran, content: .init(content), count: content.count, written: written), tools: tools, turn: turn)
            guard written else {
                return finish("Not copied: the clipboard didn't take it.", title: "Couldn't copy",
                              outcome: .init(kind: .copy, state: .failed, message: "Couldn't copy"))
            }
            return finish("\(content.message) to the clipboard.", status: "completed", title: content.message,
                          outcome: .init(kind: .copy, state: .done, message: content.message))
        case .success(.get):
            // A concealed item is refused before any card: there is nothing the person could allow.
            if read(tools.pasteboard) == .concealed {
                emitRead(.rejected, tools: tools, turn: turn)
                return finish(describe(.concealed), title: "Didn't read the clipboard: it holds a password")
            }
            switch await turn.consent.ask(.clipboard, onWait: onWait) {
            case .allowed: break
            case .notNow:
                emitRead(.rejected, denial: .userDeclined, tools: tools, turn: turn)
                return finish("The user chose Not now, so \(AppBrand.displayName) did not read the clipboard. Don't try to read it another way; carry on without it, or ask them to paste it.",
                              title: "Didn't read the clipboard: you chose Not now", declined: true)
            case .unanswered(let why):
                emitRead(.timedOut, tools: tools, turn: turn)
                return finish("The clipboard was not read: \(why) This was not a refusal; the user can ask again.", title: "Didn't read the clipboard")
            case .cancelled:
                return finish("Interrupted by user.", status: "interrupted", title: "Stopped")
            }
            let reading = read(tools.pasteboard)
            emitRead(.completed, tools: tools, turn: turn)
            return finish(describe(reading), status: "completed", title: "Read the clipboard")
        }
    }

    private static func emitSave(_ copy: CopyToClipboardDiagnostic, tools: HarnessHostTools, turn: HarnessHostTools.Turn) {
        var details = DiagnosticDetails()
        details.copyToClipboard = copy
        details.outcome = copy.written == true ? .completed : .failed
        tools.diagnostics?.emit("copyToClipboard", subsystem: .control, context: turn.diagnosticContext, details: details)
    }

    /// One record per read: whether it happened and why not. Never what was on the clipboard.
    private static func emitRead(_ outcome: DiagnosticOutcome, denial: ResourcePermissionDenial? = nil,
                                 tools: HarnessHostTools, turn: HarnessHostTools.Turn) {
        tools.diagnostics?.emit("clipboardRead", subsystem: .control, context: turn.diagnosticContext,
                                details: .init(outcome: outcome, permissionDenial: denial))
    }
}

/// One record per clipboard save that reached the tool's rules. Never the text or a path.
struct CopyToClipboardDiagnostic: Codable, Sendable, Equatable {
    enum Disposition: String, Codable, Sendable {
        /// Allowed and written. `written` says whether the clipboard took it.
        case ran
        /// The rules refused it. `refusal` says why.
        case refused
        /// Recorded by the earlier `oko` action for a second block of one input.
        case limited
        /// Recorded by the earlier `oko` action for a block from another turn.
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

extension ClipboardRefusal {
    /// What the chat, the notch and the model are told when nothing was copied.
    var message: String {
        switch self {
        case .empty: "There was nothing to copy"
        case .invalidFormat: "Couldn't copy"
        case .tooManyFiles: "\(AppBrand.displayName) copies up to \(ClipboardContent.fileLimit) files at a time"
        case .notAPath: "Files must be paths, not web links"
        case .relativePath: "Paths must start with / or ~"
        case .notFound: "Couldn't find it"
        case .protected: "\(AppBrand.displayName)'s own data and login files are protected"
        }
    }
}

private extension ClipboardContent {
    /// The chat line, naming a single file so the person knows what they will paste.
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
