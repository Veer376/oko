import XCTest
@testable import MacVoiceCompanion

final class SpeechTextSegmenterTests: XCTestCase {
    func testStreamsSentencesBeforeAnswerCompletesWithoutRepeatingTail() {
        var segmenter = SpeechTextSegmenter()
        XCTAssertTrue(segmenter.append("The answer is").isEmpty)
        let first = segmenter.append(" straightforward. Another part")
        XCTAssertEqual(first.map(\.text), ["The answer is straightforward."])
        XCTAssertEqual(segmenter.complete(finalText: "The answer is straightforward. Another part").map(\.text),
                       ["Another part"])
        XCTAssertEqual(segmenter.sourceText, "The answer is straightforward. Another part")
    }

    func testFinalTextAddsOnlyMissingSuffixOrHandlesNoDeltas() {
        var segmenter = SpeechTextSegmenter()
        XCTAssertEqual(segmenter.append("A useful sentence. ").map(\.text), ["A useful sentence."])
        XCTAssertEqual(segmenter.complete(finalText: "A useful sentence. Another one.").map(\.text),
                       ["Another one."])
        var noDeltas = SpeechTextSegmenter()
        XCTAssertEqual(noDeltas.complete(finalText: "Entire response.").map(\.text),
                       ["Entire response."])
    }

    func testAdaptivePartialBufferStopsAtWordBoundary() throws {
        var segmenter = SpeechTextSegmenter()
        _ = segmenter.append("A useful longer phrase with enough words that we can speak before punctuation arrives from the model")
        let phrase = try XCTUnwrap(segmenter.flushAtWordBoundary())
        XCTAssertFalse(phrase.naturalBoundary)
        XCTAssertFalse(phrase.text.hasSuffix("model"))
        let remainder = segmenter.complete(finalText: segmenter.sourceText)
        XCTAssertEqual(([phrase] + remainder).map(\.text).joined(separator: " "), segmenter.sourceText,
                       "Formatting may hold another word, but completion must neither drop nor replay it")
    }

    func testSkipsFencedCodeAndDoesNotSpeakRawURLs() {
        var segmenter = SpeechTextSegmenter()
        let phrases = segmenter.append("A quick example. \n```swift\nprint(\"secret\")\n```\nRead https://example.org now.")
        let tail = segmenter.complete(finalText: segmenter.sourceText)
        let spoken = (phrases + tail).map(\.text).joined(separator: " ")
        XCTAssertFalse(spoken.contains("print"))
        XCTAssertFalse(spoken.contains("https://"))
        XCTAssertTrue(spoken.contains("the link in the conversation"))
    }

    func testPauseCannotFlushIncompleteTableCells() {
        let lead = "Here are the results of the comparison."
        let table = "| Plan | Cost | Details |\n|---|---|---|\n"
        let rowStart = "| Basic | $5 | "
        let unfinished = String(repeating: "unreleased cell text ", count: 10)
        let rowEnd = "|\n"
        let rest = "| Plus | $10 | Extra details |\n\nThe next paragraph is still spoken."
        let source = lead + "\n\n" + table + rowStart + unfinished + rowEnd + rest

        for policy in [SpeechSegmentationPolicy.adaptive, .boundedClauses, .sentences] {
            var segmenter = SpeechTextSegmenter(policy: policy)
            let first = segmenter.append(lead + "\n\n" + table + rowStart + unfinished)
            XCTAssertEqual(first.map(\.text), [lead], "\(policy): prose before the table should stream")
            // Invoke the idle flush directly; wall-clock sleeps are unnecessary.
            XCTAssertNil(segmenter.flushAtWordBoundary(), "\(policy): the unfinished cell must stay buffered")
            XCTAssertTrue(segmenter.append(rowEnd).isEmpty, "\(policy): the table can still grow")
            XCTAssertNil(segmenter.flushAtWordBoundary(), "\(policy): a complete row does not close the table")
            let tail = segmenter.append(rest) + segmenter.complete(finalText: source)
            XCTAssertEqual(tail.map(\.text).joined(separator: " "),
                           "See the table in the conversation. The next paragraph is still spoken.", "\(policy)")
            XCTAssertFalse(segmenter.usedConservativeFallback, "\(policy)")
        }
    }

    func testInputIsBoundedAndCompletionCannotRepeatSentText() {
        var segmenter = SpeechTextSegmenter()
        let big = String(repeating: "word ", count: 4_000)
        let phrases = segmenter.append(big)
        XCTAssertEqual(segmenter.sourceText.count, SpeechTextSegmenter.maximumInputCharacters)
        XCTAssertFalse(phrases.isEmpty)
        _ = segmenter.complete(finalText: big)
        XCTAssertEqual(segmenter.sourceText.count, SpeechTextSegmenter.maximumInputCharacters)
    }

    func testURLsAndDecimalPointsDoNotSplitSpeechMidToken() {
        var segmenter = SpeechTextSegmenter()
        let first = segmenter.append("Please see https://example.com/docs for 2.5 examples.")
        let rest = segmenter.complete(finalText: segmenter.sourceText)
        let spoken = (first + rest).map(\.text).joined(separator: " ")
        XCTAssertEqual(spoken, "Please see the link in the conversation for 2.5 examples.")
    }

    func testSharedFormattingKeepsRawSourceAndStableWordsAcrossPolicies() {
        let source = "## Answer\n\n**Keep** `foo_bar.swift` and 2.5 GB.\n\n```swift\nprivate_code()\n```\n\nThe final explanation.\n"
        for policy in [SpeechSegmentationPolicy.adaptive, .boundedClauses] {
            var segmenter = SpeechTextSegmenter(policy: policy), phrases = [SpeechPhrase]()
            for character in source { phrases += segmenter.append(String(character)) }
            phrases += segmenter.complete(finalText: source)
            let output = phrases.map(\.text).joined(separator: " ")
            for value in ["Answer", "Keep the foo bar Swift file and 2.5 GB.", "See the code in the conversation.", "The final explanation."] {
                XCTAssertTrue(output.contains(value), output)
            }
            XCTAssertFalse(output.contains("private_code")); XCTAssertFalse(output.contains("**"))
            XCTAssertEqual(segmenter.sourceText, source)
            XCTAssertTrue(segmenter.complete(finalText: source).isEmpty)
            XCTAssertTrue(segmenter.append("Late text").isEmpty)
            if policy == .boundedClauses {
                XCTAssertTrue(phrases.allSatisfy { BoundedSpeechPhrasePlanner.inferenceText($0).unicodeScalars.count <= 120 })
            }
        }
    }

    func testFinalOnlyAndStreamingHaveEquivalentWordsForBothPolicies() {
        let fixtures = [
            "Read [the docs](https://example.org/path) and `foo_bar.swift`.\n",
            "| Plan | Cost |\n|---|---|\n| Basic | $5 |\n| Pro | $10 |\n",
            "A first sentence.\n\n~~~json\nprivate_data\n~~~\n\n✅ Done. 🎉 Great!\n"
        ]
        func normalized(_ phrases: [SpeechPhrase]) -> String {
            phrases.map(\.text).joined(separator: " ").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for fixture in fixtures {
            for policy in [SpeechSegmentationPolicy.adaptive, .boundedClauses] {
                var final = SpeechTextSegmenter(policy: policy), streamed = SpeechTextSegmenter(policy: policy)
                let expected = normalized(final.complete(finalText: fixture))
                var phrases = [SpeechPhrase]()
                for character in fixture { phrases += streamed.append(String(character)) }
                phrases += streamed.complete(finalText: fixture)
                XCTAssertEqual(normalized(phrases), expected, "\(policy): \(fixture)")
            }
        }
    }

    func testBudgetEndingInsideCodeEmitsOneCueAndCannotReplay() {
        for policy in [SpeechSegmentationPolicy.adaptive, .boundedClauses] {
            var segmenter = SpeechTextSegmenter(policy: policy)
            let source = "```swift\n" + String(repeating: "private_data ", count: 1000)
            let phrases = segmenter.append(source) + segmenter.complete(finalText: source)
            XCTAssertEqual(segmenter.sourceText.count, SpeechTextSegmenter.maximumInputCharacters)
            XCTAssertEqual(phrases.map(\.text).joined(separator: " "), "See the code in the conversation.")
            XCTAssertTrue(segmenter.complete(finalText: source).isEmpty)
        }
    }
}
