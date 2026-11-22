import AppKit
import XCTest
@testable import Oko

/// `copy_to_clipboard` below the agent: what may be copied, what lands on the clipboard, and what
/// the chat and the notch are told. Each test writes to its own named pasteboard, never the
/// user's clipboard.
@MainActor
final class CopyToClipboardTests: XCTestCase {
    @MainActor private final class Log { var entries: [(row: String, outcome: HostActionOutcome, announce: AgentSubmissionIdentity?)] = [] }

    private let ledger = HostActionLedger(), log = Log()
    private var root: URL!
    private var pasteboard: NSPasteboard!
    private lazy var handler: CopyToClipboardHandler = {
        let log = log
        ledger.onRecord = { row, outcome, announce in log.entries.append((row, outcome, announce)) }
        let rules = ClipboardRules(home: root, protectedFolders: [root.appendingPathComponent("Protected")])
        return CopyToClipboardHandler(pasteboard: pasteboard, ledger: ledger, rules: rules, diagnostics: nil)
    }()
    private var reported: [(row: String, outcome: HostActionOutcome, announce: AgentSubmissionIdentity?)] { log.entries }

    override func setUpWithError() throws {
        let manager = FileManager.default
        root = manager.temporaryDirectory.appendingPathComponent("CopyToClipboardTests-" + UUID().uuidString)
        for folder in ["Folder", "Protected"] {
            try manager.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for name in ["Report.pdf", "My Notes.md", "Protected/secret.txt"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        try manager.createSymbolicLink(at: root.appendingPathComponent("innocent.pdf"),
                                       withDestinationURL: root.appendingPathComponent("Protected/secret.txt"))
        pasteboard = NSPasteboard(name: .init("oko.tests.copy." + UUID().uuidString))
        pasteboard.clearContents()
    }
    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: root)
    }

    private func turn() -> AgentSubmissionIdentity {
        let identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        handler.turnStarted(identity)
        return identity
    }
    private func run(_ body: String, in identity: AgentSubmissionIdentity, item: String = "answer", position: Int = 0,
                     options: [String: String] = [:]) {
        var args: [OkoActionArgument] = []
        if options == ["files": ""] || options == ["file": ""] {
            let paths = body.isEmpty ? [] : body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            args.append(.init(name: "files", value: .stringArray(paths)))
        } else if options.isEmpty {
            args.append(.init(name: "text", value: .string(body)))
        } else {
            args.append(.init(name: "text", value: .string(body)))
            for (key, value) in options.sorted(by: { $0.key < $1.key }) {
                args.append(.init(name: key, value: .string(value)))
            }
        }
        handler.run(.init(name: "copy_to_clipboard", arguments: args),
                    context: .init(submission: identity, turnID: "turn", itemID: item, position: position))
    }
    private func real(_ name: String) -> URL {
        URL(fileURLWithPath: root.appendingPathComponent(name).path).resolvingSymlinksInPath()
    }
    private var copiedFiles: [String] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .map { $0.resolvingSymlinksInPath().path } ?? []
    }

    func testTextIsCopiedExactly() {
        let identity = turn()
        run("  git log --oneline -5\n\nsecond line ", in: identity)
        XCTAssertEqual(pasteboard.string(forType: .string), "  git log --oneline -5\n\nsecond line ")
        XCTAssertEqual(reported.map(\.outcome), [.init(kind: .copyToClipboard, state: .done, message: "Copied text")])
        XCTAssertEqual(reported.map(\.announce), [identity])
        XCTAssertNil(pasteboard.data(forType: .init("org.nspasteboard.TransientType")),
                     "A requested copy stays in clipboard history")
    }

    func testFilesAreCopiedTheWayFinderCopiesThem() throws {
        var identity = turn()
        run("~/Report.pdf", in: identity, options: ["files": ""])
        XCTAssertEqual(copiedFiles, [real("Report.pdf").path])
        let types = try XCTUnwrap(pasteboard.types).map(\.rawValue)
        XCTAssertTrue(types.contains("public.file-url"))
        XCTAssertTrue(types.contains("NSFilenamesPboardType"), "Older apps read the legacy file list")
        XCTAssertEqual(reported.last?.outcome.message, "Copied Report.pdf")

        let row = AgentTimelineItem(id: "turn:answer", turnID: "turn", itemID: "answer", kind: .assistant, text: "Copying the report.")
        let shown = ledger.annotated(.init(items: [row])).items
        XCTAssertEqual(IslandConversationProjection.conversation(shown).first?.detail, "Copied Report.pdf")

        identity = turn()
        let folder = try XCTUnwrap(URL(string: real("Folder").absoluteString))
        run("\"\(root.path)/My Notes.md\"\n\n\(folder.absoluteString)\n~/Report.pdf\n~/Report.pdf", in: identity, options: ["file": ""])
        XCTAssertEqual(copiedFiles, [real("My Notes.md").path, real("Folder").path, real("Report.pdf").path],
                       "Quotes, file links and repeats are accepted; each item is copied once")
        XCTAssertEqual(reported.last?.outcome.message, "Copied 3 items")
        XCTAssertEqual(reported.last?.announce, identity)
    }

    func testRefusalsLeaveTheClipboardAlone() {
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
        let cases: [(body: String, options: [String: String], message: String)] = [
            ("Report.pdf", ["files": ""], "Couldn't find it"),
            ("https://example.com/Report.pdf", ["files": ""], "Couldn't find it"),
            ("~/Missing.pdf", ["files": ""], "Couldn't find it"),
            ("~/Protected/secret.txt", ["files": ""], "Oko's own data and login files are protected"),
            ("~/innocent.pdf", ["files": ""], "Oko's own data and login files are protected"),
            ("~/Folder/../Protected", ["files": ""], "Oko's own data and login files are protected"),
            ("~/Report.pdf\n~/Missing.pdf", ["files": ""], "Couldn't find it"),
            (String(repeating: "~/Report.pdf\n", count: 6), ["files": ""], "Oko copies up to 5 files at a time"),
            (" \n ", [:], "Couldn't copy"),
            ("", ["files": ""], "Couldn't copy"),
            ("text", ["replace": "all"], "Couldn't copy"),
        ]
        for (body, options, message) in cases {
            let identity = turn()
            run(body, in: identity, options: options)
            XCTAssertEqual(reported.last?.outcome, .init(kind: .copyToClipboard, state: .failed, message: message), body)
            XCTAssertEqual(reported.last?.announce, identity, "A refusal is announced with its reason")
        }
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
    }

    func testAProtectedFolderCannotBeReachedThroughAnotherSpelling() throws {
        let caseInsensitive = try root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames == false
        try XCTSkipUnless(caseInsensitive, "Only a case-insensitive volume has a second spelling")
        let rules = ClipboardRules(home: root, protectedFolders: [root.appendingPathComponent("Protected")])
        XCTAssertEqual(ClipboardContent.resolve("~/PROTECTED/Secret.TXT", files: true, rules: rules), .failure(.protected))
    }

    func testOneCopyPerInputAndOnlyForTheRunningTurn() {
        let identity = turn()
        run("first", in: identity)
        run("second", in: identity, position: 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "first", "A second block would only replace the first")
        XCTAssertEqual(reported.map(\.outcome.message), ["Copied text", "Not copied"])
        XCTAssertNil(reported.last?.announce)

        handler.turnSteered(identity, by: .init(id: UUID(), origin: .voice(UUID())))
        run("after steer", in: identity, item: "later")
        XCTAssertEqual(pasteboard.string(forType: .string), "after steer", "A later input may ask for another copy")

        let ended = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        run("from an ended turn", in: ended, item: "stale")
        XCTAssertEqual(pasteboard.string(forType: .string), "after steer")
        XCTAssertEqual(reported.last?.outcome, .notCopied)
        XCTAssertNil(reported.last?.announce)
    }

    func testFunctionCallSyntaxCopiesTextAndFiles() {
        let router = OkoActionRouter(diagnostics: nil)
        router.register(handler)

        var identity = turn()
        router.dispatch(.init(turnID: "turn", itemID: "answer", position: 0, stage: .finished, source: .answer,
                              block: .init(body: "copy_to_clipboard(text: \"npm run build\")")), identity: identity)
        XCTAssertEqual(pasteboard.string(forType: .string), "npm run build")
        XCTAssertEqual(reported.last?.outcome.message, "Copied text")

        identity = turn()
        router.dispatch(.init(turnID: "turn", itemID: "answer", position: 0, stage: .finished, source: .answer,
                              block: .init(body: "copy_to_clipboard(files: [\"~/Report.pdf\", \"~/Folder\"])")), identity: identity)
        XCTAssertEqual(copiedFiles, [real("Report.pdf").path, real("Folder").path])
        XCTAssertEqual(reported.last?.outcome.message, "Copied 2 items")
    }
}
