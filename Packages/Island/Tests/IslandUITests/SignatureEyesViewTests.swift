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

        let wake = IslandBrandMark(snapshot(.idle), cue: .init(id: "launch:launch-greeting", title: "Hi! 👋", indicator: .wake))
        XCTAssertEqual(wake.state, .idle)
        XCTAssertNil(wake.signal)
        XCTAssertEqual(wake.outcome, .init(.wake, id: "launch:launch-greeting"))
        let rig = SignatureEyes.Rig()
        let wakeFacts = SignatureEyes.Facts(state: wake.state, outcome: wake.outcome)
        rig.sync(wakeFacts, active: true, now: 0)
        XCTAssertEqual(rig.engine.act, .wake)
        rig.engine.advance(2.6)
        XCTAssertNil(rig.engine.act)
        rig.sync(wakeFacts, active: true, now: 2.6)
        XCTAssertNil(rig.engine.act, "launch wake act must play only once per cue id")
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
        rig.sync(facts, active: true, now: 5)
        facts.outcome = .init(.lookDown, id: "t:insert:1")
        rig.sync(facts, active: true, now: 6)
        XCTAssertEqual(rig.engine.act, .lookDown)
        rig.engine.advance(4)
        facts.outcome = .init(.done, id: "t:completed", standing: true)
        rig.sync(facts, active: true, now: 10)
        XCTAssertNil(rig.engine.act)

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

    func testCompactLiveWingNeverClipsEyesAcrossStatesGesturesAndActs() throws {
        let leadingInset: CGFloat = 8
        let topInset: CGFloat = 3
        let bottomInset: CGFloat = 3
        let visibleWidth = CompactWingMotion.liveWidth + leadingInset
        let notchHeight: CGFloat = 32

        // 1. Exhaustive geometric bounds sweep across every state, gesture, and act (all 4 edges).
        let (_, scale) = SignatureEyes.optical(for: CGSize(width: 23, height: 16))
        let cx = Double(leadingInset + CompactWingMotion.markWidth / 2)
        let cy = Double(topInset + CompactWingMotion.markHeight / 2)
        var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
        var worstLeft = "", worstRight = "", worstTop = "", worstBottom = ""

        func sweep(_ label: String, seconds: Double, setup: (SignatureEyesEngine) -> Void) {
            let engine = SignatureEyesEngine(seed: 7)
            setup(engine)
            var elapsed = 0.0
            while elapsed < seconds {
                let frame = engine.frame(.micro)
                for eye in frame.eyes.compactMap({ $0 }) {
                    for loop in eye.loops {
                        for pt in loop.points {
                            let x = cx + pt.x * scale
                            let y = cy + pt.y * scale
                            if x < minX { minX = x; worstLeft = "\(label)@\(String(format: "%.2f", elapsed))s" }
                            if x > maxX { maxX = x; worstRight = "\(label)@\(String(format: "%.2f", elapsed))s" }
                            if y < minY { minY = y; worstTop = "\(label)@\(String(format: "%.2f", elapsed))s" }
                            if y > maxY { maxY = y; worstBottom = "\(label)@\(String(format: "%.2f", elapsed))s" }
                        }
                    }
                }
                engine.advance(1.0 / 30.0)
                elapsed += 1.0 / 30.0
            }
        }

        for state in SignatureEyeState.allCases {
            sweep("state.\(state.rawValue)", seconds: 5.0) { $0.setState(state) }
        }
        for gesture in SignatureEyeGesture.allCases {
            sweep("gesture.\(gesture.rawValue)", seconds: 5.0) { $0.setTool(gesture); $0.setState(.working) }
        }
        for act in SignatureEyeAct.allCases {
            sweep("act.\(act.rawValue)", seconds: 3.0) { $0.setState(.working); $0.advance(0.6); $0.play(act) }
        }

        XCTAssertGreaterThanOrEqual(minX, 2.0, "Left edge clipped during \(worstLeft): minX=\(minX)")
        XCTAssertLessThanOrEqual(maxX, Double(visibleWidth) - 2.0, "Right edge clipped during \(worstRight): maxX=\(maxX) vs clip=\(visibleWidth)")
        XCTAssertGreaterThanOrEqual(minY, 2.0, "Top edge clipped during \(worstTop): minY=\(minY)")
        XCTAssertLessThanOrEqual(maxY, Double(notchHeight) - 2.0, "Bottom edge clipped during \(worstBottom): maxY=\(maxY) vs clip=\(notchHeight)")

        // 2. Pixel-level verification of the exact NotchView compactLeading & compactTrailing clip boxes.
        let verifyDir = ProcessInfo.processInfo.environment["OKO_EYES_VERIFY_DIR"].map { URL(fileURLWithPath: $0) }
        if let verifyDir { try FileManager.default.createDirectory(at: verifyDir, withIntermediateDirectories: true) }

        func assertUnclippedRender(_ engine: SignatureEyesEngine, name: String) throws {
            let eyeView = Canvas { graphics, size in
                SignatureEyes.draw(engine, in: &graphics, size: size, color: .white)
            }
            .padding(-8)
            .frame(width: 23, height: 16)
            .frame(width: CompactWingMotion.markWidth, height: CompactWingMotion.markHeight)
            .frame(width: CompactWingMotion.liveWidth, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .safeAreaInset(edge: .leading, spacing: 0) { Color.clear.frame(width: leadingInset) }
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: topInset) }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bottomInset) }
            .frame(width: visibleWidth, height: notchHeight, alignment: .leading)
            .clipped()
            .background(.black)

            let renderer = ImageRenderer(content: eyeView)
            renderer.scale = 4
            let cg = try XCTUnwrap(renderer.cgImage, name)
            let bitmap = NSBitmapImageRep(cgImage: cg)
            if let verifyDir, let data = bitmap.representation(using: .png, properties: [:]) {
                try data.write(to: verifyDir.appendingPathComponent("\(name).png"))
            }

            var columns = Set<Int>()
            var touchesLeft = false, touchesRight = false, touchesTop = false, touchesBottom = false
            for x in 0..<bitmap.pixelsWide {
                for y in 0..<bitmap.pixelsHigh where (bitmap.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.5 {
                    columns.insert(x)
                    if x <= 1 { touchesLeft = true }
                    if x >= bitmap.pixelsWide - 2 { touchesRight = true }
                    if y <= 1 { touchesTop = true }
                    if y >= bitmap.pixelsHigh - 2 { touchesBottom = true }
                }
            }
            let runs = columns.sorted().reduce(into: [[Int]]()) { runs, x in
                if let last = runs.last?.last, x - last <= 2 { runs[runs.count - 1].append(x) } else { runs.append([x]) }
            }
            XCTAssertFalse(touchesLeft, "\(name): ink touched left clip boundary")
            XCTAssertFalse(touchesRight, "\(name): ink touched right clip boundary")
            XCTAssertFalse(touchesTop, "\(name): ink touched top clip boundary")
            XCTAssertFalse(touchesBottom, "\(name): ink touched bottom clip boundary")
            XCTAssertEqual(runs.count, 2, "\(name): expected 2 distinct eyes, found \(runs.count)")
        }

        let idle = SignatureEyesEngine(seed: 7)
        try assertUnclippedRender(idle, name: "wing_01_idle")

        let think = SignatureEyesEngine(seed: 7)
        think.setState(.working)
        think.advance(0.6)
        try assertUnclippedRender(think, name: "wing_02_think_right")
        think.advance(2.8)
        try assertUnclippedRender(think, name: "wing_03_think_left")

        let search = SignatureEyesEngine(seed: 7)
        search.setTool(.search)
        search.setState(.working)
        search.advance(1.4)
        try assertUnclippedRender(search, name: "wing_04_search_right")

        let lookDown = SignatureEyesEngine(seed: 7)
        lookDown.setState(.working)
        lookDown.advance(0.5)
        lookDown.play(.lookDown)
        lookDown.advance(0.45)
        try assertUnclippedRender(lookDown, name: "wing_05_look_down")

        let done = SignatureEyesEngine(seed: 7)
        done.setState(.working)
        done.advance(0.5)
        done.play(.done)
        done.advance(0.28)
        try assertUnclippedRender(done, name: "wing_06_done_hop")

        let listening = SignatureEyesEngine(seed: 7)
        listening.setState(.listening)
        listening.setLevel(0.85)
        listening.advance(0.45)
        try assertUnclippedRender(listening, name: "wing_08_listening")

        let speaking = SignatureEyesEngine(seed: 7)
        speaking.setState(.speaking)
        speaking.advance(0.55)
        try assertUnclippedRender(speaking, name: "wing_09_speaking")

        let sketch = SignatureEyesEngine(seed: 7)
        sketch.setTool(.write)
        sketch.setState(.working)
        sketch.advance(0.65)
        try assertUnclippedRender(sketch, name: "wing_10_sketch_write")

        // 3. Trailing 20pt icon & full compact notch composites at the original 40pt shoulder width.
        if let verifyDir {
            let searchIcon = SignatureSearchIcon.frame(time: 0.45, live: true, engaged: false, reduced: false, size: 20)
                .foregroundStyle(.white)
                .frame(width: CompactWingMotion.markWidth, height: CompactWingMotion.markHeight)
                .frame(width: CompactWingMotion.liveWidth, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
                .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: leadingInset) }
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: topInset) }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bottomInset) }
                .frame(width: visibleWidth, height: notchHeight, alignment: .trailing)
                .clipped()

            let trailingRenderer = ImageRenderer(content: searchIcon.background(.black))
            trailingRenderer.scale = 4
            let trailingCG = try XCTUnwrap(trailingRenderer.cgImage, "wing_07_search_icon")
            let trailingBitmap = NSBitmapImageRep(cgImage: trailingCG)
            if let data = trailingBitmap.representation(using: .png, properties: [:]) {
                try data.write(to: verifyDir.appendingPathComponent("wing_07_search_icon.png"))
            }
            for x in 0..<trailingBitmap.pixelsWide {
                for y in 0..<trailingBitmap.pixelsHigh where (trailingBitmap.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.5 {
                    XCTAssertGreaterThan(x, 1, "wing_07_search_icon: touched left clip")
                    XCTAssertLessThan(x, trailingBitmap.pixelsWide - 2, "wing_07_search_icon: touched right clip")
                    XCTAssertGreaterThan(y, 1, "wing_07_search_icon: touched top clip")
                    XCTAssertLessThan(y, trailingBitmap.pixelsHigh - 2, "wing_07_search_icon: touched bottom clip")
                }
            }

            let compositeCases: [(String, SignatureEyesEngine, AnyView)] = [
                ("notch_40_idle", idle, AnyView(SignatureThinkingIcon.frame(time: 0.42, live: true, engaged: false, reduced: false, size: 20))),
                ("notch_40_listening", listening, AnyView(IslandSignal(snapshot: .init(id: "l", revision: 1, phase: .listening, microphoneActive: true), active: true))),
                ("notch_40_speaking", speaking, AnyView(IslandSignal(snapshot: .init(id: "s", revision: 1, phase: .speaking, playbackActive: true), active: true))),
                ("notch_40_search", search, AnyView(SignatureSearchIcon.frame(time: 0.45, live: true, engaged: false, reduced: false, size: 20))),
                ("notch_40_sketch", sketch, AnyView(SignaturePenStrokeIcon.frame(time: 0.55, live: true, engaged: false, reduced: false, size: 20))),
                ("notch_40_lookdown", lookDown, AnyView(SignatureWaitIcon.frame(time: 0.65, live: true, matched: false, reduced: false, size: 20))),
            ]

            for (label, engine, rightGlyph) in compositeCases {
                let leftWing = Canvas { graphics, size in
                    SignatureEyes.draw(engine, in: &graphics, size: size, color: .white)
                }
                .padding(-8)
                .frame(width: 23, height: 16)
                .frame(width: CompactWingMotion.markWidth, height: CompactWingMotion.markHeight)
                .frame(width: CompactWingMotion.liveWidth, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .safeAreaInset(edge: .leading, spacing: 0) { Color.clear.frame(width: leadingInset) }
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: topInset) }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bottomInset) }
                .frame(width: visibleWidth, height: notchHeight, alignment: .leading)
                .clipped()

                let rightWing = rightGlyph
                    .foregroundStyle(.white)
                    .frame(width: CompactWingMotion.markWidth, height: CompactWingMotion.markHeight)
                    .frame(width: CompactWingMotion.liveWidth, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: leadingInset) }
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: topInset) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bottomInset) }
                    .frame(width: visibleWidth, height: notchHeight, alignment: .trailing)
                    .clipped()

                let composite = ZStack(alignment: .top) {
                    Color(red: 0.87, green: 0.88, blue: 0.83)
                    HStack(spacing: 0) {
                        leftWing
                        Color.clear.frame(width: 185)
                        rightWing
                    }
                    .padding(.horizontal, 6)
                    .frame(height: notchHeight)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .frame(width: visibleWidth * 2 + 185 + 36, height: notchHeight + 12)

                let r = ImageRenderer(content: composite)
                r.scale = 4
                if let cg = r.cgImage,
                   let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                    try data.write(to: verifyDir.appendingPathComponent("\(label).png"))
                }
            }
        }
    }
}

private struct EyesFixtureSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
}
