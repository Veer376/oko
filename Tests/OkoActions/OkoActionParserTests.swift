import XCTest
@testable import Oko

final class OkoActionParserTests: XCTestCase {
    func testParsesNamedPointCursorAction() throws {
        let actions = try OkoActionParser.parse("""
            point_cursor(x: 420, y: 310, label: "Enable Screen Access")
            """).get()
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].name, "point_cursor")
        XCTAssertEqual(actions[0].kind, .pointCursor)
        XCTAssertEqual(actions[0].argument(named: "x", positionalIndex: 0)?.intValue, 420)
        XCTAssertEqual(actions[0].argument(named: "y", positionalIndex: 1)?.intValue, 310)
        XCTAssertEqual(actions[0].argument(named: "label", positionalIndex: 2)?.stringValue, "Enable Screen Access")
    }

    func testOpenAndCopyAreNoLongerOkoActions() throws {
        // Opening and the clipboard are harness tools now. The statements still parse as calls,
        // but no action kind matches them, so the router records them as unknown and nothing runs.
        let actions = try OkoActionParser.parse("""
            open(path: "~/Downloads/Report.pdf", with: "/Applications/Preview.app")
            copy_to_clipboard(files: ["~/Downloads/Report.pdf", "~/Notes.md"])
            """).get()
        XCTAssertEqual(actions.map(\.name), ["open", "copy_to_clipboard"])
        XCTAssertEqual(actions.compactMap(\.kind), [])
        XCTAssertNil(OkoActionKind(rawValue: "open"))
        XCTAssertNil(OkoActionKind(rawValue: "copy_to_clipboard"))
        XCTAssertFalse(AgentPrompts.hostActions.contains("open"))
        XCTAssertFalse(AgentPrompts.hostActions.contains("copy_to_clipboard"))
    }

    func testParsesTripleQuotedMultilineStringsAndActions() throws {
        let actions = try OkoActionParser.parse("""
            insert_here(text: \"\"\"
            Hi Priya:

            Thanks for the "notes".
            \"\"\", replace: "all")
            type_text(text: \"\"\"single line\"\"\")
            """).get()
        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(actions[0].kind, .insertHere)
        XCTAssertEqual(actions[0].argument(named: "text", positionalIndex: 0)?.stringValue, "Hi Priya:\n\nThanks for the \"notes\".")
        XCTAssertEqual(actions[0].argument(named: "replace")?.stringValue, "all")
        XCTAssertEqual(actions[1].kind, .quickTypeText)
        XCTAssertEqual(actions[1].argument(named: "text", positionalIndex: 0)?.stringValue, "single line")
    }

    func testParsesPositionalAndEscapedQuotesAndComments() throws {
        let actions = try OkoActionParser.parse("""
            // point to the button
            point_cursor(880, 120, "Click \\"Save\\"")
            """).get()
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].argument(named: "x", positionalIndex: 0)?.intValue, 880)
        XCTAssertEqual(actions[0].argument(named: "y", positionalIndex: 1)?.intValue, 120)
        XCTAssertEqual(actions[0].argument(named: "label", positionalIndex: 2)?.stringValue, "Click \"Save\"")
    }

    func testParsesOptionalSnapshotIDAndMultipleActions() throws {
        let actions = try OkoActionParser.parse("""
            point_cursor(x: 10, y: 20, id: "a1b2c3d4")
            point_cursor(x: 500, y: 500, label: "Center")
            """).get()
        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(actions[0].argument(named: "id")?.stringValue, "a1b2c3d4")
        XCTAssertNil(actions[0].argument(named: "label"))
        XCTAssertEqual(actions[1].argument(named: "label")?.stringValue, "Center")
    }

    func testRejectsEmptyOrMalformedActions() {
        XCTAssertEqual(OkoActionParser.parse("   \n// only comment\n"), .failure(.emptyBlock))
        if case .success = OkoActionParser.parse("point_cursor(x: 420, y: )") {
            XCTFail("Expected syntax error")
        }
        if case .success = OkoActionParser.parse("point_cursor(x: 420, y: 310") {
            XCTFail("Expected missing closing paren error")
        }
        if case .success = OkoActionParser.parse("not a call") {
            XCTFail("Expected syntax error")
        }
    }

    func testParsesStageActionsAndNumericArrays() throws {
        let actions = try OkoActionParser.parse("""
            say("Look at the audio pipeline.")
            ring(x: 180, y: 240, w: 220, h: 64, label: "SpeechCoordinator")
            arrow(from: [290, 304], to: [480.5, 410], label: "PCM stream")
            frame(x: 440, y: 390, w: 260, h: 90)
            clear()
            """).get()
        XCTAssertEqual(actions.count, 5)
        XCTAssertEqual(actions[0].kind, .say)
        XCTAssertEqual(actions[0].argument(named: "text", positionalIndex: 0)?.stringValue, "Look at the audio pipeline.")
        XCTAssertEqual(actions[1].kind, .ring)
        XCTAssertEqual(actions[1].argument(named: "w", positionalIndex: 2)?.intValue, 220)
        XCTAssertEqual(actions[2].kind, .arrow)
        XCTAssertEqual(actions[2].argument(named: "from")?.intArrayValue, [290, 304])
        XCTAssertEqual(actions[2].argument(named: "to")?.numberArrayValue, [480.5, 410])
        XCTAssertNil(actions[2].argument(named: "to")?.intArrayValue)
        XCTAssertEqual(actions[4].kind, .clear)
        XCTAssertTrue(actions[4].arguments.isEmpty)
    }

    func testOkoActionKindMatchesAdvertisedHostActionsAndPromptDocumentation() throws {
        // Single source of truth: AgentPrompts.hostActions is derived directly from OkoActionKind.
        let offered = OkoActionKind.allCases.filter { !OkoActionKind.retired.contains($0) }
        XCTAssertEqual(AgentPrompts.hostActions, offered.map(\.rawValue))
        XCTAssertEqual(Set(OkoActionKind.stageCases).union(OkoActionKind.desktopCases), Set(OkoActionKind.allCases))
        XCTAssertTrue(Set(OkoActionKind.stageCases).isDisjoint(with: Set(OkoActionKind.desktopCases)))

        // Guard against prompt drift: every action offered to the model is documented as a call in
        // Sources/Agent/prompts.md, and no retired one is.
        // insert_here is documented in the text sent only when the user is typing in a field.
        let documented = try AgentPrompts.main + AgentPrompts.focusedField
        for kind in offered {
            XCTAssertTrue(documented.contains(kind.rawValue + "("),
                          "Action '\(kind.rawValue)' is in OkoActionKind but missing from the prompt files in Sources/Agent")
        }
        for kind in OkoActionKind.retired {
            XCTAssertFalse(documented.contains("`" + kind.rawValue + "("),
                           "Retired action '\(kind.rawValue)' is still documented in the prompt files in Sources/Agent")
        }
    }

    func testParsesTripleQuotedStatementMissingClosingParenBeforeNewStatement() throws {
        let block = """
            html(on: "plans", id: "sketch", text: \"\"\"
            <div id="fp">Room 1</div>
            \"\"\"
            say("Next option.")
            add(to: "plans.sketch:#fp", text: \"\"\"
            <div>Room 2</div>
            \"\"\"
            card(on: "plans", text: "Summary")
            """
        let actions = try OkoActionParser.parse(block).get()
        XCTAssertEqual(actions.map(\.name), ["html", "say", "add", "card"])
        XCTAssertEqual(actions[0].argument(named: "text")?.stringValue, "<div id=\"fp\">Room 1</div>")
        XCTAssertEqual(actions[1].argument(named: "text", positionalIndex: 0)?.stringValue, "Next option.")
        XCTAssertEqual(actions[2].argument(named: "text")?.stringValue, "<div>Room 2</div>")
        XCTAssertEqual(actions[3].argument(named: "text")?.stringValue, "Summary")
    }

    @MainActor
    func testOkoActionRouterDeduplicatesStreamingActionsOnBlockFinish() {
        final class Recorder: OkoActionHandler {
            let actionName: String
            var actions: [OkoAction] = []
            init(_ name: String) { self.actionName = name }
            func run(_ action: OkoAction, context: OkoActionContext) { actions.append(action) }
        }

        let router = OkoActionRouter(diagnostics: nil)
        let sayRecorder = Recorder("say")
        let openRecorder = Recorder("open")
        router.register(sayRecorder)
        router.register(openRecorder)

        let identity = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        router.turnStarted(identity)

        // Streamed mid-block before closing fence (both stage and desktop actions stream immediately)
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .call(index: 0), source: .answer,
                              block: .init(body: "say(\"Opening\")", closed: false)), identity: identity)
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .call(index: 1), source: .answer,
                              block: .init(body: "open(url: \"https://example.com\")", closed: false)), identity: identity)
        // Duplicate streaming index is ignored
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .call(index: 0), source: .answer,
                              block: .init(body: "say(\"Opening\")", closed: false)), identity: identity)

        // Finished block replays all calls plus one trailing call that was not streamed
        let fullBody = """
            say("Opening")
            open(url: "https://example.com")
            say("Done")
            """
        router.dispatch(.init(turnID: "t1", itemID: "m1", position: 0, stage: .finished, source: .answer,
                              block: .init(body: fullBody, closed: true)), identity: identity)

        XCTAssertEqual(sayRecorder.actions.count, 2)
        XCTAssertEqual(sayRecorder.actions.map { $0.argument(named: "text", positionalIndex: 0)?.stringValue }, ["Opening", "Done"])
        XCTAssertEqual(openRecorder.actions.count, 1)
    }
}
