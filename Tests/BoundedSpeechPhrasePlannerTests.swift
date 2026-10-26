import XCTest
@testable import MacVoiceCompanion

final class BoundedSpeechPhrasePlannerTests: XCTestCase {
    private func plan(_ text: String) -> [SpeechPhrase] {
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        return segmenter.complete(finalText: text)
    }
    private func assertBounded(_ phrases: [SpeechPhrase], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(phrases.allSatisfy {
            let input = BoundedSpeechPhrasePlanner.inferenceText($0)
            return !input.isEmpty && input.unicodeScalars.count <= 120
        }, file: file, line: line)
    }
    func testWaitsForSentenceInsteadOfTimerFragment() {
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        let prefix = "I can help you compare these options and choose a reliable approach "
        XCTAssertTrue(segmenter.append(prefix).isEmpty)
        XCTAssertNil(segmenter.flushAtWordBoundary())
        XCTAssertTrue(segmenter.append("to keep the voice").isEmpty)
        let phrases = segmenter.complete(finalText: prefix + "to keep the voice connected.")
        XCTAssertEqual(phrases.map(\.text), [prefix + "to keep the voice connected."])
        XCTAssertEqual(phrases.map(\.boundary), [.sentence])
        assertBounded(phrases)
    }
    func testStreamsShortCompleteSentencesButHoldsUnfinishedToken() {
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        XCTAssertTrue(segmenter.append("Yes.").isEmpty)
        XCTAssertEqual(segmenter.append(" I can help ").map(\.text), ["Yes."])
        XCTAssertEqual(segmenter.complete(finalText: "Yes. I can help you.").map(\.text), ["I can help you."])
        XCTAssertTrue(segmenter.complete(finalText: "Yes. I can help you.").isEmpty)
    }
    func testFirstForcedPhraseStartsAt160ScalarsAndRetainsSubstantialTail() {
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        let prefix = String(repeating: "word ", count: 31) // 154 stable scalars after trimming
        XCTAssertTrue(segmenter.append(prefix).isEmpty)
        XCTAssertTrue(segmenter.append("word ").isEmpty) // 159: do not cut too early
        let first = segmenter.append("word ") // 164, not 240
        XCTAssertEqual(first.map(\.boundary), [.forcedContinuation])
        XCTAssertEqual(first.first?.text, String(repeating: "word ", count: 24).trimmingCharacters(in: .whitespaces))
        XCTAssertTrue(segmenter.append(String(repeating: "word ", count: 30)).isEmpty,
                      "Only the initial phrase uses shorter lookahead")
        let finalText = segmenter.sourceText
        let tail = segmenter.complete(finalText: finalText)
        XCTAssertEqual((first + tail).map(\.text).joined(separator: " "), finalText.trimmingCharacters(in: .whitespaces))
        XCTAssertGreaterThanOrEqual(tail.last!.text.unicodeScalars.count, 40)
        assertBounded(first + tail)
    }
    func testCompleteSentencesStillTakePriorityAndDoNotEnableLaterEarlyCuts() {
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        let sentence = segmenter.append("A complete first sentence. ")
        XCTAssertEqual(sentence.map(\.boundary), [.sentence])
        XCTAssertTrue(segmenter.append(String(repeating: "word ", count: 40)).isEmpty)
        let tail = segmenter.complete(finalText: segmenter.sourceText)
        assertBounded(sentence + tail)
    }
    func testEarlierCutStillHoldsUnstableURLsDecimalsAndCode() {
        let prefix = String(repeating: "word ", count: 29)
        for token in ["https://example.org/long/path", "1234567890123456789.5", "```private-code"] {
            var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
            XCTAssertTrue(segmenter.append(prefix + token).isEmpty,
                          "An incomplete token must not satisfy the earlier cut: \(token)")
        }
    }
    func testBoundedLookaheadAndFinalRebalancingPreserveAllWords() {
        let text = Array(repeating: "we keep every word connected", count: 10).joined(separator: " ")
        var streamed = SpeechTextSegmenter(policy: .boundedClauses)
        var parts = [SpeechPhrase]()
        for word in text.split(separator: " ") { parts += streamed.append(String(word) + " ") }
        XCTAssertFalse(parts.isEmpty, "Long answers must stream before completion")
        parts += streamed.complete(finalText: text + " ")
        XCTAssertEqual(parts.map(\.text).joined(separator: " "), text)
        XCTAssertTrue(parts.dropLast().allSatisfy { $0.boundary == .forcedContinuation })
        assertBounded(parts)
        let nearLimit = String(repeating: "word ", count: 24) + "to" // formerly a tiny final tail
        let final = plan(nearLimit)
        XCTAssertEqual(final.map(\.text).joined(separator: " "), nearLimit)
        XCTAssertGreaterThan(final.last!.text.count, 24)
        assertBounded(final)
    }
    func testPrefersSubstantialClauseAndPreservesContinuationPunctuation() {
        let text = "We can compare the available options carefully, while keeping the inference input bounded and all remaining words in their original order for the reply."
        let phrases = plan(text)
        XCTAssertEqual(phrases.first?.boundary, .clause)
        XCTAssertTrue(phrases.first!.text.hasSuffix(","))
        XCTAssertEqual(phrases.map(\.text).joined(separator: " "), text)
        XCTAssertTrue(BoundedSpeechPhrasePlanner.inferenceText(.init(text: "Continue this clause", boundary: .forcedContinuation)).hasSuffix(","))
        XCTAssertEqual(BoundedSpeechPhrasePlanner.inferenceText(.init(text: "A useful clause;", boundary: .clause)), "A useful clause,")
        assertBounded(phrases)
    }
    func testSplitURLsDecimalsAbbreviationsAndCodeFences() {
        let source = "Dr. Smith checked 2.5 examples at https://example.org/docs.\n```swift\nprint(\"secret\")\n```\nThe remaining explanation is spoken clearly."
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        var phrases = [SpeechPhrase]()
        // One-character deltas exercise unstable URL/punctuation/fence prefixes.
        for character in source { phrases += segmenter.append(String(character)) }
        phrases += segmenter.complete(finalText: source)
        let spoken = phrases.map(\.text).joined(separator: " ")
        XCTAssertTrue(spoken.contains("Dr. Smith checked 2.5"))
        XCTAssertTrue(spoken.contains("the link in the conversation"))
        XCTAssertFalse(spoken.contains("https")); XCTAssertFalse(spoken.contains("secret"))
        XCTAssertTrue(spoken.hasSuffix("The remaining explanation is spoken clearly."))
        XCTAssertFalse(phrases.contains { $0.text == "Dr." || $0.text == "2." })
        assertBounded(phrases)
    }
    func testUnicodeAndUnbrokenTokensMatchPythonScalarLimit() {
        for text in [String(repeating: "x", count: 400), String(repeating: "नमस्ते", count: 70), String(repeating: "a\u{0301}", count: 200)] {
            let phrases = plan(text)
            XCTAssertEqual(phrases.map(\.text).joined(), text)
            assertBounded(phrases)
        }
        XCTAssertEqual(plan(" "), [])
        XCTAssertEqual(plan("to").map(\.text), ["to"], "A genuinely short reply is still valid")
    }
    func testStreamedListCleanupKeepsWordsSeparatedAcrossLines() {
        let source = "- First useful item\n- Second useful item\n1. Third useful item"
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        var phrases = [SpeechPhrase]()
        for character in source { phrases += segmenter.append(String(character)) }
        phrases += segmenter.complete(finalText: source)
        let spoken = phrases.map(\.text).joined(separator: " ").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        XCTAssertEqual(spoken, "First useful item Second useful item Step 1. Third useful item")
        assertBounded(phrases)
    }
    func testQuotedSentencesAndMultiplePunctuationKeepTheirEndings() {
        let input = "She said \"keep the voice connected.\" Then asked, \"can you hear me?\""
        let phrases = plan(input)
        XCTAssertEqual(phrases.map(\.text), ["She said \"keep the voice connected.\"", "Then asked, \"can you hear me?\""])
        assertBounded(phrases)
        XCTAssertEqual(plan("Really?! Yes!").map(\.text), ["Really?!", "Yes!"])
    }
    func testCodeOnlyAndInputLimitCannotReplayOrLeakCode() {
        XCTAssertEqual(plan("```swift\nprint(\"private\")\n```").map(\.text), ["See the code in the conversation."])
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        let input = String(repeating: "a useful word ", count: 1000)
        var phrases = segmenter.append(input)
        XCTAssertEqual(segmenter.sourceText.count, SpeechTextSegmenter.maximumInputCharacters)
        phrases += segmenter.complete(finalText: input)
        assertBounded(phrases)
        XCTAssertEqual(phrases.map(\.text).joined(separator: " "), segmenter.sourceText.trimmingCharacters(in: .whitespaces))
        XCTAssertTrue(segmenter.complete(finalText: input).isEmpty)
    }
    func testExactLimitsIncludeAddedPunctuationAndLateFinalSuffixOnce() {
        for length in [118, 119, 120, 121, 239, 240, 241] {
            assertBounded(plan(String(repeating: "a", count: length)))
            assertBounded(plan(String(repeating: "a", count: length - 1) + "."))
        }
        var segmenter = SpeechTextSegmenter(policy: .boundedClauses)
        XCTAssertTrue(segmenter.append("An incomplete streamed prefix ").isEmpty)
        let final = "An incomplete streamed prefix becomes a complete sentence."
        XCTAssertEqual(segmenter.complete(finalText: final).map(\.text), [final])
        XCTAssertTrue(segmenter.complete(finalText: final).isEmpty)
    }
}
