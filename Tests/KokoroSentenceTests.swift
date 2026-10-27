import Foundation
import XCTest
@testable import MacVoiceCompanion

final class KokoroSentenceTests: XCTestCase {
    // Regression from the reported Firecrawl response, not a factual fixture.
    static let sentences = [
        "Firecrawl is the web engine built specifically for AI agents, turning messy websites, raw JavaScript, and dynamic documents into clean, LLM-ready markdown.",
        "As detailed in this announcement, they just closed a massive $75M Series B led by Smash Capital, joined by Y Combinator, Altos, and Nexus.",
        "They're using this capital to launch Alexandria—a comprehensive data layer uniting curated developer and research indexes with the live web, and directly compensating publishers when AI taps their knowledge!"
    ]
    static let paragraph = sentences.joined(separator: " ")

    func testEverySingleSplitAndCharacterStreamPreserveWholeFirecrawlSentences() {
        let chars = Array(Self.paragraph)
        var cases = [[Self.paragraph], chars.map(String.init)]
        for index in chars.indices {
            cases.append([String(chars[..<index]), String(chars[index...])])
        }
        for deltas in cases {
            var segmenter = SpeechTextSegmenter(policy: .sentences)
            var phrases = [SpeechPhrase]()
            for delta in deltas { phrases += segmenter.append(delta) }
            phrases += segmenter.complete(finalText: Self.paragraph)
            XCTAssertEqual(phrases.map(\.text), Self.sentences)
            XCTAssertTrue(phrases.allSatisfy { $0.boundary == .sentence })
            XCTAssertTrue(segmenter.complete(finalText: Self.paragraph).isEmpty)
        }
    }

    func testNoCommaNewlineOrLengthCutEvenAfter240Scalars() {
        var segmenter = SpeechTextSegmenter(policy: .sentences)
        let text = "We list alpha, beta, and gamma; then explain why: " + String(repeating: "a connected explanation ", count: 20)
        XCTAssertTrue(segmenter.append(text).isEmpty)
        XCTAssertNil(segmenter.flushAtWordBoundary())
        let final = segmenter.complete(finalText: text)
        XCTAssertEqual(final.map(\.text), [text.trimmingCharacters(in: .whitespaces)])
        XCTAssertEqual(final.map(\.boundary), [.final])
    }

    func testStreamsFirstSentenceBeforeCompletionAndReconcilesFinalSuffixOnce() {
        var segmenter = SpeechTextSegmenter(policy: .sentences)
        XCTAssertEqual(segmenter.append(Self.sentences[0] + " Next ").map(\.text), [Self.sentences[0]])
        XCTAssertEqual(segmenter.complete(finalText: Self.sentences[0] + " Next answer.").map(\.text), ["Next answer."])
        XCTAssertTrue(segmenter.complete(finalText: "Different revised final.").isEmpty)
    }

    func testNumbersAbbreviationsQuotesAndFormattingKeepSentenceBoundaries() {
        let source = "Dr. Smith checked 2.5 GB and v1.2.3. She said \"keep developer and research indexes together!\" Then read **the result**."
        var segmenter = SpeechTextSegmenter(policy: .sentences)
        var phrases = [SpeechPhrase]()
        for ch in source { phrases += segmenter.append(String(ch)) }
        phrases += segmenter.complete(finalText: source)
        XCTAssertEqual(phrases.map(\.text), ["Dr. Smith checked 2.5 GB and v1.2.3.", "She said \"keep developer and research indexes together!\"", "Then read the result."])
    }

    func testFinalOnlyAndMissingPunctuationRemainIntactWithoutInventedComma() {
        var segmenter = SpeechTextSegmenter(policy: .sentences)
        let text = "Keep developer and research indexes together"
        XCTAssertEqual(segmenter.complete(finalText: text).map(\.text), [text])
        var empty = SpeechTextSegmenter(policy: .sentences)
        XCTAssertTrue(empty.complete(finalText: " ").isEmpty)
    }

    func testTurnBudgetDoesNotFlushAnArtificiallyTruncatedSentence() {
        let source = "First complete sentence. " + String(repeating: "unbroken explanation ", count: 400)
        for streaming in [false, true] {
            var segmenter = SpeechTextSegmenter(policy: .sentences)
            var phrases = [SpeechPhrase]()
            if streaming { for ch in source { phrases += segmenter.append(String(ch)) } }
            phrases += segmenter.complete(finalText: source)
            XCTAssertEqual(phrases.map(\.text), ["First complete sentence."])
            XCTAssertEqual(segmenter.sourceText.count, SpeechTextSegmenter.maximumInputCharacters)
        }
    }

    @MainActor
    func testCoordinatorWaitsForSentenceAndCancellationDiscardsPendingSentenceAndLateAudio() async {
        let provider = SentenceProviderFixture()
        let speech = SpeechCoordinator(makeProvider: { provider }, makePlayer: { _, _ in
            XCTFail("Cancelled/empty audio cannot create a player")
            return SentencePlayerFixture()
        }, onPlaying: { _ in }, onWarning: { warning in XCTAssertNil(warning) })
        speech.begin()
        for _ in 0..<100 { if provider.connected { break }; await Task.yield() }
        speech.receive(delta: "Keep developer and ")
        XCTAssertTrue(provider.sent.isEmpty)
        speech.receive(delta: "research indexes together. More text ")
        for _ in 0..<100 { if !provider.sent.isEmpty { break }; await Task.yield() }
        XCTAssertEqual(provider.sent.map(\.text), ["Keep developer and research indexes together."])
        speech.cancel()
        await provider.audio?(Data(repeating: 0, count: 4800))
        speech.complete(finalText: "Old pending sentence must not replay.")
        XCTAssertEqual(provider.sent.count, 1)
        XCTAssertTrue(provider.cancelled)
        XCTAssertFalse(speech.isBusy)
    }
}

@MainActor
private final class SentenceProviderFixture: SpeechStreamingProvider, SpeechTextSession {
    var segmentationPolicy: SpeechSegmentationPolicy { .sentences }
    var firstAudioTimeout: Double? { nil }
    var connected = false
    var cancelled = false
    var sent = [SpeechPhrase]()
    var audio: (@MainActor (Data) async -> Void)?
    func connect(onAudio: @escaping @MainActor (Data) async -> Void, onFinished: @escaping @MainActor () -> Void,
                 onFailure: @escaping @MainActor (SpeechFailure) -> Void) async throws -> any SpeechTextSession {
        audio = onAudio; connected = true; return self
    }
    func send(_ phrase: SpeechPhrase, flush: Bool) async throws { sent.append(phrase) }
    func finish() async throws {}
    func cancel() { cancelled = true }
}

@MainActor
private final class SentencePlayerFixture: SpeechAudioPlaying {
    func appendPCM(_ bytes: Data) async throws { XCTFail("Unexpected audio") }
    func finish() throws {}
    func stop() {}
}
