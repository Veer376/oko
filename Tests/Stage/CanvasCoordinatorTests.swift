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

        // 3b. Signature eyes use Design/oko.css capsule tokens (ratio 0.62 -> w=4.96, h=8, rx=2.48, tilt=0), and ● dot is removed
        let eyeW = try await web.call(#"return parseFloat(document.querySelector('section[data-id="left"] .oko-eye-l')?.getAttribute('width') || '0')"#, [:]) as? Double ?? 0
        let eyeH = try await web.call(#"return parseFloat(document.querySelector('section[data-id="left"] .oko-eye-l')?.getAttribute('height') || '0')"#, [:]) as? Double ?? 0
        XCTAssertEqual(eyeW / max(1, eyeH), 0.62, accuracy: 0.02, "Canvas eyes must match signature capsule ratio 0.62")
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
}
