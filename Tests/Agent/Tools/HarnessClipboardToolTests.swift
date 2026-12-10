import AppKit
import XCTest
@testable import Oko

/// The `clipboard` tool below the model: what may be saved, what lands on the clipboard, when a read
/// asks first, and what the model, the chat and the notch are told. Each test writes to its own named
/// pasteboard, never the user's clipboard, and the permission store writes to a temporary folder.
@MainActor
final class HarnessClipboardToolTests: XCTestCase {
    private var root: URL!
    private var pasteboard: NSPasteboard!
    private var store: ResourcePermissionStore!
    private let context = ResourcePermissionContext(conversationID: UUID(), runID: UUID(), threadID: "t", turnID: "t", connectionID: UUID())
    private var tools: HarnessHostTools {
        HarnessHostTools(pasteboard: pasteboard,
                         clipboardRules: .init(home: root, protectedFolders: [root.appendingPathComponent("Protected")]),
                         diagnostics: nil)
    }

    override func setUpWithError() throws {
        let manager = FileManager.default
        root = manager.temporaryDirectory.appendingPathComponent("HarnessClipboardToolTests-" + UUID().uuidString)
        for folder in ["Folder", "Protected"] {
            try manager.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for name in ["Report.pdf", "My Notes.md", "Protected/secret.txt"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        try manager.createSymbolicLink(at: root.appendingPathComponent("innocent.pdf"),
                                       withDestinationURL: root.appendingPathComponent("Protected/secret.txt"))
        pasteboard = NSPasteboard(name: .init("oko.tests.clipboard." + UUID().uuidString))
        pasteboard.clearContents()
        store = ResourcePermissionStore(storageURL: root.appendingPathComponent("permissions/grants.json"),
                                        protectedPaths: [], protectedReadablePaths: [], promptTimeout: 5)
    }
    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: root)
    }

    private func arguments(_ fields: [String: JSONValue]) -> String {
        String(decoding: try! JSONEncoder().encode(JSONValue.object(fields)), as: UTF8.self)
    }

    /// Runs one call. With `answer`, waits for the card and answers it; the card is returned.
    private func call(_ arguments: String, answer: ResourcePermissionDecision? = nil)
        async -> (text: String, output: HarnessHostTools.Output, card: PendingResourcePermission?) {
        let tools = self.tools, turn = HarnessHostTools.Turn(words: "", consent: .init(store: store, context: context))
        let task = Task { @MainActor in
            var turn = turn
            return await tools.run(.init(id: UUID().uuidString, name: "clipboard", arguments: arguments), turn: &turn,
                                   refusal: nil, onWait: {}, onStart: { _ in })
        }
        var card: PendingResourcePermission?
        if let answer {
            for _ in 0..<400 where store.pending.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
            card = store.pending.first
            if let card { store.resolve(card.id, decision: answer) }
        }
        let output = await task.value
        return (output.response["output"].string ?? "", output, card)
    }
    private func save(text: String) async -> (text: String, output: HarnessHostTools.Output, card: PendingResourcePermission?) {
        await call(arguments(["action": .string("save"), "text": .string(text)]))
    }
    private func save(files: [String]) async -> (text: String, output: HarnessHostTools.Output, card: PendingResourcePermission?) {
        await call(arguments(["action": .string("save"), "files": .array(files.map(JSONValue.string))]))
    }
    private func real(_ name: String) -> URL {
        URL(fileURLWithPath: root.appendingPathComponent(name).path).resolvingSymlinksInPath()
    }
    private var copiedFiles: [String] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .map { $0.resolvingSymlinksInPath().path } ?? []
    }

    // MARK: Save

    func testSavingTextCopiesItExactlyWithoutAsking() async {
        let result = await save(text: "  git log --oneline -5\n\nsecond line ")
        XCTAssertNil(result.card, "Saving never asks")
        XCTAssertEqual(pasteboard.string(forType: .string), "  git log --oneline -5\n\nsecond line ")
        XCTAssertEqual(result.text, "Copied text to the clipboard.")
        XCTAssertEqual(result.output.outcome, .init(kind: .copy, state: .done, message: "Copied text"))
        XCTAssertEqual(result.output.item["title"].string, "Copied text")
        XCTAssertNil(pasteboard.data(forType: .init("org.nspasteboard.TransientType")), "A requested copy stays in clipboard history")
    }

    func testFilesAreSavedTheWayFinderCopiesThem() async throws {
        let one = await save(files: ["~/Report.pdf"])
        XCTAssertEqual(copiedFiles, [real("Report.pdf").path])
        let types = try XCTUnwrap(pasteboard.types).map(\.rawValue)
        XCTAssertTrue(types.contains("public.file-url"))
        XCTAssertTrue(types.contains("NSFilenamesPboardType"), "Older apps read the legacy file list")
        XCTAssertEqual(one.text, "Copied Report.pdf to the clipboard.")

        let folder = try XCTUnwrap(URL(string: real("Folder").absoluteString))
        let several = await save(files: ["\"\(root.path)/My Notes.md\"", folder.absoluteString, "~/Report.pdf", "~/Report.pdf"])
        XCTAssertEqual(copiedFiles, [real("My Notes.md").path, real("Folder").path, real("Report.pdf").path],
                       "Quotes, file links and repeats are accepted; each item is copied once")
        XCTAssertEqual(several.output.outcome?.message, "Copied 3 items")
        let single = await call(arguments(["action": .string("save"), "files": .string("~/Report.pdf")]))
        XCTAssertEqual(single.text, "Copied Report.pdf to the clipboard.", "One path as a string is one file")
    }

    func testRefusalsLeaveTheClipboardAlone() async {
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
        let cases: [(arguments: [String: JSONValue], text: String)] = [
            (["action": .string("save"), "files": .array([.string("Report.pdf")])], "Not copied: Paths must start with / or ~."),
            (["action": .string("save"), "files": .array([.string("https://example.com/Report.pdf")])], "Not copied: Files must be paths, not web links."),
            (["action": .string("save"), "files": .array([.string("~/Missing.pdf")])], "Not copied: Couldn't find it."),
            (["action": .string("save"), "files": .array([.string("~/Protected/secret.txt")])], "Not copied: Oko's own data and login files are protected. Don't work around it."),
            (["action": .string("save"), "files": .array([.string("~/innocent.pdf")])], "Not copied: Oko's own data and login files are protected. Don't work around it."),
            (["action": .string("save"), "files": .array([.string("~/Folder/../Protected")])], "Not copied: Oko's own data and login files are protected. Don't work around it."),
            (["action": .string("save"), "files": .array(Array(repeating: .string("~/Report.pdf"), count: 6))], "Not copied: Oko copies up to 5 files at a time."),
            (["action": .string("save"), "text": .string(" \n ")], "Not copied: There was nothing to copy."),
            (["action": .string("save"), "files": .array([])], "save takes either text or files, not both and not neither."),
            (["action": .string("save"), "text": .string("a"), "files": .array([.string("~/Report.pdf")])], "save takes either text or files, not both and not neither."),
            (["action": .string("save"), "text": .string("a"), "replace": .string("all")], "clipboard takes action (get or save), and for save either text or files."),
            (["action": .string("paste")], "action must be get or save."),
        ]
        for (fields, text) in cases {
            let result = await call(arguments(fields))
            XCTAssertEqual(result.text, text, "\(fields)")
            XCTAssertNotEqual(result.output.outcome?.state, .done)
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

    // MARK: Get

    func testReadingAsksAndAllowOnceReadsWithoutSaving() async throws {
        pasteboard.setString("Call the dentist at 4", forType: .string)
        let result = await call(#"{"action":"get"}"#, answer: .once)
        let card = try XCTUnwrap(result.card)
        XCTAssertEqual(card.ask, "Read your clipboard?")
        XCTAssertEqual(card.detail, "Oko will see the text or files you last copied.")
        XCTAssertEqual(card.durations, .once)
        XCTAssertNil(card.command); XCTAssertNil(card.address)
        XCTAssertEqual(result.text, "Clipboard text:\nCall the dentist at 4")
        XCTAssertEqual(result.output.item["title"].string, "Read the clipboard")
        XCTAssertNil(result.output.outcome, "A read is not announced in the notch")
        XCTAssertTrue(store.grants.isEmpty, "Allow once saves nothing")

        let again = await call(#"{"action":"get"}"#, answer: .once)
        XCTAssertNotNil(again.card, "Allow once asks again next time")
    }

    func testAlwaysStopsTheAskingAndCanBeRevoked() async throws {
        pasteboard.setString("first", forType: .string)
        let first = await call(#"{"action":"get"}"#, answer: .always)
        XCTAssertNotNil(first.card)
        XCTAssertEqual(store.grants.map(\.resource), [.clipboard])
        XCTAssertEqual(store.grants.first?.title, "Read your clipboard")
        XCTAssertEqual(store.grants.first?.scopeLabel, "Always")
        XCTAssertEqual(store.snapshot(conversationID: context.conversationID).resources, [], "Commands never see a clipboard grant")

        let lease = store.executionLease
        pasteboard.clearContents(); pasteboard.setString("second", forType: .string)
        let second = await call(#"{"action":"get"}"#)
        XCTAssertNil(second.card)
        XCTAssertEqual(second.text, "Clipboard text:\nsecond")

        store.revoke(grantID: try XCTUnwrap(store.grants.first?.id))
        XCTAssertTrue(lease.isValid, "Revoking clipboard access doesn't stop running commands")
        let third = await call(#"{"action":"get"}"#, answer: .notNow)
        XCTAssertNotNil(third.card, "After revoking, reading asks again")
    }

    func testNotNowReadsNothingAndTellsTheModelPlainly() async {
        pasteboard.setString("secret", forType: .string)
        let result = await call(#"{"action":"get"}"#, answer: .notNow)
        XCTAssertNotNil(result.card)
        XCTAssertTrue(result.output.declined)
        XCTAssertEqual(result.text, "The user chose Not now, so Oko did not read the clipboard. Don't try to read it another way; carry on without it, or ask them to paste it.")
        XCTAssertFalse(result.text.contains("secret"))
        XCTAssertEqual(result.output.item["title"].string, "Didn't read the clipboard: you chose Not now")
        XCTAssertEqual(store.interactions.currentReceipt?.title, "Not allowed")
    }

    func testAConcealedItemIsNeverReadOrAskedAbout() async {
        pasteboard.declareTypes([.string, HarnessClipboardTool.concealedType], owner: nil)
        pasteboard.setString("hunter2", forType: .string)
        let result = await call(#"{"action":"get"}"#)
        XCTAssertNil(result.card)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertFalse(result.text.contains("hunter2"))
        XCTAssertTrue(result.text.hasPrefix("The clipboard holds something its app marked as private"))
    }

    func testWhatAReadFinds() async {
        _ = await call(arguments(["action": .string("save"), "files": .array([.string("~/Report.pdf"), .string("~/Folder")])]))
        let files = await call(#"{"action":"get"}"#, answer: .once)
        let lines = files.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "Files on the clipboard:")
        XCTAssertEqual(lines.dropFirst().map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       [real("Report.pdf").path, real("Folder").path])

        pasteboard.clearContents()
        let empty = await call(#"{"action":"get"}"#, answer: .once)
        XCTAssertEqual(empty.text, "The clipboard is empty.")

        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50]), forType: .png)
        let image = await call(#"{"action":"get"}"#, answer: .once)
        XCTAssertEqual(image.text, "The clipboard holds something other than text or files, such as an image, which this tool can't read.")

        let long = String(repeating: "a", count: HarnessClipboardTool.textLimit + 5)
        XCTAssertEqual(HarnessClipboardTool.describe(.text(long)),
                       "Clipboard text (the first 20000 characters; 5 more were cut):\n" + String(repeating: "a", count: HarnessClipboardTool.textLimit))
    }

    func testWithoutAStoreTheClipboardIsNotRead() async {
        store = nil
        pasteboard.setString("secret", forType: .string)
        let result = await call(#"{"action":"get"}"#)
        XCTAssertEqual(result.text, "The clipboard was not read: Oko can't ask the user here. This was not a refusal; the user can ask again.")
    }
}
