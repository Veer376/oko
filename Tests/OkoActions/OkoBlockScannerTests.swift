import XCTest
@testable import Oko

final class OkoBlockScannerTests: XCTestCase {
    private typealias Output = OkoBlockScanner.Output

    /// Feeds the pieces and ends the message, joining adjacent text so cuts do not show.
    private func run(_ pieces: [String]) -> [Output] {
        var scanner = OkoBlockScanner(), result: [Output] = []
        for output in pieces.flatMap({ scanner.feed($0) }) + scanner.finish() {
            if case .text(let next) = output, case .text(let previous) = result.last {
                result[result.count - 1] = .text(previous + next)
            } else { result.append(output) }
        }
        return result
    }

    private func visible(_ outputs: [Output]) -> String {
        outputs.map { if case .text(let text) = $0 { text } else { "" } }.joined()
    }

    private func blocks(_ outputs: [Output]) -> [OkoBlock] {
        outputs.compactMap { if case .block(let block) = $0 { block } else { nil } }
    }

    private static let draft = "Here's a draft.\n\n```oko\ninsert_here(text: \"Hi Priya,\", replace: \"all\")\n```"

    private static let fixtures: [String] = [
        draft,
        draft + "\n",
        draft + "\nLet me know.\n",
        "```oko\ninsert_here(text: \"only a block\")\n```",
        "Unterminated:\n```oko\ninsert_here(text: \"Hi Priya,\nstill writing",
        "```oko\nsay(\"one\")\n```\nbetween\n```oko\nclear()\n```\nafter",
        "Code in a draft:\n````oko\ninsert_here(text: \"\"\"\n```sh\nmake\n```\n\"\"\")\n````\n",
        "An example:\n```markdown\n```oko\nnot_a_block()\n```\n```\nEnd.",
        "~~~oko\ninsert_here(text: \"code\")\n~~~\ntail",
        "Use `x` and ``y`` here.\n```swift\nlet a = 1\n```\n`` ` ``\n",
        "> ```oko\n> quoted\n> ```\n- ```oko\n    ```oko\nplain",
        "\r\nWindows:\r\n```oko\r\nsay(\"Hi\")\r\n```\r\nafter\r\n",
        "  ```oko\n  say(\"indented\")\n  ```\n",
        "```oko\nsay(\"ok\")\n```\n```okonomiyaki\nfood\n```\n```oko legacy_kind\nnot a bare oko block\n```",
        "Família 👨‍👩‍👧 e\u{301}\n```oko\nsay(\"🇮🇳 नमस्ते e\u{301}\")\n```\n👍",
        "``\n```\n````\n~~\n~~~\n`",
        "```oko\n``\n``` not a closer\n```  \n",
        "",
        "\n\n```",
    ]

    func testAnyChunkingGivesTheSameResultAsTheWholeMessage() {
        for fixture in Self.fixtures {
            let scalars = Array(fixture.unicodeScalars)
            func piece(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(scalars[range])) }
            let expected = run([fixture])
            let whole = OkoBlockScanner.scan(fixture)
            XCTAssertEqual(whole.visible, visible(expected), fixture)
            XCTAssertEqual(whole.blocks, blocks(expected), fixture)
            XCTAssertEqual(run(scalars.indices.map { piece($0..<$0 + 1) }), expected, "one scalar at a time: \(fixture)")
            for first in 0...scalars.count {
                XCTAssertEqual(run([piece(0..<first), piece(first..<scalars.count)]), expected, "cut at \(first): \(fixture)")
                for second in first...scalars.count {
                    let pieces = [piece(0..<first), piece(first..<second), piece(second..<scalars.count)]
                    guard run(pieces) == expected else {
                        XCTFail("cuts at \(first) and \(second): \(fixture)"); return
                    }
                }
            }
        }
    }

    func testBlockIsRemovedFromTextAndReturnedWithBody() {
        let result = OkoBlockScanner.scan(Self.draft + "\nLet me know.\n")
        XCTAssertEqual(result.visible, "Here's a draft.\n\nLet me know.\n")
        XCTAssertEqual(result.blocks, [.init(body: "insert_here(text: \"Hi Priya,\", replace: \"all\")", closed: true)])
    }

    func testOutputsKeepTheOrderOfTextCallsAndBlocks() {
        XCTAssertEqual(run(["a\n```oko\nsay(\"one\")\n```\nb\n```oko\nclear()\n```\nc"]), [
            .text("a\n"), .opened, .blockCall("say(\"one\")"), .block(.init(body: "say(\"one\")")),
            .text("b\n"), .opened, .blockCall("clear()"), .block(.init(body: "clear()")),
            .text("c"),
        ])
    }

    func testMessageEndingInsideABlockReturnsItUnclosed() {
        let result = OkoBlockScanner.scan("Unterminated:\n```oko\nsay(\"still writing")
        XCTAssertEqual(result.visible, "Unterminated:\n")
        XCTAssertEqual(result.blocks, [.init(body: "say(\"still writing", closed: false)])
        XCTAssertEqual(OkoBlockScanner.scan("```oko").blocks, [.init(closed: false)])
    }

    func testBodyWithACodeFenceNeedsALongerOuterFence() {
        let result = OkoBlockScanner.scan("````oko\ninsert_here(text: \"\"\"\n```sh\nmake\n```\n\"\"\")\n````\n")
        XCTAssertEqual(result.visible, "")
        XCTAssertEqual(result.blocks, [.init(body: "insert_here(text: \"\"\"\n```sh\nmake\n```\n\"\"\")")])
        let tildes = OkoBlockScanner.scan("~~~oko\ninsert_here(text: \"```\ncode\n```\")\n~~~\ntail")
        XCTAssertEqual(tildes.visible, "tail")
        XCTAssertEqual(tildes.blocks, [.init(body: "insert_here(text: \"```\ncode\n```\")")])
    }

    func testExampleInsideAnOrdinaryFenceIsNotABlock() {
        for text in ["An example:\n```markdown\n```oko\nnot_a_block()\n```\n```\nEnd.",
                     "````\n```oko\nshown()\n```\n````",
                     "~~~text\n```oko\nshown()\n```\n~~~"] {
            let result = OkoBlockScanner.scan(text)
            XCTAssertEqual(result.visible, text); XCTAssertTrue(result.blocks.isEmpty, text)
        }
    }

    func testQuotedListedIndentedAndLegacyKindFencesAreText() {
        for text in ["> ```oko\n> quoted\n> ```", "- ```oko\n  item\n  ```x",
                     "    ```oko\n    indented code\n", "\t```oko\ntabbed",
                     "```okonomiyaki\nfood\n```", "```oko insert_here replace=all\nlegacy\n```",
                     "Inline ```oko``` mention", "``oko\nx\n``"] {
            let result = OkoBlockScanner.scan(text)
            XCTAssertEqual(result.visible, text); XCTAssertTrue(result.blocks.isEmpty, text)
        }
    }

    func testCloserMayBeLongerOrPaddedButCarriesNoInfo() {
        let result = OkoBlockScanner.scan("```oko\n``\n``` not a closer\n ````  \nafter")
        XCTAssertEqual(result.visible, "after")
        XCTAssertEqual(result.blocks, [.init(body: "``\n``` not a closer")])
    }

    func testOpenerIndentationIsRemovedFromBodyLines() {
        let result = OkoBlockScanner.scan("  ```oko\n  indented\n   more\nflush\n  ```\n")
        XCTAssertEqual(result.blocks, [.init(body: "indented\n more\nflush")])
    }

    func testCarriageReturnLineEndingsOpenAndCloseABlock() {
        let result = OkoBlockScanner.scan("Windows:\r\n```oko\r\nsay(\"Hi\")\r\n```\r\nafter\r\n")
        XCTAssertEqual(result.visible, "Windows:\r\nafter\r\n")
        XCTAssertEqual(result.blocks, [.init(body: "say(\"Hi\")\r")])
    }

    func testTextWithoutABlockIsReturnedUnchanged() {
        for text in ["", "plain", "Use `x`.\n```swift\nlet oko = 1\n```\n", "~~~\nopen fence, never closed\n```oko",
                     "trailing ```", "line\r\n\r\n```\r\n", "No keyword here ``` at all\n```\n"] {
            let result = OkoBlockScanner.scan(text)
            XCTAssertEqual(result.visible, text); XCTAssertTrue(result.blocks.isEmpty, text)
        }
    }

    func testProseAndInlineCodeAreReleasedWithoutDelay() {
        var scanner = OkoBlockScanner()
        XCTAssertEqual(scanner.feed("Hello"), [.text("Hello")])
        XCTAssertEqual(scanner.feed(" `x`"), [.text(" `x`")])
        XCTAssertEqual(scanner.feed("\n"), [.text("\n")])
        XCTAssertEqual(scanner.feed("`"), [])
        XCTAssertEqual(scanner.feed("y` is inline"), [.text("`y` is inline")])
        XCTAssertEqual(scanner.feed("\n  "), [.text("\n")])
        XCTAssertEqual(scanner.feed("indented"), [.text("  indented")])
    }

    func testFenceIsHeldUntilItIsKnownAndNothingOfABlockIsReleased() {
        var scanner = OkoBlockScanner()
        XCTAssertEqual(scanner.feed("Draft:\n``"), [.text("Draft:\n")])
        XCTAssertEqual(scanner.feed("`ok"), [])
        XCTAssertEqual(scanner.feed("o\nsay(\"Hi\")\n"), [.opened, .blockCall("say(\"Hi\")")])
        XCTAssertEqual(scanner.feed("``"), [])
        XCTAssertEqual(scanner.feed("`"), [])
        XCTAssertEqual(scanner.finish(), [.block(.init(body: "say(\"Hi\")"))])
        XCTAssertEqual(scanner.finish(), [])
    }

    func testOrdinaryFenceLineIsReleasedAtItsLineBreak() {
        var scanner = OkoBlockScanner()
        XCTAssertEqual(scanner.feed("```sw"), [])
        XCTAssertEqual(scanner.feed("ift\nlet a"), [.text("```swift\nlet a")])
        XCTAssertEqual(scanner.feed(" = 1\n``"), [.text(" = 1\n``")])
        XCTAssertEqual(scanner.feed("`"), [.text("`")])
        XCTAssertEqual(scanner.finish(), [])
    }

    func testOkoBlockEmitsCompletedCallsMidStreamAndIsChunkInvariant() {
        let message = """
            Intro
            ```oko
            say("First beat with (parens) inside string.")
            ring(x: 100, y: 120, w: 200, h: 80, label: "Target") // trailing comment
            arrow(from: [200, 200], to: [450, 350])
            ```
            """
        let expected = run([message])
        let scalars = Array(message.unicodeScalars)
        let oneByOne = run(scalars.map { String($0) })
        XCTAssertEqual(oneByOne, expected, "1-scalar streaming must match whole-message scan")

        var scanner = OkoBlockScanner()
        XCTAssertEqual(scanner.feed("```oko\nsay(\"First\")\n"), [
            .opened,
            .blockCall("say(\"First\")"),
        ])
        XCTAssertEqual(scanner.feed("ring(x: 100,\n  y: 120"), [])
        XCTAssertEqual(scanner.feed(", w: 200, h: 80)\n"), [
            .blockCall("ring(x: 100,\n  y: 120, w: 200, h: 80)"),
        ])
        XCTAssertEqual(scanner.feed("```\n"), [
            .block(.init(body: "say(\"First\")\nring(x: 100,\n  y: 120, w: 200, h: 80)")),
        ])
    }

    func testTripleQuotedStatementMissingClosingParenEndsBeforeNextStatementAndBlockClose() throws {
        let message = """
            ```oko
            canvas(id: "plans", title: "Plans")
            html(on: "plans", id: "sketch", text: \"\"\"
            <div id="fp">Room 1</div>
            \"\"\"
            say("Next option.")
            add(to: "plans.sketch:#fp", text: \"\"\"
            <div>Room 2</div>
            \"\"\"
            ```
            """
        let calls = run([message]).compactMap { output -> String? in
            if case .blockCall(let raw) = output { return raw }
            return nil
        }
        XCTAssertEqual(calls.count, 4)
        XCTAssertTrue(calls[0].hasPrefix("canvas("))
        XCTAssertTrue(calls[1].hasPrefix("html("))
        XCTAssertEqual(calls[2], "say(\"Next option.\")")
        XCTAssertTrue(calls[3].hasPrefix("add("))
        for raw in calls {
            let parsed = try OkoActionParser.parse(raw).get()
            XCTAssertEqual(parsed.count, 1)
        }
        // Chunk-invariance check
        let scalars = Array(message.unicodeScalars)
        XCTAssertEqual(run(scalars.map { String($0) }), run([message]))
    }
}

@MainActor
final class OkoActionRouterTests: XCTestCase {
    private final class Recorder: OkoActionHandler {
        let actionName: String
        var runs: [(OkoAction, OkoActionContext)] = []
        init(_ name: String) { self.actionName = name }
        func run(_ action: OkoAction, context: OkoActionContext) { runs.append((action, context)) }
    }

    private final class TurnRecorder: OkoActionHandler {
        let actionName = "say"
        var started: [AgentSubmissionIdentity] = [], steered: [AgentSubmissionIdentity] = []
        func turnStarted(_ identity: AgentSubmissionIdentity) { started.append(identity) }
        func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) { steered.append(input) }
        func run(_ action: OkoAction, context: OkoActionContext) {}
    }

    func testTurnEventsReachEveryRegisteredHandler() {
        let router = OkoActionRouter(diagnostics: nil), turns = TurnRecorder(), plain = Recorder("clear")
        router.register(turns); router.register(plain)
        let turn = AgentSubmissionIdentity(id: UUID(), origin: .composer), input = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        router.turnStarted(turn); router.turnSteered(turn, by: input)
        XCTAssertEqual(turns.started, [turn]); XCTAssertEqual(turns.steered, [input])
        XCTAssertTrue(plain.runs.isEmpty)
    }

    func testDiagnosticRecordsShapeAndNeverTheBodyText() throws {
        let block = OkoBlock(body: "insert_here(text: \"PRIVATE DRAFT TEXT\")")
        let record = OkoBlockDiagnostic(block, position: 1, disposition: .stopped)
        XCTAssertEqual(record.bodyCharacters, block.body.count)
        XCTAssertEqual(record.position, 1)
        XCTAssertTrue(record.closed)
        let encoded = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        XCTAssertFalse(encoded.contains("PRIVATE"))
    }
}
