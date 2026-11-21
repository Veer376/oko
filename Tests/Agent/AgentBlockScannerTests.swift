import XCTest
@testable import Oko

final class AgentBlockScannerTests: XCTestCase {
    private typealias Output = AgentBlockScanner.Output

    /// Feeds the pieces and ends the message, joining adjacent text so cuts do not show.
    private func run(_ pieces: [String]) -> [Output] {
        var scanner = AgentBlockScanner(), result: [Output] = []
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

    private func blocks(_ outputs: [Output]) -> [AgentBlock] {
        outputs.compactMap { if case .block(let block) = $0 { block } else { nil } }
    }

    private static let draft = "Here's a draft.\n\n```oko insert_here replace=all\nHi Priya,\n\nThanks for the notes…\n```"

    private static let fixtures: [String] = [
        draft,
        draft + "\n",
        draft + "\nLet me know.\n",
        "```oko insert_here\nonly a block\n```",
        "Unterminated:\n```oko insert_here\nHi Priya,\nstill writing",
        "```oko insert_here\none\n```\nbetween\n```oko actions\n[]\n```\nafter",
        "Code in a draft:\n````oko insert_here\nRun:\n```sh\nmake\n```\nDone.\n````\n",
        "An example:\n```markdown\n```oko insert_here\nnot a block\n```\n```\nEnd.",
        "~~~oko insert_here\n```\ncode\n```\n~~~\ntail",
        "Use `x` and ``y`` here.\n```swift\nlet a = 1\n```\n`` ` ``\n",
        "> ```oko insert_here\n> quoted\n> ```\n- ```oko insert_here\n    ```oko insert_here\nplain",
        "\r\nWindows:\r\n```oko insert_here replace=all\r\nHi,\r\nBye\r\n```\r\nafter\r\n",
        "  ```oko insert_here\n  indented\n   more\n  ```\n",
        "```oko\nno kind\n```\n```okonomiyaki\nfood\n```\n``` oko insert_here\nspaced\n```",
        "Família 👨‍👩‍👧 e\u{301}\n```oko insert_here\n🇮🇳 नमस्ते e\u{301}\n```\n👍",
        "``\n```\n````\n~~\n~~~\n`",
        "```oko insert_here\n``\n``` not a closer\n```  \n",
        "",
        "\n\n```",
    ]

    func testAnyChunkingGivesTheSameResultAsTheWholeMessage() {
        for fixture in Self.fixtures {
            let scalars = Array(fixture.unicodeScalars)
            func piece(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(scalars[range])) }
            let expected = run([fixture])
            let whole = AgentBlockScanner.scan(fixture)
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

    func testBlockIsRemovedFromTextAndReturnedWithKindOptionsAndBody() {
        let result = AgentBlockScanner.scan(Self.draft + "\nLet me know.\n")
        XCTAssertEqual(result.visible, "Here's a draft.\n\nLet me know.\n")
        XCTAssertEqual(result.blocks, [.init(kind: "insert_here", options: ["replace": "all"],
                                             body: "Hi Priya,\n\nThanks for the notes…", closed: true)])
    }

    func testOutputsKeepTheOrderOfTextAndBlocks() {
        XCTAssertEqual(run(["a\n```oko insert_here\none\n```\nb\n```oko actions x\n[]\n```\nc"]), [
            .text("a\n"), .opened(kind: "insert_here", options: [:]), .block(.init(kind: "insert_here", body: "one")),
            .text("b\n"), .opened(kind: "actions", options: ["x": ""]), .block(.init(kind: "actions", options: ["x": ""], body: "[]")),
            .text("c"),
        ])
    }

    func testMessageEndingInsideABlockReturnsItUnclosed() {
        let result = AgentBlockScanner.scan("Unterminated:\n```oko insert_here\nHi Priya,\nstill writing")
        XCTAssertEqual(result.visible, "Unterminated:\n")
        XCTAssertEqual(result.blocks, [.init(kind: "insert_here", body: "Hi Priya,\nstill writing", closed: false)])
        XCTAssertEqual(AgentBlockScanner.scan("```oko insert_here").blocks, [.init(kind: "insert_here", closed: false)])
    }

    func testBodyWithACodeFenceNeedsALongerOuterFence() {
        let result = AgentBlockScanner.scan("````oko insert_here\nRun:\n```sh\nmake\n```\nDone.\n````\n")
        XCTAssertEqual(result.visible, "")
        XCTAssertEqual(result.blocks, [.init(kind: "insert_here", body: "Run:\n```sh\nmake\n```\nDone.")])
        // With an outer fence of the same length, the inner closing fence ends the block.
        let short = AgentBlockScanner.scan("```oko insert_here\nRun:\n```sh\nmake\n```\nDone.\n```\n")
        XCTAssertEqual(short.blocks.first, .init(kind: "insert_here", body: "Run:\n```sh\nmake"))
        // Tildes can wrap a body that uses backtick fences.
        let tildes = AgentBlockScanner.scan("~~~oko insert_here\n```\ncode\n```\n~~~\ntail")
        XCTAssertEqual(tildes.visible, "tail")
        XCTAssertEqual(tildes.blocks, [.init(kind: "insert_here", body: "```\ncode\n```")])
    }

    func testExampleInsideAnOrdinaryFenceIsNotABlock() {
        for text in ["An example:\n```markdown\n```oko insert_here\nnot a block\n```\n```\nEnd.",
                     "````\n```oko insert_here\nshown\n```\n````",
                     "~~~text\n```oko insert_here\nshown\n```\n~~~"] {
            let result = AgentBlockScanner.scan(text)
            XCTAssertEqual(result.visible, text); XCTAssertTrue(result.blocks.isEmpty, text)
        }
    }

    func testQuotedListedAndIndentedFencesAreText() {
        for text in ["> ```oko insert_here\n> quoted\n> ```", "- ```oko insert_here\n  item\n  ```x",
                     "    ```oko insert_here\n    indented code\n", "\t```oko insert_here\ntabbed",
                     "```okonomiyaki\nfood\n```", "Inline ```oko insert_here``` mention", "``oko insert_here\nx\n``"] {
            let result = AgentBlockScanner.scan(text)
            XCTAssertEqual(result.visible, text); XCTAssertTrue(result.blocks.isEmpty, text)
        }
    }

    func testAnyOkoFenceIsHiddenWhateverItsKind() {
        let result = AgentBlockScanner.scan("```oko\nno kind\n```\n``` oko future_kind a=1 a=2 =x b\nbody\n```\nshown")
        XCTAssertEqual(result.visible, "shown")
        XCTAssertEqual(result.blocks, [.init(kind: "", body: "no kind"),
                                       .init(kind: "future_kind", options: ["a": "2", "b": ""], body: "body")])
    }

    func testCloserMayBeLongerOrPaddedButCarriesNoInfo() {
        let result = AgentBlockScanner.scan("```oko insert_here\n``\n``` not a closer\n ````  \nafter")
        XCTAssertEqual(result.visible, "after")
        XCTAssertEqual(result.blocks, [.init(kind: "insert_here", body: "``\n``` not a closer")])
    }

    func testOpenerIndentationIsRemovedFromBodyLines() {
        let result = AgentBlockScanner.scan("  ```oko insert_here\n  indented\n   more\nflush\n  ```\n")
        XCTAssertEqual(result.blocks, [.init(kind: "insert_here", body: "indented\n more\nflush")])
    }

    func testCarriageReturnLineEndingsOpenAndCloseABlock() {
        let result = AgentBlockScanner.scan("Windows:\r\n```oko insert_here replace=all\r\nHi,\r\nBye\r\n```\r\nafter\r\n")
        XCTAssertEqual(result.visible, "Windows:\r\nafter\r\n")
        XCTAssertEqual(result.blocks, [.init(kind: "insert_here", options: ["replace": "all"], body: "Hi,\r\nBye\r")])
    }

    func testTextWithoutABlockIsReturnedUnchanged() {
        for text in ["", "plain", "Use `x`.\n```swift\nlet oko = 1\n```\n", "~~~\nopen fence, never closed\n```oko insert_here",
                     "trailing ```", "line\r\n\r\n```\r\n", "No keyword here ``` at all\n```\n"] {
            let result = AgentBlockScanner.scan(text)
            XCTAssertEqual(result.visible, text); XCTAssertTrue(result.blocks.isEmpty, text)
        }
    }

    func testProseAndInlineCodeAreReleasedWithoutDelay() {
        var scanner = AgentBlockScanner()
        XCTAssertEqual(scanner.feed("Hello"), [.text("Hello")])
        XCTAssertEqual(scanner.feed(" `x`"), [.text(" `x`")])
        XCTAssertEqual(scanner.feed("\n"), [.text("\n")])
        // A line that so far is only backticks could still become a fence.
        XCTAssertEqual(scanner.feed("`"), [])
        XCTAssertEqual(scanner.feed("y` is inline"), [.text("`y` is inline")])
        XCTAssertEqual(scanner.feed("\n  "), [.text("\n")])
        XCTAssertEqual(scanner.feed("indented"), [.text("  indented")])
    }

    func testFenceIsHeldUntilItIsKnownAndNothingOfABlockIsReleased() {
        var scanner = AgentBlockScanner()
        XCTAssertEqual(scanner.feed("Draft:\n``"), [.text("Draft:\n")])
        XCTAssertEqual(scanner.feed("`ok"), [])
        XCTAssertEqual(scanner.feed("o insert_here"), [])
        XCTAssertEqual(scanner.feed(" replace=all\nHi"), [.opened(kind: "insert_here", options: ["replace": "all"])])
        XCTAssertEqual(scanner.feed(" Priya,\nThanks\n``"), [])
        // The closing fence is known only at its line break, or when the message ends.
        XCTAssertEqual(scanner.feed("`"), [])
        XCTAssertEqual(scanner.finish(), [.block(.init(kind: "insert_here", options: ["replace": "all"], body: "Hi Priya,\nThanks"))])
        XCTAssertEqual(scanner.finish(), [])
    }

    func testOrdinaryFenceLineIsReleasedAtItsLineBreak() {
        var scanner = AgentBlockScanner()
        XCTAssertEqual(scanner.feed("```sw"), [])
        XCTAssertEqual(scanner.feed("ift\nlet a"), [.text("```swift\nlet a")])
        XCTAssertEqual(scanner.feed(" = 1\n``"), [.text(" = 1\n``")])
        XCTAssertEqual(scanner.feed("`"), [.text("`")])
        XCTAssertEqual(scanner.finish(), [])
    }
}

@MainActor
final class AgentBlockRouterTests: XCTestCase {
    private final class Recorder: AgentBlockHandler {
        let kind: String
        var runs: [(AgentBlock, AgentBlockContext)] = []
        init(kind: String) { self.kind = kind }
        func run(_ block: AgentBlock, context: AgentBlockContext) { runs.append((block, context)) }
    }

    /// A handler that also follows turns. One without these methods gets the protocol's defaults.
    private final class TurnRecorder: AgentBlockHandler {
        let kind = "turns"
        var started: [AgentSubmissionIdentity] = [], steered: [AgentSubmissionIdentity] = []
        func turnStarted(_ identity: AgentSubmissionIdentity) { started.append(identity) }
        func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) { steered.append(input) }
        func run(_ block: AgentBlock, context: AgentBlockContext) {}
    }

    func testTurnEventsReachEveryRegisteredHandler() {
        let router = AgentBlockRouter(diagnostics: nil), turns = TurnRecorder(), plain = Recorder(kind: "plain")
        router.register(turns); router.register(plain)
        let turn = AgentSubmissionIdentity(id: UUID(), origin: .composer), input = AgentSubmissionIdentity(id: UUID(), origin: .voice(UUID()))
        router.turnStarted(turn); router.turnSteered(turn, by: input)
        XCTAssertEqual(turns.started, [turn]); XCTAssertEqual(turns.steered, [input])
        XCTAssertTrue(plain.runs.isEmpty)
    }

    private func event(_ kind: String, stage: AgentBlockEvent.Stage = .finished) -> AgentBlockEvent {
        .init(turnID: "turn", itemID: "answer", position: 2, stage: stage, source: .answer, block: .init(kind: kind, body: "Hi"))
    }

    func testFinishedBlockRunsTheHandlerForItsKindOnceAndOtherKindsAreIgnored() {
        let router = AgentBlockRouter(diagnostics: nil), insert = Recorder(kind: "insert_here"), actions = Recorder(kind: "actions")
        let identity = AgentSubmissionIdentity(id: UUID(), origin: .composer)
        // With nothing registered, every block is ignored.
        router.dispatch(event("insert_here"), identity: identity)
        router.register(insert); router.register(actions)
        router.dispatch(event("insert_here", stage: .opened), identity: identity)
        XCTAssertTrue(insert.runs.isEmpty)
        router.dispatch(event("insert_here"), identity: identity)
        router.dispatch(event("future_kind"), identity: identity)
        router.dispatch(event(""), identity: identity)
        XCTAssertEqual(insert.runs.map(\.0), [.init(kind: "insert_here", body: "Hi")])
        XCTAssertEqual(insert.runs.map(\.1), [.init(submission: identity, turnID: "turn", itemID: "answer", position: 2)])
        XCTAssertTrue(actions.runs.isEmpty)
    }

    func testDiagnosticRecordsShapeAndNeverTheBodyOrOptionValues() throws {
        let block = AgentBlock(kind: "insert_here", options: ["replace": "SECRET-VALUE", "Bad Key!": "x", "tone": ""], body: "PRIVATE DRAFT TEXT")
        let record = AgentBlockDiagnostic(block, position: 1, disposition: .stopped)
        XCTAssertEqual(record.kind, "insert_here"); XCTAssertEqual(record.optionKeys, ["replace", "tone"])
        XCTAssertEqual(record.bodyCharacters, 18); XCTAssertEqual(record.position, 1); XCTAssertTrue(record.closed)
        let encoded = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        for secret in ["PRIVATE", "SECRET", "Bad Key"] { XCTAssertFalse(encoded.contains(secret), secret) }
        // A kind is recorded only when it is a short lowercase identifier.
        XCTAssertEqual(AgentBlockDiagnostic(.init(kind: "Hi Priya, thanks"), position: 0, disposition: .unknownKind).kind, "other")
        XCTAssertEqual(AgentBlockDiagnostic(.init(kind: ""), position: 0, disposition: .unknownKind).kind, "none")
    }
}
