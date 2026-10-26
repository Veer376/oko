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
        XCTAssertEqual(segmenter.append("A useful sentence.").map(\.text), ["A useful sentence."])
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
        XCTAssertTrue(spoken.contains("a link"))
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
        XCTAssertEqual(spoken, "Please see a link for 2.5 examples.")
    }
}
