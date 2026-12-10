import AppKit
import Darwin
import OSLog
import SwiftUI
import XCTest
import IslandCore
@testable import IslandUI
@testable import Oko

/// A deterministic thread shaped like a long daily conversation: short spoken
/// questions, grouped tool activity, mostly short answers, and periodic code
/// blocks, equations, tables, kept canvases, drafts and desktop-action echoes.
enum LongThreadFixture {
    static func messages(turns: Int) -> [IslandMessage] {
        var rows: [IslandMessage] = []
        for turn in 0..<turns {
            let user = "u\(turn)"
            if turn % 30 == 17 {
                rows.append(.init(id: user, kind: .userAction, text: "Clicked Save",
                                  userAction: .init(verb: "Clicked", target: "Save", appName: "TextEdit")))
            } else {
                rows.append(.init(id: user, kind: .user, text: question(turn)))
            }
            if turn % 2 == 0 {
                let tools = (0...(turn % 3)).map { step in
                    IslandWorkActivity(id: "t\(turn)-\(step)", title: ["Searched the web", "Read notes.md", "Ran swift build"][step],
                                       symbol: ["magnifyingglass", "doc.text", "terminal"][step], status: "completed")
                }
                rows.append(.init(id: "activity:\(user)", kind: .activity, text: "",
                                  activity: .init(id: "activity:\(user)", status: .completed, items: tools)))
            }
            rows.append(.init(id: "a\(turn)", kind: .assistant, text: answer(turn), canSpeak: true,
                              draft: turn % 25 == 11 ? .init(text: "Thanks, I'll send the revised draft tonight.", status: "Inserted in Mail", outcome: .inserted) : nil,
                              keptCanvases: turn % 12 == 6 ? [.init(id: "canvas-\(turn)", title: "Sorting comparison")] : []))
        }
        return rows
    }

    static func question(_ turn: Int) -> String {
        [
            "What's on my screen right now?",
            "Can you explain how the scheduler decides which task runs next, and why the last one waited so long?",
            "Summarize this page for me.",
            "How do I convert this to a for loop in Swift?",
            "Why is the build failing again after I pulled the latest changes from main this morning?",
        ][turn % 5]
    }

    static func answer(_ turn: Int) -> String {
        if turn % 10 == 3 {
            return """
            Here's the loop version. It keeps the same order and stops early once the total is reached:

            ```swift
            var total = 0
            for value in values {
                guard total < limit else { break }
                total += value
                print("Running total: \\(total)")
            }
            ```

            The `guard` replaces the `prefix(while:)` call, so nothing is allocated.
            """
        }
        if turn % 7 == 5 {
            return """
            The energy is $E = mc^2$, and the area under the curve from zero to one is:

            $$\\int_0^1 x^2\\,dx = \\frac{1}{3}$$

            So the second term dominates once $x > \\sqrt{2}$.
            """
        }
        if turn % 15 == 8 {
            return """
            | Option | Speed | Cost |
            |---|---|---|
            | Merge sort | O(n log n) | Extra memory |
            | Quick sort | O(n log n) average | In place |
            | Insertion sort | O(n²) | Simple |
            """
        }
        if turn % 4 == 1 {
            return """
            The scheduler looks at three things, in this order:

            - **Priority**: higher-priority work always goes first.
            - **Age**: work that has waited longer gets a small boost, so nothing starves.
            - **Affinity**: it prefers the core that ran the task last, because its cache is still warm.

            Your task waited because a higher-priority indexing job arrived just before it. That job finished after about two seconds.
            """
        }
        return "It's the settings window for your mail client, with the signature tab open. Your current signature is two lines long and ends with your phone number."
    }
}

/// Opt-in benchmark: OKO_RUN_NOTCH_BENCHMARK=1. It mounts the real notch card
/// with the app's Markdown renderer and reports main-thread CPU time per step
/// for opening, relayout, scrolling, streaming, unrelated updates and closing
/// on a long thread, against the display's own frame budget.
@MainActor
final class IslandLongThreadBenchmarkTests: XCTestCase {
    private let signposter = OSSignposter(subsystem: "dev.macvoicecompanion.benchmark", category: .pointsOfInterest)

    func testLongThreadOpenScrollStreamAndClose() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["OKO_RUN_NOTCH_BENCHMARK"] == "1", "Opt-in long-thread notch benchmark")
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let budget = 1000 / Double(max(60, screen.maximumFramesPerSecond))
        let turns = Int(environment["OKO_NOTCH_BENCHMARK_TURNS"] ?? "") ?? 200
        if let wait = Double(environment["OKO_NOTCH_BENCHMARK_WAIT"] ?? "") {
            print("NOTCH_BENCH pid=\(ProcessInfo.processInfo.processIdentifier) waiting \(wait)s")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: wait))
        }

        var messages = LongThreadFixture.messages(turns: turns)
        let controller = IslandController(eventSource: IslandActivitySource(),
            responseContent: { AnyView(IslandResponseView(text: $0)) }) { _ in }
        controller.start(observeDesktop: false)
        defer { controller.stop() }
        var revision: UInt64 = 1
        func publish(phase: AgentActivityPhase, elapsed: TimeInterval = 0) {
            revision += 1
            controller.dispatch(.agent(.snapshotChanged(.init(id: "bench", revision: revision, phase: phase,
                elapsed: elapsed, conversationID: "long-thread", messages: messages))))
        }
        publish(phase: .completed)
        controller.dispatch(.interaction(.expandDetails))

        let frame = NSRect(x: screen.visibleFrame.minX + 24, y: screen.visibleFrame.minY + 24, width: IslandLayout.width, height: 460)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func mount() { window.contentView = NSHostingView(rootView: IslandDetailCard(controller: controller, includesTopBand: false)) }
        func unmount() { window.contentView = NSView() }
        func reader() -> IslandReaderScrollView? { window.contentView.flatMap(Self.findReader) }
        // A page on screen that is outside the window when Core Animation commits
        // draws as a gap. Checked just after each commit, counted per phase.
        let gaps = CommitGaps()
        let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 2_000_001) { _, _ in
            MainActor.assumeIsolated {
                guard let phase = gaps.phase, let scroll = reader() else { return }
                let visible = scroll.contentView.bounds
                gaps.commits[phase, default: 0] += 1
                if zip(scroll.document.pageHosts, scroll.document.pageFrames).contains(where: { $0.superview == nil && $1.intersects(visible) }) {
                    gaps.gaps[phase, default: 0] += 1
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        // OKO_NOTCH_BENCHMARK_SNAPSHOTS=<folder> saves what the card drew, to check for blank rows.
        func snapshot(_ name: String) {
            guard let folder = environment["OKO_NOTCH_BENCHMARK_SNAPSHOTS"], let view = window.contentView else { return }
            // Let row entrances finish, so a blank row means a row that never drew.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6)); settle(window)
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }

        var results: [(phase: String, ms: Double)] = []
        func record(_ name: String, _ body: () -> Void) {
            let state = signposter.beginInterval("step", "\(name)")
            gaps.phase = name
            let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            body()
            settle(window)
            results.append((name, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1_000_000))
            gaps.phase = nil
            signposter.endInterval("step", state)
        }

        // Warm process-wide caches (fonts, Markdown parser, math rasters) once,
        // then measure repeated opens and closes of the same thread.
        mount(); settle(window, passes: 8); unmount(); settle(window, passes: 8)
        for _ in 0..<4 {
            record("open") { mount() }
            settle(window, passes: 8)
            record("close") { unmount() }
            settle(window, passes: 8)
        }

        mount(); settle(window, passes: 8)
        let scroll = try XCTUnwrap(reader(), "The detail card must mount its native reader")
        let openedHeight = scroll.metrics.contentHeight
        snapshot("opened")
        // Nothing changes: any cost here is an animation or invalidation that never settles.
        for _ in 0..<30 { record("idle frame") {} }
        // Surface geometry changing frame by frame, as during the notch morph.
        for step in 0..<40 {
            record("relayout") { window.setFrame(frame.insetBy(dx: 0, dy: step % 2 == 0 ? 2 : 0), display: false) }
        }
        window.setFrame(frame, display: false); settle(window, passes: 8)

        // A streamed answer growing at the end of the thread while it is followed.
        let last = messages.lastIndex { $0.kind == .assistant } ?? messages.count - 1
        var words = 0
        func streamWords() {
            let previous = messages[last]
            words += 1
            messages[last] = .init(id: previous.id, kind: previous.kind, text: previous.text + " More words \(words).",
                                   canSpeak: false, keptCanvases: previous.keptCanvases)
            publish(phase: .working, elapsed: Double(words))
        }
        for _ in 0..<30 { record("stream tick") { streamWords() } }
        // An update that does not touch the thread, such as a timer or meter tick.
        for tick in 0..<30 { record("unrelated update") { publish(phase: .working, elapsed: 1000 + Double(tick)) } }

        // Read up through the whole thread as a trackpad would: small steps, each a frame.
        var steps = 0, stillAtTop = 0
        while stillAtTop < 3, steps < 4000 {
            steps += 1
            record("scroll") {
                let target = max(0, scroll.contentView.bounds.minY - 40)
                if let event = Self.wheel(40) { scroll.scrollWheel(with: event) }
                if abs(scroll.contentView.bounds.minY - target) > 1 {
                    scroll.contentView.scroll(to: .init(x: 0, y: target))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
            stillAtTop = scroll.contentView.bounds.minY < 0.5 ? stillAtTop + 1 : 0
        }
        let topHeight = scroll.metrics.contentHeight
        // The answer keeps streaming while the start of the thread is being read.
        for _ in 0..<15 { record("stream reading top") { streamWords() } }
        XCTAssertLessThan(scroll.contentView.bounds.minY, 0.5, "Streaming below must not move the reader")
        snapshot("top")

        // Read back down through history that is already laid out.
        for _ in 0..<150 {
            record("scroll down") {
                let target = scroll.contentView.bounds.minY + 40
                if let event = Self.wheel(-40) { scroll.scrollWheel(with: event) }
                if abs(scroll.contentView.bounds.minY - target) > 1 {
                    scroll.contentView.scroll(to: .init(x: 0, y: target))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
        }
        snapshot("middle")

        // The return-to-latest control, pressed from the start of the thread.
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
        settle(window, passes: 8)
        scroll.requestBottom(UUID(), animated: true)
        for _ in 0..<40 { record("return to latest") { RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.0 / 60)) } }
        XCTAssertFalse(scroll.metrics.hasMoreBelow, "The return reaches the newest row")
        snapshot("returned")
        unmount(); settle(window, passes: 8)

        var report = "NOTCH_BENCH turns=\(turns) rows=\(messages.count) budget=\(String(format: "%.1f", budget))ms openedHeight=\(Int(openedHeight)) fullHeight=\(Int(topHeight)) scrollSteps=\(steps)\n"
        for name in ["open", "close", "idle frame", "relayout", "scroll", "stream tick", "stream reading top",
                     "scroll down", "return to latest", "unrelated update"] {
            let steps = results.enumerated().filter { $0.element.phase == name }
            let values = steps.map(\.element.ms).sorted()
            guard let worst = steps.max(by: { $0.element.ms < $1.element.ms }) else { continue }
            func at(_ q: Double) -> Double { values[min(values.count - 1, Int(Double(values.count - 1) * q))] }
            let index = steps.firstIndex { $0.offset == worst.offset } ?? 0
            report += String(format: "NOTCH_BENCH %-18@ n=%4d median=%8.2f ms  p95=%8.2f ms  max=%8.2f ms (step %d)  overBudget=%4d\n",
                             name as NSString, values.count, at(0.5), at(0.95), values.last!, index, values.filter { $0 > budget }.count)
        }
        report += "NOTCH_BENCH commits with an on-screen page outside the window: " + ["scroll", "scroll down", "return to latest"]
            .map { "\($0) \(gaps.gaps[$0] ?? 0)/\(gaps.commits[$0] ?? 0)" }.joined(separator: ", ") + "\n"
        if environment["OKO_NOTCH_BENCHMARK_VERBOSE"] == "1" {
            let steps = results.filter { $0.phase == "scroll" }.enumerated().filter { $0.element.ms > budget / 2 }
            report += "NOTCH_BENCH slow scroll steps: " + steps.map { String(format: "%d:%.1f", $0.offset, $0.element.ms) }.joined(separator: " ") + "\n"
        }
        print(report)
        if let path = environment["OKO_NOTCH_BENCHMARK_RESULT"] { try report.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    /// The app rebuilds the notch rows from the whole timeline on every timeline change.
    func testTimelineProjectionOnLongThread() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OKO_RUN_NOTCH_BENCHMARK"] == "1", "Opt-in long-thread notch benchmark")
        var items: [AgentTimelineItem] = []
        var turns: [AgentTurnInfo] = []
        for turn in 0..<200 {
            let id = "turn-\(turn)"
            turns.append(.init(id: id, status: "completed"))
            items.append(.init(id: "\(id):user", turnID: id, itemID: "user", kind: .user, text: LongThreadFixture.question(turn)))
            if turn % 3 == 0 { items.append(.init(id: "\(id):commentary", turnID: id, itemID: "commentary", kind: .commentary, text: "Looking.")) }
            if turn % 2 == 0 { items.append(.init(id: "\(id):tool", turnID: id, itemID: "tool", kind: .tool, title: "Ran swift build")) }
            items.append(.init(id: "\(id):assistant", turnID: id, itemID: "assistant", kind: .assistant, text: LongThreadFixture.answer(turn)))
        }
        var timings: [Double] = []
        var rows = 0
        for _ in 0..<20 {
            let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            rows = IslandConversationProjection.conversation(items, turns: turns).count
            timings.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1_000_000)
        }
        timings.sort()
        print(String(format: "NOTCH_BENCH projection items=%d rows=%d median=%.2f ms max=%.2f ms", items.count, rows, timings[timings.count / 2], timings.last!))
    }

    /// Drains main-queue work and SwiftUI's run-loop updates, then lays out and
    /// draws, as one frame of the real notch would.
    private func settle(_ window: NSWindow, passes: Int = 4) {
        for _ in 0..<passes {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
    }

    private static func findReader(_ view: NSView) -> IslandReaderScrollView? {
        if let reader = view as? IslandReaderScrollView { return reader }
        for child in view.subviews { if let found = findReader(child) { return found } }
        return nil
    }

    private static func wheel(_ deltaY: Int32) -> NSEvent? {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: deltaY, wheel2: 0, wheel3: 0)
            .flatMap(NSEvent.init(cgEvent:))
    }
}

@MainActor private final class CommitGaps {
    var phase: String?
    var commits: [String: Int] = [:]
    var gaps: [String: Int] = [:]
}
