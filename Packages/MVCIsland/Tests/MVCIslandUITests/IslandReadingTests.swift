import AppKit
import SwiftUI
import MVCIslandCore
import XCTest
@testable import MVCIslandUI

final class IslandDetailProjectionTests: XCTestCase {
    func testVoiceDraftNeverShowsAnOldAnswerOrUnrelatedAccessPrompt() {
        let snapshot = IslandActivitySnapshot(id: "capture", revision: 1, phase: .listening,
            request: "Actual recognized words", requestPrompt: .init(id: "old-access", title: "Old prompt", detail: ""),
            requestID: "capture", response: .init(id: "old", requestID: "old-request", request: "Earlier request", text: "Earlier answer"))
        let shown = IslandDetailContent(snapshot)
        XCTAssertTrue(shown.voiceDraft)
        XCTAssertEqual(shown.request, "Actual recognized words")
        XCTAssertNil(shown.response)
        XCTAssertNil(shown.promptID)
        XCTAssertNil(shown.work)
    }

    func testFailedRequestPreservesOriginalAnswerPairAndSeparateUnansweredRequest() {
        let prior = IslandResponse(id: "answer-a", requestID: "request-a", request: "Original question", text: "Original answer")
        let shown = IslandDetailContent(.init(id: "attempt-b", revision: 2, phase: .failed,
            title: "Couldn’t connect", detail: "Local proxy", request: "New question", requestID: "request-b", response: prior))
        XCTAssertEqual(shown.response, prior)
        XCTAssertTrue(shown.responseIsPrevious)
        XCTAssertTrue(shown.showsNewRequest)
        XCTAssertNil(shown.greeting)
    }

    func testCompletedToolHistoryNeverAppearsBesideTheAnswer() {
        let shown = IslandDetailContent(.init(id: "request", revision: 1, phase: .completed,
            responseText: "Complete answer", work: [.init(id: "tool", title: "Old tool")], worked: "Worked · 2s"))
        XCTAssertNotNil(shown.response)
        XCTAssertNil(shown.work)
        XCTAssertFalse(shown.showsNewRequest)
    }

    func testFinalizationKeepsTheActualDraftAndDoesNotInventResponseContent() {
        let shown = IslandDetailContent(.init(id: "capture", revision: 2, phase: .transcribing,
            title: "Transcribing", request: "Recognized sentence"))
        XCTAssertTrue(shown.voiceDraft)
        XCTAssertEqual(shown.request, "Recognized sentence")
        XCTAssertNil(shown.greeting)
        XCTAssertNil(shown.response)
    }
}

@MainActor
final class IslandNativeReadingTests: XCTestCase {
    func testActiveGlyphFixturesRetainFixedGeometryAndInactiveFallback() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("companion-activity-glyphs")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let snapshot = IslandActivitySnapshot(id: "fixture", revision: 1, phase: .working)
        let activities: [IslandLiveActivity] = [
            .init(id: "terminal", title: "Command", symbol: "terminal", kind: .tool),
            .init(id: "search", title: "Search", symbol: "magnifyingglass", kind: .tool),
            .init(id: "pointer", title: "Computer use", symbol: "cursorarrow", kind: .tool),
            .init(id: "tool", title: "Tool", symbol: "gearshape", kind: .tool),
            .init(id: "work", title: "Working", symbol: "circle.dotted", kind: .working),
            .init(id: "stop", title: "Stopping", symbol: "stop.circle", kind: .stopping)]
        for reduced in [false, true] {
            let host = NSHostingView(rootView: HStack(spacing: 16) {
                ForEach(activities) { activity in IslandLiveActivityView(activity: activity, snapshot: snapshot, active: !reduced) }
            }.padding(16).background(Color.black))
            let size = host.fittingSize
            XCTAssertEqual(size.height, 52, accuracy: 1)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            host.frame = NSRect(origin: .zero, size: size)
            let extended = ProcessInfo.processInfo.environment["COMPANION_ICON_PREVIEW"] == "1"
            for frame in 0..<(reduced ? 1 : extended ? 270 : 2) {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(33))
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to:
                    directory.appendingPathComponent("\(reduced ? "static" : "active")-\(frame).png"))
                XCTAssertEqual(host.frame.size, size)
            }
            window.close()
        }
    }

    func testGrowingSpeechHugsRightEdgeAndWrappedLinesShareLeadingEdge() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("island-request-growth")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let samples = ["hi", "hi can you", "hi can you run one harmless command",
                       "can you run one harmless exec_command tool with wait of 1 minute - and after that one search"]
        for draft in [true, false] {
            var starts: [CGFloat] = []
            for (index, text) in samples.enumerated() {
                let host = NSHostingView(rootView: IslandRequestText(text: text, isExpanded: draft,
                    isDraft: draft, availableWidth: 380, onToggle: {}).background(Color.black))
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
                    XCTAssertGreaterThan(right, 376, "Short speech must end at the right edge")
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
                try bitmap.representation(using: .png, properties: [:])?.write(to:
                    directory.appendingPathComponent("\(draft ? "live" : "submitted")-\(index).png"))
                window.close()
            }
            XCTAssertGreaterThan(starts[0], starts[1])
            XCTAssertGreaterThan(starts[1], starts[2])
        }
    }

    func testLatestEqualHeightMeasurementInvalidatesPendingStaleResize() async {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 100))
        scroll.documentView = scroll.document
        let text = String(repeating: "Measured response\n", count: 20)
        let shown = IslandDetailContent(.init(id: "one", revision: 1, phase: .working, responseText: text))
        scroll.update(identity: "one", key: .init(content: shown, expandedRequests: []), width: 360,
                      content: AnyView(Text(text).fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        let correctHeight = scroll.metrics.contentHeight
        let generation = scroll.contentGeneration
        scroll.contentHeightChanged(correctHeight + 100, generation: generation)
        scroll.contentHeightChanged(correctHeight, generation: generation)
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
        scroll.update(identity: "one", key: .init(content: first, expandedRequests: []), width: 360,
                      content: AnyView(Text(initial).fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        XCTAssertTrue(scroll.host.isFlipped, "The native reader must use top-origin scrolling")
        XCTAssertEqual(scroll.host.frame.minY, 0, accuracy: 0.1)
        XCTAssertTrue(scroll.metrics.overflows)
        XCTAssertTrue(scroll.metrics.hasMoreBelow)
        let document = scroll.documentView
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 45))
        scroll.reflectScrolledClipView(scroll.contentView)
        let second = IslandDetailContent(.init(id: "one", revision: 2, phase: .working, responseText: initial + "More content"))
        scroll.update(identity: "one", key: .init(content: second, expandedRequests: []), width: 360,
                      content: AnyView(Text(initial + "More content").fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        XCTAssertTrue(document === scroll.documentView)
        XCTAssertEqual(scroll.contentView.bounds.minY, 45, accuracy: 1)
        scroll.update(identity: "two", key: .init(content: second, expandedRequests: []), width: 360,
                      content: AnyView(Text(initial).fixedSize(horizontal: false, vertical: true)))
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
        scroll.retire()
        for _ in 0..<3 { await Task.yield() }
    }

    func testShortContentIsTopAnchoredInsteadOfCenteredInTheViewport() throws {
        _ = NSApplication.shared
        let scroll = IslandReaderScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = scroll.document
        let shown = IslandDetailContent(.init(id: "draft", revision: 1, phase: .transcribing, request: "Short recognized sentence"))
        scroll.update(identity: "draft", key: .init(content: shown, expandedRequests: []), width: 360,
                      content: AnyView(Text("Short recognized sentence").fixedSize(horizontal: false, vertical: true)))
        scroll.layoutSubtreeIfNeeded()
        XCTAssertEqual(scroll.host.frame.minY, 0, accuracy: 0.1)
        XCTAssertLessThan(scroll.host.frame.height, scroll.contentView.bounds.height)
        XCTAssertEqual(scroll.document.frame.height, scroll.contentView.bounds.height, accuracy: 0.1)
        XCTAssertFalse(scroll.metrics.overflows)
        scroll.retire()
    }

    func testSubmittedAndLiveRequestShareRightPositionedEightyPercentGeometry() throws {
        _ = NSApplication.shared
        let words = String(repeating: "Recognized words need room to wrap. ", count: 5)
        let folded = NSHostingView(rootView: IslandRequestText(text: words, isExpanded: false, isDraft: false, onToggle: {}))
        let draft = NSHostingView(rootView: IslandRequestText(text: words, isExpanded: true, isDraft: true, onToggle: {}))
        XCTAssertEqual(folded.fittingSize.width, 360, accuracy: 1)
        XCTAssertEqual(draft.fittingSize.width, 360, accuracy: 1)
        let single = NSHostingView(rootView: IslandRequestText(text: "Short request", isExpanded: false, isDraft: false, onToggle: {}))
        XCTAssertGreaterThan(folded.fittingSize.height, single.fittingSize.height,
                             "A submitted request must use its second line before truncation")
        XCTAssertLessThanOrEqual(folded.fittingSize.height, single.fittingSize.height * 2 + 2)
        XCTAssertGreaterThan(draft.fittingSize.height, folded.fittingSize.height)
    }
}
