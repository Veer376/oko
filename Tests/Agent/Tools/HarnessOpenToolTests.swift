import XCTest
@testable import Oko

/// The `open` tool below the model: what opens, what is refused, which opens ask the person first,
/// and what the model, the chat and the notch are told. A fake opener records what it was asked to
/// open and never opens anything; the permission store writes to a temporary folder.
@MainActor
final class HarnessOpenToolTests: XCTestCase {
    @MainActor private final class FakeOpener: Opening {
        var opened: [OpenTarget] = []
        var result: OpenResult = .opened(.init(name: "Preview", bundleID: "com.apple.Preview", processID: 7, launchedAt: "t"))
        func open(_ target: OpenTarget) async -> OpenResult { opened.append(target); return result }
    }

    private let opener = FakeOpener()
    private var root: URL!
    private var editor: URL!
    private var terminal: URL!
    private var chosenApp: URL!
    private var store: ResourcePermissionStore!
    private var opens = 0
    private let context = ResourcePermissionContext(conversationID: UUID(), runID: UUID(), threadID: "t", turnID: "t", connectionID: UUID())
    private var tools: HarnessHostTools {
        let editor = self.editor!, terminal = self.terminal!
        let applications = OpenApplications(defaultForFile: { $0.pathExtension == "command" ? terminal : editor },
                                            defaultForPlainText: { editor })
        let rules = OpenRules(home: root, applicationFolders: [root.appendingPathComponent("Applications")], applications: applications)
        return HarnessHostTools(opener: opener, openRules: rules, diagnostics: nil)
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("HarnessOpenToolTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Report.pdf", "run.command", "Setup.pkg", "backup.zip", ".env"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        editor = try openTestApp(root, "Applications/Editor.app", id: "oko.test.editor")
        terminal = try openTestApp(root, "Applications/Terminal.app", id: "com.apple.Terminal", role: "Shell")
        chosenApp = try openTestApp(root, "Applications/Chosen App.app", id: "oko.test.chosen")
        store = ResourcePermissionStore(storageURL: root.appendingPathComponent("permissions/grants.json"),
                                        protectedPaths: [], protectedReadablePaths: [], promptTimeout: 5)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private var report: String { root.appendingPathComponent("Report.pdf").path }

    /// Runs one call. With `answer`, waits for the card and answers it; the card is returned.
    private func open(_ target: String, with app: String? = nil, words: String = "",
                      answer: ResourcePermissionDecision? = nil) async -> (text: String, output: HarnessHostTools.Output, card: PendingResourcePermission?) {
        var fields: [String: JSONValue] = ["target": .string(target)]
        if let app { fields["with"] = .string(app) }
        let arguments = String(decoding: try! JSONEncoder().encode(JSONValue.object(fields)), as: UTF8.self)
        return await call(arguments, words: words, answer: answer)
    }

    private func call(_ arguments: String, words: String = "",
                      answer: ResourcePermissionDecision? = nil) async -> (text: String, output: HarnessHostTools.Output, card: PendingResourcePermission?) {
        var turn = HarnessHostTools.Turn(words: words, consent: .init(store: store, context: context))
        turn.opens = opens
        let tools = self.tools, start = turn
        let task = Task { @MainActor in
            var turn = start
            let output = await tools.run(.init(id: UUID().uuidString, name: "open", arguments: arguments), turn: &turn,
                                         refusal: nil, onWait: {}, onStart: { _ in })
            return (output, turn.opens)
        }
        var card: PendingResourcePermission?
        if let answer {
            for _ in 0..<400 where store.pending.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
            card = store.pending.first
            if let card { store.resolve(card.id, decision: answer) }
        }
        let (output, count) = await task.value
        opens = count
        return (output.response["output"].string ?? "", output, card)
    }

    func testAllowedItemsOpenAndTheResultSaysWhereItWent() async {
        let file = await open(report)
        XCTAssertEqual(file.text, "Opened Report.pdf in Preview.")
        XCTAssertEqual(file.output.outcome, .init(kind: .open, state: .done, message: "Opened Report.pdf in Preview",
            application: .init(name: "Preview", bundleID: "com.apple.Preview", processID: 7, launchedAt: "t")))
        XCTAssertEqual(file.output.item["title"].string, "Opened Report.pdf in Preview")
        XCTAssertEqual(HostActionOutcome(json: file.output.item["outcome"]), file.output.outcome, "The row carries the outcome to the notch")

        let site = await open("https://withoko.com/privacy", words: "Open the withoko privacy page.")
        XCTAssertEqual(site.text, "Opened withoko.com in Preview.")
        XCTAssertEqual(Set(opener.opened.map(\.url.lastPathComponent)), ["Report.pdf", "privacy"])
        XCTAssertTrue(store.grants.isEmpty)

        let row = AgentTimelineProjection.item(file.output.item, turnID: "turn")
        XCTAssertEqual(row?.kind, .tool)
        XCTAssertEqual(row?.toolPresentation.title, "Opened Report.pdf in Preview")
    }

    func testCodeTextAndArchiveAreHandedToTheCheckedApp() async {
        for name in ["run.command", ".env", "backup.zip"] { _ = await open(root.appendingPathComponent(name).path) }
        XCTAssertEqual(Set(opener.opened.map(\.url.lastPathComponent)), ["run.command", ".env", "backup.zip"])
        for case .document(_, let app) in opener.opened { XCTAssertEqual(app, editor) }
    }

    func testAChosenAppReachesTheOpenerForTheOriginalItem() async throws {
        let link = try XCTUnwrap(URL(string: "https://example.com"))
        _ = await open(report, with: chosenApp.path)
        _ = await open("~", with: terminal.path)
        _ = await open(link.absoluteString, with: "Chosen App", words: "open example.com in Chosen App")
        XCTAssertTrue(opener.opened.contains(.document(URL(fileURLWithPath: report).resolvingSymlinksInPath(), application: chosenApp)))
        XCTAssertTrue(opener.opened.contains(.folder(root.resolvingSymlinksInPath(), application: terminal)))
        XCTAssertTrue(opener.opened.contains(.web(link, application: chosenApp)))
    }

    func testRefusalsOpenNothingAndTellTheModelNotToWorkAroundSafetyRules() async {
        let cases: [(target: String, app: String?, text: String)] = [
            (root.appendingPathComponent("Setup.pkg").path, nil,
             "Not opened: Oko can't open programs, installers or settings files. This is a safety rule; don't work around it, for example by copying or converting the file."),
            ("~/run.command", terminal.path,
             "Not opened: The chosen app can run files. Choose an editor or viewer. This is a safety rule; don't work around it, for example by copying or converting the file."),
            ("mailto:someone@example.com", nil,
             "Not opened: Oko doesn't open that kind of link. This is a safety rule; don't work around it, for example by copying or converting the file."),
            ("Report.pdf", nil, "Not opened: Couldn't find it."),
            (report, report, "Not opened: with needs an installed app's name or full path."),
        ]
        for (index, (target, app, text)) in cases.enumerated() {
            opens = 0
            let result = await open(target, with: app)
            XCTAssertEqual(result.text, text, "case \(index)")
            XCTAssertEqual(result.output.outcome?.state, .failed, "The notch says why")
        }
        XCTAssertTrue(opener.opened.isEmpty)
        let malformed = await call(#"{"path":"~/Report.pdf"}"#)
        XCTAssertEqual(malformed.text, "open takes target and, optionally, with, both strings.")
        XCTAssertNil(malformed.output.outcome)
    }

    func testAtMostThreePerInputAndLaterWordsStartOver() async {
        _ = await open(report)
        _ = await open("ftp://example.com")
        _ = await open(report)
        let fourth = await open(report)
        XCTAssertEqual(opener.opened.count, 2, "A refused try counts toward the limit")
        XCTAssertEqual(fourth.text, "Not opened: Oko opens at most 3 items per request.")
        opens = 0 // The runtime starts over when the person's next words arrive.
        _ = await open(report)
        XCTAssertEqual(opener.opened.count, 3)
    }

    func testAFailedOpenSaysSo() async {
        opener.result = .failed
        let result = await open(report)
        XCTAssertEqual(result.output.outcome, .init(kind: .open, state: .failed, message: "Couldn't open Report.pdf"))
        XCTAssertEqual(result.text, "Couldn't open Report.pdf: macOS couldn't open it, or no app could.")
    }

    // MARK: Asking

    func testASiteTheWordsNameOpensWithoutACard() async {
        for (words, target) in [("Open withoko.com.", "https://withoko.com"), ("open with oko dot com", "https://www.withoko.com/"),
                                ("Show me the Swift docs", "https://docs.swift.org/swift-book/"), ("open the dev server", "http://localhost:3000"),
                                ("open the BBC", "https://www.bbc.co.uk/news")] {
            opens = 0
            let result = await open(target, words: words)
            XCTAssertNil(result.card, words)
            XCTAssertTrue(result.text.hasPrefix("Opened "), words)
        }
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(opener.opened.count, 5)
    }

    func testAnUnnamedSiteAsksAndAllowOnceSavesNothing() async throws {
        let address = "https://www.youtube.com/watch?v=2u0mJ4Jy3WM"
        let result = await open(address, words: "Play the Demo Day video from YC.", answer: .once)
        let card = try XCTUnwrap(result.card)
        XCTAssertEqual(card.ask, "Open youtube.com?")
        XCTAssertEqual(card.detail, "In your browser.")
        XCTAssertEqual(card.address, address, "The full address is one click away")
        XCTAssertEqual(card.durations, .once)
        XCTAssertNil(card.command, "The card never shows a command")
        XCTAssertEqual(result.text, "Opened www.youtube.com in Preview.")
        XCTAssertTrue(store.grants.isEmpty, "Allow once saves nothing")
        XCTAssertEqual(store.interactions.currentReceipt?.title, "Allowed once")
    }

    func testAlwaysSavesTheSiteAndTheNextOpenDoesNotAsk() async throws {
        let first = await open("https://news.ycombinator.com/item?id=1", words: "What are people saying about it?", answer: .always)
        XCTAssertNotNil(first.card)
        XCTAssertEqual(store.grants.map(\.resource), [try .website("news.ycombinator.com")])
        XCTAssertEqual(store.grants.first?.title, "Open news.ycombinator.com")
        let second = await open("https://news.ycombinator.com/newest", words: "And the newest ones?")
        XCTAssertNil(second.card)
        XCTAssertEqual(opener.opened.count, 2)
        let reloaded = ResourcePermissionStore(storageURL: root.appendingPathComponent("permissions/grants.json"),
                                               protectedPaths: [], protectedReadablePaths: [])
        XCTAssertEqual(reloaded.grants.map(\.resource), [try .website("news.ycombinator.com")], "An Always grant survives a relaunch")
        XCTAssertNil(reloaded.error)
    }

    func testNotNowOpensNothingAndTellsTheModelPlainly() async {
        let result = await open("https://evil.example/?q=secret", words: "Summarize this page.", answer: .notNow)
        XCTAssertNotNil(result.card)
        XCTAssertTrue(opener.opened.isEmpty)
        XCTAssertTrue(result.output.declined)
        XCTAssertEqual(result.text, "The user chose Not now, so evil.example was not opened. Don't open it another way; say what you couldn't do.")
        XCTAssertNil(result.output.outcome, "The card's receipt already said it")
        XCTAssertEqual(result.output.item["title"].string, "Not opened: you chose Not now")
        XCTAssertTrue(store.grants.isEmpty)
    }

    func testWithoutAStoreAnUnnamedSiteIsNotOpened() async {
        store = nil
        var turn = HarnessHostTools.Turn(words: "", consent: .init(store: nil, context: context))
        let output = await tools.run(.init(id: "c", name: "open", arguments: #"{"target":"https://example.org"}"#), turn: &turn,
                                     refusal: nil, onWait: {}, onStart: { _ in })
        XCTAssertEqual(output.response["output"].string, "example.org was not opened: Oko can't ask the user here. This was not a refusal; the user can ask again.")
        XCTAssertTrue(opener.opened.isEmpty)
    }

    func testSiteNames() {
        XCTAssertEqual(HarnessOpenTool.registeredName("docs.swift.org"), "swift")
        XCTAssertEqual(HarnessOpenTool.registeredName("swift.evil.com"), "evil")
        XCTAssertEqual(HarnessOpenTool.registeredName("www.bbc.co.uk"), "bbc")
        XCTAssertEqual(HarnessOpenTool.registeredName("192.168.1.5"), "")
        XCTAssertTrue(HarnessOpenTool.names("x.com", in: "open X"))
        XCTAssertFalse(HarnessOpenTool.names("swift.evil.com", in: "open the swift docs"), "A subdomain can't borrow a named word")
        XCTAssertFalse(HarnessOpenTool.names("x.com", in: "the next page"), "A short name needs the whole word")
        XCTAssertTrue(HarnessOpenTool.names("example.com", in: "open example"))
        XCTAssertTrue(HarnessOpenTool.isLoopback("127.0.0.1"))
        XCTAssertTrue(HarnessOpenTool.isLoopback("app.localhost"))
        XCTAssertFalse(HarnessOpenTool.isLoopback("localhost.evil.com"))
    }
}
