import XCTest
@testable import Oko

/// `open` below the agent: the turn a block belongs to, the limit, and what the chat and the
/// notch are told. A fake opener records what it was asked to open and never opens anything.
@MainActor
final class OpenHandlerTests: XCTestCase {
    @MainActor private final class FakeOpener: Opening {
        var opened: [OpenTarget] = []
        var result: OpenResult = .opened(.init(name: "Preview", bundleID: "com.apple.Preview", processID: 7, launchedAt: "t"))
        /// While true, an open waits until `release()`.
        var holds = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func open(_ target: OpenTarget) async -> OpenResult {
            opened.append(target)
            if holds { await withCheckedContinuation { waiting.append($0) } }
            return result
        }
        func release() { waiting.forEach { $0.resume() }; waiting = [] }
    }
    @MainActor private final class Log { var entries: [(row: String, outcome: HostActionOutcome, announce: AgentSubmissionIdentity?)] = [] }

    private let opener = FakeOpener(), ledger = HostActionLedger(), log = Log()
    private var root: URL!
    private var editor: URL!
    private var terminal: URL!
    private var chosenApp: URL!
    private lazy var handler: OpenHandler = {
        let log = log
        ledger.onRecord = { row, outcome, announce in log.entries.append((row, outcome, announce)) }
        let editor = self.editor!, terminal = self.terminal!
        let applications = OpenApplications(defaultForFile: { $0.pathExtension == "command" ? terminal : editor },
                                            defaultForPlainText: { editor })
        let rules = OpenRules(home: root, applicationFolders: [root.appendingPathComponent("Applications")],
                              applications: applications)
        return OpenHandler(opener: opener, ledger: ledger, rules: rules, diagnostics: nil)
    }()
    private var reported: [(row: String, outcome: HostActionOutcome, announce: AgentSubmissionIdentity?)] { log.entries }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("OpenHandlerTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Report.pdf", "run.command", "Setup.pkg", "backup.zip", ".env"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        editor = try openTestApp(root, "Applications/Editor.app", id: "oko.test.editor")
        terminal = try openTestApp(root, "Applications/Terminal.app", id: "com.apple.Terminal", role: "Shell")
        chosenApp = try openTestApp(root, "Applications/Chosen App.app", id: "oko.test.chosen")
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func turn() -> AgentSubmissionIdentity {
        let identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        handler.turnStarted(identity)
        return identity
    }
    private func run(_ body: String, in identity: AgentSubmissionIdentity, item: String = "answer", position: Int = 0,
                     options: [String: String] = [:]) {
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var args: [OkoActionArgument] = [.init(name: "path", value: .string(lines.first ?? ""))]
        if lines.count == 2, lines[1].hasPrefix("with: ") {
            args.append(.init(name: "with", value: .string(String(lines[1].dropFirst(6)))))
        } else if lines.count > 1 {
            args = [.init(name: "path", value: .string(body))]
        }
        for (key, value) in options.sorted(by: { $0.key < $1.key }) {
            args.append(.init(name: key, value: .string(value)))
        }
        handler.run(.init(name: "open", arguments: args),
                    context: .init(submission: identity, turnID: "turn", itemID: item, position: position))
    }
    private func settle(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where reported.count < count { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(reported.count, count, file: file, line: line)
    }
    private var report: String { root.appendingPathComponent("Report.pdf").path }

    func testAllowedItemsOpenAndEachRowSaysWhereItWent() async {
        let identity = turn()
        run(report, in: identity)
        run("https://withoko.com/privacy", in: identity, position: 1)
        await settle(2)
        XCTAssertEqual(Set(opener.opened.map(\.url.lastPathComponent)), ["Report.pdf", "privacy"])
        XCTAssertEqual(Set(reported.map(\.outcome.message)), ["Opened Report.pdf in Preview", "Opened withoko.com in Preview"])
        XCTAssertEqual(reported.map(\.outcome.state), [.done, .done])
        XCTAssertEqual(reported.first?.outcome.application?.bundleID, "com.apple.Preview")
        XCTAssertEqual(reported.map(\.announce), [identity, identity])

        let row = AgentTimelineItem(id: "turn:answer", turnID: "turn", itemID: "answer", kind: .assistant, text: "Opening both.")
        let shown = ledger.annotated(.init(items: [row])).items
        XCTAssertEqual(shown.first?.actions.map(\.message), ["Opened Report.pdf in Preview", "Opened withoko.com in Preview"])
        let message = IslandConversationProjection.conversation(shown).first
        XCTAssertEqual(message?.detail, "Opened Report.pdf in Preview\nOpened withoko.com in Preview")
    }

    func testCodeTextAndArchiveAreHandedToTheCheckedApp() async {
        let identity = turn()
        for (position, name) in ["run.command", ".env", "backup.zip"].enumerated() {
            run(root.appendingPathComponent(name).path, in: identity, position: position)
        }
        await settle(3)
        XCTAssertEqual(Set(opener.opened.map(\.url.lastPathComponent)), ["run.command", ".env", "backup.zip"])
        for case .document(_, let app) in opener.opened { XCTAssertEqual(app, editor) }
        XCTAssertEqual(reported.map(\.outcome.state), [.done, .done, .done])
    }

    func testAChosenAppReachesTheOpenerForTheOriginalItem() async throws {
        let identity = turn()
        let link = try XCTUnwrap(URL(string: "https://example.com"))
        run(report + "\nwith: " + chosenApp.path, in: identity)
        run("~\nwith: " + terminal.path, in: identity, position: 1)
        run(link.absoluteString + "\nwith: " + chosenApp.path, in: identity, position: 2)
        await settle(3)
        XCTAssertTrue(opener.opened.contains(.document(URL(fileURLWithPath: report).resolvingSymlinksInPath(),
                                                      application: chosenApp)))
        XCTAssertTrue(opener.opened.contains(.folder(root.resolvingSymlinksInPath(), application: terminal)))
        XCTAssertTrue(opener.opened.contains(.web(link, application: chosenApp)))
        XCTAssertEqual(reported.map(\.outcome.state), [.done, .done, .done])
    }

    func testAChosenAppCanBeRefusedWithoutCallingTheOpener() {
        let identity = turn()
        run("~/run.command\nwith: " + terminal.path, in: identity)
        run(report + "\nwith: " + report, in: identity, position: 1)
        run(report + "\nwith: " + chosenApp.path + "\nextra", in: identity, position: 2)
        XCTAssertEqual(reported.map(\.outcome.message), ["The chosen app can run files. Choose an editor or viewer",
                                                         "The with: line needs the full path to an installed app",
                                                         "Use one item followed by an optional with: line"])
        let next = turn()
        run(report, in: next, options: ["extra": chosenApp.path])
        XCTAssertEqual(reported.last?.outcome.message, "Use one item followed by an optional with: line")
        XCTAssertTrue(opener.opened.isEmpty)
    }

    func testRefusedItemsOpenNothingAndSayWhy() {
        let identity = turn()
        run(root.appendingPathComponent("Setup.pkg").path, in: identity)
        run("mailto:someone@example.com", in: identity, position: 1)
        run("Report.pdf", in: identity, position: 2)
        XCTAssertTrue(opener.opened.isEmpty)
        XCTAssertEqual(reported.map(\.outcome.message), ["Oko can't open programs, installers or settings files",
                                                         "Oko doesn't open that kind of link", "Couldn't find it"])
        XCTAssertEqual(Set(reported.map(\.outcome.state)), [.failed])
        XCTAssertEqual(reported.map(\.announce), [identity, identity, identity], "The user asked, so the notch says why")
    }

    func testAtMostThreeTriesPerInputAndALaterInputStartsOver() async {
        let identity = turn()
        run(report, in: identity)
        run("ftp://example.com", in: identity, position: 1)
        run(report, in: identity, position: 2)
        run(report, in: identity, position: 3)
        await settle(4)
        XCTAssertEqual(opener.opened.count, 2, "A refused try counts toward the limit")
        XCTAssertTrue(reported.contains { $0.outcome == .notOpened && $0.announce == nil }, "The fourth is not opened or announced")

        handler.turnSteered(identity, by: .init(id: UUID(), origin: .voice(UUID())))
        run(report, in: identity, item: "later")
        await settle(5)
        XCTAssertEqual(opener.opened.count, 3)
        XCTAssertEqual(reported.last?.outcome.state, .done)
    }

    func testABlockFromAnotherTurnOpensNothing() {
        _ = turn()
        run(report, in: .init(id: UUID(), origin: .composer))
        XCTAssertTrue(opener.opened.isEmpty)
        XCTAssertEqual(reported.map(\.outcome), [.notOpened]); XCTAssertNil(reported.first?.announce)
    }

    func testAFailedOpenSaysSo() async {
        opener.result = .failed
        let identity = turn()
        run(report, in: identity)
        await settle(1)
        XCTAssertEqual(reported.first?.outcome, .init(kind: .open, state: .failed, message: "Couldn't open Report.pdf"))
        XCTAssertEqual(reported.first?.announce, identity)
    }

    func testAnOpenFinishingAfterANewRequestKeepsItsRowButIsNotAnnounced() async {
        opener.holds = true
        let first = turn()
        run(report, in: first)
        for _ in 0..<200 where opener.opened.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        _ = turn()
        opener.release()
        await settle(1)
        XCTAssertEqual(reported.first?.outcome.state, .done)
        XCTAssertNil(reported.first?.announce)
    }

    func testFunctionCallSyntaxOpensTargetAndOptionalWithApp() async throws {
        let identity = turn()
        let router = OkoActionRouter(diagnostics: nil)
        router.register(handler)
        let block = OkoBlock(body: """
            open(path: "\(report)")
            open(path: "\(report)", with: "\(chosenApp.path)")
            open(path: "Chosen App")
            """)
        router.dispatch(.init(turnID: "turn", itemID: "answer", position: 0, stage: .finished, source: .answer, block: block), identity: identity)
        await settle(3)
        XCTAssertEqual(opener.opened.count, 3)
        XCTAssertTrue(opener.opened.contains(.document(URL(fileURLWithPath: report).resolvingSymlinksInPath(), application: chosenApp)))
        XCTAssertTrue(opener.opened.contains(.application(chosenApp)))
        XCTAssertEqual(reported.map(\.outcome.state), [.done, .done, .done])
    }
}
