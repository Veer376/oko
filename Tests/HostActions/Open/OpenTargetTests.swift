import XCTest
@testable import Oko

/// The rules for `open`, checked on real files in a temporary folder that stands in for the
/// home folder, with its own Applications folder.
final class OpenTargetTests: XCTestCase {
    private var root: URL!
    private var rules: OpenRules!

    override func setUpWithError() throws {
        let files = FileManager.default
        root = files.temporaryDirectory.appendingPathComponent("OpenTargetTests-" + UUID().uuidString)
        try files.createDirectory(at: root.appendingPathComponent("Photos"), withIntermediateDirectories: true)
        for name in ["Report.pdf", "notes.txt", "run.command", "install.sh", "tool.py", "Script.scpt", "Setup.pkg", "Disk.dmg",
                     "profile.mobileconfig", "Quick.shortcut", "archive.zip", "link.webloc", "README", "Font.ttf"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        // A program with no extension: opening it would run it in Terminal.
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: root.appendingPathComponent("cleanup"))
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("cleanup").path)
        try files.createDirectory(at: root.appendingPathComponent("Letter.rtfd"), withIntermediateDirectories: true)
        try Data("{\\rtf1 x}".utf8).write(to: root.appendingPathComponent("Letter.rtfd/TXT.rtf"))
        for app in ["Applications/Tool.app", "Downloads/Evil.app"] {
            let contents = root.appendingPathComponent(app + "/Contents")
            try files.createDirectory(at: contents, withIntermediateDirectories: true)
            try Data("<plist><dict/></plist>".utf8).write(to: contents.appendingPathComponent("Info.plist"))
        }
        try files.createSymbolicLink(at: root.appendingPathComponent("paper.pdf"),
                                     withDestinationURL: root.appendingPathComponent("run.command"))
        try files.createSymbolicLink(at: root.appendingPathComponent("shortcut.pdf"),
                                     withDestinationURL: root.appendingPathComponent("Report.pdf"))
        try files.createSymbolicLink(at: root.appendingPathComponent("Applications/Sneaky.app"),
                                     withDestinationURL: root.appendingPathComponent("Downloads/Evil.app"))
        rules = OpenRules(home: root, applicationFolders: [root.appendingPathComponent("Applications")])
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    /// A decision as plain values: links by their text, files by their real path.
    private enum Seen: Equatable {
        case web(String), settings(String), application(String), folder(String), document(String), refused(OpenRefusal)
    }
    private func seen(_ body: String) -> Seen {
        switch OpenTarget.resolve(body, rules: rules) {
        case .success(.web(let url)): .web(url.absoluteString)
        case .success(.settings(let url)): .settings(url.absoluteString)
        case .success(.application(let url)): .application(url.path)
        case .success(.folder(let url)): .folder(url.path)
        case .success(.document(let url)): .document(url.path)
        case .failure(let refusal): .refused(refusal)
        }
    }
    private func path(_ name: String) -> String { root.appendingPathComponent(name).path }
    /// The path macOS reports once links are resolved.
    private func real(_ name: String) -> String { root.appendingPathComponent(name).resolvingSymlinksInPath().path }

    func testLinksOpenOnlyForTheWebAndSystemSettings() {
        XCTAssertEqual(seen("https://withoko.com/privacy"), .web("https://withoko.com/privacy"))
        XCTAssertEqual(seen("HTTP://example.com"), .web("HTTP://example.com"))
        XCTAssertEqual(seen("http://localhost:3000"), .web("http://localhost:3000"))
        XCTAssertEqual(seen("http://127.0.0.1:5173/app"), .web("http://127.0.0.1:5173/app"))
        XCTAssertEqual(seen("<https://withoko.com>"), .web("https://withoko.com"))
        let pane = "x-apple.systempreferences:com.apple.Desktop-Settings.extension"
        XCTAssertEqual(seen(pane), .settings(pane))
        for link in ["mailto:someone@example.com", "shortcuts://run-shortcut?name=Wipe", "vscode://file/tmp/x",
                     "javascript:alert(1)", "https://", "ftp://example.com/file"] {
            XCTAssertEqual(seen(link), .refused(.unsupportedLink), link)
        }
    }

    func testDocumentsAndFoldersOpenFromAbsoluteHomeOrFilePaths() {
        XCTAssertEqual(seen(path("Report.pdf")), .document(real("Report.pdf")))
        XCTAssertEqual(seen("~/notes.txt"), .document(real("notes.txt")))
        XCTAssertEqual(seen("\"" + path("Report.pdf") + "\""), .document(real("Report.pdf")))
        XCTAssertEqual(seen("file://" + path("Report.pdf")), .document(real("Report.pdf")))
        XCTAssertEqual(seen(path("Photos/../Report.pdf")), .document(real("Report.pdf")))
        XCTAssertEqual(seen(path("Letter.rtfd")), .document(real("Letter.rtfd")), "A document package is a document")
        XCTAssertEqual(seen(path("README")), .document(real("README")), "macOS treats a plain file with no extension as text")
        XCTAssertEqual(seen(path("Photos")), .folder(real("Photos")))
        XCTAssertEqual(seen("~"), .folder(real("")))
        XCTAssertEqual(seen(path("shortcut.pdf")), .document(real("Report.pdf")), "A link opens what it leads to")
    }

    func testAppsOpenOnlyFromTheApplicationsFolders() {
        XCTAssertEqual(seen(path("Applications/Tool.app")), .application(real("Applications/Tool.app")))
        XCTAssertEqual(seen(path("Downloads/Evil.app")), .refused(.applicationOutsideApplications))
        XCTAssertEqual(seen(path("Applications/Sneaky.app")), .refused(.applicationOutsideApplications),
                       "A link in Applications is judged by where its app really is")
        guard case .success(.application) = OpenTarget.resolve("/System/Applications/TextEdit.app") else {
            return XCTFail("An app macOS installs opens with the standard rules")
        }
    }

    func testAnythingThatRunsInstallsOrUnpacksIsRefusedEvenWhenMacOSCallsItText() {
        for name in ["run.command", "install.sh", "tool.py", "Script.scpt", "Setup.pkg", "Disk.dmg", "profile.mobileconfig",
                     "Quick.shortcut", "archive.zip"] {
            XCTAssertEqual(seen(path(name)), .refused(.runsOrInstalls), name)
        }
        XCTAssertEqual(seen(path("paper.pdf")), .refused(.runsOrInstalls), "A link named like a document that leads to a script")
        XCTAssertEqual(seen(path("cleanup")), .refused(.runsOrInstalls), "A program with no extension")
        for name in ["link.webloc", "Font.ttf"] { XCTAssertEqual(seen(path(name)), .refused(.notADocument), name) }
    }

    func testOneItemWithARealAbsolutePathIsRequired() {
        XCTAssertEqual(seen(""), .refused(.empty)); XCTAssertEqual(seen(" \n\t "), .refused(.empty))
        XCTAssertEqual(seen(path("Report.pdf") + "\n" + path("notes.txt")), .refused(.severalItems))
        XCTAssertEqual(seen("Report.pdf"), .refused(.relativePath))
        XCTAssertEqual(seen("Downloads/Report.pdf"), .refused(.relativePath))
        XCTAssertEqual(seen(path("missing.pdf")), .refused(.notFound))
        XCTAssertEqual(seen("~/missing.pdf"), .refused(.notFound))
    }
}
