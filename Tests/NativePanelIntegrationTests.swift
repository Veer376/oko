import AppKit
import XCTest
@testable import MacVoiceCompanion

/// Exercises the actual AppKit panels + hosted SwiftUI scroll view, not just
/// their geometry formulas. No cursor movement or synthetic keyboard events.
@MainActor
final class NativePanelIntegrationTests: XCTestCase {
    func testRealPanelsKeepMouseAndKeyboardIsolationWhileStreaming() async throws {
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let panel = PillPanelController()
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
        let panel = PillPanelController()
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
        XCTFail("Timed out waiting for native panel transition", file: file, line: line)
    }
}
