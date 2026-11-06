import XCTest
@testable import MacVoiceCompanion

final class SpokenResponseFormatterTests: XCTestCase {
    func testStreamingRegressionMatrix() {
        // Use independent expectations so a change affecting both complete and
        // streamed input cannot silently make them agree on the wrong output.
        let cases = [
            ("prose and decimals",
             "The build took 2.5 seconds. Version v1.2.3 is ready.\n\nContinue with verification.",
             "The build took 2.5 seconds. Version v1.2.3 is ready. Continue with verification."),
            ("headings and lists",
             "## Options\nChoose one:\n1. **Use the app** first.\n2. **Pass a token** if needed.\n\nThen retry.",
             "Options Choose one: 1. Use the app first. 2. Pass a token if needed. Then retry."),
            ("links and code",
             "Read [the guide](https://example.org/a_(b)).\n\n```swift\nprint(1)\n```\n\nThen retry.",
             "Read the guide. See the code in the conversation. Then retry."),
            ("inline code and paths",
             "Open `Sources/App.swift:42`. Keep `user_id` as written.\n\nThen retry.",
             "Open line 42 of the App Swift file in the Sources folder. Keep user_id as written. Then retry."),
            ("math and emoji",
             "✅ Ready. Compute $2+2$ now. 👩🏽‍💻 Then retry.",
             "Completed. Ready. Compute the equation in the conversation now. Then retry."),
            ("small table",
             "Prices follow.\n\n| Plan | Cost |\n|---|---|\n| Basic | $5 |\n| Plus | $10 |\n\nThen retry.",
             "Prices follow. Plan: Basic. Cost: $5. Plan: Plus. Cost: $10. Then retry."),
            ("large quoted table",
             "Prices follow.\n\n> | Plan | Cost |\n> |---|---|\n> | Basic | $5 |\n> | Plus | $10 |\n> | Pro | $20 |\n\nThen retry.",
             "Prices follow. See the table in the conversation. Then retry."),
            ("multilingual text",
             "नमस्ते दुनिया। Café is open. 東京へ行きます。\n\nThen retry.",
             "नमस्ते दुनिया। Café is open. 東京へ行きます。 Then retry."),
            ("mixed answer",
             "✅ Ready.\n\n1. **Open the app** first.\n2. Read [the guide](https://example.org/setup).\n\n| Plan | Cost |\n|---|---|\n| Basic | $5 |\n| Plus | $10 |\n| Pro | $20 |\n\nThen retry.",
             "Completed. Ready. 1. Open the app first. 2. Read the guide. See the table in the conversation. Then retry.")
        ]

        for (name, source, expected) in cases {
            for (pattern, chunks) in streamingPatterns(source) {
                let context = "\(name) / \(pattern)"
                var formatter = SpokenResponseFormatter()
                var output = ""
                for chunk in chunks { output += formatter.append(chunk) }
                output += formatter.complete()
                XCTAssertEqual(normalize(output), expected, context)
                XCTAssertFalse(formatter.usedConservativeFallback, context)
                XCTAssertEqual(formatter.complete(), "", context)
                XCTAssertEqual(formatter.append("Late delta."), "", context)
            }
        }
    }

    func testStreamingTableWithLateHeaderPipeIsAKnownLimitation() {
        let source = "Plan | Price\n--- | ---\nBasic | $5\nPlus | $10\nPro | $20\n\nThen retry."
        let expected = "See the table in the conversation. Then retry."
        XCTAssertEqual(formatted([source]), expected)
        let streamed = formatted(["Plan ", "| Price\n", "--- | ---\n", "Basic | $5\n", "Plus | $10\n",
                                  "Pro | $20\n\nThen retry."])
        XCTAssertTrue(streamed.hasSuffix("Then retry."), "The late pipe must not suppress following prose")
        let options = XCTExpectedFailure.Options()
        options.isStrict = true
        XCTExpectFailure("A header without a leading pipe can be committed as prose before the first pipe arrives.", options: options) {
            XCTAssertEqual(streamed, expected)
        }
    }

    private func streamingPatterns(_ source: String) -> [(String, [String])] {
        // Deltas are strings, not row/cell events. Scalar splits also model
        // fragments arriving inside a multi-scalar grapheme (e.g. a keycap).
        let scalars = source.unicodeScalars.map(String.init)
        func chunks(_ widths: [Int]) -> [String] {
            var result: [String] = []
            var start = 0
            while start < scalars.count {
                let end = min(start + widths[result.count % widths.count], scalars.count)
                result.append(scalars[start..<end].joined())
                start = end
            }
            return result
        }
        var patterns = [
            ("complete text", [source]),
            ("scalar by scalar", scalars),
            ("line by line", source.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated().map { $0.offset == 0 ? String($0.element) : "\n" + $0.element }),
            ("uneven bursts", chunks([1, 7, 2, 31, 3, 5, 13])),
            ("bursts with empty deltas", chunks([2, 19, 4, 1, 43]).flatMap { ["", $0] })
        ]
        for width in [2, 3, 5, 8, 13, 32] {
            patterns.append(("width \(width)", chunks([width])))
        }
        for split in 0...scalars.count {
            patterns.append(("split \(split)", [scalars[..<split].joined(), scalars[split...].joined()]))
        }
        return patterns
    }

    func testArrowsBecomeSpeechWithoutLosingRelationsOrReadingCodeDifferently() {
        let cases = [
            ("Observe → choose → act.", "Observe then choose then act."),
            ("Settings → Privacy → Microphone.", "Settings then Privacy then Microphone."),
            ("A↔B and A↔️B.", "A bidirectional arrow B and A bidirectional arrow B."),
            ("A ⇒ B; B ⇐ A; A ⇔ B.", "A implies B; B is implied by A; A if and only if B."),
            ("A -> B; A <- B; A <-> B; A => B; A <=> B.",
             "A then B; A left arrow B; A bidirectional arrow B; A implies B; A if and only if B."),
            ("Use `A -> B` literally.", "Use A -> B literally.")
        ]
        for (source, expected) in cases { assertEverySplit(source, equals: expected) }
    }

    func testInlineMathUsesCueAndPreservesCurrencyCodeAndFollowingProse() {
        let cases = [
            (#"Use $x^2 + \frac{a}{b}$ here."#, "Use the equation in the conversation here."),
            (#"Use \(x \leq 5\) here."#, "Use the equation in the conversation here."),
            ("Compute $2+2$ now.", "Compute the equation in the conversation now."),
            ("Cost $10 and $20. Keep $HOME and x < 5.", "Cost $10 and $20. Keep $HOME and x < 5."),
            ("Use $HOME_DIR/path.", "Use $HOME_DIR/path."),
            (#"Escaped \$x is literal. Use `$x$` in code."#, "Escaped $x is literal. Use $x$ in code."),
            (#"Read [the guide](https://example.org/$x$). Then $y$ is explained."#,
             "Read the guide. Then the equation in the conversation is explained."),
            (#"Before \(x + \frac{a}"#, "Before the equation in the conversation"),
            (#"Before $x + \frac{a}"#, "Before the equation in the conversation")
        ]
        for (source, expected) in cases { assertEverySplit(source, equals: expected) }
    }

    func testFileReferencesKeepNamesTypesLocationsAndLinks() {
        let cases = [
            ("Updated notes.md.", "Updated the notes Markdown file."),
            ("Read the notes.md and the `settings.json`.", "Read the notes Markdown file and the settings JSON file."),
            ("Saved /Users/arya/Documents/report.pdf.", "Saved the report PDF file in the Documents folder. See the full path in the conversation."),
            ("Use `foo_bar.swift`.", "Use the foo bar Swift file."),
            ("Use `package-lock.json`.", "Use the package lock JSON file."),
            ("Visit https://example.com/report.pdf.", "Visit the link in the conversation."),
            ("Keep `object.value` and `git diff -- Sources/App.swift`.", "Keep object.value and git diff -- Sources/App.swift."),
            ("Updated `settings.json`.", "Updated the settings JSON file."),
            ("Changed `Sources/App.swift`.", "Changed the App Swift file in the Sources folder."),
            ("Saved to `/Users/arya/Documents/report.pdf`.", "Saved to the report PDF file in the Documents folder. See the full path in the conversation."),
            ("Open `~/Downloads/`.", "Open the Downloads folder."),
            ("Read [README.md](https://example.org/README.md).", "Read the README Markdown file, linked in the conversation."),
            ("Read [the installation guide](https://example.org/INSTALL.md).", "Read the installation guide."),
            ("Check `Sources/App.swift:42`.", "Check line 42 of the App Swift file in the Sources folder."),
            ("Saved `model.xyz`.", "Saved the model dot X Y Z file."),
            ("Created `report-v2.pdf`.", "Created the report v 2 PDF file."),
            ("Open `/Users/arya/My Documents/report.pdf`.", "Open the report PDF file in the My Documents folder. See the full path in the conversation."),
            ("Keep `python scripts/run.py` and `v1.2.3` and 2.5 GB.", "Keep python scripts/run.py and v1.2.3 and 2.5 GB."),
            ("Visit example.com or mail@example.org.", "Visit example.com or mail@example.org."),
            ("Updated `client.swift` and `server.swift`.", "Updated the client Swift file and the server Swift file.")
        ]
        for (source, expected) in cases { assertEverySplit(source, equals: expected) }
    }

    private func assertEverySplit(_ source: String, equals expected: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(formatted([source]), expected, file: file, line: line)
        XCTAssertEqual(formatted(source.map(String.init)), expected, file: file, line: line)
        let characters = Array(source)
        for split in 0...characters.count {
            XCTAssertEqual(formatted([String(characters[..<split]), String(characters[split...])]), expected,
                           "Split \(split): \(source)", file: file, line: line)
        }
    }

    private func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func formatted(_ chunks: [String]) -> String {
        var formatter = SpokenResponseFormatter(), output = ""
        for chunk in chunks { output += formatter.append(chunk) }
        output += formatter.complete()
        XCTAssertTrue(formatter.complete().isEmpty, "Completion must not repeat held text")
        XCTAssertTrue(formatter.append("Late text").isEmpty)
        XCTAssertFalse(formatter.usedConservativeFallback, "Supported syntax must not silently take the conservative cue")
        return normalize(output)
    }

    func testRichContentKeepsMeaningAndRemovesPresentationSyntax() {
        let input = """
        ## Result
        **Ready** and `user_id`. Keep C++, F#, 2.5, -5%, $10, v1.2.3 and 2026-10-26.

        Read [the documentation](https://example.org/a_(b)) and ![a latency chart](chart.png).

        ~~Obsolete direction~~ Keep the correction &amp; the explanation.
        """
        let output = formatted([input])
        for value in ["Result", "Ready and user_id", "C++", "F#", "2.5", "-5%", "$10", "v1.2.3", "2026-10-26", "the documentation", "latency chart", "Keep the correction & the explanation"] {
            XCTAssertTrue(output.contains(value), "Lost meaningful text: \(value), output: \(output)")
        }
        for value in ["##", "**", "`", "https://", "chart.png", "Obsolete direction", "&amp;"] {
            XCTAssertFalse(output.contains(value), "Leaked presentation: \(value)")
        }
    }

    func testCodeBlocksEmitCuesWithoutCodeOrLanguageLeaks() {
        for input in ["```swift\nprint(\"private\")\n```", "~~~json\n{\"private\": true}\n~~~", "    private code\n    second line", "```python\nprivate unfinished"] {
            let output = formatted([input])
            XCTAssertEqual(output, "See the code in the conversation.")
            XCTAssertEqual(formatted(input.map(String.init)), output)
        }
        let input = "Before.\n\n```swift\nprivate1\n```\n\nAfter.\n\n~~~\nprivate2\n~~~\n"
        XCTAssertEqual(formatted([input]), "Before. See the code in the conversation. After. See the code in the conversation.")
    }

    func testOrderedListsAndChecklistsKeepSequenceAndState() {
        let output = formatted(["1. Start recording\n2. Release shortcut\n\n- [x] Saved\n- [ ] Pending\n"])
        for value in ["1.", "Start recording", "2.", "Release shortcut", "Completed", "Saved", "Not completed", "Pending"] {
            XCTAssertTrue(output.contains(value), output)
        }
        XCTAssertFalse(output.contains("[x]")); XCTAssertFalse(output.contains("[ ]"))
    }

    func testBoldListItemCannotPublishAnAmbiguousMarker() {
        var formatter = SpokenResponseFormatter()
        let prefix = formatter.append("You'd need to either:\n1. **Access")
        XCTAssertEqual(normalize(prefix), "You'd need to either:")
        let tail = formatter.append(" it through the app's normal UI** instead.\n2. **Pass a valid session token** when requesting.\n\nKeep this explanation.") + formatter.complete()
        XCTAssertEqual(normalize(prefix + tail), "You'd need to either: 1. Access it through the app's normal UI instead. 2. Pass a valid session token when requesting. Keep this explanation.")
        XCTAssertFalse(formatter.usedConservativeFallback)
        for source in [
            "You'd need to either:\n1. **Access it through the app's normal UI** instead.\n2. **Pass a valid session token** when requesting.\n\nKeep this explanation.",
            "3. **First option** here.\n4. Second option.",
            "1) *First option* here.\n2) Second option."
        ] {
            let expected = formatted([source])
            XCTAssertFalse(expected.contains("Step"))
            assertEverySplit(source, equals: expected)
        }
    }

    func testSessionRequiredResponseKeepsItsFullTailAcrossStreamingBoundaries() {
        let source = #"""
        That's a JSON error response from a local server — it's returning `{"error": "session_required"}`. The page at `127.0.0.1:59551` is an API endpoint that expects a session token or cookie, and you're hitting it directly in the browser without one.

        You'd need to either:
        1. **Access it through the app's normal UI** instead of visiting the raw API URL directly, or
        2. **Pass a valid session token** — usually as a header or query parameter — when making the request.

        What's the app or service running on that port? That'll help me point you in the right direction.
        """#
        let expected = formatted([source])
        XCTAssertTrue(expected.hasSuffix("That'll help me point you in the right direction."))
        XCTAssertFalse(expected.contains("Step"))
        assertEverySplit(source, equals: expected)
        let chars = Array(source)
        for width in [2, 4, 8, 16, 32] {
            let chunks = stride(from: 0, to: chars.count, by: width).map { String(chars[$0..<min($0 + width, chars.count)]) }
            XCTAssertEqual(formatted(chunks), expected)
        }
    }

    func testTableCellBudgetIncludesHeadersAndSupportsEitherOrientation() {
        for (columns, rows) in [(2, 3), (3, 2), (1, 6), (6, 2), (2, 4), (3, 3), (1, 7)] {
            let headers = (1...columns).map { "H\($0)" }
            var lines = ["| " + headers.joined(separator: " | ") + " |", "| " + Array(repeating: "---", count: columns).joined(separator: " | ") + " |"]
            for row in 1..<rows { lines.append("| " + (1...columns).map { "R\(row)C\($0)" }.joined(separator: " | ") + " |") }
            let source = "Before.\n\n" + lines.joined(separator: "\n") + "\n\nAfter."
            let expected: String
            if rows * columns <= 6 {
                let values = (1..<rows).flatMap { row in (1...columns).map { "H\($0): R\(row)C\($0)." } }
                expected = "Before. " + values.joined(separator: " ") + " After."
            } else {
                expected = "Before. See the table in the conversation. After."
            }
            assertEverySplit(source, equals: expected)
        }
    }

    func testGrowingTableNeverReleasesCellsBeforeItsFinalSizeIsKnown() {
        var formatter = SpokenResponseFormatter()
        var output = formatter.append("Before.\n\n| Name | Cost |\n| --- | --- |\n| A | $1 |\n")
        XCTAssertEqual(normalize(output), "Before.")
        output += formatter.append("| B | $2 |\n") // Six cells including headers; still open.
        XCTAssertEqual(normalize(output), "Before.")
        output += formatter.append("| C | $3 |\n") // Eight cells; none may have escaped.
        XCTAssertEqual(normalize(output), "Before.")
        output += formatter.append("\nAfter. ")
        output += formatter.complete()
        XCTAssertEqual(normalize(output), "Before. See the table in the conversation. After.")
        XCTAssertFalse(formatter.usedConservativeFallback)
    }

    func testTableCompletionAndSeparateTablesKeepIndependentBudgets() {
        let small = "| A | B |\n| --- | --- |\n| one | two |"
        let large = small + "\n| three | four |\n| five | six |"
        assertEverySplit(small, equals: "A: one. B: two.")
        assertEverySplit(large, equals: "See the table in the conversation.")
        assertEverySplit(small + "\n\nBetween.\n\n" + large + "\n\nAfter.",
                         equals: "A: one. B: two. Between. See the table in the conversation. After.")
        var formatter = SpokenResponseFormatter()
        XCTAssertEqual(formatter.append(small + "\n"), "")
        XCTAssertEqual(normalize(formatter.append("\n")), "A: one. B: two.", "A closed small table can stream before message completion")
        XCTAssertFalse(formatter.usedConservativeFallback)
    }

    func testGFMTableRowsEscapesAndBlockBoundariesAcrossEverySplit() {
        // GFM examples 200–204: escaped pipes are contents; missing cells are
        // padded, extra cells ignored, and a pipe-free body row is still a row.
        let cases = [
            ("| A | B |\n|---|---|\n| one \\| two | three |\n\nAfter.", "A: one | two. B: three. After."),
            ("| A | B |\n|---|---|\n| one |\n| two | three | ignored |\n\nAfter.", "A: one. B: . A: two. B: three. After."),
            ("| A | B |\n|---|---|\none\ntwo\nthree\n\nAfter.", "See the table in the conversation. After."),
            ("| A | B |\n|---|---|\n| one | two |\n> After.", "A: one. B: two. After."),
            ("- Item\n\n  | A | B |\n  |---|---|\n  | one | two |\n\nAfter.", "Item A: one. B: two. After.")
        ]
        for (source, expected) in cases { assertEverySplit(source, equals: expected) }
    }

    func testQuotedTablesRespectCellBudgetAndQuotedBlankLineClosure() {
        let small = "> | A | B |\n> |---|---|\n> | one | two |"
        let large = small + "\n> | three | four |\n> | five | six |"
        assertEverySplit(small + "\n>\n> After.", equals: "A: one. B: two. After.")
        assertEverySplit(large + "\n\nAfter.", equals: "See the table in the conversation. After.")
        assertEverySplit(large.replacingOccurrences(of: ">", with: "> >") + "\n\nAfter.",
                         equals: "See the table in the conversation. After.")
        var formatter = SpokenResponseFormatter()
        XCTAssertEqual(formatter.append(small + "\n"), "")
        XCTAssertEqual(normalize(formatter.append(">\n")), "A: one. B: two.")
        XCTAssertFalse(formatter.usedConservativeFallback)
    }

    func testFinalTaskAndPlainBracketLabelsKeepTrailingProseWithoutNewline() {
        let cases = [
            ("- [x] Done", "Completed. Done"),
            ("- [ ] Pending", "Not completed. Pending"),
            ("- [x] Done\n- [ ] Pending", "Completed. Done Not completed. Pending"),
            ("A valid [label] followed by ordinary prose.", "A valid label followed by ordinary prose.")
        ]
        for (source, expected) in cases {
            XCTAssertEqual(formatted([source]), expected)
            XCTAssertEqual(formatted(source.map(String.init)), expected)
        }
        for expression in ["Use x<dividend", "Compare x<emptyValue", "Use x<spanCount", "Compare x<scriptCount"] {
            XCTAssertEqual(formatted([expression]), expression)
            XCTAssertEqual(formatted(expression.map(String.init)), expression)
        }
        for (source, expected) in [("> - [x] Done", "Completed. Done"), ("> - [ ] Pending", "Not completed. Pending")] {
            XCTAssertEqual(formatted([source]), expected)
            XCTAssertEqual(formatted(source.map(String.init)), expected)
        }
        XCTAssertFalse(formatted([#"> - \[x] literal marker"#]).contains("Completed"))
    }

    func testSimpleTableKeepsHeaderValueAssociations() {
        let input = "| Plan | Storage | Price |\n| --- | ---: | ---: |\n| Basic | 10 GB | $5 |\n"
        let output = formatted([input])
        XCTAssertTrue(output.contains("Basic")); XCTAssertTrue(output.contains("Storage: 10 GB"), output)
        XCTAssertTrue(output.contains("Price: $5"), output)
        XCTAssertFalse(output.contains("|")); XCTAssertFalse(output.contains("---"))
        XCTAssertEqual(formatted(input.map(String.init)), output)
    }

    func testDenseTableAndDiagramUseCuesInsteadOfReadingSyntax() {
        let dense = "| A | B | C | D | E |\n|---|---|---|---|---|\n| 1 | 2 | 3 | 4 | 5 |\n"
        let table = formatted([dense])
        XCTAssertTrue(table.lowercased().contains("table")); XCTAssertFalse(table.contains("|"))
        let diagram = formatted(["```mermaid\ngraph TD\nA-->B\n```"])
        XCTAssertTrue(diagram.lowercased().contains("conversation")); XCTAssertFalse(diagram.contains("graph TD"))
    }

    func testEmojiRemovalPreservesStatusAndOrdinaryDigits() {
        let output = formatted(["✅ Saved. ❌ Failed. ⚠️ Warning. 🎉 Great! 👨‍👩‍👧‍👦 Hello. 123 and 2.5."])
        for value in ["Saved", "Failed", "Warning", "Great", "Hello", "123", "2.5"] { XCTAssertTrue(output.contains(value), output) }
        for value in ["✅", "❌", "⚠", "🎉", "👨", "\u{200D}", "\u{FE0F}"] { XCTAssertFalse(output.contains(value)) }
        XCTAssertEqual(formatted(["🎉 😊 👨‍👩‍👧‍👦"]), "")
    }

    func testAllSingleSplitsAndCharacterDeltasMatchCompleteFormatting() {
        let fixtures = [
            "Read [the docs](https://example.org/a_(b)) now. Keep `foo_bar.swift` intact.",
            "## Result\n**Ready** with _emphasis_ and ~~obsolete~~ corrections.\n",
            "A first sentence.\n```swift\nprivate_code()\n```\nA final sentence.",
            "| Plan | Cost |\n|---|---|\n| Basic | $5 |\n| Pro | $10 |\n",
            "✅ Done. 👩🏽‍💻 Hello &amp; welcome. Use 2.5 GB, -5% and C++.",
            "A mathematical expression: x < 5 and y > 2. Read https://example.org/path."
        ]
        for fixture in fixtures {
            let expected = formatted([fixture]), chars = Array(fixture)
            XCTAssertEqual(formatted(chars.map(String.init)), expected, fixture)
            for split in 0...chars.count {
                XCTAssertEqual(formatted([String(chars[..<split]), String(chars[split...])]), expected,
                               "Split \(split): \(fixture)")
            }
        }
    }

    func testUnfinishedSyntaxNeverLeaksDuringStreaming() {
        for fragment in ["[the docs](https://private.example/path", "`private_identifier", "```swift\nprivate_code()", "~~~json\nprivate_data", "| Secret | Amount |\n| ---", "<script>private_code()"] {
            var formatter = SpokenResponseFormatter(), emitted = ""
            for character in fragment { emitted += formatter.append(String(character)) }
            for secret in ["private", "Secret", "Amount", "https:", "```"] { XCTAssertFalse(emitted.contains(secret), emitted) }
        }
    }

    func testTrailingTokensWaitUntilUnambiguousIncludingDomainAndDecimal() {
        for token in ["example.org", "1234.56", "$1234.56", "v1.2.3"] {
            let chars = Array(token)
            var formatter = SpokenResponseFormatter(), streamed = ""
            streamed += formatter.append("The exact value is ")
            for character in chars.dropLast() {
                streamed += formatter.append(String(character))
                XCTAssertEqual(normalize(streamed), "The exact value is", "Unfinished token escaped: \(streamed)")
            }
            streamed += formatter.append(String(chars.last!))
            streamed += formatter.append(" now. ")
            streamed += formatter.complete()
            XCTAssertTrue(streamed.contains(token), streamed)
            XCTAssertFalse(formatter.usedConservativeFallback)
        }
    }

    func testReferenceLinksIntrawordMarkupAndFollowingParagraphsCannotLoseTail() {
        let fixtures = [
            "Read [the docs][ref].\n\n[ref]: https://example.org\n\nKeep this final explanation.",
            "A*b c*d and A~~removed words~~B.\n\nKeep this final explanation.",
            "First useful sentence. \n\nSecond useful paragraph. \n\nKeep this final explanation."
        ]
        for fixture in fixtures {
            let expected = formatted([fixture])
            XCTAssertTrue(expected.contains("Keep this final explanation."), expected)
            XCTAssertEqual(formatted(fixture.map(String.init)), expected)
            let characters = Array(fixture)
            for split in 0...characters.count {
                XCTAssertEqual(formatted([String(characters[..<split]), String(characters[split...])]), expected)
            }
        }
    }

    func testKeycapsAndMathKeepValuesWhileSuppressingVisualAdornments() {
        let output = formatted(["1️⃣ First. x < 5 and y > 2.\n\n$$\nx = \\frac{a}{b}\n$$\n\nKeep this explanation."])
        XCTAssertTrue(output.contains("1 First"), output)
        XCTAssertFalse(output.contains("\u{20E3}")); XCTAssertFalse(output.contains("\u{FE0F}"))
        XCTAssertTrue(output.contains("x < 5 and y > 2"))
        XCTAssertTrue(output.contains("See the equation in the conversation."))
        XCTAssertFalse(output.contains("\\frac")); XCTAssertTrue(output.contains("Keep this explanation."))
    }

    func testUnexpectedLateSyntaxUsesOneTruthfulCueWithoutReplayOrSilentTailLoss() {
        var formatter = SpokenResponseFormatter()
        let first = formatter.append("A ") + formatter.append("complete first sentence. | Secret | Amount |\n| ---")
        let completion = formatter.complete()
        XCTAssertTrue(first.contains("A complete first sentence."))
        XCTAssertEqual(normalize(completion), "See the rest of the response in the conversation.")
        XCTAssertTrue(formatter.usedConservativeFallback)
        XCTAssertTrue(formatter.complete().isEmpty)
        XCTAssertTrue(formatter.append("Late duplicate").isEmpty)
    }

    func testOnlyExplicitlySupportedSpeechTagsArePreservedAcrossChunkBoundaries() {
        let input = "**Hello** [chuckle] welcome. [clear throat] Keep [ordinary] words."
        func render(_ chunks: [String], tags: Set<String>) -> String {
            var formatter = SpokenResponseFormatter(preservingTags: tags), output = ""
            for chunk in chunks { output += formatter.append(chunk) }
            output += formatter.complete()
            XCTAssertFalse(formatter.usedConservativeFallback)
            return normalize(output)
        }
        let tags: Set<String> = ["[chuckle]", "[clear throat]"]
        let expected = "Hello [chuckle] welcome. [clear throat] Keep ordinary words."
        XCTAssertEqual(render([input], tags: tags), expected)
        XCTAssertEqual(render(input.map(String.init), tags: tags), expected)
        let characters = Array(input)
        for split in 0...characters.count {
            XCTAssertEqual(render([String(characters[..<split]), String(characters[split...])], tags: tags), expected)
        }
        XCTAssertEqual(render([input], tags: []), "Hello chuckle welcome. clear throat Keep ordinary words.")
        XCTAssertFalse(render(["Ordinary speech."], tags: tags).contains("["), "Formatting never injects tags")
    }
}
