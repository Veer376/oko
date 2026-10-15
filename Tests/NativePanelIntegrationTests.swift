import AppKit
import XCTest
@testable import MacVoiceCompanion

/// Exercises the actual AppKit panels + hosted SwiftUI scroll view, not just
/// their geometry formulas. No cursor movement or synthetic keyboard events.
@MainActor
final class NativePanelIntegrationTests: XCTestCase {
    func testCompactPointerDismissesThroughOwnerWithoutDiscardingStateOrReplacingWindow() async throws {
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let presentation = SidePanelPresentation()
        let pill = PillPanelController(animateTransitions: false, automaticPointerSampling: false)
        var owner = ConversationPresentationState(); owner.voiceInvoked()
        let actions = SidePanelActions(onClose: { [weak pill] in owner.close(); pill?.hideCompactContent() })
        pill.configureConversation(presentation: presentation, actions: actions)
        defer { pill.hide() }
        pill.show(.init()); pill.showCompactContent()
        let card = try XCTUnwrap(pill.nativeWindows().content), root = card.contentView
        let frame = card.frame
        XCTAssertLessThanOrEqual(frame.height, 168)
        pill.sampleCompactPointer(.init(x: frame.midX, y: frame.midY), buttons: false, now: 0)
        XCTAssertTrue(pill.isCompactInteractionProtected)
        presentation.compactPreviewOpen = true
        let away = NSPoint(x: frame.maxX + 100, y: frame.midY)
        pill.sampleCompactPointer(away, buttons: false, now: 10)
        XCTAssertEqual(owner.mode, .compact)
        presentation.compactPreviewOpen = false
        pill.sampleCompactPointer(away, buttons: false, now: 11)
        pill.sampleCompactPointer(away, buttons: false, now: 11.2)
        XCTAssertEqual(owner.mode, .hidden)
        XCTAssertFalse(card.isVisible)
        pill.show(.init(phase: .ready, transcript: "Late transcript"), agent: .init(phase: .completed, answer: "Late answer"))
        XCTAssertFalse(card.isVisible, "Streaming updates cannot reopen dismissed content")
        owner.toggle(); pill.showCompactContent()
        XCTAssertTrue(card.isVisible)
        XCTAssertTrue(pill.nativeWindows().content === card)
        XCTAssertTrue(card.contentView === root)
    }

    func testHostedCompactFixtureWithGlassControlsAndTotalTime() async throws {
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let presentation = SidePanelPresentation(), id = UUID()
        presentation.setFocus(.submission(id))
        presentation.update(timeline: .init(items: [
            .init(id: id.uuidString, turnID: "fixture", itemID: "u", kind: .user, text: "Summarize the change", status: "completed"),
            .init(id: "a", turnID: "fixture", itemID: "a", kind: .assistant,
                  text: "**Ready.** The compact card now stays reachable and dismisses when you move away.", status: "completed")
        ], turns: [.init(id: "fixture", status: "completed", durationMS: 2400)]), agent: .init(phase: .completed))
        let pill = PillPanelController(animateTransitions: false, automaticPointerSampling: false)
        pill.configureConversation(presentation: presentation, actions: .init())
        defer { pill.hide() }
        pill.show(.init()); pill.showCompactContent()
        let window = try XCTUnwrap(pill.nativeWindows().content)
        window.appearance = NSAppearance(named: .aqua)
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); window.contentView?.layoutSubtreeIfNeeded() }
        let view = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: "/private/tmp/companion-polish-compact.png"))
        XCTAssertGreaterThan(data.count, 1000)
        XCTAssertEqual(window.frame.height, SidePanelTokens.compactCardHeight)
    }

    func testSharedSurfacesCanMoveWithoutReplacingWindowsOrDraft() async throws {
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let model = SidePanelPresentation()
        let draft = SidePanelComposerModel(); draft.text = "Keep this text"
        let side = SidePanelController(composer: draft, actions: .init(), presentation: model)
        let pill = PillPanelController(animateTransitions: false)
        pill.configureConversation(presentation: model, actions: .init())
        defer { side.hide(); pill.hide() }
        pill.show(.init()); pill.showCompactContent()
        let card = try XCTUnwrap(pill.nativeWindows().content)
        pill.hideCompactContent(); side.show(focusComposer: false)
        let expanded = try XCTUnwrap(side.nativeWindow())
        XCTAssertFalse(card.isVisible); XCTAssertTrue(expanded.isVisible)
        let expandedRoot = expanded.contentView
        let frame = expanded.frame
        side.show(targetBounds: CGRect(x: 0, y: 0, width: 1, height: 1), focusComposer: false)
        XCTAssertEqual(expanded.frame, frame, "Repeated show must not reposition a visible panel")
        side.hide(); pill.showCompactContent()
        XCTAssertFalse(expanded.isVisible); XCTAssertTrue(card.isVisible)
        XCTAssertTrue(pill.nativeWindows().compact?.isVisible == true)
        pill.hideCompactContent(); side.show(focusComposer: false)
        XCTAssertTrue(side.nativeWindow() === expanded)
        XCTAssertTrue(expanded.contentView === expandedRoot)
        XCTAssertEqual(draft.text, "Keep this text")
    }

    func testSharedCompactContentStaysPinnedAndUsesStableWindow() async throws {
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let pill = PillPanelController(animateTransitions: false)
        let presentation = SidePanelPresentation()
        presentation.setFocus(.voice(UUID()))
        presentation.updateVoice(.init(phase: .listening, transcript: "Current speech"))
        pill.configureConversation(presentation: presentation, actions: .init())
        defer { pill.hide() }
        pill.show(.init(phase: .listening))
        pill.showCompactContent()
        let first = try XCTUnwrap(pill.nativeWindows().content)
        let root = first.contentView
        let frame = first.frame
        XCTAssertTrue(first.isVisible)
        XCTAssertFalse(first.canBecomeKey)
        presentation.updateVoice(.init(phase: .ready, transcript: "Finished speech"))
        pill.show(.init(phase: .ready))
        pill.showCompactContent()
        XCTAssertTrue(pill.nativeWindows().content === first)
        XCTAssertTrue(first.contentView === root)
        XCTAssertEqual(first.frame, frame)
        pill.hideCompactContent()
        XCTAssertFalse(first.isVisible)
        XCTAssertTrue(pill.nativeWindows().compact?.isVisible == true)
        pill.showCompactContent()
        XCTAssertTrue(pill.nativeWindows().content === first)
    }

    func testRealPanelsKeepMouseAndKeyboardIsolationWhileStreaming() async throws {
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let panel = PillPanelController(animateTransitions: false)
        defer { panel.hide() }
        let veryLong = String(repeating: "A long response that should remain scrollable. ", count: 250)
        let initial = CodexAgentDisplay(phase: .working, answer: veryLong)
        panel.show(VoiceDisplay(phase: .ready), agent: initial)
        guard let compact = panel.nativeWindows().compact else {
            return XCTFail("The compact NSPanel was not created")
        }
        XCTAssertTrue(compact.isVisible)
        XCTAssertTrue(compact.ignoresMouseEvents)
        XCTAssertFalse(compact.canBecomeKey)
        XCTAssertFalse(compact.canBecomeMain)
        let characterView = compact.contentView

        panel.toggleExpanded()
        guard let card = panel.nativeWindows().content else {
            return XCTFail("The content NSPanel was not created")
        }
        XCTAssertTrue(panel.isExpanded)
        XCTAssertTrue(card.isVisible)
        XCTAssertFalse(card.ignoresMouseEvents, "The content card must receive scroll input")
        XCTAssertFalse(card.canBecomeKey, "Scrolling should not steal keyboard focus")
        XCTAssertTrue(card.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(compact.isVisible)
        XCTAssertTrue(compact.ignoresMouseEvents)
        let rootView = card.contentView

        await wait { abs(card.frame.height - CompanionContentMetrics.maximumHeight) < 2 }
        guard let scroll = try await waitForScrollView(in: card) else {
            return XCTFail("Expanded content has no native NSScrollView")
        }
        let scrollableHeight = (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height
        XCTAssertGreaterThan(scrollableHeight, 2, "Long responses must actually scroll")

        // Streaming new tokens must update hosted content without replacing the windows.
        panel.show(VoiceDisplay(phase: .ready), agent: CodexAgentDisplay(
            phase: .working, answer: veryLong + " Streamed continuation."))
        XCTAssertTrue(panel.nativeWindows().compact === compact)
        XCTAssertTrue(panel.nativeWindows().content === card)
        XCTAssertTrue(compact.contentView === characterView)
        XCTAssertTrue(card.contentView === rootView)

        // A shorter response should resize within the existing panel, not recreate it.
        panel.show(VoiceDisplay(phase: .ready), agent: CodexAgentDisplay(
            phase: .completed, answer: "Done."))
        await wait { abs(card.frame.height - CompanionContentMetrics.minimumHeight) < 2 }
        XCTAssertTrue(panel.nativeWindows().content === card)
        XCTAssertFalse(card.canBecomeKey)

        panel.toggleExpanded()
        XCTAssertFalse(panel.isExpanded)
        XCTAssertFalse(card.isVisible)
        XCTAssertTrue(compact.isVisible)
        XCTAssertTrue(compact.ignoresMouseEvents)
    }

    func testRealPanelFramesAreConstrainedToAvailableScreen() async throws {
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let panel = PillPanelController(animateTransitions: false)
        defer { panel.hide() }
        panel.show(VoiceDisplay(phase: .ready), agent: CodexAgentDisplay(
            phase: .completed, answer: String(repeating: "Paragraph. ", count: 200)))
        panel.toggleExpanded()
        guard let compact = panel.nativeWindows().compact,
              let card = panel.nativeWindows().content else {
            return XCTFail("Expected both AppKit panels")
        }
        await wait { abs(card.frame.height - CompanionContentMetrics.maximumHeight) < 2 }
        guard let owningScreen = NSScreen.screens.first(where: {
            $0.frame.intersects(compact.frame)
        }) else { return XCTFail("No display contains the compact panel") }
        let allowed = owningScreen.visibleFrame.insetBy(dx: -2, dy: -2)
        XCTAssertTrue(allowed.contains(compact.frame), "Compact pill must fit on screen")
        XCTAssertTrue(allowed.contains(card.frame), "Expanded card must fit on screen")
        XCTAssertEqual(card.frame.width, CompanionContentMetrics.width, accuracy: 1)
    }

    private func waitForScrollView(in panel: NSPanel) async throws -> NSScrollView? {
        for _ in 0..<100 {
            panel.contentView?.layoutSubtreeIfNeeded()
            if let root = panel.contentView,
               let scroll = findScrollView(root),
               scroll.contentView.bounds.height > 0,
               (scroll.documentView?.frame.height ?? 0) > 0 {
                return scroll
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        return nil
    }

    private func findScrollView(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let found = findScrollView(child) { return found }
        }
        return nil
    }

    private func wait(
        _ condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<120 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out waiting for native panel transition; windows: \(NSApp.windows.map { "\($0.frame.height), visible=\($0.isVisible)" })", file: file, line: line)
    }
}
