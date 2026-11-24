// File: CanvasCoordinatorTests.swift
// Offline unit tests covering native canvas integration: single-clock pacing with StagePacer,
// stale-watch mark-only expiry, interruption handling, keep/auto-fade/idle teardown,
// metadata-only diagnostics, work-window placement, and CanvasAppFiles bundle allowlist.

import XCTest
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

        var appliedStatements: [(raw: String, index: Int, beat: Int)] = []
        var appliedStyles: [CanvasStyle] = []
        var resetCount = 0
        var showCount = 0
        var hideCount = 0
        var closeCount = 0
        var placedFrames: [(width: Double, height: Double, canvases: [CGRect], workWindow: CGRect?)] = []

        func apply(_ raw: String, index: Int, beat: Int) async throws -> CanvasApplied {
            appliedStatements.append((raw, index, beat))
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
}
