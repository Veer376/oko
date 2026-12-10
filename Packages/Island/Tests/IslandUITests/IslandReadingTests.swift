import AppKit
import SwiftUI
import IslandCore
import XCTest
@testable import IslandUI

final class IslandDetailProjectionTests: XCTestCase {
    func testVoiceDraftKeepsConversationWithoutAddingAnUnsubmittedMessage() {
        let old = IslandMessage(id: "old", kind: .assistant, text: "Earlier answer", canSpeak: true)
        let snapshot = IslandActivitySnapshot(id: "capture", revision: 1, phase: .listening,
            request: "Actual recognized words", requestPrompt: .init(id: "old-access", title: "Old prompt", detail: ""),
            requestID: "capture", conversationID: "chat", messages: [old])
        let shown = IslandDetailContent(snapshot)
        XCTAssertEqual(shown.messages, [old])
        XCTAssertNil(shown.promptID)
        XCTAssertNil(shown.work)
    }

    func testFailedRequestKeepsBothTurnsAndCause() {
        let rows: [IslandMessage] = [.init(id: "u1", kind: .user, text: "First question"),
            .init(id: "a1", kind: .assistant, text: "First answer"), .init(id: "u2", kind: .user, text: "New question")]
        let shown = IslandDetailContent(.init(id: "attempt-b", revision: 2, phase: .failed,
            title: "Couldn’t connect", detail: "Local proxy", request: "New question", requestID: "u2",
            conversationID: "chat", messages: rows))
        XCTAssertEqual(shown.messages, rows)
        XCTAssertEqual(shown.failure, "Local proxy")
        XCTAssertNil(shown.greeting)
    }

    func testCompletedToolHistoryNeverAppearsBesideTheAnswer() {
        let shown = IslandDetailContent(.init(id: "request", revision: 1, phase: .completed,
            responseText: "Complete answer", work: [.init(id: "tool", title: "Old tool")], worked: "Worked · 2s"))
        XCTAssertEqual(shown.messages.last?.text, "Complete answer")
        XCTAssertNil(shown.work)
    }

    func testRequestReceiptIsSuppressedWhileCapturingOrAskingAgain() {
        let receipt = IslandMessage(id: "request", kind: .notice, text: "Allowed for this chat")
        XCTAssertEqual(IslandDetailContent(.init(phase: .working, requestReceipt: receipt)).receipt, receipt)
        XCTAssertNil(IslandDetailContent(.init(phase: .listening, requestReceipt: receipt)).receipt)
        XCTAssertNil(IslandDetailContent(.init(phase: .awaitingInput,
            requestPrompt: .init(id: "next", title: "Input needed", detail: ""), requestReceipt: receipt)).receipt)
    }

    func testFinalizationRetainsTheSameMessageIdentityAndText() {
        let live = IslandDetailContent(.init(id: "capture", revision: 1, phase: .listening, request: "Recognized sentence", conversationID: "chat"))
        let finalizing = IslandDetailContent(.init(id: "capture", revision: 2, phase: .transcribing, request: "Recognized sentence", conversationID: "chat"))
        let submitted = IslandDetailContent(.init(id: "turn", revision: 3, phase: .working, conversationID: "chat", messages: live.messages))
        XCTAssertEqual(live.messages, finalizing.messages)
        XCTAssertEqual(live.messages, submitted.messages)
        XCTAssertNil(finalizing.greeting)
    }

    func testWorkingPhaseShowsThinkingBelowSubmittedUserUntilAnswerStreams() {
        let user = IslandMessage(id: "u1", kind: .user, text: "Check logs")
        let working = IslandDetailContent(.init(id: "turn", revision: 1, phase: .working, conversationID: "chat", messages: [user]))
        XCTAssertEqual(working.messages.count, 2)
        XCTAssertEqual(working.messages[1].id, "activity:u1")
        XCTAssertEqual(working.messages[1].kind, .activity)
        XCTAssertEqual(working.messages[1].activity?.status, .working)
        XCTAssertNil(working.work)

        let streaming = IslandDetailContent(.init(id: "turn", revision: 2, phase: .working, conversationID: "chat", messages: [
            user,
            IslandMessage(id: "a1", kind: .assistant, text: "Looking at it now")
        ]))
        XCTAssertEqual(streaming.messages.count, 2)
        XCTAssertEqual(streaming.messages.map(\.kind), [.user, .assistant])
    }

    func testPointerHoverGateIgnoresStationaryCursorUntilMovement() {
        var gate = IslandPointerHoverGate(threshold: 2)
        gate.arm(at: CGPoint(x: 100, y: 100))
        XCTAssertFalse(gate.shouldSelect(at: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(gate.shouldSelect(at: CGPoint(x: 101, y: 100)))
        XCTAssertTrue(gate.shouldSelect(at: CGPoint(x: 103, y: 100)))
        XCTAssertTrue(gate.shouldSelect(at: CGPoint(x: 103, y: 100)))
        gate.arm(at: CGPoint(x: 103, y: 100))
        XCTAssertFalse(gate.shouldSelect(at: CGPoint(x: 103, y: 100)))
    }

}

@MainActor
final class IslandNativeReadingTests: XCTestCase {
    func testReturnToBottomSurvivesZeroDeltaWheelTail() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: .init(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = scroll.document
        defer { scroll.retire() }
        let text = String(repeating: "Reader line\n", count: 50)
        scroll.update(identity: "chat", key: .init(content: .init(.init(phase: .completed, responseText: text))),
                      width: 360, content: AnyView(Text(text)))
        scroll.contentView.scroll(to: .init(x: 0, y: 40)); scroll.reflectScrolledClipView(scroll.contentView)
        scroll.requestBottom(UUID(), animated: true)
        try await Task.sleep(for: .milliseconds(40))
        let tail = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
            wheel1: 0, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        scroll.scrollWheel(with: tail)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(scroll.metrics.hasMoreBelow, "A gesture-end event is not a new manual scroll")
    }

    func testGrowingSpeechHugsRightEdgeAndWrappedLinesShareLeadingEdge() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let samples = ["hi", "hi can you", "hi can you run one harmless command",
                       "can you run one harmless exec_command tool with wait of 1 minute - and after that one search"]
        var starts: [CGFloat] = []
        for (index, text) in samples.enumerated() {
            let host = NSHostingView(rootView: IslandRequestText(text: text, availableWidth: 380).background(Color.black))
            let height = ceil(host.fittingSize.height)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = NSRect(x: 0, y: 0, width: 380, height: height)
            host.layoutSubtreeIfNeeded()
            for _ in 0..<3 { await Task.yield() }
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / 380
            var rows: [(Int, Int, Int)] = []
            for y in 0..<bitmap.pixelsHigh {
                let ink = (0..<bitmap.pixelsWide).filter { x in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return max(color.redComponent, color.greenComponent, color.blueComponent) > 0.15
                }
                if let first = ink.first, let last = ink.last { rows.append((y, first, last)) }
            }
            let left = CGFloat(try XCTUnwrap(rows.map { $0.1 }.min())) / scale
            let right = CGFloat(try XCTUnwrap(rows.map { $0.2 }.max())) / scale
            starts.append(left)
            XCTAssertGreaterThanOrEqual(left, 76 - 1, "Request must stay within its 80% column")
            if index < 3 {
                XCTAssertGreaterThan(right, 365, "Short speech must end at the right edge")
            } else {
                var lineStarts: [Int] = []
                var lastY = -10
                for (y, start, _) in rows {
                    if y > lastY + 1 { lineStarts.append(start) }
                    else { lineStarts[lineStarts.count - 1] = min(lineStarts.last!, start) }
                    lastY = y
                }
                XCTAssertGreaterThanOrEqual(lineStarts.count, 2)
                XCTAssertLessThanOrEqual(CGFloat(lineStarts.max()! - lineStarts.min()!) / scale, 4,
                                         "Wrapped lines must retain a shared leading edge")
            }
            window.close()
        }
        XCTAssertGreaterThan(starts[0], starts[1])
        XCTAssertGreaterThan(starts[1], starts[2])
    }

    func testLatestEqualHeightMeasurementInvalidatesPendingStaleResize() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 100))
        scroll.documentView = scroll.document
        let text = String(repeating: "Measured response\n", count: 20)
        let shown = IslandDetailContent(.init(id: "one", revision: 1, phase: .working, responseText: text))
        scroll.update(identity: "one", key: .init(content: shown), width: 360,
                      content: AnyView(Text(text).fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        let correctHeight = scroll.metrics.contentHeight
        let page = try XCTUnwrap(scroll.document.pageHosts.first).frame.height
        scroll.document.observeHeight(page + 100, ofPage: 0)
        scroll.document.observeHeight(page, ofPage: 0)
        for _ in 0..<4 { await Task.yield() }
        XCTAssertEqual(scroll.metrics.contentHeight, correctHeight, accuracy: 0.5)
        scroll.retire()
    }

    func testStreamUpdatesPreserveNativeReaderAndScrollUntilInteractionChanges() async throws {
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Native window server unavailable") }
        let scroll = IslandReaderScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 110))
        scroll.documentView = scroll.document
        scroll.drawsBackground = false
        let initial = String(repeating: "Native response line\n", count: 35)
        let first = IslandDetailContent(.init(id: "one", revision: 1, phase: .working, responseText: initial))
        scroll.update(identity: "one", key: .init(content: first), width: 360,
                      content: AnyView(Text(initial).fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(scroll.document.pageHosts.first)
        XCTAssertTrue(scroll.document.isFlipped && host.isFlipped, "The native reader must use top-origin scrolling")
        XCTAssertEqual(host.frame.minY, 0, accuracy: 0.1)
        XCTAssertTrue(scroll.metrics.overflows)
        XCTAssertFalse(scroll.metrics.hasMoreBelow)
        let document = scroll.documentView
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 45))
        scroll.reflectScrolledClipView(scroll.contentView)
        let second = IslandDetailContent(.init(id: "one", revision: 2, phase: .working, responseText: initial + "More content"))
        scroll.update(identity: "one", key: .init(content: second), width: 360,
                      content: AnyView(Text(initial + "More content").fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        XCTAssertTrue(document === scroll.documentView)
        XCTAssertEqual(scroll.contentView.bounds.minY, 45, accuracy: 1)
        scroll.update(identity: "two", key: .init(content: second), width: 360,
                      content: AnyView(Text(initial).fixedSize(horizontal: false, vertical: true)))
        XCTAssertEqual(scroll.contentView.bounds.minY, scroll.metrics.contentHeight - scroll.metrics.viewportHeight, accuracy: 1)
        scroll.retire()
        for _ in 0..<3 { await Task.yield() }
    }

    func testShortContentStaysAtTopOfRetainedViewport() throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = scroll.document
        let shown = IslandDetailContent(.init(id: "draft", revision: 1, phase: .transcribing, request: "Short recognized sentence"))
        scroll.update(identity: "draft", key: .init(content: shown), width: 360,
                      content: AnyView(Text("Short recognized sentence").fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(scroll.document.pageHosts.first)
        XCTAssertEqual(host.frame.minY, 0, accuracy: 0.1)
        XCTAssertLessThan(host.frame.height, scroll.contentView.bounds.height)
        XCTAssertEqual(scroll.document.frame.height, scroll.contentView.bounds.height, accuracy: 0.1)
        XCTAssertFalse(scroll.metrics.overflows)
        scroll.retire()
    }

    func testSlowScrollAwayFromBottomSurvivesLayoutAndStreaming() {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = scroll.document
        let text = String(repeating: "A line in the conversation\n", count: 35)
        func update(_ text: String, revision: UInt64) {
            let shown = IslandDetailContent(.init(id: "turn", revision: revision, phase: .working, responseText: text))
            scroll.update(identity: "chat", key: .init(content: shown), width: 360,
                          content: AnyView(Text(text).fixedSize(horizontal: false, vertical: true)))
        }
        update(text, revision: 1)
        scroll.layoutSubtreeIfNeeded()
        let bottom = scroll.metrics.offset
        for step in 1...10 {
            let target = bottom - CGFloat(step * 2)
            scroll.contentView.scroll(to: .init(x: 0, y: target))
            scroll.reflectScrolledClipView(scroll.contentView)
            scroll.needsLayout = true
            scroll.layoutSubtreeIfNeeded()
            XCTAssertEqual(scroll.metrics.offset, target, accuracy: 0.1, "A two-point gesture must not snap back")
        }
        update(text + "Streaming continuation", revision: 2)
        scroll.layoutSubtreeIfNeeded()
        XCTAssertEqual(scroll.metrics.offset, bottom - 20, accuracy: 0.1)
        scroll.retire()
    }

    func testVerticalCodeScrollAndInterruptedReturnToBottom() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = scroll.document
        let text = String(repeating: "A line of code\n", count: 50)
        let shown = IslandDetailContent(.init(id: "turn", revision: 1, phase: .completed, responseText: text))
        var observations: [IslandReaderLayoutObservation] = []
        scroll.onLayout = { observations.append($0) }
        scroll.update(identity: "chat", key: .init(content: shown), width: 360, content: AnyView(Text(text)))
        scroll.layoutSubtreeIfNeeded()
        let codeScroll = NSScrollView(frame: .init(x: 0, y: 0, width: 300, height: 80))
        scroll.document.addSubview(codeScroll)
        let vertical = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 2, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        let horizontal = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 10, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        XCTAssertTrue(scroll.routeScrollWheel(vertical, hit: codeScroll))
        XCTAssertFalse(scroll.routeScrollWheel(horizontal, hit: codeScroll))
        XCTAssertFalse(scroll.routeScrollWheel(vertical, hit: NSView()), "Commands and sibling controls keep their scroll events")
        scroll.contentView.scroll(to: .init(x: 0, y: 40)); scroll.reflectScrolledClipView(scroll.contentView)
        scroll.requestBottom(UUID(), animated: true)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertGreaterThan(scroll.metrics.offset, 40)
        _ = scroll.routeScrollWheel(vertical, hit: codeScroll)
        let stopped = scroll.metrics.offset
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(scroll.metrics.offset, stopped, accuracy: 0.1, "Manual scrolling cancels the return animation")
        scroll.requestBottom(UUID(), animated: false)
        for _ in 0..<5 { await Task.yield() }
        XCTAssertFalse(scroll.metrics.hasMoreBelow)
        XCTAssertEqual(observations.count, 2, "Scroll/layout passes do not remount or measure the Markdown tree")
        XCTAssertNil(observations[0].durationMS)
        XCTAssertNotNil(observations[1].durationMS)
        scroll.retire()
    }

    func testStreamingFollowsMovingBottomWithoutSnappingAndRespectsManualReading() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: .init(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = scroll.document
        defer { scroll.retire() }
        func update(_ lines: Int, identity: String = "chat") {
            let text = String(repeating: "Streaming response line\n", count: lines)
            let content = IslandDetailContent(.init(id: "turn", revision: UInt64(lines), phase: .working, responseText: text))
            scroll.update(identity: identity, key: .init(content: content), width: 360, content: AnyView(Text(text)))
            scroll.layoutSubtreeIfNeeded()
        }
        update(30)
        let original = scroll.metrics.offset
        update(40)
        XCTAssertEqual(scroll.metrics.offset, original, accuracy: 1, "A stream delta changes the target, not the current position")
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertGreaterThan(scroll.metrics.offset, original)
        XCTAssertTrue(scroll.metrics.hasMoreBelow, "Motion must have intermediate frames")
        let moving = scroll.metrics.offset
        update(50)
        XCTAssertEqual(scroll.metrics.offset, moving, accuracy: 1)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(scroll.metrics.hasMoreBelow, "Following converges on the newest line")
        XCTAssertFalse(scroll.metrics.userScrolling, "Automatic following must not reveal the manual scroll control")
        scroll.contentView.scroll(to: .init(x: 0, y: scroll.metrics.offset - 2))
        scroll.reflectScrolledClipView(scroll.contentView)
        let reading = scroll.metrics.offset
        update(55)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(scroll.metrics.offset, reading, accuracy: 0.1)
        scroll.requestBottom(UUID(), animated: true)
        update(2, identity: "new")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(scroll.metrics.offset, 0, "A cancelled old animation cannot move the new greeting")
        scroll.reduceMotion = true
        update(40, identity: "new")
        XCTAssertFalse(scroll.metrics.hasMoreBelow, "Reduce Motion follows without easing")
    }

    func testScrollActivityExpiresAndRetiredReadersDoNotDeliverLateMetrics() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: .init(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = scroll.document
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        scroll.scrollWheel(with: event)
        XCTAssertTrue(scroll.metrics.userScrolling)
        try await Task.sleep(for: .milliseconds(950))
        XCTAssertFalse(scroll.metrics.userScrolling)
        var deliveries = 0
        scroll.onMetrics = { _ in deliveries += 1 }
        scroll.scrollWheel(with: event)
        scroll.retire()
        try await Task.sleep(for: .milliseconds(950))
        XCTAssertEqual(deliveries, 0)
    }

    func testRequestNeverFoldsAcrossSubmission() throws {
        _ = NSApplication.shared
        let words = String(repeating: "Recognized words need room to wrap. ", count: 5)
        let live = NSHostingView(rootView: IslandRequestText(text: words))
        let submitted = NSHostingView(rootView: IslandRequestText(text: words))
        let single = NSHostingView(rootView: IslandRequestText(text: "Short request"))
        XCTAssertEqual(live.fittingSize.width, IslandLayout.readerWidth, accuracy: 1)
        XCTAssertEqual(live.fittingSize, submitted.fittingSize)
        XCTAssertGreaterThan(live.fittingSize.height, single.fittingSize.height * 2)
    }
}

/// Records which pages rendered and whether each arrived as restored history.
@MainActor private final class PageLog {
    var rendered: [Int] = []
    var restored: [Int: Bool] = [:]
}

private struct PageProbe: View {
    let index: Int
    let height: CGFloat
    let log: PageLog
    @Environment(\.islandReaderRestoresHistory) private var restores
    var body: some View {
        log.restored[index] = restores
        return Color.clear.frame(height: height)
    }
}

@MainActor
final class IslandPagedReaderTests: XCTestCase {
    private let footer = IslandReaderPage(key: 0) { AnyView(Color.clear.frame(height: 20)) }

    private func pages(_ count: Int, heights: [Int: CGFloat] = [:], log: PageLog) -> [IslandReaderPage] {
        (0..<count).map { index in
            let height = heights[index] ?? 100
            return IslandReaderPage(key: [Double(index), Double(height)]) {
                log.rendered.append(index)
                return AnyView(PageProbe(index: index, height: height, log: log))
            }
        }
    }

    private func key(_ revision: UInt64) -> IslandReaderContentKey {
        .init(content: .init(.init(id: "turn", revision: revision, phase: .completed, responseText: "Revision \(revision)")))
    }

    private func settle() async { for _ in 0..<40 { await Task.yield() } }

    func testLongThreadOpensWithNewestPagesAndPagesHistoryInWithoutMovingRows() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: .init(x: 0, y: 0, width: 360, height: 200))
        scroll.documentView = scroll.document
        defer { scroll.retire() }
        let log = PageLog()
        scroll.update(identity: "chat", key: key(1), width: 360, pages: pages(50, log: log), footer: footer)
        scroll.layoutSubtreeIfNeeded()
        await settle()
        XCTAssertEqual(Set(log.rendered), Set(43..<50), "Opening lays out a few viewports, not the thread")
        XCTAssertEqual(scroll.metrics.contentHeight, 720, accuracy: 1)
        XCTAssertFalse(scroll.metrics.hasMoreBelow, "A conversation opens at its newest row")
        XCTAssertEqual(log.restored[45], false, "Rows shown on open arrive like the rest of the card")
        XCTAssertEqual(log.restored[44], true, "Rows filled beyond the window appear in place when first reached")

        let created = scroll.document.pageHosts.count
        scroll.contentView.scroll(to: .init(x: 0, y: 100)); scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
        let added = scroll.document.pageHosts.count - created
        XCTAssertGreaterThan(added, 0, "Reading back creates earlier pages")
        XCTAssertEqual(scroll.metrics.offset, 100 + CGFloat(added) * 100, accuracy: 0.5, "Rows on screen stay put")
        XCTAssertTrue(scroll.metrics.hasMoreBelow, "Paging in history does not return to following")
        XCTAssertEqual(log.restored[42], true, "History appears in place")

        log.rendered = []
        let reading = scroll.metrics.offset
        scroll.update(identity: "chat", key: key(2), width: 360, pages: pages(50, heights: [49: 160], log: log), footer: footer)
        XCTAssertEqual(log.rendered, [49], "A streamed row renders only its own page")
        XCTAssertEqual(scroll.metrics.offset, reading, accuracy: 0.5)

        while scroll.document.hasEarlierPages {
            scroll.contentView.scroll(to: .init(x: 0, y: 0)); scroll.reflectScrolledClipView(scroll.contentView)
            await settle()
        }
        XCTAssertEqual(scroll.document.pageHosts.count, 50)
        XCTAssertEqual(scroll.metrics.contentHeight, 5080, accuracy: 1)
        let attached = scroll.document.pageHosts.filter { $0.superview === scroll.document }
        // The viewport plus two viewports either side: about eleven 100 pt pages.
        XCTAssertLessThan(attached.count, 14, "Hosts far from the viewport leave the window")
        XCTAssertNil(scroll.document.pageHosts[49].superview)

        scroll.contentView.scroll(to: .init(x: 0, y: 1000)); scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
        scroll.document.observeHeight(150, ofPage: 0)
        await settle()
        XCTAssertEqual(scroll.metrics.offset, 1050, accuracy: 0.5, "A page growing above the viewport keeps the rows being read in place")

        scroll.requestBottom(UUID(), animated: false)
        await settle()
        XCTAssertFalse(scroll.metrics.hasMoreBelow)
        XCTAssertTrue(scroll.document.pageHosts[49].superview === scroll.document, "Returning to the newest row re-attaches it")

        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
        scroll.requestBottom(UUID(), animated: true)
        var frames = 0
        var gaps = 0
        while scroll.metrics.hasMoreBelow, frames < 120 {
            try await Task.sleep(for: .milliseconds(16)); frames += 1
            let visible = scroll.contentView.bounds
            if zip(scroll.document.pageHosts, scroll.document.pageFrames)
                .contains(where: { $0.superview == nil && $1.intersects(visible) }) { gaps += 1 }
        }
        XCTAssertGreaterThan(frames, 2, "The return glides")
        XCTAssertEqual(gaps, 0, "Rows on screen are in the window in every frame of the glide")
        try await Task.sleep(for: .milliseconds(100)); await settle()
        XCTAssertFalse(scroll.metrics.hasMoreBelow, "A long glide reaches the newest row")
        let visible = scroll.contentView.bounds
        let near = zip(scroll.document.pageHosts, scroll.document.pageFrames)
            .filter { $1.maxY > visible.minY - visible.height && $1.minY < visible.maxY }.map(\.0)
        XCTAssertFalse(near.isEmpty)
        XCTAssertTrue(near.allSatisfy { $0.superview === scroll.document }, "The glide ends with the newest rows and a viewport above them in the window")
        XCTAssertNil(scroll.document.pageHosts[0].superview, "History the glide crossed leaves the window")
    }

    func testHistoryArrivingAllAtOnceFillsFromTheNewestRow() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: .init(x: 0, y: 0, width: 360, height: 200))
        scroll.documentView = scroll.document
        defer { scroll.retire() }
        let log = PageLog()
        scroll.update(identity: "chat", key: key(1), width: 360, pages: pages(1, log: log), footer: footer)
        log.rendered = []; log.restored = [:]
        scroll.update(identity: "chat", key: key(2), width: 360, pages: pages(50, log: log), footer: footer)
        XCTAssertEqual(Set(log.rendered), Set(43..<50), "A history load lays out a few viewports, not the thread")
        XCTAssertFalse(scroll.metrics.hasMoreBelow, "It shows the newest row, as a new conversation does")
        XCTAssertEqual(log.restored[49], true, "Loaded history appears in place")
        log.rendered = []
        scroll.update(identity: "chat", key: key(3), width: 360, pages: pages(52, log: log), footer: footer)
        XCTAssertEqual(log.rendered, [50, 51], "Rows arriving as a stream still append")
    }

    func testNewConversationStartsFreshAndAnimatesItsFirstRows() async throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: .init(x: 0, y: 0, width: 360, height: 200))
        scroll.documentView = scroll.document
        defer { scroll.retire() }
        let log = PageLog()
        scroll.update(identity: "old", key: key(1), width: 360, pages: pages(30, log: log), footer: footer)
        scroll.update(identity: "new", key: key(2), width: 360, pages: [], footer: footer)
        XCTAssertTrue(scroll.document.pageHosts.isEmpty)
        log.restored = [:]
        scroll.update(identity: "new", key: key(3), width: 360, pages: pages(1, log: log), footer: footer)
        XCTAssertEqual(scroll.document.pageHosts.count, 1)
        XCTAssertEqual(log.restored[0], false, "The first reply of a new conversation is new, not history")
    }
}

extension IslandReaderScrollView {
    /// A short conversation: all of `content` in one page and no footer.
    func update(identity: String, key: IslandReaderContentKey, width: CGFloat, content: AnyView) {
        update(identity: identity, key: key, width: width, pages: [IslandReaderPage(key: key) { content }],
               footer: IslandReaderPage(key: 0) { AnyView(EmptyView()) })
    }
}
