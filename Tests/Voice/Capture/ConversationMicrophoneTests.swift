import Foundation
import XCTest
@testable import Oko

@MainActor
final class ConversationMicrophoneTests: XCTestCase {
    func testPushToTalkPassesStraightThroughToThePlainMicrophone() async throws {
        let plain = MicrophoneFixture(), stream = StreamFixture()
        let microphone = ConversationMicrophone(plain: plain, stream: stream)
        let session = UUID()
        var heard = Data()
        try await microphone.start(sessionID: session) { if case .frames(_, _, _, let pcm, _) = $0 { heard.append(pcm) } }
        plain.deliver(Self.audio(.loud, seconds: 0.2))
        microphone.halt(sessionID: session)
        let clip = await microphone.stop(sessionID: session)
        XCTAssertEqual(heard, Self.audio(.loud, seconds: 0.2))
        XCTAssertEqual(clip?.frameCount, plain.clip.frameCount)
        XCTAssertEqual([plain.halts, plain.stops], [1, 1])
        XCTAssertFalse(stream.calls.contains("open"))
    }

    func testOneMicrophoneStaysOpenThroughAnswersAndTurnsAndLosesNoWords() async throws {
        let plain = MicrophoneFixture(), stream = StreamFixture()
        var captures = [Bool](), echoCancellation = [Bool]()
        let microphone = ConversationMicrophone(plain: plain, stream: stream, onNativeCapture: { captures.append($1) },
                                                onEchoCancellation: { echoCancellation.append($0) })
        var heard = Data()
        microphone.standBy { heard.append($0) }
        XCTAssertEqual(stream.calls, ["open"])
        let answer = Self.audio(.leftover, seconds: 1), talking = Self.audio(.loud, seconds: 0.4)
        stream.deliver(answer)
        stream.deliver(talking)
        XCTAssertEqual(heard, answer + talking)

        // The person has been talking for 0.4 s, and began 0.1 s of quiet earlier.
        microphone.nextRecording(beginsAgo: 0.5)
        let more = Self.audio(.loud, seconds: 0.04)
        stream.deliver(more) // Arrives after the decision, before the recording starts.
        let session = UUID()
        var events = [MicrophoneEvent]()
        try await microphone.start(sessionID: session) { events.append($0) }
        XCTAssertEqual(plain.starts, 0, "No second microphone opens")
        guard events.count == 2, case .captureStarted = events[0], case .frames(let duration, _, _, let opening, _) = events[1] else {
            return XCTFail("Expected the recording to open with the words already spoken")
        }
        XCTAssertEqual(opening, answer.suffix(Int(0.1 * 16_000) * 2) + talking + more)
        XCTAssertEqual(duration, 0.54, accuracy: 0.001)

        heard = Data()
        stream.deliver(Self.audio(.loud, seconds: 0.2))
        guard case .frames(let later, _, _, _, _) = try XCTUnwrap(events.last) else { return XCTFail("Expected frames") }
        XCTAssertEqual(later, 0.74, accuracy: 0.001, "Durations count the recording, not the answer before it")
        XCTAssertTrue(heard.isEmpty, "A recording is not talking over an answer")

        // Its end is the key-up; what comes after belongs to the next answer.
        microphone.halt(sessionID: session)
        microphone.standBy { heard.append($0) }
        stream.deliver(Self.audio(.leftover, seconds: 0.2))
        let stopped = await microphone.stop(sessionID: session)
        XCTAssertEqual(try XCTUnwrap(stopped).wav.dropFirst(44), opening + Self.audio(.loud, seconds: 0.2))
        XCTAssertEqual(heard, Self.audio(.leftover, seconds: 0.2))
        XCTAssertEqual(stream.calls, ["open"], "The next answer is heard by the same microphone, with no gap")
        XCTAssertEqual(captures, [true, false])

        microphone.standDown()
        await wait { stream.calls == ["open", "close"] }
        XCTAssertEqual(echoCancellation, [true, false])
    }

    func testAnAnswerNobodyInterruptedIsNotPartOfTheNextRecording() async throws {
        let stream = StreamFixture()
        let microphone = ConversationMicrophone(plain: MicrophoneFixture(), stream: stream)
        microphone.standBy { _ in }
        stream.deliver(Self.audio(.leftover, seconds: 1))
        microphone.nextRecording(beginsAgo: 0)
        var recorded = Data()
        try await microphone.start(sessionID: UUID()) { if case .frames(_, _, _, let pcm, _) = $0 { recorded.append(pcm) } }
        XCTAssertTrue(recorded.isEmpty, "Oko's last syllables are not the person's first")
        stream.deliver(Self.audio(.loud, seconds: 0.2))
        XCTAssertEqual(recorded, Self.audio(.loud, seconds: 0.2))
    }

    func testARecordingThatStartsBeforeTheMicrophoneIsOpenGetsItsFirstAudioThen() async throws {
        let plain = MicrophoneFixture(), stream = StreamFixture()
        let microphone = ConversationMicrophone(plain: plain, stream: stream)
        microphone.standBy { _ in }
        var events = [MicrophoneEvent]()
        let session = UUID()
        try await microphone.start(sessionID: session) { events.append($0) }
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(plain.starts, 0, "The plain one would hear almost nothing beside it")
        stream.deliver(Self.audio(.loud, seconds: 0.2))
        guard events.count == 2, case .captureStarted = events[0], case .frames = events[1] else { return XCTFail("Expected its first audio") }
    }

    func testARecordingRightAfterStandingDownCarriesOnWithTheOpenMicrophone() async throws {
        let plain = MicrophoneFixture(), stream = StreamFixture()
        let microphone = ConversationMicrophone(plain: plain, stream: stream)
        microphone.standBy { _ in }
        stream.deliver(Self.audio(.leftover, seconds: 0.2))
        microphone.standDown() // Holding the keys leaves the conversation and records at once.
        let session = UUID()
        try await microphone.start(sessionID: session) { _ in }
        try await Task.sleep(for: .seconds(ConversationMicrophone.linger + 0.1))
        XCTAssertEqual(stream.calls, ["open"])
        XCTAssertEqual(plain.starts, 0)
        microphone.abort(sessionID: session)
        await wait { stream.calls == ["open", "close"] }

        try await microphone.start(sessionID: UUID()) { _ in }
        XCTAssertEqual(stream.calls, ["open", "close", "closed"], "It waits for the microphone to be let go")
        XCTAssertEqual(plain.starts, 1)
    }

    func testAnotherOutputDeviceReopensItAtTheNextAnswer() async throws {
        let stream = StreamFixture()
        let microphone = ConversationMicrophone(plain: MicrophoneFixture(), stream: stream)
        microphone.standBy { _ in }
        microphone.standBy { _ in }
        XCTAssertEqual(stream.calls, ["open"])
        stream.route = .init(input: 1, output: 3, echoCancelled: true)
        microphone.standBy { _ in }
        XCTAssertEqual(stream.calls, ["open", "open"])
    }

    func testHeadphonesUseThePlainMicrophoneUntilItTurnsOutToHearOko() {
        let stream = StreamFixture()
        stream.route = .init(input: 1, output: 7, echoCancelled: false)
        var echoCancellation = [Bool]()
        let microphone = ConversationMicrophone(plain: MicrophoneFixture(), stream: stream, onEchoCancellation: { echoCancellation.append($0) })
        microphone.standBy { _ in }
        XCTAssertFalse(microphone.cancelsEcho)
        microphone.hearsOko() // A Bluetooth speaker looks like headphones.
        microphone.standBy { _ in }
        XCTAssertTrue(microphone.cancelsEcho)
        XCTAssertEqual(stream.opened.map(\.echoCancelled), [false, true])
        stream.route = .init(input: 1, output: 8, echoCancelled: false)
        microphone.standBy { _ in }
        XCTAssertFalse(microphone.cancelsEcho, "Another output is judged afresh")
        XCTAssertEqual(echoCancellation, [false, true, false])
    }

    func testAMicrophoneThatIsLostFailsItsRecordingAndLeavesTheConversationTakingTurns() async throws {
        let plain = MicrophoneFixture(), stream = StreamFixture()
        var captures = [Bool]()
        let microphone = ConversationMicrophone(plain: plain, stream: stream, onNativeCapture: { captures.append($1) })
        microphone.standBy { _ in }
        stream.fail()
        try await microphone.start(sessionID: UUID()) { _ in }
        XCTAssertEqual(plain.starts, 1)

        microphone.standBy { _ in }
        XCTAssertEqual(stream.calls, ["open", "closed", "open"], "The next answer tries again")
        stream.deliver(Self.audio(.leftover, seconds: 0.2))
        var failures = 0
        let session = UUID()
        try await microphone.start(sessionID: session) { if case .failure = $0 { failures += 1 } }
        stream.fail()
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(captures, [true, false])
        let clip = await microphone.stop(sessionID: session)
        XCTAssertNil(clip)
    }

    // MARK: Fixtures

    private static func audio(_ loudness: LiveTurnAudio.Loudness, seconds: Double) -> Data {
        LiveTurnAudio.pcm(loudness, seconds: seconds)
    }

    private func wait(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition never became true", file: file, line: line)
    }
}

/// A conversation's stream that delivers the audio a test hands it, and records what it is asked.
@MainActor
private final class StreamFixture: ConversationAudioStreaming {
    var route = ConversationAudioRoute(input: 1, output: 2, echoCancelled: true)
    var calls = [String]()
    var opened = [ConversationAudioRoute]()
    private var onAudio: (@MainActor (Data) -> Void)?
    private var onFailure: (@MainActor () -> Void)?

    func open(_ route: ConversationAudioRoute, onAudio: @escaping @MainActor (Data) -> Void, onFailure: @escaping @MainActor () -> Void) {
        calls.append("open"); opened.append(route); self.onAudio = onAudio; self.onFailure = onFailure
    }
    func close() { calls.append("close"); onAudio = nil; onFailure = nil }
    func closed() async { calls.append("closed") }
    func deliver(_ pcm: Data) { onAudio?(pcm) }
    func fail() { let failed = onFailure; onAudio = nil; onFailure = nil; failed?() }
}

/// A microphone that delivers the audio a test hands it, as 16 kHz PCM16 frames.
@MainActor
private final class MicrophoneFixture: VoiceCapturing {
    var starts = 0, halts = 0, stops = 0, aborts = 0
    var clip = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 3_200))
    private var session: UUID?
    private var onEvent: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    private var delivered = 0

    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        starts += 1
        session = sessionID
        self.onEvent = onEvent
        delivered = 0
    }

    func deliver(_ pcm: Data) {
        delivered += pcm.count
        onEvent?(.frames(duration: Double(delivered / 2) / 16_000, rms: 0.1, hasSignal: true, pcm: pcm))
    }

    func snapshot(lastSeconds: Double?) async -> AudioClip? { clip }
    func halt(sessionID: UUID) { if session == sessionID { halts += 1 } }
    func stop(sessionID: UUID) async -> AudioClip? {
        guard session == sessionID else { return nil }
        stops += 1; session = nil; onEvent = nil
        return clip
    }
    func abort(sessionID: UUID) {
        aborts += 1
        if session == sessionID { session = nil; onEvent = nil }
    }
}
