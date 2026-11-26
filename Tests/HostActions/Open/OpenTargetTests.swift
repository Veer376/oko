import XCTest
@testable import Oko

/// The rules for `open`, checked on real files in a temporary folder that stands in for the
/// home folder, with its own Applications folder.
final class OpenTargetTests: XCTestCase {
    private var root: URL!
    private var rules: OpenRules!
    private var editor: URL!

    override func setUpWithError() throws {
        let files = FileManager.default
        root = files.temporaryDirectory.appendingPathComponent("OpenTargetTests-" + UUID().uuidString)
        try files.createDirectory(at: root.appendingPathComponent("Photos"), withIntermediateDirectories: true)
        for name in ["Report.pdf", "notes.txt", "run.command", "install.sh", "tool.py", "script.js", "Script.scpt",
                     "Info.plist", "Setup.pkg", "Disk.dmg", "profile.mobileconfig", "Quick.shortcut", "archive.zip",
                     "link.webloc", "link.fileloc", "README", "Font.ttf", "app.jar", "settings.terminal", "Key.cer",
                     "chain.p7b", ".env", "Dockerfile", "component.jsx", "server.go"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        try Data([0, 1, 2, 3]).write(to: root.appendingPathComponent("binary.unknown-oko-type"))
        try XCTUnwrap("let price = 5 €\n".data(using: .utf16))
            .write(to: root.appendingPathComponent("unicode.unknown-oko-type"))
        // A program with no extension: opening it would run it in Terminal.
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: root.appendingPathComponent("cleanup"))
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("cleanup").path)
        try files.createDirectory(at: root.appendingPathComponent("Letter.rtfd"), withIntermediateDirectories: true)
        try Data("{\\rtf1 x}".utf8).write(to: root.appendingPathComponent("Letter.rtfd/TXT.rtf"))
        for name in ["Legacy.pkg", "PlugIn.plugin", "Screen.saver", "Pane.prefPane", "Share.workflow"] {
            try files.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let editor = try openTestApp(root, "Applications/Tool.app", id: "oko.test.editor")
        self.editor = editor
        _ = try openTestApp(root, "Downloads/Evil.app", id: "oko.test.external")
        try files.createSymbolicLink(at: root.appendingPathComponent("paper.pdf"),
                                     withDestinationURL: root.appendingPathComponent("run.command"))
        try files.createSymbolicLink(at: root.appendingPathComponent("shortcut.pdf"),
                                     withDestinationURL: root.appendingPathComponent("Report.pdf"))
        try files.createSymbolicLink(at: root.appendingPathComponent("Applications/Sneaky.app"),
                                     withDestinationURL: root.appendingPathComponent("Downloads/Evil.app"))
        rules = OpenRules(
            home: root, applicationFolders: [root.appendingPathComponent("Applications")],
            applications: .init(defaultForFile: { _ in editor }, defaultForPlainText: { editor })
        )
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    /// A decision as plain values: links by their text, files by their real path.
    private enum Seen: Equatable {
        case web(String), settings(String), application(String), folder(String), document(String), refused(OpenRefusal)
    }
    private func seen(_ body: String) -> Seen {
        switch OpenTarget.resolve(body, rules: rules) {
        case .success(.web(let url, _)): .web(url.absoluteString)
        case .success(.settings(let url)): .settings(url.absoluteString)
        case .success(.application(let url)): .application(url.path)
        case .success(.folder(let url, _)): .folder(url.path)
        case .success(.document(let url, _)): .document(url.path)
        case .failure(let refusal): .refused(refusal)
        }
    }
    private func path(_ name: String) -> String { root.appendingPathComponent(name).path }
    /// The path macOS reports once links are resolved.
    private func realURL(_ name: String) -> URL { root.appendingPathComponent(name).resolvingSymlinksInPath() }
    private func real(_ name: String) -> String { realURL(name).path }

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
        for systemApp in ["/System/Library/CoreServices/Finder.app",
                          "/System/Library/CoreServices/Applications/Archive Utility.app"] {
            guard case .success(.application) = OpenTarget.resolve(systemApp) else {
                XCTFail("A supported system app must open: \(systemApp)")
                continue
            }
        }
        XCTAssertEqual(OpenTarget.resolve("/System/Library/CoreServices/JavaLauncher.app"),
                       .failure(.applicationOutsideApplications))
    }

    func testRestrictedTypesAreRefusedEvenWhenTheyAreTextOrArchives() {
        for name in ["cleanup", "app.jar", "Setup.pkg", "Legacy.pkg", "profile.mobileconfig", "Quick.shortcut",
                     "Share.workflow", "settings.terminal", "Pane.prefPane", "Screen.saver", "PlugIn.plugin", "Key.cer", "chain.p7b"] {
            XCTAssertEqual(seen(path(name)), .refused(.runsOrInstalls), name)
        }
        for name in ["link.webloc", "link.fileloc", "Font.ttf", "binary.unknown-oko-type"] {
            XCTAssertEqual(seen(path(name)), .refused(.notADocument), name)
        }
    }

    func testCodeTextPropertyListsAndArchivesOpenWithTheirSafeDefault() {
        for name in ["tool.py", "install.sh", "script.js", "Script.scpt", "Info.plist", ".env", "Dockerfile",
                     "component.jsx", "server.go", "unicode.unknown-oko-type", "archive.zip", "Disk.dmg"] {
            XCTAssertEqual(OpenTarget.resolve(path(name), rules: rules), .success(.document(realURL(name), application: editor)), name)
        }
    }

    func testTextFallsBackIfTheDefaultWouldRunItOrIsMissing() throws {
        let terminal = try openTestApp(root, "Applications/Terminal.app", id: "com.apple.Terminal")
        let python = try openTestApp(root, "Applications/Python Launcher.app", id: "org.python.PythonLauncher", role: "Viewer")
        let java = try openTestApp(root, "Applications/Java Launcher.app", id: "com.apple.JavaLauncher", role: "Viewer")
        let shell = try openTestApp(root, "Applications/Shell Handler.app", id: "oko.test.shell", role: "Shell")
        let editor = try XCTUnwrap(editor)
        for runner in [terminal, python, java, shell, nil] {
            rules.applications = .init(defaultForFile: { _ in runner }, defaultForPlainText: { editor })
            for name in ["tool.py", "run.command", "paper.pdf", ".env"] {
                XCTAssertEqual(OpenTarget.resolve(path(name), rules: rules),
                               .success(.document(realURL(name == "paper.pdf" ? "run.command" : name), application: editor)), name)
            }
            XCTAssertEqual(seen(path("Report.pdf")), .refused(.noSafeApplication))
        }
        rules.applications = .init(defaultForFile: { _ in terminal }, defaultForPlainText: { shell })
        XCTAssertEqual(seen(path("run.command")), .refused(.noSafeApplication))
    }

    func testOneItemWithARealAbsolutePathIsRequired() {
        XCTAssertEqual(seen(""), .refused(.empty)); XCTAssertEqual(seen(" \n\t "), .refused(.empty))
        XCTAssertEqual(seen(path("Report.pdf") + "\n" + path("notes.txt")), .refused(.invalidFormat))
        XCTAssertEqual(seen("\n" + path("Report.pdf") + "\n"), .document(real("Report.pdf")))
        XCTAssertEqual(seen("Report.pdf"), .refused(.relativePath))
        XCTAssertEqual(seen("Downloads/Report.pdf"), .refused(.relativePath))
        XCTAssertEqual(seen(path("missing.pdf")), .refused(.notFound))
        XCTAssertEqual(seen("~/missing.pdf"), .refused(.notFound))
    }

    func testAnExplicitAppOverridesTheDefaultForFilesFoldersAndWebLinks() throws {
        let ide = try openTestApp(root, "Applications/Antigravity IDE.app", id: "oko.test.ide")
        let terminal = try openTestApp(root, "Applications/Terminal.app", id: "com.apple.Terminal", role: "Shell")
        let browser = try openTestApp(root, "Applications/Chosen Browser.app", id: "oko.test.browser")
        XCTAssertEqual(OpenTarget.resolve("~/tool.py\nwith: \(ide.path)", rules: rules),
                       .success(.document(realURL("tool.py"), application: ide)))
        XCTAssertEqual(OpenTarget.resolve("file://\(path("tool.py"))\nwith: \(ide.path)", rules: rules),
                       .success(.document(realURL("tool.py"), application: ide)))
        for app in [ide, terminal] {
            XCTAssertEqual(OpenTarget.resolve("~/Photos\nwith: \(app.path)", rules: rules),
                           .success(.folder(realURL("Photos"), application: app)))
        }
        let web = try XCTUnwrap(URL(string: "http://localhost:3000"))
        XCTAssertEqual(OpenTarget.resolve("\(web.absoluteString)\nwith: \(browser.path)", rules: rules),
                       .success(.web(web, application: browser)))
        XCTAssertEqual(OpenTarget.resolve("\(web.absoluteString)\nwith: \(terminal.path)", rules: rules),
                       .success(.web(web, application: terminal)), "Web links can be sent to any allowed app")
    }

    func testAChosenAppStillHasToPassTheFileRules() throws {
        let terminal = try openTestApp(root, "Applications/Terminal.app", id: "com.apple.Terminal", role: "Shell")
        let python = try openTestApp(root, "Applications/Python Launcher.app", id: "org.python.PythonLauncher", role: "Viewer")
        let shell = try openTestApp(root, "Applications/Shell Handler.app", id: "oko.test.shell", role: "Shell")
        for app in [terminal, python, shell] {
            for name in ["run.command", "tool.py", "paper.pdf", "notes.txt"] {
                XCTAssertEqual(seen(path(name) + "\nwith: " + app.path), .refused(.unsafeApplication), name)
            }
        }
        XCTAssertEqual(seen("~/run.command\nwith: " + editor.path), .document(real("run.command")))
        for name in ["cleanup", "app.jar", "Setup.pkg"] {
            XCTAssertEqual(seen(path(name) + "\nwith: " + editor.path), .refused(.runsOrInstalls), name)
        }
        for name in ["link.webloc", "link.fileloc", "binary.unknown-oko-type"] {
            XCTAssertEqual(seen(path(name) + "\nwith: " + editor.path), .refused(.notADocument), name)
        }
    }

    func testTheWithLineRequiresAnInstalledAppAndNoOtherLines() throws {
        let item = "~/Report.pdf"
        let withEditor = "\nwith: " + editor.path
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Applications/Fake.app"),
                                                withIntermediateDirectories: true)
        for name in ["Photos", "Report.pdf", "Applications/Missing.app", "Applications/Fake.app"] {
            XCTAssertEqual(seen(item + "\nwith: " + path(name)), .refused(.invalidApplication), name)
        }
        for app in ["Downloads/Evil.app", "Applications/Sneaky.app"] {
            XCTAssertEqual(seen(item + "\nwith: " + path(app)), .refused(.applicationOutsideApplications), app)
        }
        for invalid in ["", "Finder", "~/Applications/Tool.app", "https://example.com", "file://" + editor.path] {
            XCTAssertEqual(seen(item + "\nwith: " + invalid), .refused(.invalidApplication), invalid)
        }
        XCTAssertEqual(seen(item + "\n" + editor.path), .refused(.invalidFormat))
        XCTAssertEqual(seen(withEditor), .refused(.invalidFormat))
        for invalid in [item + "\n" + withEditor, item + withEditor + "\nmore", item + withEditor + withEditor,
                        item + withEditor + "\n "] {
            XCTAssertEqual(seen(invalid), .refused(.severalItems), invalid)
        }
        XCTAssertEqual(seen("x-apple.systempreferences:com.apple.Desktop-Settings.extension" + withEditor),
                       .refused(.applicationNotSupported))
        XCTAssertEqual(seen(editor.path + withEditor), .refused(.applicationNotSupported))
        XCTAssertEqual(seen("mailto:person@example.com" + withEditor), .refused(.unsupportedLink))
        XCTAssertEqual(seen("~/missing.pdf" + withEditor), .refused(.notFound))
    }

    func testTheSystemSafariAliasCanBeChosen() throws {
        let safari = URL(fileURLWithPath: "/Applications/Safari.app")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: safari.path), "Safari is not installed at this path")
        let link = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertEqual(OpenTarget.resolve("\(link.absoluteString)\nwith: \(safari.path)"),
                       .success(.web(link, application: safari.resolvingSymlinksInPath())))
    }

    func testBareAppNamesResolveInsideAllowedFoldersAndStillEnforceRules() throws {
        let nested = try openTestApp(root, "Applications/Utilities/Activity Monitor.app", id: "oko.test.activity")
        let terminal = try openTestApp(root, "Applications/Terminal.app", id: "com.apple.Terminal", role: "Shell")
        _ = terminal

        XCTAssertEqual(seen("Tool"), .application(real("Applications/Tool.app")))
        XCTAssertEqual(seen("tool"), .application(real("Applications/Tool.app")))
        XCTAssertEqual(seen("Tool.app"), .application(real("Applications/Tool.app")))
        XCTAssertEqual(seen("Activity Monitor"), .application(nested.path))

        // Symlinked app pointing outside Applications must still be refused.
        XCTAssertEqual(seen("Sneaky"), .refused(.applicationOutsideApplications))
        // Relative paths and non-app filenames remain refused as relativePath.
        XCTAssertEqual(seen("Applications/Tool.app"), .refused(.relativePath))
        XCTAssertEqual(seen("Report.pdf"), .refused(.relativePath))
        XCTAssertEqual(seen("NoSuchApp"), .refused(.relativePath))

        // Bare app names also work in `with:` while keeping document safety checks.
        XCTAssertEqual(OpenTarget.resolve("~/Report.pdf\nwith: Tool", rules: rules),
                       .success(.document(realURL("Report.pdf"), application: editor)))
        XCTAssertEqual(seen("~/Report.pdf\nwith: Terminal"), .refused(.unsafeApplication))
        XCTAssertEqual(seen("Tool\nwith: Tool"), .refused(.applicationNotSupported))

        // Standard macOS apps resolve by bare name (e.g. Notes, Finder).
        if FileManager.default.fileExists(atPath: "/System/Applications/Notes.app") {
            guard case .success(.application(let notesURL)) = OpenTarget.resolve("Notes") else {
                return XCTFail("Notes should resolve by bare app name")
            }
            XCTAssertEqual(notesURL.lastPathComponent, "Notes.app")
        }
        guard case .success(.application(let finderURL)) = OpenTarget.resolve("Finder") else {
            return XCTFail("Finder should resolve by bare app name")
        }
        XCTAssertEqual(finderURL.lastPathComponent, "Finder.app")
    }
}

/// A real bundle on disk so the rules read the same metadata as for installed apps.
func openTestApp(_ root: URL, _ path: String, id: String, role: String = "Editor") throws -> URL {
    let app = root.appendingPathComponent(path, isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    let binaries = contents.appendingPathComponent("MacOS", isDirectory: true)
    let executable = binaries.appendingPathComponent("Fixture")
    try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
    try Data().write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Fixture",
                               "CFBundleDocumentTypes": [["CFBundleTypeRole": role]]]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: contents.appendingPathComponent("Info.plist"))
    return app.resolvingSymlinksInPath()
}
