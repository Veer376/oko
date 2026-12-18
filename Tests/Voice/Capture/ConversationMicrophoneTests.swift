import Foundation
import XCTest
@testable import Oko

@MainActor
final class ConversationMicrophoneTests: XCTestCase {
    func testPushToTalkPassesStraightThroughToThePlainMicrophone() async throws {
        let plain = MicrophoneFixture(), echoCancelled = MicrophoneFixture()
        let microphone = ConversationMicrophone(plain: plain, echoCancelled: echoCancelled)
        let session = UUID()
        var heard = Data()
        try await microphone.start(sessionID: session) { if case .frames(_, _, _, let pcm) = $0 { heard.append(pcm) } }
        plain.deliver(Self.audio(.loud, seconds: 0.2))
        microphone.halt(sessionID: session)
        let clip = await microphone.stop(sessionID: session)
        XCTAssertEqual(heard, Self.audio(.loud, seconds: 0.2))
        XCTAssertEqual(clip?.frameCount, plain.clip.frameCount)
        XCTAssertEqual([plain.halts, plain.stops], [1, 1])
        XCTAssertEqual(echoCancelled.starts, 0)
    }

    func testTalkingOverTheAnswerBecomesTheNextRecordingWithItsFirstWords() async throws {
        let plain = MicrophoneFixture(), echoCancelled = MicrophoneFixture()
        let microphone = ConversationMicrophone(plain: plain, echoCancelled: echoCancelled)
        var spoken = 0, heard = [Data]()
        microphone.standBy { spoken += 1; heard.append($0) }
        await wait { echoCancelled.starts == 1 }

        // Oko answers for two seconds; what is left of its voice is not a person.
        for _ in 0..<10 { echoCancelled.deliver(Self.audio(.leftover, seconds: 0.2)) }
        XCTAssertEqual(spoken, 0)
        echoCancelled.deliver(Self.audio(.loud, seconds: 0.2))
        echoCancelled.deliver(Self.audio(.loud, seconds: 0.2))
        XCTAssertEqual(spoken, 2, "It reports for as long as the person talks, so a listener that was busy can still act")
        let leftover = Self.audio(.leftover, seconds: 0.2), loud = Self.audio(.loud, seconds: 0.2)
        XCTAssertEqual(heard, [leftover + leftover + leftover + loud, leftover + leftover + leftover + loud + loud],
                       "Each report carries the talking so far, from 0.6 s before it was confirmed")

        let session = UUID()
        var events = [MicrophoneEvent]()
        try await microphone.start(sessionID: session) { events.append($0) }
        XCTAssertEqual(plain.starts, 0, "The open microphone carries on; no second one opens")
        guard events.count == 2, case .captureStarted = events[0], case .frames(let duration, _, _, let opening) = events[1] else {
            return XCTFail("Expected the recording to open with what was already heard")
        }
        // From 0.6 s before the chunk that confirmed the talking, to now.
        XCTAssertEqual(duration, 1.0, accuracy: 0.001)
        XCTAssertEqual(opening, leftover + leftover + leftover + loud + loud)

        echoCancelled.deliver(Self.audio(.loud, seconds: 0.2))
        guard case .frames(let later, _, _, _) = try XCTUnwrap(events.last) else { return XCTFail("Expected frames") }
        XCTAssertEqual(later, 1.2, accuracy: 0.001, "Durations count the recording, not the standby before it")
        XCTAssertEqual(spoken, 2, "A recording is not interrupted by its own speaker")

        // The next answer's standby is asked for at key-up, before the recording has stopped.
        microphone.halt(sessionID: session)
        microphone.standBy { _ in spoken += 1 }
        XCTAssertEqual(echoCancelled.starts, 1)
        // The capture's own clip holds everything since the standby began, plus 0.1 s not yet delivered.
        echoCancelled.clip = Self.clip(Self.audio(.leftover, seconds: 2) + Self.audio(.loud, seconds: 0.6) + Self.audio(.quiet, seconds: 0.1))
        let stopped = await microphone.stop(sessionID: session)
        let clip = try XCTUnwrap(stopped)
        XCTAssertEqual(clip.wav.dropFirst(44), opening + Self.audio(.loud, seconds: 0.2) + Self.audio(.quiet, seconds: 0.1))
        XCTAssertEqual(clip.duration, 1.3, accuracy: 0.001)
        await wait { echoCancelled.starts == 2 }
    }

    func testAnAnswerNobodyInterruptedHandsOverItsLastMoment() async throws {
        let plain = MicrophoneFixture(), echoCancelled = MicrophoneFixture()
        let microphone = ConversationMicrophone(plain: plain, echoCancelled: echoCancelled)
        microphone.standBy { _ in }
        await wait { echoCancelled.starts == 1 }
        var answer = Data()
        for _ in 0..<5 { answer += Self.audio(.leftover, seconds: 0.2); echoCancelled.deliver(Self.audio(.leftover, seconds: 0.2)) }
        var opening = Data()
        try await microphone.start(sessionID: UUID()) { if case .frames(_, _, _, let pcm) = $0 { opening.append(pcm) } }
        XCTAssertEqual(opening, answer.suffix(Int(0.3 * 16_000) * 2))
        XCTAssertEqual(plain.starts, 0)
    }

    func testTalkingThatEndedLongAgoIsNotCarriedIntoTheRecording() async throws {
        let plain = MicrophoneFixture(), echoCancelled = MicrophoneFixture()
        let microphone = ConversationMicrophone(plain: plain, echoCancelled: echoCancelled)
        microphone.standBy { _ in }
        await wait { echoCancelled.starts == 1 }
        echoCancelled.deliver(Self.audio(.loud, seconds: 0.4))
        for _ in 0..<6 { echoCancelled.deliver(Self.audio(.quiet, seconds: 0.2)) }
        var opening = Data()
        try await microphone.start(sessionID: UUID()) { if case .frames(_, _, _, let pcm) = $0 { opening.append(pcm) } }
        XCTAssertEqual(opening.count, Int(0.3 * 16_000) * 2)
    }

    func testStandingDownClosesTheMicrophoneAndTheNextRecordingIsPlain() async throws {
        let plain = MicrophoneFixture(), echoCancelled = MicrophoneFixture()
        let microphone = ConversationMicrophone(plain: plain, echoCancelled: echoCancelled)
        var spoken = 0
        microphone.standBy { _ in spoken += 1 }
        await wait { echoCancelled.starts == 1 }
        echoCancelled.deliver(Self.audio(.leftover, seconds: 0.2))
        microphone.standDown()
        XCTAssertEqual(echoCancelled.aborts, 1)
        echoCancelled.deliver(Self.audio(.loud, seconds: 0.4))
        XCTAssertEqual(spoken, 0)
        try await microphone.start(sessionID: UUID()) { _ in }
        XCTAssertEqual(plain.starts, 1)
    }

    func testAStandbyThatHasHeardNothingYetGivesWayToThePlainMicrophone() async throws {
        let plain = MicrophoneFixture(), echoCancelled = MicrophoneFixture()
        let microphone = ConversationMicrophone(plain: plain, echoCancelled: echoCancelled)
        microphone.standBy { _ in }
        await wait { echoCancelled.starts == 1 }
        try await microphone.start(sessionID: UUID()) { _ in }
        XCTAssertEqual([plain.starts, echoCancelled.aborts], [1, 1], "Two microphones never run at once")
    }

    func testAMicrophoneThatCannotOpenLeavesTheConversationTakingTurns() async throws {
        let plain = MicrophoneFixture(), echoCancelled = MicrophoneFixture()
        echoCancelled.failsToStart = true
        let microphone = ConversationMicrophone(plain: plain, echoCancelled: echoCancelled)
        microphone.standBy { _ in }
        await wait { echoCancelled.starts == 1 }
        await wait { echoCancelled.aborts == 1 }
        try await microphone.start(sessionID: UUID()) { _ in }
        XCTAssertEqual(plain.starts, 1)
    }

    // MARK: Fixtures

    private static func audio(_ loudness: LiveTurnAudio.Loudness, seconds: Double) -> Data {
        LiveTurnAudio.pcm(loudness, seconds: seconds)
    }

    private static func clip(_ pcm: Data) -> AudioClip {
        AudioClip(wav: pcm.withUnsafeBytes(WAVEncoding.wrapPCM16), duration: Double(pcm.count / 2) / 16_000, rms: 0.1, frameCount: pcm.count / 2)
    }

    private func wait(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition never became true", file: file, line: line)
    }
}

/// A microphone that delivers the audio a test hands it, as 16 kHz PCM16 frames.
@MainActor
private final class MicrophoneFixture: VoiceCapturing {
    var starts = 0, halts = 0, stops = 0, aborts = 0
    var failsToStart = false
    var clip = WAVEncoding.encode(ArraySlice(repeating: 0.3, count: 3_200))
    private var session: UUID?
    private var onEvent: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    private var delivered = 0

    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        starts += 1
        if failsToStart { throw MicrophoneError.startFailed }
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
