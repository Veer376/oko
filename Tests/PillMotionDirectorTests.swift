import XCTest
@testable import MacVoiceCompanion

@MainActor
final class PillMotionDirectorTests: XCTestCase {
    private let start: TimeInterval = 100

    func testExactlyFourApprovedPhases() {
        XCTAssertEqual(PillPhase.allCases, [.idle, .listening, .speaking, .error])
    }

    func testIdleTwoRoundEyesBlinkWithWhiteUnbrokenBorder() {
        let director = PillMotionDirector()
        let pose = director.channels(at: start)
        let eyes = PillEyeResolver.eyes(pose: pose, at: start, reduceMotion: true)
        XCTAssertEqual(director.phase, .idle)
        XCTAssertEqual(eyes.count, 4) // Two persistent pairs overlap.
        XCTAssertEqual(eyes[0], eyes[1])
        XCTAssertEqual(eyes[2], eyes[3])
        XCTAssertEqual(eyes[0].width, 6, accuracy: 0.00001)
        XCTAssertEqual(eyes[0].height, 6, accuracy: 0.00001)
        XCTAssertEqual(pose.border, .white)
        XCTAssertEqual(pose.signalBreak, 0)
        XCTAssertEqual(PillEyeResolver.blinkFactor(at: 4), 1)
        XCTAssertLessThan(PillEyeResolver.blinkFactor(at: 0.23), 0.11)
    }

    func testListeningKeepsTwoAttentiveEyesNotFourBars() {
        let director = PillMotionDirector()
        director.setPhase(.listening, at: start)
        let pose = director.channels(at: start + 0.3)
        XCTAssertEqual(pose.speakingMorph, 0)
        XCTAssertEqual(pose.attention, 1)
        XCTAssertEqual(pose.border, .white)
        let quiet = PillEyeResolver.eyes(pose: pose, at: start + 0.3, signal: 0)
        let loud = PillEyeResolver.eyes(pose: pose, at: start + 0.3, signal: 1)
        XCTAssertEqual(quiet[0].x, quiet[1].x)
        XCTAssertEqual(quiet[2].x, quiet[3].x)
        XCTAssertGreaterThan(quiet[0].height, 6)
        XCTAssertNotEqual(quiet[0].height, loud[0].height)
    }

    func testSpeakingFastHorizontalStretchBeforeSidewaysDivisionIntoFourPills() {
        let director = PillMotionDirector()
        director.setPhase(.speaking, at: start)
        let mid = PillEyeResolver.eyes(pose: director.channels(at: start + 0.22),
                                        at: start + 0.22, reduceMotion: true)
        XCTAssertGreaterThan(mid[0].width, 6)
        XCTAssertEqual(mid[0].x, mid[1].x, accuracy: 0.5)
        let final = PillEyeResolver.eyes(pose: director.channels(at: start + 0.49),
                                          at: start + 0.49, reduceMotion: true)
        XCTAssertEqual(final.count, 4)
        XCTAssertEqual(final[0].width, 4.3, accuracy: 0.00001)
        XCTAssertGreaterThan(final[1].x, final[0].x)
        XCTAssertGreaterThan(final[1].height, final[0].height)
        XCTAssertEqual(final[1].height, 15, accuracy: 0.00001)
    }

    func testListeningSpeakingIdleWithoutInsertedState() {
        let director = PillMotionDirector()
        director.setPhase(.listening, at: start)
        XCTAssertEqual(director.phase, .listening)
        director.setPhase(.speaking, at: start + 0.3)
        XCTAssertEqual(director.phase, .speaking)
        let speaking = director.channels(at: start + 0.8)
        XCTAssertEqual(speaking.speakingMorph, 1)
        XCTAssertEqual(speaking.attention, 0)
        director.setPhase(.idle, at: start + 0.8)
        let recovered = director.channels(at: start + 1.2)
        XCTAssertEqual(director.phase, .idle)
        XCTAssertEqual(recovered.speakingMorph, 0)
        XCTAssertEqual(recovered.attention, 0)
        XCTAssertEqual(recovered.border, .white)
    }

    func testErrorSignalBreakHasRedBorderAndCompressedEyes() {
        let director = PillMotionDirector()
        director.setPhase(.error, at: start)
        let half = director.channels(at: start + 0.12)
        XCTAssertGreaterThan(half.signalBreak, 0)
        XCTAssertLessThan(half.signalBreak, 1)
        XCTAssertLessThan(half.border.green, PillRGB.white.green)
        let done = director.channels(at: start + 0.25)
        XCTAssertEqual(done.border, .errorRed)
        XCTAssertEqual(done.signalBreak, 1)
        XCTAssertEqual(done.errorDecoration, 1)
        XCTAssertLessThan(done.eyeOpenness, 0.5)
        XCTAssertEqual(done.speakingMorph, 0)
    }

    func testErrorInterruptsSpeakingAndRecoversContinuously() {
        let director = PillMotionDirector()
        director.setPhase(.speaking, at: start)
        let before = director.channels(at: start + 0.19)
        director.setPhase(.error, at: start + 0.19)
        XCTAssertEqual(director.channels(at: start + 0.19), before)
        let during = director.channels(at: start + 0.24)
        XCTAssertGreaterThan(during.speakingMorph, 0)
        XCTAssertGreaterThan(during.signalBreak, 0)
        let beforeRecovery = director.channels(at: start + 0.26)
        director.setPhase(.idle, at: start + 0.26)
        XCTAssertEqual(director.channels(at: start + 0.26), beforeRecovery)
        let recovered = director.channels(at: start + 0.6)
        XCTAssertEqual(recovered, .target(for: .idle))
    }

    func testRetargetingFromMidTransitionPreservesEveryVisualChannel() {
        let director = PillMotionDirector()
        director.setPhase(.speaking, at: start)
        let first = director.channels(at: start + 0.19)
        director.setPhase(.listening, at: start + 0.19)
        XCTAssertEqual(director.channels(at: start + 0.19), first)
        let second = director.channels(at: start + 0.24)
        director.setPhase(.error, at: start + 0.24)
        XCTAssertEqual(director.channels(at: start + 0.24), second)
        XCTAssertEqual(director.channels(at: start + 0.5), .target(for: .error))
    }

    func testReducedMotionShowsFinalStateWithoutBlink() {
        let director = PillMotionDirector()
        director.setPhase(.speaking, at: start)
        XCTAssertEqual(director.channels(at: start, reduceMotion: true).speakingMorph, 1)
        XCTAssertEqual(PillEyeResolver.blinkFactor(at: 0.23, reduceMotion: true), 1)
    }

    func testRepeatStateDoesNotRestartOrChangePhaseTime() {
        let director = PillMotionDirector()
        director.setPhase(.speaking, at: start)
        let halfway = director.channels(at: start + 0.22)
        director.setPhase(.speaking, at: start + 0.22)
        XCTAssertEqual(director.channels(at: start + 0.22), halfway)
        XCTAssertEqual(director.channels(at: start + 0.5).speakingMorph, 1)
    }
}
