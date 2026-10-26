import Foundation
import XCTest
@testable import MacVoiceCompanion

final class ConversationSpeechPolicyTests: XCTestCase {
    func testSilencingPreventsDelayedNarrationButPreservesTranscriptIdentity() {
        var policy = ConversationSpeechPolicy()
        let invocation = UUID(), voice = CodexSubmissionIdentity(id: UUID(), origin: .voice(invocation))
        policy.voiceInvoked(invocation); policy.start(voice); policy.silence()
        XCTAssertNil(policy.target)
        XCTAssertEqual(policy.latestVoice, invocation)
        XCTAssertFalse(policy.canStart(voice, microphoneBlocked: false))
        policy.voiceInvoked(UUID())
        XCTAssertTrue(policy.canStart(.init(id: UUID(), origin: .voice(policy.latestVoice!)), microphoneBlocked: false))
    }
    func testVoiceOriginAndMicrophoneGateIgnorePresentation() {
        var policy = ConversationSpeechPolicy()
        let invocation = UUID(), request = UUID()
        policy.voiceInvoked(invocation)
        let voice = CodexSubmissionIdentity(id: request, origin: .voice(invocation))
        XCTAssertFalse(policy.canStart(voice, microphoneBlocked: true))
        XCTAssertFalse(policy.canStart(.init(id: UUID(), origin: .composer), microphoneBlocked: false))
        XCTAssertTrue(policy.canStart(voice, microphoneBlocked: false))
        policy.start(voice)
        XCTAssertTrue(policy.accepts(voice))
        XCTAssertFalse(policy.accepts(.init(id: UUID(), origin: .voice(invocation))))
    }
    func testNewHoldRejectsQueuedOldVoiceAndOldCallbacks() {
        var policy = ConversationSpeechPolicy()
        let old = UUID(), latest = UUID()
        let first = CodexSubmissionIdentity(id: UUID(), origin: .voice(old))
        policy.voiceInvoked(old); policy.start(first)
        policy.voiceInvoked(latest)
        XCTAssertNil(policy.target)
        XCTAssertFalse(policy.accepts(first))
        XCTAssertFalse(policy.canStart(first, microphoneBlocked: false))
        XCTAssertTrue(policy.canStart(.init(id: UUID(), origin: .voice(latest)), microphoneBlocked: false))
    }
    func testManualPlaybackReplacesAutomaticTargetAndEndClearsOnlyPlayback() {
        var policy = ConversationSpeechPolicy()
        let invocation = UUID(), voice = CodexSubmissionIdentity(id: UUID(), origin: .voice(invocation))
        policy.voiceInvoked(invocation); policy.start(voice)
        policy.selectManual("reply")
        XCTAssertEqual(policy.target, .manual("reply"))
        XCTAssertFalse(policy.accepts(voice))
        policy.end()
        XCTAssertNil(policy.target)
        XCTAssertEqual(policy.latestVoice, invocation)
    }
}
