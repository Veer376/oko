import AppKit
import IslandCore
import SwiftUI
import XCTest
@testable import IslandUI

@MainActor
final class SignatureEyesViewTests: XCTestCase {
    /// The mark must actually draw at the sizes the product uses it: the 23 pt
    /// notch mark and the 62 pt panel mark.
    func testMarkDrawsTwoEyesAtNotchAndPanelSize() throws {
        for (name, size) in [("notch", CGSize(width: 23, height: 16)), ("panel", CGSize(width: 62, height: 40))] {
            let view = SignatureEyes().frame(width: size.width, height: size.height).padding(8).background(.black)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 8
            let image = try XCTUnwrap(renderer.cgImage, name)
            let bitmap = NSBitmapImageRep(cgImage: image)
            var columns = Set<Int>()
            for x in 0..<bitmap.pixelsWide {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) where (bitmap.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.6 { columns.insert(x); break }
            }
            // Two separate lit runs across the width: a left eye and a right eye.
            let runs = columns.sorted().reduce(into: [[Int]]()) { runs, x in
                if let last = runs.last?.last, x - last <= 2 { runs[runs.count - 1].append(x) } else { runs.append([x]) }
            }
            XCTAssertEqual(runs.count, 2, "\(name): expected two eyes, found \(runs.count) lit runs")

        }
    }

    func testSmallMarksUseTheHeavierDrawing() {
        XCTAssertEqual(SignatureEyes.optical(for: CGSize(width: 23, height: 16)).optical, .micro)
        XCTAssertEqual(SignatureEyes.optical(for: CGSize(width: 24, height: 20)).optical, .micro)
        XCTAssertEqual(SignatureEyes.optical(for: CGSize(width: 62, height: 40)).optical, .display)
    }

    func testCompactWingLeavesRoomForTheInsertGlance() async throws {
        _ = NSApplication.shared
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            throw XCTSkip("Reduce Motion disables the look-down animation")
        }
        let controller = IslandController(eventSource: EyesFixtureSource()) { _ in }
        let motion = CompactWingAnimationState()
        let size = CGSize(width: 100, height: 32)
        let host = NSHostingView(rootView: CompactLeadingWing(controller: controller, motion: motion)
            .frame(width: size.width, height: size.height, alignment: .leading)
            .background(.black))
        let window = NSPanel(contentRect: .init(origin: .zero, size: size),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close(); motion.stop(); controller.stop() }
        controller.start(observeDesktop: false)
        controller.dispatch(.interaction(.displayChanged(.physicalNotch)))
        controller.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 1, phase: .completed))))
        controller.dispatch(.agent(.notificationReceived(.init(id: "insert", interactionID: "turn", title: "Inserted",
            detail: "", severity: .completion, indicator: .symbol("arrow.down")))))
        motion.update(from: controller.state, deferInitialReveal: false)

        // The tip of the glance extends below the centered 20 pt mark slot.
        // Sample the mounted wing without ordering its fixture window on screen.
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(33))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let bottom = Int(26 * CGFloat(bitmap.pixelsHigh) / size.height)
            let hasInkBelowSlot = (bottom..<bitmap.pixelsHigh).contains { y in
                (0..<bitmap.pixelsWide).contains { x in
                    (bitmap.colorAt(x: x, y: y)?.redComponent ?? 0) > 0.5
                }
            }
            if hasInkBelowSlot { return }
        }
        XCTFail("The compact wing clipped the look-down at the bottom of the mark slot")
    }

    func testTheEyesReportWhatIsActuallyHappening() {
        func eyes(_ phase: AgentActivityPhase, microphone: Bool = false, request: IslandInteractionRequest? = nil) -> SignatureEyeState {
            SignatureEyeState(IslandActivitySnapshot(id: "t", revision: 1, phase: phase, microphoneActive: microphone, requestPrompt: request))
        }
        XCTAssertEqual(eyes(.idle), .idle)
        XCTAssertEqual(eyes(.completed), .idle)
        XCTAssertEqual(eyes(.waiting), .idle)
        XCTAssertEqual(eyes(.preparingMicrophone), .perk)
        XCTAssertEqual(eyes(.transcribing), .transcribing)
        XCTAssertEqual(eyes(.connecting), .loading)
        XCTAssertEqual(eyes(.working), .working)
        XCTAssertEqual(eyes(.speaking), .speaking)
        XCTAssertEqual(eyes(.stopping), .stopping)
        XCTAssertEqual(eyes(.failed), .failing)
        XCTAssertEqual(eyes(.awaitingInput), .access)
        XCTAssertEqual(eyes(.awaitingInput, request: .init(id: "q", title: "Which one?", detail: "", kind: .question)), .question)
        // Real capture wins over whatever the phase label says.
        XCTAssertEqual(eyes(.working, microphone: true), .listening)
        XCTAssertEqual(SignatureEyeGesture(toolSymbol: "terminal"), .type)
        XCTAssertEqual(SignatureEyeGesture(toolSymbol: "magnifyingglass"), .search)
        XCTAssertEqual(SignatureEyeGesture(toolSymbol: "cursorarrow"), .point)
        XCTAssertEqual(SignatureEyeGesture(toolSymbol: "doc.text"), .write)
        XCTAssertEqual(SignatureEyeGesture(toolSymbol: "gearshape"), .run)
        XCTAssertNil(SignatureEyeGesture(toolSymbol: "photo"), "a tool with no gesture of its own thinks")
    }

    func testTheMarkLightsWarningsAndActsOutWhatJustHappened() {
        func snapshot(_ phase: AgentActivityPhase, request: IslandInteractionRequest? = nil) -> IslandActivitySnapshot {
            .init(id: "t", revision: 1, phase: phase, requestPrompt: request)
        }
        let calm = IslandBrandMark(snapshot(.working))
        XCTAssertEqual(calm.state, .working); XCTAssertNil(calm.signal); XCTAssertNil(calm.outcome)

        let failed = IslandBrandMark(snapshot(.idle), cue: .init(id: "t:failed", title: "Request failed", indicator: .symbol("exclamationmark.circle"), severity: .failure))
        XCTAssertEqual(failed.state, .failing); XCTAssertEqual(failed.signal, .failure); XCTAssertNil(failed.outcome)

        let question = IslandInteractionRequest(id: "q", title: "Which one?", detail: "", kind: .question)
        let asked = IslandBrandMark(snapshot(.working, request: question),
                                    cue: .init(id: "t:request:q", title: "Which one?", indicator: .symbol("questionmark.bubble"), requiresAttention: true))
        XCTAssertEqual(asked.state, .question); XCTAssertEqual(asked.signal, .attention)

        // A warning lights a calm state; it does not invent one.
        let unsure = IslandBrandMark(snapshot(.completed), cue: .init(id: "t:insert:1", title: "Check insertion", indicator: .symbol("exclamationmark.triangle"), severity: .completion, warns: true))
        XCTAssertEqual(unsure.state, .idle); XCTAssertEqual(unsure.signal, .attention)
        XCTAssertEqual(unsure.outcome, .init(.done, id: "t:completed", standing: true))

        let inserted = IslandBrandMark(snapshot(.completed), cue: .init(id: "t:insert:2", title: "Inserted", indicator: .application(bundleID: "com.apple.TextEdit", processID: 1, launchedAt: ""), severity: .completion))
        XCTAssertEqual(inserted.outcome, .init(.lookDown, id: "t:insert:2")); XCTAssertNil(inserted.signal)

        let stopped = IslandBrandMark(snapshot(.interrupted), cue: .init(id: "t:interrupted", title: "Interrupted", indicator: .symbol("stop.fill")))
        XCTAssertEqual(stopped.outcome?.act, .interrupted)
        XCTAssertEqual(stopped.outcome?.id, IslandBrandMark(snapshot(.interrupted)).outcome?.id, "the cue and the phase name one event")
    }

    func testAnOutcomeIsActedOutOnceAndOnlyWhereItCouldBeSeen() {
        var facts = SignatureEyes.Facts(state: .working)
        let rig = SignatureEyes.Rig()
        rig.sync(facts, active: true, now: 0)
        XCTAssertNil(rig.engine.act)
        facts.state = .idle; facts.outcome = .init(.done, id: "t:completed", standing: true)
        rig.sync(facts, active: true, now: 1)
        XCTAssertEqual(rig.engine.act, .done)
        rig.engine.advance(4)
        XCTAssertNil(rig.engine.act)
        // The same outcome on a later redraw, or again after a cue came and went, stays played.
        rig.sync(facts, active: true, now: 5)
        facts.outcome = .init(.lookDown, id: "t:insert:1")
        rig.sync(facts, active: true, now: 6)
        XCTAssertEqual(rig.engine.act, .lookDown)
        rig.engine.advance(4)
        facts.outcome = .init(.done, id: "t:completed", standing: true)
        rig.sync(facts, active: true, now: 10)
        XCTAssertNil(rig.engine.act)

        // Eyes that mount on a finished turn do not celebrate it again, but a cue they mount for plays.
        let late = SignatureEyes.Rig()
        late.sync(.init(outcome: .init(.done, id: "t:completed", standing: true)), active: true, now: 0)
        XCTAssertNil(late.engine.act)
        let cued = SignatureEyes.Rig()
        cued.sync(.init(outcome: .init(.lookDown, id: "t:insert:1")), active: false, now: 0)
        XCTAssertNil(cued.engine.act, "paused eyes wait until they can be seen")
        cued.sync(.init(outcome: .init(.lookDown, id: "t:insert:1")), active: true, now: 0.1)
        XCTAssertEqual(cued.engine.act, .lookDown)
    }

    func testToolGesturesHoldAcrossFastToolChangesAndGaps() {
        let rig = SignatureEyes.Rig()
        rig.sync(.init(state: .working, tool: .point), active: true, now: 0)
        rig.sync(.init(state: .working, tool: .point), active: true, now: 0.2)
        rig.sync(.init(state: .working), active: true, now: 0.314)
        XCTAssertEqual(rig.engine.tool, .point, "The gesture still has time to reach its first press")
        rig.sync(.init(state: .working, tool: .search), active: true, now: 0.45)
        XCTAssertEqual(rig.engine.tool, .point, "A different tool cannot restart the gesture early")
        rig.sync(.init(state: .working, tool: .search), active: true, now: 0.61)
        XCTAssertEqual(rig.engine.tool, .search, "The latest live tool takes over after the hold")
        rig.sync(.init(state: .working), active: true, now: 1.22)
        XCTAssertNil(rig.engine.tool, "A gap returns to thinking after the hold")
        rig.sync(.init(state: .working, tool: .type), active: true, now: 1.23)
        rig.sync(.init(state: .listening), active: true, now: 1.24)
        XCTAssertNil(rig.engine.tool, "Capture replaces work immediately")
        XCTAssertEqual(rig.engine.state, .listening)
    }

    func testAnInsertGlanceFinishesThroughCompletionAndSpeech() {
        let rig = SignatureEyes.Rig()
        var facts = SignatureEyes.Facts(state: .working, outcome: .init(.lookDown, id: "insert"))
        rig.sync(facts, active: true, now: 0)
        rig.engine.advance(0.04)
        facts.state = .idle
        rig.sync(facts, active: true, now: 0.04)
        XCTAssertEqual(rig.engine.act, .lookDown)
        rig.engine.advance(0.04)
        facts.state = .speaking
        rig.sync(facts, active: true, now: 0.08)
        XCTAssertEqual(rig.engine.act, .lookDown, "Playback must not cut off the glance before it starts")
        rig.engine.advance(1.5)
        rig.sync(facts, active: true, now: 1.58)
        XCTAssertNil(rig.engine.act, "The same cue does not replay")
        XCTAssertEqual(rig.engine.state, .speaking, "The latest phase takes over when the glance ends")

        facts.outcome = .init(.lookDown, id: "next-insert")
        rig.sync(facts, active: true, now: 1.6)
        XCTAssertEqual(rig.engine.act, .lookDown)
        facts.state = .listening
        rig.sync(facts, active: true, now: 1.65)
        XCTAssertNil(rig.engine.act, "New capture interrupts the glance immediately")
        XCTAssertEqual(rig.engine.state, .listening)
    }

    func testARequestNobodyAnswersMakesTheEyesDoze() {
        let rig = SignatureEyes.Rig()
        let facts = SignatureEyes.Facts(state: .access, signal: .attention)
        rig.sync(facts, active: true, now: 100)
        XCTAssertEqual(rig.engine.state, .access)
        rig.sync(facts, active: true, now: 100 + SignatureEyes.Rig.patience + 1)
        XCTAssertEqual(rig.engine.state, .drowsy)
        XCTAssertEqual(rig.engine.signal, .attention, "it is still waiting on you")
        rig.sync(.init(state: .working), active: true, now: 200)
        XCTAssertEqual(rig.engine.state, .working)
    }
}

private struct EyesFixtureSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
}
