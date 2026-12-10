// File: CanvasCoordinatorTests.swift
// Offline unit tests covering native canvas integration: single-clock pacing with StagePacer,
// stale-watch mark-only expiry, interruption handling, keep/auto-fade/idle teardown,
// metadata-only diagnostics, work-window placement, and CanvasAppFiles bundle allowlist.

import XCTest
import WebKit
@testable import Oko

@MainActor
final class CanvasCoordinatorTests: XCTestCase {
    private final class ManualClock: StageClock {
        private final class Token: StageTimerToken {
            var cancelled = false
            func cancel() { cancelled = true }
        }
        private struct Scheduled {
            let fireAt: Double
            let token: Token
            let action: @MainActor () -> Void
        }
        var now: Double = 0
        private var items: [Scheduled] = []

        @discardableResult
        func schedule(after seconds: Double, action: @escaping @MainActor () -> Void) -> any StageTimerToken {
            let token = Token()
            items.append(Scheduled(fireAt: now + max(0, seconds), token: token, action: action))
            return token
        }

        func advance(by seconds: Double) {
            now += seconds
            while true {
                let due = items.enumerated()
                    .filter { !$0.element.token.cancelled && $0.element.fireAt <= now + 0.0001 }
                    .sorted { $0.element.fireAt < $1.element.fireAt }
                guard let first = due.first else { break }
                items.remove(at: first.offset)
                first.element.action()
            }
        }
    }

    private final class FakeSurface: CanvasWebSurface {
        var latestLayout: CanvasLayout?
        var onLayout: ((CanvasLayout) -> Void)?
        var onPolicyBlocked: ((String, String) -> Void)?
        var onWebContentTerminated: (() -> Void)?
        var onUserRequest: ((CanvasUserRequest) -> Void)?
        var onUserRequestRefused: ((CanvasUserRequest.Refusal) -> Void)?

        var appliedStatements: [(raw: String, index: Int, beat: Int)] = []
        /// Every statement and spoken beat in the order the page received them: "apply 0", "spoken 1", "spoken nil".
        var pageLog: [String] = []
        var appliedStyles: [CanvasStyle] = []
        var resetCount = 0
        var showCount = 0
        var hideCount = 0
        var closeCount = 0
        var placedFrames: [(width: Double, height: Double, canvases: [CGRect], workWindow: CGRect?)] = []
        /// Every screen picture's display the page was told of, in order (nil: none).
        var screens: [DisplaySignature?] = []

        func setScreen(_ signature: DisplaySignature?) {
            screens.append(signature)
        }

        func apply(_ raw: String, index: Int, beat: Int) async throws -> CanvasApplied {
            appliedStatements.append((raw, index, beat))
            pageLog.append("apply \(beat)")
            let layout = CanvasLayout(
                seq: index + 1,
                width: 420,
                height: 280,
                canvases: [CanvasLayout.Canvas(id: "c", x: 0, y: 0, w: 420, h: 280, parts: [], ids: [])],
                issues: []
            )
            latestLayout = layout
            onLayout?(layout)
            return CanvasApplied(seq: index + 1, ms: 4.0, issues: [])
        }

        func setStyle(_ style: CanvasStyle) async throws {
            appliedStyles.append(style)
        }

        func setSpokenBeat(_ beat: Int?) async throws {
            pageLog.append("spoken \(beat.map(String.init) ?? "nil")")
        }

        func answerStarted() async throws {
            pageLog.append("answer started")
        }

        func turnCompleted() {
            pageLog.append("answer ended")
        }

        func reset() async throws {
            resetCount += 1
            latestLayout = nil
        }

        func showPanel() { showCount += 1 }
        func hidePanel() { hideCount += 1 }
        func placePanel(width: Double, height: Double, canvases: [CGRect], workWindow: CGRect?) {
            placedFrames.append((width, height, canvases, workWindow))
        }
        func close() { closeCount += 1 }
    }

    private func parseActions(_ block: String) throws -> [OkoAction] {
        switch OkoActionParser.parse(block) {
        case .success(let actions): return actions
        case .failure(let error): throw error
        }
    }

    func testPacerReleasesCanvasAndMarksOnSingleClock() throws {
        let clock = ManualClock()
        let pacer = StagePacer(clock: clock)
        pacer.beginTurn(speechActive: true)

        var emittedCanvases: [ReleasedCanvasStatement] = []
        var emittedMarks: [ReleasedStageMark] = []
        pacer.onEmitCanvasStatement = { emittedCanvases.append($0) }
        pacer.onEmitMark = { emittedMarks.append($0) }

        let actions = try parseActions("""
        say("Look at the canvas and this button.")
        canvas(id: "c", title: "Overview")
        card(on: "c", md: "Hello")
        ring(x: 120, y: 200, w: 80, h: 40)
        """)
        for action in actions { pacer.receive(action) }

        XCTAssertTrue(emittedCanvases.isEmpty, "Canvas statements must wait for their beat")
        XCTAssertTrue(emittedMarks.isEmpty, "Screen marks must wait for their beat")

        pacer.onBeatStarted(0, estimatedDuration: 2.0)
        XCTAssertEqual(emittedCanvases.map(\.actionName), ["canvas", "card"])
        XCTAssertEqual(emittedCanvases[0].beat, 0)
        XCTAssertEqual(emittedCanvases[0].rawText, #"canvas(id: "c", title: "Overview")"#)

        clock.advance(by: 0.3)
        XCTAssertEqual(emittedMarks.count, 1)
        XCTAssertEqual(emittedMarks[0].beat, 0)
    }

    func testStaleWatchClearsMarksOnlyAndKeepsCanvases() throws {
        let clock = ManualClock()
        let pacer = StagePacer(clock: clock)
        pacer.beginTurn(speechActive: true)

        var emittedCanvases: [ReleasedCanvasStatement] = []
        var emittedMarks: [ReleasedStageMark] = []
        var clearReasons: [StageClearReason] = []
        var interruptedCanvases = 0
        pacer.onEmitCanvasStatement = { emittedCanvases.append($0) }
        pacer.onEmitMark = { emittedMarks.append($0) }
        pacer.onClearMarksWithReason = { clearReasons.append($0) }
        pacer.onInterruptCanvas = { interruptedCanvases += 1 }

        let actions = try parseActions("""
        say("First beat.")
        ring(x: 100, y: 100, w: 60, h: 40)
        say("Second beat.")
        canvas(id: "c", title: "Still here")
        """)
        for action in actions { pacer.receive(action) }

        // User scrolls or switches windows: screen marks go stale, canvases must survive.
        pacer.markSnapshotStale()
        XCTAssertEqual(clearReasons.count, 1)
        XCTAssertEqual(interruptedCanvases, 0, "Stale screen snapshot must not interrupt canvases")

        pacer.onBeatStarted(0, estimatedDuration: 1.5)
        clock.advance(by: 1.0)
        XCTAssertTrue(emittedMarks.isEmpty, "Stale screen marks must not be emitted")

        pacer.onBeatStarted(1, estimatedDuration: 1.5)
        XCTAssertEqual(emittedCanvases.map(\.actionName), ["canvas"])
    }

    func testStopDropsPendingCanvasStatementsButKeepsShownCanvases() async throws {
        let clock = ManualClock()
        let surface = FakeSurface()
        let coordinator = CanvasCoordinator(
            clock: clock,
            diagnostics: nil,
            fadeDelay: 8.0,
            idleTeardownDelay: 60.0,
            workWindowProvider: { CGRect(x: 0, y: 0, width: 800, height: 800) },
            surfaceFactory: { surface }
        )
        let pacer = StagePacer(clock: clock)
        pacer.beginTurn(speechActive: true)
        pacer.onEmitCanvasStatement = { coordinator.applyCanvasStatement($0) }
        pacer.onInterruptCanvas = { coordinator.interrupt() }

        let actions = try parseActions("""
        say("First.")
        canvas(id: "c", title: "Shown")
        say("Second.")
        card(on: "c", md: "Should be dropped")
        """)
        for action in actions { pacer.receive(action) }

        pacer.onBeatStarted(0, estimatedDuration: 1.5)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(surface.appliedStatements.count, 1)
        XCTAssertEqual(surface.hideCount, 0)

        pacer.stop()
        pacer.onBeatStarted(1, estimatedDuration: 1.5)
        try await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(surface.appliedStatements.count, 1, "Pending beat-1 canvas statement must be dropped on stop")
        XCTAssertEqual(surface.hideCount, 0, "Already-shown canvas must remain visible after interruption")
    }

    /// Each answer counts its beats from 0, so the page starts an answer's count and marks afresh when
    /// it hears the answer start: after everything the last answer brought, even what a silent
    /// answer's reading clock released after the answer was done, and before the new answer's first
    /// statement:
    ///
    ///     silent answer:  apply 0 · answer ended · apply 1 (reading clock)   next:  answer started · apply 0
    func testAnswerStartReachesThePageAfterWhatTheLastAnswerBrought() async throws {
        let clock = ManualClock()
        let surface = FakeSurface()
        let coordinator = CanvasCoordinator(
            clock: clock,
            diagnostics: nil,
            fadeDelay: 8.0,
            idleTeardownDelay: 60.0,
            workWindowProvider: { CGRect(x: 0, y: 0, width: 800, height: 800) },
            surfaceFactory: { surface }
        )
        let pacer = StagePacer(clock: clock)
        pacer.onEmitCanvasStatement = { coordinator.applyCanvasStatement($0) }
        pacer.onInterruptCanvas = { coordinator.interrupt() }
        pacer.onSpokenBeatChanged = { coordinator.spokenBeatChanged($0) }
        pacer.onAnswerStarted = { coordinator.answerStarted() }
        func settle() async throws { try await Task.sleep(for: .milliseconds(40)) }
        func order() -> [String] { surface.pageLog.filter { $0.hasPrefix("apply") || $0.hasPrefix("answer") } }

        // The first answer starts before any page exists: a new page needs no telling.
        pacer.beginTurn(speechActive: false)
        for action in try parseActions("""
            say("Here it is.")
            canvas(id: "c", title: "Shown", keep: true)
            say("And the last thing.")
            card(on: "c", text: "Last")
            """) { pacer.receive(action) }
        clock.advance(by: 0.01)
        try await settle()
        coordinator.turnCompleted() // the agent is done; the reading clock still holds sentence 1
        clock.advance(by: 30)
        try await settle()
        XCTAssertEqual(order(), ["apply 0", "answer ended", "apply 1"], "\(surface.pageLog)")

        // The next answer: the page hears it start before its first statement.
        pacer.beginTurn(speechActive: false)
        for action in try parseActions("""
            say("A follow-up.")
            card(on: "c", text: "More")
            """) { pacer.receive(action) }
        clock.advance(by: 30)
        try await settle()
        XCTAssertEqual(order(), ["apply 0", "answer ended", "apply 1", "answer started", "apply 0"], "\(surface.pageLog)")
    }

    func testSpokenBeatReachesThePageInOrderWithWhatItBrought() async throws {
        let clock = ManualClock()
        let surface = FakeSurface()
        var surfacesMade = 0
        let coordinator = CanvasCoordinator(
            clock: clock,
            diagnostics: nil,
            fadeDelay: 8.0,
            idleTeardownDelay: 60.0,
            workWindowProvider: { CGRect(x: 0, y: 0, width: 800, height: 800) },
            surfaceFactory: { surfacesMade += 1; return surface }
        )
        let pacer = StagePacer(clock: clock)
        pacer.onEmitCanvasStatement = { coordinator.applyCanvasStatement($0) }
        pacer.onInterruptCanvas = { coordinator.interrupt() }
        pacer.onSpokenBeatChanged = { coordinator.spokenBeatChanged($0) }
        func settle() async throws { try await Task.sleep(for: .milliseconds(40)) }

        // A sentence that brings no canvas must not start a page.
        pacer.beginTurn(speechActive: true)
        for action in try parseActions("""
            say("Nothing to show yet.")
            say("Here it is.")
            canvas(id: "c", title: "Shown")
            card(on: "c", text: "One")
            say("And one more.")
            card(on: "c", text: "Two")
            say("That is all.")
            """) { pacer.receive(action) }
        pacer.onBeatStarted(0, estimatedDuration: 1.0)
        try await settle()
        XCTAssertEqual(surfacesMade, 0, "A spoken sentence with nothing to show starts no page")

        // The page learns of a sentence before it gets what the sentence brought, and of the end last.
        pacer.onBeatStarted(1, estimatedDuration: 1.0)
        pacer.onBeatStarted(2, estimatedDuration: 1.0)
        pacer.onBeatStarted(3, estimatedDuration: 1.0)
        pacer.speechEnded()
        try await settle()
        XCTAssertEqual(surface.pageLog, ["spoken 1", "apply 1", "apply 1", "spoken 2", "apply 2", "spoken 3", "spoken nil"])

        // A sentence spoken while a canvas is already up reaches the page even when it brings nothing.
        surface.pageLog = []
        pacer.beginTurn(speechActive: true)
        for action in try parseActions("""
            say("Look at the first card.")
            say("Now a third.")
            card(on: "c", text: "Three")
            card(on: "c", text: "Dropped by the stop")
            """) { pacer.receive(action) }
        pacer.onBeatStarted(0, estimatedDuration: 1.0)
        try await settle()
        XCTAssertEqual(surface.pageLog, ["spoken 0"])

        // Stopping drops what has not reached the page, but the page is still told speech ended.
        pacer.onBeatStarted(1, estimatedDuration: 1.0)
        pacer.stop()
        try await settle()
        XCTAssertEqual(surface.pageLog, ["spoken 0", "spoken 1", "spoken nil"],
                       "Statements dropped by the stop must not reach the page; the end of speech must")

        // A silent answer sends no spoken beat at all.
        surface.pageLog = []
        pacer.beginTurn(speechActive: false)
        for action in try parseActions("""
            say("Typed answers are not spoken.")
            card(on: "c", text: "Four")
            """) { pacer.receive(action) }
        clock.advance(by: 5)
        try await settle()
        XCTAssertEqual(surface.pageLog, ["apply 0"])

        // After every canvas is dismissed the next page starts with nothing lit, so a sentence
        // already being spoken is sent again with the first statement.
        surface.pageLog = []
        pacer.beginTurn(speechActive: true)
        for action in try parseActions("""
            say("A long sentence.")
            canvas(id: "c", title: "First")
            """) { pacer.receive(action) }
        pacer.onBeatStarted(0, estimatedDuration: 5.0)
        try await settle()
        coordinator.dismissAll()
        try await settle()
        surface.pageLog = []
        pacer.receive(try XCTUnwrap(parseActions(#"canvas(id: "d", title: "Second")"#).first))
        try await settle()
        XCTAssertEqual(surface.pageLog, ["spoken 0", "apply 0"])
    }

    func testLiveNativeCanvasLightsWhatTheSpokenSentenceBrought() async throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let build = repo.appendingPathComponent("build/canvas-web", isDirectory: true)
        guard FileManager.default.fileExists(atPath: build.appendingPathComponent("renderer.js").path) else {
            throw XCTSkip("build/canvas-web/renderer.js not built")
        }
        let spec = try JSONSerialization.jsonObject(
            with: Data(contentsOf: repo.appendingPathComponent("Design/present/canvas/spec.json"))
        )
        let web = try await CanvasWebView.make(repository: repo, build: build, lockdown: .full)
        defer { web.close() }
        try await web.load()
        _ = try await web.start(
            spec: spec,
            format: "html",
            theme: "light",
            style: .glass,
            maxHeight: 700,
            viewportWidth: 1280,
            viewportHeight: 800,
            columnX: 842,
            settle: "measure"
        )

        /// The ids of lit elements inside html parts, then "part" for each whole part that is lit.
        func lit() async throws -> [String] {
            let found = try await web.call("""
                const out = [];
                for (const host of document.querySelectorAll('.oko-canvas *')) {
                  if (!host.shadowRoot) continue;
                  for (const e of host.shadowRoot.querySelectorAll('[data-oko-lit]')) out.push(e.id || e.localName);
                }
                for (const part of document.querySelectorAll('.oko-part.oko-lit')) out.push('part');
                return out.sort();
                """, [:])
            return (found as? [String]) ?? []
        }
        /// How an element inside an html part is painted: "clear" for a paint that cannot be seen.
        struct Paint: Equatable {
            var outline: String
            var background: String
            var breathes: Bool
        }
        func paint(of id: String) async throws -> Paint {
            let value = try await web.call("""
                for (const host of document.querySelectorAll('.oko-canvas *')) {
                  const e = host.shadowRoot?.getElementById(id);
                  if (!e) continue;
                  // The web view is not on screen here, so its transitions do not run on their own:
                  // jump each to its end and read where the element comes to rest.
                  const running = e.getAnimations();
                  for (const a of running) if (a instanceof CSSTransition) a.finish();
                  // A fully transparent colour is spelled differently after a fade: rgba(…, 0), oklab(… / 0).
                  const seen = (c) => (/(,|\\/) 0\\)$/.test(c) ? 'clear' : c);
                  const style = getComputedStyle(e);
                  return {
                    outline: style.outlineStyle === 'none' ? 'clear' : seen(style.outlineColor),
                    background: seen(style.backgroundColor),
                    breathes: running.some((a) => a.animationName === 'oko-breathe'),
                  };
                }
                return null;
                """, ["id": id])
            let found = try XCTUnwrap(value as? [String: Any], "No element \(id)")
            return Paint(
                outline: found["outline"] as? String ?? "",
                background: found["background"] as? String ?? "",
                breathes: found["breathes"] as? Bool ?? false
            )
        }
        func pause(_ ms: Int = 250) async throws { try await Task.sleep(for: .milliseconds(ms)) }
        let clear = "clear"

        // Sentence 0 brings a line of text and a chart; sentence 1 a second line.
        let first = [
            #"canvas(id: "bill", title: "Electricity bill")"#,
            "html(on: \"bill\", id: \"why\", text: \"\"\"<p id=\"a\">Summer did most of it.</p>\"\"\")",
            "chart(on: \"bill\", id: \"trend\", kind: \"line\", rows: \"\"\"\nJan,1850\nApr,2100\nAug,2480\n\"\"\")"
        ]
        for (index, statement) in first.enumerated() {
            let applied = try await web.apply(statement, index: index, beat: 0)
            XCTAssertTrue(applied.issues.isEmpty, "\(applied.issues)")
        }
        try await pause()
        let unspoken = try await lit()
        XCTAssertEqual(unspoken, [], "Nothing is lit until a sentence is spoken")
        let resting = try await paint(of: "a")
        XCTAssertEqual(resting, Paint(outline: clear, background: clear, breathes: false))

        try await web.setSpokenBeat(0)
        try await pause(500)
        let onFirst = try await lit()
        XCTAssertEqual(onFirst, ["a", "part"], "The sentence lights its text and its whole chart")
        let litPaint = try await paint(of: "a")
        XCTAssertNotEqual(litPaint.outline, clear, "A lit element is outlined in the app's web view")
        XCTAssertEqual(litPaint.background, clear, "Nothing is washed behind it")
        XCTAssertTrue(litPaint.breathes, "The outline breathes while the sentence is spoken")

        try await web.setSpokenBeat(1)
        _ = try await web.apply("add(to: \"bill.why\", text: \"\"\"<p id=\"b\">It will ease by October.</p>\"\"\")", index: 3, beat: 1)
        try await pause()
        let onSecond = try await lit()
        XCTAssertEqual(onSecond, ["b"], "The next sentence lights only what it brought")

        try await web.setTheme("dark")
        try await pause()
        let afterRedraw = try await lit()
        XCTAssertEqual(afterRedraw, ["b"], "A redraw keeps the light")
        try await web.setTheme("light")

        try await web.setSpokenBeat(nil)
        try await pause(1000)
        let afterSpeech = try await lit()
        XCTAssertEqual(afterSpeech, [], "Nothing is lit once speech ends")
        let faded = try await paint(of: "b")
        XCTAssertEqual(faded, Paint(outline: clear, background: clear, breathes: false), "The light has faded out and is still")

        // The next answer counts its sentences from 0 again and must not light the first answer's.
        try await web.setSpokenBeat(0)
        try await pause()
        let nextAnswerStart = try await lit()
        XCTAssertEqual(nextAnswerStart, [], "An earlier answer's sentence 0 stays at rest")
        _ = try await web.apply("add(to: \"bill.why\", text: \"\"\"<p id=\"c\">Next month looks lower.</p>\"\"\")", index: 4, beat: 0)
        try await pause()
        let nextAnswer = try await lit()
        XCTAssertEqual(nextAnswer, ["c"])
        try await web.setSpokenBeat(nil)
    }

    func testAutoFadeAndKeepTrueAndIdleTeardown() async throws {
        let clock = ManualClock()
        let surface = FakeSurface()
        let coordinator = CanvasCoordinator(
            clock: clock,
            diagnostics: nil,
            fadeDelay: 8.0,
            idleTeardownDelay: 60.0,
            workWindowProvider: { CGRect(x: 0, y: 0, width: 800, height: 800) },
            surfaceFactory: { surface }
        )

        coordinator.applyCanvasStatement(ReleasedCanvasStatement(
            index: 0, beat: 0, actionName: "canvas",
            rawText: #"canvas(id: "c", title: "Temp")"#, canvasID: "c", keep: false
        ))
        try await Task.sleep(for: .milliseconds(30))
        coordinator.turnCompleted()

        clock.advance(by: 7.9)
        XCTAssertEqual(surface.hideCount, 0)

        clock.advance(by: 0.2)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(surface.hideCount, 1, "Non-kept canvas must fade out after fadeDelay")
        XCTAssertEqual(surface.resetCount, 1)
        XCTAssertEqual(surface.closeCount, 0)

        clock.advance(by: 60.1)
        XCTAssertEqual(surface.closeCount, 1, "Idle web view must tear down after idleTeardownDelay")

        // Now verify keep: true does not auto-fade.
        let keptSurface = FakeSurface()
        let keptCoordinator = CanvasCoordinator(
            clock: clock,
            diagnostics: nil,
            fadeDelay: 8.0,
            idleTeardownDelay: 60.0,
            workWindowProvider: { nil },
            surfaceFactory: { keptSurface }
        )
        keptCoordinator.applyCanvasStatement(ReleasedCanvasStatement(
            index: 0, beat: 0, actionName: "canvas",
            rawText: #"canvas(id: "k", title: "Kept", keep: true)"#, canvasID: "k", keep: true
        ))
        try await Task.sleep(for: .milliseconds(30))
        keptCoordinator.turnCompleted()
        clock.advance(by: 20.0)
        XCTAssertEqual(keptSurface.hideCount, 0, "keep: true canvas must stay on screen after turn completion")
    }

    func testDiagnosticsContainMetadataOnlyNoRawText() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oko-canvas-diag-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = DiagnosticStore(directory: dir)
        let surface = FakeSurface()
        let coordinator = CanvasCoordinator(
            clock: ManualClock(),
            diagnostics: store,
            workWindowProvider: { nil },
            surfaceFactory: { surface }
        )

        let secret = "SECRET_USER_PAYLOAD_998877"
        coordinator.applyCanvasStatement(ReleasedCanvasStatement(
            index: 0, beat: 2, actionName: "card",
            rawText: #"card(on: "c", md: "\#(secret)")"#, canvasID: "c", keep: nil
        ))
        try await Task.sleep(for: .milliseconds(40))
        await store.flush()

        let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        var combined = ""
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "jsonl" || url.pathExtension == "json",
               let text = try? String(contentsOf: url, encoding: .utf8) {
                combined += text + "\n"
            }
        }
        XCTAssertTrue(combined.contains("canvasStatementApplied"), "Expected canvasStatementApplied diagnostic record")
        XCTAssertTrue(combined.contains(#""action":"card""#), "Expected allowlisted action name")
        XCTAssertFalse(combined.contains(secret), "Diagnostic logs must never contain raw canvas statement text")
    }

    func testUserRequestReachesListenerAndRefusalIsRecordedWithoutItsContent() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oko-canvas-request-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = DiagnosticStore(directory: dir)
        let surface = FakeSurface()
        let coordinator = CanvasCoordinator(
            clock: ManualClock(),
            diagnostics: store,
            workWindowProvider: { nil },
            surfaceFactory: { surface }
        )
        var received: [CanvasUserRequest] = []
        coordinator.onCanvasUserRequest = { received.append($0) }
        coordinator.applyCanvasStatement(ReleasedCanvasStatement(
            index: 0, beat: 0, actionName: "canvas",
            rawText: #"canvas(id: "c", title: "Steps")"#, canvasID: "c", keep: true
        ))
        try await Task.sleep(for: .milliseconds(40))

        let ask = CanvasUserRequest.ask(canvasID: "c", text: "SECRET_QUESTION_112233")
        let link = CanvasUserRequest.openLink(try XCTUnwrap(URL(string: "https://example.com/SECRET_PATH_445566")))
        surface.onUserRequest?(ask)
        surface.onUserRequest?(link)
        XCTAssertEqual(received, [ask, link])

        surface.onUserRequestRefused?(.linkScheme)
        XCTAssertEqual(received.count, 2, "A refused request must not reach the listener")
        await store.flush()

        let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        var combined = ""
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "jsonl" || url.pathExtension == "json",
               let text = try? String(contentsOf: url, encoding: .utf8) {
                combined += text + "\n"
            }
        }
        XCTAssertTrue(combined.contains("canvasUserRequestRefused"), "Expected a record of the refusal")
        XCTAssertFalse(combined.contains("SECRET_"), "Diagnostic logs must never contain a question or an address from a canvas")
    }

    func testLivePageRequestsAreCheckedAndLucideLoadsOnlyWhenAsked() async throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let build = repo.appendingPathComponent("build/canvas-web", isDirectory: true)
        guard FileManager.default.fileExists(atPath: build.appendingPathComponent("renderer.js").path),
              FileManager.default.fileExists(atPath: build.appendingPathComponent("vendor/lucide.min.js").path) else {
            throw XCTSkip("build/canvas-web is not built with vendor/lucide.min.js")
        }
        let web = try await CanvasWebView.make(repository: repo, build: build, lockdown: .full)
        defer { web.close() }
        var requests: [CanvasUserRequest] = []
        var refusals: [CanvasUserRequest.Refusal] = []
        web.onUserRequest = { requests.append($0) }
        web.onUserRequestRefused = { refusals.append($0) }
        try await web.load()

        let before = try await web.call("return typeof globalThis.lucide", [:]) as? String
        XCTAssertEqual(before, "undefined", "Lucide must not be injected before the page asks for it")

        _ = try await web.call("""
            const post = (message) => webkit.messageHandlers.oko.postMessage(message);
            post({ type: 'ask', canvasId: 'c1', text: '  What comes next?  ' });
            post({ type: 'ask', canvasId: 'c1', text: '   ' });
            post({ type: 'openLink', url: 'https://example.com/a?b=1' });
            post({ type: 'openLink', url: 'javascript:alert(1)' });
            post({ type: 'openLink', url: 'file:///etc/passwd' });
            post({ type: 'library', name: 'lucide' });
            """, [:])
        let deadline = Date().addingTimeInterval(5)
        while !web.libraryInjections.contains(where: { $0.name == "lucide" }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(requests, [
            .ask(canvasID: "c1", text: "What comes next?"),
            .openLink(try XCTUnwrap(URL(string: "https://example.com/a?b=1"))),
        ])
        XCTAssertEqual(refusals, [.askEmpty, .linkScheme, .linkScheme])
        XCTAssertEqual(web.refusedUserRequests, refusals)
        XCTAssertEqual(web.libraryInjections.map(\.name), ["lucide"])
        let after = try await web.call("return typeof globalThis.lucide", [:]) as? String
        XCTAssertEqual(after, "object")
    }

    func testColumnTopLeftPlacementBesideWorkWindow() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 420, height: 300)

        // Work window on the left -> more room on the right.
        let leftWork = CGRect(x: 0, y: 0, width: 800, height: 900)
        let rightPos = CanvasPanel.columnTopLeft(size: size, beside: leftWork, in: visible, margin: 16)
        XCTAssertEqual(rightPos.x, 816, accuracy: 0.5)

        // Work window on the right -> more room on the left.
        let rightWork = CGRect(x: 640, y: 0, width: 800, height: 900)
        let leftPos = CanvasPanel.columnTopLeft(size: size, beside: rightWork, in: visible, margin: 16)
        XCTAssertEqual(leftPos.x, 204, accuracy: 0.5)

        // Fullscreen work window -> pinned cleanly inside right edge.
        let fullPos = CanvasPanel.columnTopLeft(size: size, beside: visible, in: visible, margin: 16)
        XCTAssertEqual(fullPos.x, 1440 - 16 - 420, accuracy: 0.5)
    }

    private static func display(frame: CGRect, quartzOrigin: CGPoint) -> DisplaySignature {
        DisplaySignature(displayID: 1, displayBoundsCG: CGRect(origin: quartzOrigin, size: frame.size), displayFrameAppKit: frame,
                         backingScaleFactor: 2, frontmostPID: nil, frontmostBundleID: nil, frontmostWindowID: nil, frontmostWindowBounds: nil)
    }

    /// A canvas arrow to a screen point lands where the model saw it: the page covers the visible
    /// frame, so the screen picture starts above it, under the menu bar.
    func testScreenRectPlacesTheModelsScreenOnThePage() throws {
        let main = Self.display(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), quartzOrigin: .zero)
        // Visible frame: below a 33 pt menu bar, above a 60 pt Dock.
        let page = CGRect(x: 0, y: 60, width: 1512, height: 889)
        let rect = try XCTUnwrap(LiveCanvasWebSurface.screenRect(of: main, onPageCovering: page))
        XCTAssertEqual(rect, CGRect(x: 0, y: -33, width: 1512, height: 982))

        // A display to the right of the page's: its square lies off the page, so the page draws none of its points.
        let right = Self.display(frame: CGRect(x: 1512, y: 0, width: 1440, height: 900), quartzOrigin: CGPoint(x: 1512, y: 82))
        let off = try XCTUnwrap(LiveCanvasWebSurface.screenRect(of: right, onPageCovering: page))
        XCTAssertEqual(off, CGRect(x: 1512, y: 49, width: 1440, height: 900))
        XCTAssertNil(LiveCanvasWebSurface.screenRect(of: main, onPageCovering: .zero))
    }

    func testScreenPictureReachesThePageMadeAfterItAndEachChange() async throws {
        let clock = ManualClock()
        let surface = FakeSurface()
        let coordinator = CanvasCoordinator(
            clock: clock,
            diagnostics: nil,
            fadeDelay: 8.0,
            idleTeardownDelay: 60.0,
            workWindowProvider: { nil },
            surfaceFactory: { surface }
        )
        let main = Self.display(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), quartzOrigin: .zero)
        coordinator.setScreen(main)
        let pacer = StagePacer(clock: clock)
        pacer.onEmitCanvasStatement = { coordinator.applyCanvasStatement($0) }
        pacer.beginTurn(speechActive: true)
        for action in try parseActions("""
            say("This setting.")
            canvas(id: "c", title: "Setting")
            arrow(from: "c", to: [472, 332])
            """) { pacer.receive(action) }
        pacer.onBeatStarted(0, estimatedDuration: 1.0)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(surface.appliedStatements.count, 2)
        XCTAssertEqual(surface.screens, [main], "The page learns of the screen before its first statement")

        coordinator.setScreen(nil)
        XCTAssertEqual(surface.screens, [main, nil])
    }

    func testCanvasAppFilesBundleModeAllowlistAndTraversalRefusal() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("oko-canvas-files-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("CanvasWeb", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try "<html></html>".write(to: bundle.appendingPathComponent("native.html"), atomically: true, encoding: .utf8)
        try "secret".write(to: root.appendingPathComponent("outside.txt"), atomically: true, encoding: .utf8)

        let files = CanvasAppFiles(bundle: bundle)
        let ok = files.file(for: CanvasAppFiles.page)
        XCTAssertEqual(ok?.lastPathComponent, "native.html")
        XCTAssertNil(files.file(for: URL(string: "oko-canvas://app/../outside.txt")!))
        XCTAssertNil(files.file(for: URL(string: "oko-canvas://app/unknown.js")!))
        XCTAssertNil(files.file(for: URL(string: "https://example.com/native.html")!))
    }

    func testCanvasStyleAppliesOnStartupAndUpdatesOpenCanvasesImmediately() async throws {
        XCTAssertNil(CanvasStyle.glass.webAttributeValue)
        XCTAssertEqual(CanvasStyle.paper.webAttributeValue, "paper")
        XCTAssertEqual(CanvasStyle.glassPaper.webAttributeValue, "glass-paper")

        let surface = FakeSurface()
        let coordinator = CanvasCoordinator(
            clock: ManualClock(),
            diagnostics: nil,
            initialStyle: .paper,
            workWindowProvider: { nil },
            surfaceFactory: { surface }
        )
        coordinator.applyCanvasStatement(ReleasedCanvasStatement(
            index: 0, beat: 0, actionName: "canvas",
            rawText: #"canvas(id: "c", title: "Styled")"#, canvasID: "c", keep: false
        ))
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(surface.appliedStyles, [.paper])

        coordinator.setStyle(.glassPaper)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(surface.appliedStyles, [.paper, .glassPaper])

        coordinator.setStyle(.glass)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(surface.appliedStyles, [.paper, .glassPaper, .glass])
    }

    func testUserInteractionPinsCanvasAndCancelsAutoFade() async throws {
        let clock = ManualClock()
        let surface = FakeSurface()
        var interactionHandler: (() -> Void)?
        let coordinator = CanvasCoordinator(
            clock: clock,
            diagnostics: nil,
            fadeDelay: 8.0,
            idleTeardownDelay: 60.0,
            workWindowProvider: { nil },
            surfaceFactory: { surface }
        )
        // Simulate CanvasPanel/WebView firing onUserInteraction after turnCompleted.
        coordinator.applyCanvasStatement(ReleasedCanvasStatement(
            index: 0, beat: 0, actionName: "canvas",
            rawText: #"canvas(id: "c", title: "Temp")"#, canvasID: "c", keep: false
        ))
        try await Task.sleep(for: .milliseconds(30))
        coordinator.turnCompleted()
        clock.advance(by: 4.0)
        coordinator.setPinned(true)
        clock.advance(by: 20.0)
        XCTAssertEqual(surface.hideCount, 0, "Pinned canvas after user interaction must not auto-fade")
        _ = interactionHandler
    }

    func testClampedTopLeftKeepsDraggedPositionInsideVisibleFrame() {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 803)
        let size = CGSize(width: 470, height: 400)

        let inside = CanvasPanel.clampedTopLeft(CGPoint(x: 300, y: 700), size: size, in: visible, margin: 8)
        XCTAssertEqual(inside.x, 300, accuracy: 0.5)
        XCTAssertEqual(inside.y, 700, accuracy: 0.5)

        // If the panel grows taller after a user drag, bottom edge stays inside visibleFrame.
        let clampedBottom = CanvasPanel.clampedTopLeft(CGPoint(x: 300, y: 200), size: size, in: visible, margin: 8)
        XCTAssertEqual(clampedBottom.y, 408, accuracy: 0.5)

        // Right edge stays inside visibleFrame.
        let clampedRight = CanvasPanel.clampedTopLeft(CGPoint(x: 1100, y: 700), size: size, in: visible, margin: 8)
        XCTAssertEqual(clampedRight.x, 1280 - 470 - 8, accuracy: 0.5)
    }

    func testLiveNativeCanvasMultiCanvasMinimizeCloseScrollAndDarkMode() async throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let build = repo.appendingPathComponent("build/canvas-web", isDirectory: true)
        guard FileManager.default.fileExists(atPath: build.appendingPathComponent("renderer.js").path) else {
            throw XCTSkip("build/canvas-web/renderer.js not built")
        }
        let spec = try JSONSerialization.jsonObject(
            with: Data(contentsOf: repo.appendingPathComponent("Design/present/canvas/spec.json"))
        )
        let web = try await CanvasWebView.make(repository: repo, build: build, lockdown: .full)
        let panel = CanvasPanel(webView: web.webView, passThrough: .outsideCanvases)
        panel.setBackdropStyle(enabled: true, cornerRadius: 22)
        defer {
            panel.stopFollowingPointer()
            panel.orderOut(nil)
            web.close()
            panel.close()
        }

        var dismissedIDs: [String] = []
        web.onCanvasDismissed = { id in dismissedIDs.append(id) }

        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 803)
        panel.placeFullscreen(in: visible)
        let maxH = Double(max(240, visible.height - 32))
        web.onLayout = { layout in
            if layout.canvases.isEmpty {
                panel.orderOut(nil)
            } else {
                panel.placeFullscreen(in: visible)
                panel.setCanvasSlots(layout.canvases.map { CanvasPanel.CanvasSlot(id: $0.id, rect: $0.rect) })
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            }
        }

        let outDir = repo.appendingPathComponent("build/canvas-ux-audit", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        func snap(_ name: String) async throws {
            let img = try await web.webView.takeSnapshot(configuration: nil)
            if let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: outDir.appendingPathComponent("\(name).png"))
            }
        }

        try await web.load()
        _ = try await web.start(
            spec: spec,
            format: "html",
            theme: "light",
            style: .glass,
            maxHeight: maxH,
            viewportWidth: Double(visible.width),
            viewportHeight: Double(visible.height),
            columnX: Double(visible.width - 422 - 16),
            settle: "measure"
        )

        // 1. Open Canvas 1 with rich content, measure its full height
        let c1Stmts = [
            #"canvas(id: "c1", title: "Why a soft shadow gets a hard edge")"#,
            #"card(on: "c1", text: "**Step 1:** CSS box-shadow extends beyond the panel frame when PAD is smaller than the blur radius.")"#,
            #"card(on: "c1", text: "**Step 2:** Tightening the shadow and using a full-screen click-through panel prevents rectangular clipping.")"#,
            #"card(on: "c1", text: "**Step 3:** Visible result stays crisp on all four sides.")"#
        ]
        for (i, s) in c1Stmts.enumerated() {
            let applied = try await web.apply(s, index: i, beat: 0)
            XCTAssertTrue(applied.issues.isEmpty)
        }
        try await Task.sleep(for: .milliseconds(300))
        let c1Before = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "c1" }))
        XCTAssertGreaterThan(c1Before.h, 200, "Canvas 1 should measure full natural height")

        // 2. Collapse Canvas 1 -> THEN Canvas 2 arrives + card streams into collapsed c1 -> THEN expand Canvas 1
        _ = try await web.call(#"okoCanvas.toggleCollapse("c1")"#, [:])
        try await Task.sleep(for: .milliseconds(150))
        let c1Collapsed = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "c1" }))
        XCTAssertLessThanOrEqual(c1Collapsed.h, 40)

        let c2Stmts = [
            #"canvas(id: "c2", title: "Momentum = mass × velocity")"#,
            #"card(on: "c2", text: "3,000 kg together · 0 m/s. After impact: still zero total momentum.")"#,
            #"card(on: "c2", text: "Extra card on canvas 2 to verify both canvases fit without truncation.")"#,
            #"card(on: "c1", text: "Card streamed into c1 while collapsed — must appear cleanly on expand.")"#
        ]
        for (i, s) in c2Stmts.enumerated() {
            _ = try await web.apply(s, index: 10 + i, beat: 1)
        }
        try await Task.sleep(for: .milliseconds(250))

        // Expand Canvas 1 again -> must restore full content height (even taller now with 4 cards!), NOT collapse to 48px!
        _ = try await web.call(#"okoCanvas.toggleCollapse("c1")"#, [:])
        try await Task.sleep(for: .milliseconds(250))
        let c1Expanded = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "c1" }))
        XCTAssertGreaterThanOrEqual(c1Expanded.h, c1Before.h, "Expanding c1 after c2 appeared must restore full height")

        // 3. Move Canvas 1 independently -> Canvas 2 must NOT move at all!
        let c2BeforeMove = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "c2" }))
        web.moveCanvas(id: "c1", x: 120, y: 140)
        web.finishMove(id: "c1")
        try await Task.sleep(for: .milliseconds(250))
        let c1AfterMove = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "c1" }))
        let c2AfterMove = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "c2" }))
        XCTAssertEqual(c1AfterMove.x, 120, accuracy: 2)
        XCTAssertEqual(c1AfterMove.y, 140, accuracy: 2)
        XCTAssertEqual(c2AfterMove.x, c2BeforeMove.x, accuracy: 2, "Moving c1 must not move c2 horizontally")
        try await snap("05_independent_move_and_expand")

        // 4. Streaming a new card into moved c1 must keep c1 at (120, 140)
        _ = try await web.apply(#"card(on: "c1", text: "Streamed after move — stays at user position.")"#, index: 50, beat: 2)
        try await Task.sleep(for: .milliseconds(250))
        let c1AfterStream = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "c1" }))
        XCTAssertEqual(c1AfterStream.x, 120, accuracy: 2)
        XCTAssertEqual(c1AfterStream.y, 140, accuracy: 2)

        // 5. Z-order focus: bringToFront("c2") places c2 last (top-most)
        web.bringToFront(id: "c2")
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(web.latestLayout?.canvases.last?.id, "c2")

        // 6. Close c1 while streaming a late card to c1 -> must stay closed!
        _ = try await web.call(#"document.querySelector('section[data-id="c1"] .oko-close')?.click();"#, [:])
        _ = try await web.apply(#"card(on: "c1", text: "Late streaming statement after close")"#, index: 100, beat: 2)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(dismissedIDs.contains("c1"))
        XCTAssertEqual(web.latestLayout?.canvases.map(\.id), ["c2"])

        // 7. Live theme switch (light -> dark) + 8 stacked canvases must stay inside viewport height
        try await web.setTheme("dark")
        try await web.reset()
        for k in 1...8 {
            _ = try await web.apply("canvas(id: \"s\(k)\", title: \"Stack \(k)\")", index: 200 + k * 2, beat: 0)
            _ = try await web.apply("card(on: \"s\(k)\", text: \"Body content for stacked canvas \(k).\")", index: 201 + k * 2, beat: 0)
        }
        try await Task.sleep(for: .milliseconds(350))
        let l8 = try XCTUnwrap(web.latestLayout)
        XCTAssertEqual(l8.canvases.count, 8)
        let bottomMost = l8.canvases.map { $0.y + $0.h }.max() ?? 0
        XCTAssertLessThanOrEqual(bottomMost, Double(visible.height) - 16, "8 stacked canvases must fit inside viewport without bottom overflow")

        // 8. clearForHide restores full click-through
        panel.clearForHide()
        XCTAssertTrue(panel.ignoresMouseEvents)
    }

    func testResizeEdgesAndResizedRectClamping() {
        let rect = CGRect(x: 100, y: 80, width: 420, height: 300)
        // Interior center -> no resize edges
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 300, y: 200), in: rect), [])
        // Left, right, top, bottom edges
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 103, y: 200), in: rect), .left)
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 517, y: 200), in: rect), .right)
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 250, y: 83), in: rect), .top)
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 250, y: 377), in: rect), .bottom)
        // Corners
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 104, y: 84), in: rect), [.left, .top])
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 104, y: 376), in: rect), [.left, .bottom])
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 516, y: 376), in: rect), [.right, .bottom])
        // Top-right controls zone must NOT hijack close/collapse buttons
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 500, y: 95), in: rect), [])
        // Collapsed pill height (36pt) must NOT expose resize edges
        let pillRect = CGRect(x: 100, y: 80, width: 180, height: 36)
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: 102, y: 98), in: pillRect), [])

        // Clamping min width/height & viewport margins
        let shrunk = CanvasPanel.resizedRect(from: rect, edges: [.right, .bottom], dx: -400, dy: -300, viewportSize: CGSize(width: 1280, height: 800))
        XCTAssertEqual(shrunk.width, CanvasPanel.minCanvasWidth, accuracy: 0.5)
        XCTAssertEqual(shrunk.height, CanvasPanel.minCanvasHeight, accuracy: 0.5)

        let grown = CanvasPanel.resizedRect(from: rect, edges: [.right, .bottom], dx: 2000, dy: 2000, viewportSize: CGSize(width: 1280, height: 800))
        XCTAssertLessThanOrEqual(grown.maxX, 1280 - 24 + 0.5)
        XCTAssertLessThanOrEqual(grown.maxY, 800 - 24 + 0.5)
    }

    func testOpenCanvasesSummaryAndRuntimeContext() throws {
        let emptyCtx = try AgentPrompts.runtimeContext(workspace: URL(fileURLWithPath: "/tmp/work"), hostActions: ["open"])
        XCTAssertFalse(emptyCtx.contains("open_canvases"), "Runtime context must omit open_canvases when none are open")

        let summaries = [
            OpenCanvasSummary(id: "coast", title: "Lighthouse", x: 100, y: 120, w: 420, h: 280, collapsed: false),
            OpenCanvasSummary(id: "notes", title: "Notes", x: 620, y: 40, w: 360, h: 36, collapsed: true),
        ]
        let populatedCtx = try AgentPrompts.runtimeContext(workspace: URL(fileURLWithPath: "/tmp/work"), hostActions: ["open"], openCanvases: summaries)
        XCTAssertTrue(populatedCtx.contains("\"open_canvases\""))
        XCTAssertTrue(populatedCtx.contains("\"id\":\"coast\""))
        XCTAssertTrue(populatedCtx.contains("\"title\":\"Lighthouse\""))
        XCTAssertTrue(populatedCtx.contains("\"collapsed\":true"))
        XCTAssertFalse(populatedCtx.contains("\"keep\""), "Open canvas summary should stay compact without keep or parts")
    }

    func testCanvasCoordinatesLiveSVGResizeOverlapBlurAndEdgeStrips() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = repo.appendingPathComponent("build/canvas-web", isDirectory: true)
        let specURL = repo.appendingPathComponent("Design/present/canvas/spec.json")
        guard FileManager.default.fileExists(atPath: build.appendingPathComponent("renderer.js").path) else {
            throw XCTSkip("build/canvas-web/renderer.js not built")
        }
        let spec = try JSONSerialization.jsonObject(with: Data(contentsOf: specURL))
        let web = try await CanvasWebView.make(repository: repo, build: build, lockdown: .full)
        defer { web.close() }
        let panel = CanvasPanel(webView: web.webView, passThrough: .outsideCanvases)
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 800)
        panel.placeFullscreen(in: visible)
        defer { panel.stopFollowingPointer(); panel.clearForHide(); panel.close() }
        try await web.load()
        try await web.start(spec: spec, format: "html", theme: "light", style: .glass, maxHeight: 752, viewportWidth: 1280, viewportHeight: 800, columnX: 834, settle: "measure")

        // 1. Coordinates x=100, y=120 -> ~128px, ~96px (not default right column at 834px)
        let r1 = try await web.apply(#"canvas(id: "left", title: "Coffee", w: 420, x: 100, y: 120, keep: true)"#, index: 0, beat: 0)
        XCTAssertTrue(r1.issues.isEmpty, "canvas() with x/y should have zero spec issues: \(r1.issues)")
        _ = try await web.apply(##"html(on: "left", id: "pic", text: """<svg viewBox="0 0 388 220" style="width:100%;height:auto;display:block"><rect x="10" y="10" width="368" height="200" rx="12" fill="none" stroke="#111" stroke-width="4"/><circle cx="194" cy="110" r="60" fill="#8B5A2B" stroke="#111" stroke-width="4"/></svg>""")"##, index: 1, beat: 0)
        try await Task.sleep(for: .milliseconds(420))

        let leftBefore = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "left" }))
        XCTAssertEqual(leftBefore.x, 128, accuracy: 4, "x: 100 on 1280px viewport should place canvas near 128px")
        XCTAssertEqual(leftBefore.y, 96, accuracy: 4, "y: 120 on 800px viewport should place canvas near 96px")
        XCTAssertEqual(leftBefore.title, "Coffee")

        // 2. Live SVG width reflow during resizeCanvas() BEFORE finishResize()
        let partWidthBefore = try await web.call(#"return document.querySelector('section[data-id="left"] .oko-part.oko-html').offsetWidth"#, [:]) as? Double ?? 0
        XCTAssertEqual(partWidthBefore, 388, accuracy: 4)
        web.resizeCanvas(id: "left", x: 128, y: 96, width: 620, height: 420)
        try await Task.sleep(for: .milliseconds(120))
        let partWidthDuringDrag = try await web.call(#"return document.querySelector('section[data-id="left"] .oko-part.oko-html').offsetWidth"#, [:]) as? Double ?? 0
        XCTAssertEqual(partWidthDuringDrag, 586, accuracy: 4, "SVG container width must scale live during drag before finishResize")
        web.finishResize(id: "left")
        try await Task.sleep(for: .milliseconds(150))

        // 2b. Calling canvas(id: "left", x: 500, y: 500) without `w:` moves the canvas to x=640, y=356 (clamped: 800-420-24)
        //     AND preserves the user's resized width (620px outer) instead of snapping internal SVG to 420px!
        _ = try await web.apply(#"canvas(id: "left", title: "Coffee", x: 500, y: 500, keep: true)"#, index: 10, beat: 1)
        try await Task.sleep(for: .milliseconds(250))
        let leftMoved = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "left" }))
        XCTAssertEqual(leftMoved.x, 640, accuracy: 6, "Model x:500 must override previous userPos and move canvas")
        XCTAssertEqual(leftMoved.y, 356, accuracy: 6, "Model y:500 on 420px-tall canvas must move and clamp cleanly inside viewport")
        XCTAssertEqual(leftMoved.w, 620, accuracy: 6, "Omitting w: on update must preserve user-resized width")

        // 2c. Collapsing shrinks to a compact pill anchored at top-left, expanding restores width
        web.toggleCollapse(id: "left")
        try await Task.sleep(for: .milliseconds(200))
        let leftCollapsed = try XCTUnwrap(web.latestLayout?.canvases.first(where: { $0.id == "left" }))
        XCTAssertLessThanOrEqual(leftCollapsed.w, 240, "Collapsed canvas should shrink to a compact pill")
        XCTAssertEqual(leftCollapsed.x, leftMoved.x, accuracy: 4, "Collapsed pill should stay anchored at top-left X")
        web.toggleCollapse(id: "left")
        try await Task.sleep(for: .milliseconds(200))

        // 3. Dedicated resize edge strips exist
        let stripCount = try await web.call(#"return document.querySelectorAll('section[data-id="left"] .oko-resize-edge').length"#, [:]) as? Int ?? 0
        XCTAssertEqual(stripCount, 7, "Each canvas must have 7 resize edge/corner cursor strips")

        // 3b. Signature eyes are driven by Design/eyes/engine.js inside .oko-bar-eyes, and ● dot is removed
        let eyeInfo = try await web.call(#"return okoCanvas.inspectEyes('left')"#, [:]) as? [String: Any]
        XCTAssertEqual(eyeInfo?["paths"] as? Int, 2, "Canvas eyes must render both SVG paths via Eyes engine")
        let keptDotCount = try await web.call(#"return document.querySelectorAll('section[data-id="left"] .oko-kept').length"#, [:]) as? Int ?? -1
        XCTAssertEqual(keptDotCount, 0, "Non-clickable ● kept dot must be removed")

        // 3c. Body text is selectable for copying
        let bodySelect = try await web.call(#"return getComputedStyle(document.querySelector('section[data-id="left"] .oko-body')).webkitUserSelect || getComputedStyle(document.querySelector('section[data-id="left"] .oko-body')).userSelect"#, [:]) as? String ?? ""
        XCTAssertEqual(bodySelect, "text", "Canvas body text must be selectable for copy")

        // 4. Overlapping canvas backdrop blur active on glass, none on paper (no cascade)
        _ = try await web.apply(#"canvas(id: "top", title: "Top", w: 420, x: 200, y: 160, keep: true)"#, index: 2, beat: 0)
        _ = try await web.apply(#"card(on: "top", text: "Overlapping card on top of Coffee.")"#, index: 3, beat: 0)
        try await Task.sleep(for: .milliseconds(200))
        let glassBlur = try await web.call(#"return getComputedStyle(document.querySelector('section[data-id="top"]')).backdropFilter || getComputedStyle(document.querySelector('section[data-id="top"]')).webkitBackdropFilter"#, [:]) as? String ?? ""
        XCTAssertTrue(glassBlur.contains("blur("), "Glass canvas must have backdrop-filter blur to prevent sibling bleed-through, got: \(glassBlur)")

        try await web.setStyle(.paper)
        try await Task.sleep(for: .milliseconds(100))
        let paperBlur = try await web.call(#"return getComputedStyle(document.querySelector('section[data-id="top"]')).backdropFilter || getComputedStyle(document.querySelector('section[data-id="top"]')).webkitBackdropFilter"#, [:]) as? String ?? ""
        XCTAssertEqual(paperBlur, "none", "Paper style must remain unaffected (no blur cascade)")

        // Restore glass and snapshot overlapping canvases for visual inspection
        try await web.setStyle(.glass)
        try await Task.sleep(for: .milliseconds(150))
        let outDir = URL(fileURLWithPath: "/Users/aryaveer/.local-system/scratch/2026-11-26/canvas-visual-check", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let cfg = WKSnapshotConfiguration()
        cfg.rect = CGRect(x: 100, y: 70, width: 700, height: 480)
        let img = try await web.webView.takeSnapshot(configuration: cfg)
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: outDir.appendingPathComponent("overlap-blur-and-live-resize.png"))
        }
    }

    func testTitleBarControlsHitZonesAndResizeExclusion() {
        let rect = CGRect(x: 100, y: 80, width: 420, height: 300)
        // Minimize button's left side (maxX - 67, previously inside the 56px drag zone) must hit .minimize, not resize.
        XCTAssertEqual(CanvasPanel.titleBarControl(for: CGPoint(x: rect.maxX - 67, y: rect.minY + 17), in: rect), .minimize)
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: rect.maxX - 67, y: rect.minY + 2), in: rect), [])
        // Close button's top-right edge (previously trapped by the 4px resize gap) must hit .close, not resize.
        XCTAssertEqual(CanvasPanel.titleBarControl(for: CGPoint(x: rect.maxX - 2, y: rect.minY + 1), in: rect), .close)
        XCTAssertEqual(CanvasPanel.resizeEdges(for: CGPoint(x: rect.maxX - 2, y: rect.minY + 1), in: rect), [])
        // Collapsed pill still exposes both minimize (expand) and close hit zones.
        let pill = CGRect(x: 100, y: 80, width: 180, height: 36)
        XCTAssertEqual(CanvasPanel.titleBarControl(for: CGPoint(x: pill.maxX - 55, y: pill.minY + 18), in: pill), .minimize)
        XCTAssertEqual(CanvasPanel.titleBarControl(for: CGPoint(x: pill.maxX - 18, y: pill.minY + 18), in: pill), .close)
        // Left of controls zone is drag area, not a control.
        XCTAssertNil(CanvasPanel.titleBarControl(for: CGPoint(x: rect.maxX - 85, y: rect.minY + 17), in: rect))
    }

    func testLiveNativeCanvasHoverMirroringCloseBridgeAndNoTopHairline() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = repo.appendingPathComponent("build/canvas-web", isDirectory: true)
        guard FileManager.default.fileExists(atPath: build.appendingPathComponent("renderer.js").path) else {
            throw XCTSkip("build/canvas-web/renderer.js not built")
        }
        let spec = try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appendingPathComponent("Design/present/canvas/spec.json")))
        let web = try await CanvasWebView.make(repository: repo, build: build, lockdown: .full)
        defer { web.close() }
        var dismissed: [String] = []
        web.onCanvasDismissed = { dismissed.append($0) }
        try await web.load()
        _ = try await web.start(spec: spec, format: "html", theme: "light", style: .glass, maxHeight: 752, viewportWidth: 1280, viewportHeight: 800, columnX: 834, settle: "measure")
        _ = try await web.apply(#"canvas(id: "c1", title: "Test", keep: true)"#, index: 0, beat: 0)
        _ = try await web.apply(#"card(on: "c1", text: "Hello")"#, index: 1, beat: 0)
        try await Task.sleep(for: .milliseconds(150))

        // Top gradient hairline (::before) must be removed.
        let beforeContent = try await web.call(#"return getComputedStyle(document.querySelector('section[data-id="c1"]'), '::before').content"#, [:]) as? String ?? ""
        XCTAssertEqual(beforeContent, "none", "Top gradient hairline ::before must be removed")

        // Native hover mirroring toggles .is-hovered on the canvas and targeted control button.
        web.setHover(canvasID: "c1", control: "close")
        try await Task.sleep(for: .milliseconds(80))
        let closeHovered = try await web.call(#"return document.querySelector('section[data-id="c1"]').classList.contains('is-hovered') && document.querySelector('section[data-id="c1"] .oko-close').classList.contains('is-hovered')"#, [:]) as? Bool ?? false
        XCTAssertTrue(closeHovered, "setHover must highlight both canvas and close button")

        web.setHover(canvasID: nil, control: nil)
        try await Task.sleep(for: .milliseconds(80))
        let cleared = try await web.call(#"return !document.querySelector('section[data-id="c1"]').classList.contains('is-hovered') && !document.querySelector('section[data-id="c1"] .oko-close').classList.contains('is-hovered')"#, [:]) as? Bool ?? false
        XCTAssertTrue(cleared, "Clearing hover must remove .is-hovered classes")

        // Native close bridge dismisses the canvas cleanly.
        web.closeCanvas(id: "c1")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(dismissed, ["c1"])
        XCTAssertEqual(web.latestLayout?.canvases.count, 0)
    }

    func testLiveNativeCanvasEyesExpressionLifecycle() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = repo.appendingPathComponent("build/canvas-web", isDirectory: true)
        guard FileManager.default.fileExists(atPath: build.appendingPathComponent("renderer.js").path) else {
            throw XCTSkip("build/canvas-web/renderer.js not built")
        }
        let spec = try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appendingPathComponent("Design/present/canvas/spec.json")))
        let web = try await CanvasWebView.make(repository: repo, build: build, lockdown: .full)
        defer { web.close() }
        try await web.load()
        _ = try await web.start(spec: spec, format: "html", theme: "light", style: .glass, maxHeight: 752, viewportWidth: 1280, viewportHeight: 800, columnX: 834, settle: "measure")

        func inspect(_ id: String) async throws -> [String: Any]? {
            try await web.call("return okoCanvas.inspectEyes(id)", ["id": id]) as? [String: Any]
        }
        func requireInspect(_ id: String) async throws -> [String: Any] {
            let value = try await inspect(id)
            return try XCTUnwrap(value)
        }

        // 1. Canvas arrives -> wakes up with 2 rendered eye paths.
        _ = try await web.apply(#"canvas(id: "life", title: "Lifecycle", keep: true)"#, index: 0, beat: 0)
        let onArrive = try await requireInspect("life")
        XCTAssertEqual(onArrive["paths"] as? Int, 2)
        XCTAssertEqual(onArrive["act"] as? String, "wake")

        // 2. Spoken beat lights a part on this canvas -> eyes enter speaking.
        _ = try await web.apply(#"card(on: "life", text: "Hello world")"#, index: 1, beat: 0)
        try await web.setSpokenBeat(0)
        try await Task.sleep(for: .milliseconds(80))
        let whileSpeaking = try await requireInspect("life")
        XCTAssertEqual(whileSpeaking["state"] as? String, "speaking")

        // 3. Spoken beat ends -> celebrates with done act.
        try await web.setSpokenBeat(nil)
        try await Task.sleep(for: .milliseconds(80))
        let onDone = try await requireInspect("life")
        XCTAssertEqual(onDone["act"] as? String, "done")

        // 4. Collapse -> sleep; expand -> wake.
        web.toggleCollapse(id: "life")
        try await Task.sleep(for: .milliseconds(100))
        let whileCollapsed = try await requireInspect("life")
        XCTAssertEqual(whileCollapsed["state"] as? String, "sleep")

        web.toggleCollapse(id: "life")
        try await Task.sleep(for: .milliseconds(100))
        let onExpand = try await requireInspect("life")
        XCTAssertEqual(onExpand["act"] as? String, "wake")

        // 5. Interrupt -> interrupted act.
        web.interrupt()
        try await Task.sleep(for: .milliseconds(100))
        let onInterrupt = try await requireInspect("life")
        XCTAssertEqual(onInterrupt["act"] as? String, "interrupted")

        // 6. Close -> unmounts eyes cleanly after leave animation.
        web.closeCanvas(id: "life")
        try await Task.sleep(for: .milliseconds(350))
        let afterClose = try await inspect("life")
        XCTAssertNil(afterClose, "Closed canvas eyes must unmount cleanly")
    }
}
