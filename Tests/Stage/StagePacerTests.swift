import AVFoundation
import XCTest
@testable import Oko

@MainActor
final class StagePacerTests: XCTestCase {
    /// Deterministic virtual clock for zero-flakiness offline pacing tests.
    private final class MockClock: StageClock {
        final class Entry: StageTimerToken {
            let fireAt: Double
            let action: @MainActor () -> Void
            var cancelled = false
            init(fireAt: Double, action: @escaping @MainActor () -> Void) {
                self.fireAt = fireAt
                self.action = action
            }
            func cancel() { cancelled = true }
        }

        private(set) var now: Double = 0
        private var entries: [Entry] = []

        @discardableResult
        func schedule(after seconds: Double, action: @escaping @MainActor () -> Void) -> any StageTimerToken {
            let entry = Entry(fireAt: now + max(0, seconds), action: action)
            entries.append(entry)
            return entry
        }

        func advance(by delta: Double) {
            let target = now + max(0, delta)
            while true {
                let nextIndex = entries.indices
                    .filter { !entries[$0].cancelled && entries[$0].fireAt <= target + 1e-9 }
                    .min { entries[$0].fireAt < entries[$1].fireAt }
                guard let idx = nextIndex else { break }
                let entry = entries.remove(at: idx)
                now = max(now, entry.fireAt)
                entry.action()
            }
            now = target
        }
    }

    private func parseActions(_ score: String) throws -> [OkoAction] {
        try OkoActionParser.parse(score).get()
    }

    // Who draws a mark is decided by its ends: a name ("canvas.part") goes to the canvas, numbers go to the pen.
    func testMarksThatNameACanvasGoToTheCanvasAndUnplaceableMarksAreReported() throws {
        let pacer = StagePacer(clock: MockClock())
        var toCanvas: [String] = [], toPen: [ReleasedStageMark] = [], notDrawn: [String] = [], beats: [Int] = []
        pacer.onEmitCanvasStatement = { toCanvas.append($0.actionName) }
        pacer.onEmitMark = { toPen.append($0) }
        pacer.onMarkNotDrawn = { notDrawn.append($0) }
        pacer.onBeatReached = { beats.append($0) }

        pacer.beginTurn(speechActive: true)
        let actions = try parseActions("""
            say("Gold over six months.")
            ring(at: "gold.price:Dec", label: "Today")
            dot(at: "gold.price:Oct", label: "Peak")
            highlight(at: "gold.price:Nov")
            highlight(from: "gold.price:Oct", to: "gold.price:Dec")
            line(on: "gold.price", y: 3000, label: "You bought")
            ring(x: 100, y: 120, w: 200, h: 80, label: "On screen")
            ring(label: "Nowhere")
            """)
        //                    say    ring(at) dot(at) hl(at) hl(from,to) line(on) ring(x,y) ring()
        XCTAssertEqual(actions.map(StagePacer.isCanvasAction), [false, true, true, true, true, true, false, false])
        for action in actions { pacer.receive(action) }
        pacer.onBeatStarted(0, estimatedDuration: 2.0)

        XCTAssertEqual(toCanvas, ["ring", "dot", "highlight", "highlight", "line"])
        XCTAssertEqual(notDrawn, ["ring"], "A mark with no place is reported, not dropped unseen")
        XCTAssertEqual(beats, [0], "Canvases hear each beat once, to dim their own marks")
        XCTAssertTrue(toPen.count <= 1, "Only the screen ring is left for the pen")
    }

    func testAudioDrivenBeatSyncStaggersMarksAndAppliesBeatTTLDimming() throws {
        let clock = MockClock()
        let pacer = StagePacer(clock: clock)

        var enqueuedSpeech: [(Int, String)] = []
        var emitted: [ReleasedStageMark] = []
        var opacities: [(Int, Double)] = []
        var clears: [Double] = []

        pacer.onEnqueueSpeechBeat = { enqueuedSpeech.append(($0, $1)) }
        pacer.onEmitMark = { emitted.append($0) }
        pacer.onUpdateBeatOpacity = { opacities.append(($0, $1)) }
        pacer.onClearMarks = { clears.append($0) }

        pacer.beginTurn(speechActive: true)
        let actions = try parseActions("""
            say("Beat zero.")
            ring(x: 100, y: 120, w: 200, h: 80, label: "A")
            arrow(from: [200, 200], to: [450, 350])
            say("Beat one.")
            frame(x: 300, y: 300, w: 250, h: 120, label: "B")
            say("Beat two.")
            dot(x: 800, y: 100, label: "C")
            say("Beat three.")
            clear()
            ring(x: 400, y: 400, w: 100, h: 60)
            """)
        for action in actions { pacer.receive(action) }

        XCTAssertEqual(enqueuedSpeech.map(\.0), [0, 1, 2, 3])
        XCTAssertTrue(emitted.isEmpty)

        pacer.onBeatStarted(0, estimatedDuration: 2.0)
        clock.advance(by: 0.25)
        XCTAssertEqual(emitted.count, 1)
        XCTAssertEqual(emitted[0].beat, 0)
        if case .ring(_, _, _, _, let label) = emitted[0].mark {
            XCTAssertEqual(label, "A")
        } else { XCTFail("Expected ring mark") }

        clock.advance(by: 1.0)
        XCTAssertEqual(emitted.count, 2)
        XCTAssertEqual(emitted[1].beat, 0)
        if case .arrow = emitted[1].mark {} else { XCTFail("Expected arrow mark") }

        pacer.onBeatStarted(1, estimatedDuration: 1.5)
        pacer.onBeatStarted(2, estimatedDuration: 1.5)
        pacer.onBeatStarted(3, estimatedDuration: 1.5)
        clock.advance(by: 2.0)

        XCTAssertTrue(opacities.contains { $0.0 == 0 && abs($0.1 - 0.84) < 0.001 })
        XCTAssertTrue(opacities.contains { $0.0 == 0 && abs($0.1 - 0.34) < 0.001 })
        XCTAssertTrue(opacities.contains { $0.0 == 0 && abs($0.1 - 0.0) < 0.001 })
        XCTAssertEqual(clears.count, 1, "clear() in beat 3 should trigger onClearMarks")
    }

    func testSpokenBeatFollowsTheVoiceAndEndsWithIt() throws {
        let clock = MockClock()
        let pacer = StagePacer(clock: clock)
        var spoken: [Int?] = []
        pacer.onSpokenBeatChanged = { spoken.append($0) }
        let answer = try parseActions("""
            canvas(id: "c", title: "Before any sentence")
            say("First sentence.")
            card(on: "c", text: "One")
            say("Second sentence.")
            card(on: "c", text: "Two")
            """)

        // Spoken: each sentence is reported as the player starts it, and nil when speech ends.
        pacer.beginTurn(speechActive: true)
        for action in answer { pacer.receive(action) }
        clock.advance(by: 0.1) // the silent beat that holds the canvas written before the first say()
        XCTAssertEqual(spoken, [], "What comes before the first sentence is not spoken")
        pacer.onBeatStarted(1, estimatedDuration: 1.0)
        pacer.onBeatStarted(1, estimatedDuration: 1.0)
        XCTAssertEqual(spoken, [1], "A sentence is reported once")
        pacer.onBeatStarted(2, estimatedDuration: 1.0)
        pacer.speechEnded()
        pacer.speechEnded()
        XCTAssertEqual(spoken, [1, 2, nil])

        // Stopped mid-sentence: nothing is being spoken any more.
        spoken = []
        pacer.beginTurn(speechActive: true)
        for action in answer { pacer.receive(action) }
        pacer.onBeatStarted(1, estimatedDuration: 1.0)
        pacer.stop()
        XCTAssertEqual(spoken, [1, nil])

        // Speech fails mid-answer: the rest is paced silently and lights nothing.
        spoken = []
        pacer.beginTurn(speechActive: true)
        for action in answer { pacer.receive(action) }
        pacer.onBeatStarted(1, estimatedDuration: 1.0)
        pacer.fallbackToReadingClock()
        clock.advance(by: 10)
        XCTAssertEqual(spoken, [1, nil])

        // A silent answer never reports a spoken sentence.
        spoken = []
        pacer.beginTurn(speechActive: false)
        for action in answer { pacer.receive(action) }
        clock.advance(by: 10)
        pacer.speechEnded()
        XCTAssertEqual(spoken, [])

        // A new answer starts with nothing spoken, even if the last one never ended.
        pacer.beginTurn(speechActive: true)
        for action in answer { pacer.receive(action) }
        pacer.onBeatStarted(1, estimatedDuration: 1.0)
        spoken = []
        pacer.beginTurn(speechActive: true)
        XCTAssertEqual(spoken, [nil])
    }

    func testSilentFallbackReadingClockAndReducedMotion() throws {
        let clock = MockClock()
        let pacer = StagePacer(clock: clock)
        var emitted: [ReleasedStageMark] = []
        pacer.onEmitMark = { emitted.append($0) }

        pacer.beginTurn(speechActive: false, reducedMotion: true)
        for action in try parseActions("""
            say("First beat in silent composer mode.")
            ring(x: 100, y: 100, w: 180, h: 80)
            say("Second beat follows automatically.")
            dot(x: 600, y: 200, label: "Next")
            """) {
            pacer.receive(action)
        }

        clock.advance(by: 0.3)
        XCTAssertEqual(emitted.count, 1)
        XCTAssertEqual(emitted[0].drawDuration, StagePacer.reducedMotionDrawDuration, accuracy: 0.001)

        clock.advance(by: 3.0)
        XCTAssertEqual(emitted.count, 2)
        XCTAssertEqual(emitted[1].beat, 1)
    }

    func testScrollInvalidationAndBargeInStopPreventGhostStrokes() throws {
        let clock = MockClock()
        let pacer = StagePacer(clock: clock)
        var emitted: [ReleasedStageMark] = []
        var clears: [Double] = []
        pacer.onEmitMark = { emitted.append($0) }
        pacer.onClearMarks = { clears.append($0) }

        pacer.beginTurn(speechActive: true)
        for action in try parseActions("""
            say("Beat zero.")
            ring(x: 100, y: 100, w: 120, h: 60)
            say("Beat one.")
            frame(x: 200, y: 200, w: 200, h: 100)
            """) {
            pacer.receive(action)
        }

        pacer.markSnapshotStale()
        XCTAssertEqual(clears.count, 1)
        pacer.onBeatStarted(0, estimatedDuration: 1.5)
        pacer.onBeatStarted(1, estimatedDuration: 1.5)
        clock.advance(by: 5.0)
        XCTAssertTrue(emitted.isEmpty, "Stale snapshot must never emit ghost strokes")

        pacer.beginTurn(speechActive: true)
        for action in try parseActions("""
            say("Beat zero.")
            ring(x: 100, y: 100, w: 120, h: 60)
            arrow(from: [100, 100], to: [300, 300])
            """) {
            pacer.receive(action)
        }
        pacer.onBeatStarted(0, estimatedDuration: 2.0)
        pacer.stop()
        clock.advance(by: 5.0)
        XCTAssertTrue(emitted.isEmpty, "Barge-in stop must cancel scheduled staggered marks")
    }

    func testStreamingPCMPlayerOfflineEngineFiresBeatBoundariesAtExactFrames() async throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: StreamingPCMPlayer.sampleRate, channels: 1, interleaved: false)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)

        var startedBeats: [(Int, Double)] = []
        var updatedDurations: [(Int, Double)] = []

        let player = StreamingPCMPlayer(
            gain: 1,
            engine: engine,
            onPlaying: { _ in },
            onFailure: { XCTFail("Unexpected playback failure: \($0)") }
        )
        player.observeBeats(
            onStarted: { startedBeats.append(($0, $1)) },
            onDurationUpdated: { updatedDurations.append(($0, $1)) }
        )

        player.markBeatStart(0, estimatedDuration: 1.5)
        try await player.appendPCM(Data(repeating: 0, count: 2400 * 2))

        player.markBeatStart(1, estimatedDuration: 1.8)
        try await player.appendPCM(Data(repeating: 0, count: 2400 * 2))
        try player.finish()

        XCTAssertEqual(startedBeats.map(\.0), [0])
        XCTAssertTrue(updatedDurations.contains { $0.0 == 0 && abs($0.1 - 0.1) < 0.01 })
        XCTAssertTrue(updatedDurations.contains { $0.0 == 1 && abs($0.1 - 0.1) < 0.01 })

        let out = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
        _ = try engine.renderOffline(2400, to: out)
        _ = try engine.renderOffline(2400, to: out)

        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(startedBeats.map(\.0), [0, 1])
        player.stop()
    }

    func testPointCursorIsTheOnlyPointingCall() throws {
        let retired = try parseActions("""
            point(x: 640, y: 180, label: "Old")
            point_on_screen(x: 640, y: 180, label: "Old")
            """)
        XCTAssertTrue(retired.compactMap(StageMark.init(action:)).isEmpty, "The two earlier names draw nothing")
        XCTAssertNil(OkoActionKind(rawValue: "point"))
        XCTAssertNil(OkoActionKind(rawValue: "point_on_screen"))
        XCTAssertEqual(OkoActionKind.pointCursor.rawValue, "point_cursor")
    }

    func testParsesCursorPointHighlightAndLineActions() throws {
        let actions = try parseActions("""
            point_cursor(x: 240, y: 310, label: "Run")
            dot(x: 640, y: 180, label: "Pin A")
            highlight(x: 120, y: 220, w: 300, h: 48, label: "Active Row")
            line(from: [100, 428], to: [360, 428], style: "solid", label: "Key Value")
            line(from: [100, 460], to: [320, 460], style: "dotted", label: "Guide")
            line([150, 500], [330, 500], "Default Solid")
            highlight(200, 300, 180, 36)
            """)
        let marks = actions.compactMap(StageMark.init(action:))
        XCTAssertEqual(marks.count, 7)

        XCTAssertEqual(marks[0], .cursor(x: 240, y: 310, label: "Run"))
        XCTAssertEqual(marks[1], .point(x: 640, y: 180, label: "Pin A"))
        XCTAssertEqual(marks[2], .highlight(x: 120, y: 220, w: 300, h: 48, label: "Active Row"))
        XCTAssertEqual(marks[3], .line(fromX: 100, fromY: 428, toX: 360, toY: 428, style: .solid, label: "Key Value"))
        XCTAssertEqual(marks[4], .line(fromX: 100, fromY: 460, toX: 320, toY: 460, style: .dotted, label: "Guide"))
        XCTAssertEqual(marks[5], .line(fromX: 150, fromY: 500, toX: 330, toY: 500, style: .solid, label: "Default Solid"))
        XCTAssertEqual(marks[6], .highlight(x: 200, y: 300, w: 180, h: 36, label: nil))
    }

    func testStandaloneMarksWithoutSayEmitEvenWhenSpeechIsActive() throws {
        let clock = MockClock()
        let pacer = StagePacer(clock: clock)
        var emitted: [ReleasedStageMark] = []
        pacer.onEmitMark = { emitted.append($0) }

        pacer.beginTurn(speechActive: true)
        for action in try parseActions("""
            point_cursor(x: 240, y: 310, label: "Run")
            highlight(x: 120, y: 220, w: 300, h: 48, label: "Row")
            line(from: [100, 424], to: [360, 424], style: "dotted")
            """) {
            pacer.receive(action)
        }

        clock.advance(by: 1.5)
        XCTAssertEqual(emitted.count, 3, "Standalone marks without say() must emit even when voice speech is active")
    }

    func testParsesStandaloneTextMarksWithPillAndPlainStyles() throws {
        let actions = try parseActions("""
            text(x: 410, y: 382, text: "Good morning")
            text(x: 500, y: 200, text: "12 ÷ 60 = 20%", style: "plain")
            text(320, 440, "Positional", "pill")
            text(x: 100, y: 100, text: "   ")
            """)
        let marks = actions.compactMap(StageMark.init(action:))
        XCTAssertEqual(marks.count, 3)
        XCTAssertEqual(marks[0], .text(x: 410, y: 382, text: "Good morning", style: .pill))
        XCTAssertEqual(marks[1], .text(x: 500, y: 200, text: "12 ÷ 60 = 20%", style: .plain))
        XCTAssertEqual(marks[2], .text(x: 320, y: 440, text: "Positional", style: .pill))
    }
}
