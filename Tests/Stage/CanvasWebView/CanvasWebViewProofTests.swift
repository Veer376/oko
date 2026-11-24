import AppKit
import QuartzCore
import WebKit
import XCTest
@testable import Oko

/// Measures whether native Oko can draw canvases with the JS renderer in a locked-down WebKit web
/// view: how fast the first part appears, memory, idle wakeups, frames during an add() transition,
/// focus and clicks beside a panel that never becomes key, and whether hostile canvas text can
/// load anything or run script. Each test writes its numbers as JSON into OKO_CANVAS_PROOF_RESULT.
///
/// Opt-in, with visible windows: `scripts/test-integration.sh native-canvas`. Tests run in name
/// order; the first is the only one that meets WebKit cold in this process.
@MainActor
final class CanvasWebViewProofTests: XCTestCase {
    private static var work: WorkWindow?
    private static let focus = FocusWatch()

    private var repository: URL { TestPaths.repository }
    private var build: URL { repository.appendingPathComponent("build/canvas-web") }
    private var screen: NSScreen { NSScreen.main ?? NSScreen.screens[0] }

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OKO_RUN_CANVAS_WEB_PROOF"] == "1",
                          "Opt-in: scripts/test-integration.sh native-canvas")
        _ = Self.focus // watch from before the work window opens
        if Self.work == nil, let bundle = ProcessInfo.processInfo.environment["OKO_CANVAS_WORK_WINDOW"] {
            let log = FileManager.default.temporaryDirectory.appendingPathComponent("oko-canvas-work-\(getpid()).log")
            Self.work = try await WorkWindow.launch(bundle: URL(fileURLWithPath: bundle), frame: screen.visibleFrame.insetBy(dx: 20, dy: 20), log: log)
        }
        // Each test starts with the work window in front and holding the keyboard.
        if let work = Self.work, !work.isFrontmost {
            work.app.activate()
            for _ in 0..<100 where !work.isFrontmost { try await Task.sleep(for: .milliseconds(20)) }
        }
        try await Task.sleep(for: .milliseconds(500))
    }

    // MARK: - Helpers

    private func spec() throws -> Any {
        try JSONSerialization.jsonObject(with: Data(contentsOf: repository.appendingPathComponent("Design/present/canvas/spec.json")))
    }

    /// A shown panel whose size follows the page's layout reports, anchored to the screen's top right.
    private func panel(for canvas: CanvasWebView, passThrough: CanvasPanel.PassThrough = .transparentPixels) -> CanvasPanel {
        let panel = CanvasPanel(webView: canvas.webView, passThrough: passThrough)
        let visible = screen.visibleFrame
        let place = { [weak panel] (width: Double, height: Double) in
            guard let panel else { return }
            let size = CGSize(width: max(width, 120), height: min(max(height, 80), visible.height - 16))
            panel.place(topLeft: CGPoint(x: visible.maxX - size.width - 8, y: visible.maxY - 8), size: size)
        }
        place(480, 400)
        canvas.onLayout = { [weak panel] layout in
            place(layout.width, layout.height)
            panel?.setCanvases(layout.canvases.map(\.rect))
        }
        panel.orderFrontRegardless()
        return panel
    }

    private func ready(_ lockdown: CanvasWebView.Lockdown = .full, settle: String = "measure", passThrough: CanvasPanel.PassThrough = .transparentPixels) async throws -> (CanvasWebView, CanvasPanel) {
        let canvas = try await CanvasWebView.make(repository: repository, build: build, lockdown: lockdown)
        let panel = panel(for: canvas, passThrough: passThrough)
        try await canvas.load()
        try await canvas.start(spec: spec(), maxHeight: screen.visibleFrame.height - 64, settle: settle)
        return (canvas, panel)
    }

    private func finish(_ canvas: CanvasWebView, _ panel: CanvasPanel) {
        canvas.onLayout = nil
        panel.stopFollowingPointer()
        panel.orderOut(nil)
        canvas.close()
        panel.contentView = nil
        panel.close()
    }

    private func ms(_ seconds: CFTimeInterval) -> Double { (seconds * 1000 * 10).rounded() / 10 }

    /// Applies every canvas statement of an answer at once; returns the seq of the last render.
    @discardableResult
    private func draw(_ task: String, on canvas: CanvasWebView) async throws -> Int {
        var seq = 0, beat = 0
        for (index, item) in try RecordedAnswer(task: task, repository: repository).parsed().enumerated() {
            switch item.route {
            case .speech: beat += 1
            case .canvas: seq = try await canvas.apply(item.statement.raw, index: index, beat: beat).seq
            case .mark, .other: break
            }
        }
        return seq
    }

    private func focusReport(since uptime: Double) -> FocusReport {
        FocusReport(workWindowFrontmost: Self.work?.isFrontmost,
                    workWindowLosses: Self.work?.focusLosses(since: uptime).map { String(format: "%.3f %@", $0.uptime, $0.name) },
                    hostEvents: Self.focus.events.filter { (Double($0.split(separator: " ").first ?? "") ?? 0) >= uptime },
                    hostActive: NSApp.isActive,
                    workWindowLog: Self.work?.events.filter { $0.uptime >= uptime && $0.name != "click" }.map { String(format: "%.3f %@ %@", $0.uptime, $0.name, $0.detail) })
    }

    private struct FocusReport: Encodable {
        let workWindowFrontmost: Bool?
        let workWindowLosses: [String]?
        let hostEvents: [String]
        let hostActive: Bool
        var workWindowLog: [String]? = nil
    }

    private func assertFocusKept(_ report: FocusReport, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(report.hostActive, "the test host became active", file: file, line: line)
        XCTAssertFalse(report.hostEvents.contains { $0.contains(" host ") }, "\(report.hostEvents)", file: file, line: line)
        XCTAssertEqual(report.workWindowFrontmost, true, "the work window isn't in front", file: file, line: line)
        if let losses = report.workWindowLosses { XCTAssertEqual(losses, [], "the work window lost focus", file: file, line: line) }
    }

    // MARK: - 1. First part: cold, warm, and a new web view in a warm process

    func test1ColdAndWarmFirstPart() async throws {
        struct Cold: Encodable {
            let webKitProcessesBefore: Int
            let ruleListCompileMs: Double?
            let webViewMadeMs, pageLoadedMs, rendererReadyMs, firstPartPaintedMs: Double
            let firstPartJsMs: Double
            let webKitProcessesAfter: [String]
            let phaseUptimes: [String: Double]
        }
        struct Slack: Encodable { let task: String; let firstStatementToFirstPartMs: Double; let canvasToFirstPartMs: Double; let firstPart: String }
        struct Result: Encodable {
            let cold: Cold
            let warm: [String: Spread]
            let warmJs: [String: Spread]
            let newWebViewWarmProcess: Spread
            let newWebViewSameWebContent: [Bool]
            let mermaidInjectionMs: [Double]
            let recordedSlack: [Slack]
            let lowPowerMode: Bool
            let displayHz: Int
            let focus: FocusReport
        }
        let start = ProcessInfo.processInfo.systemUptime
        let before = ProcessProbe.webKitProcesses().count
        let answer = try RecordedAnswer(task: "08", repository: repository).parsed()
        let first = try XCTUnwrap(answer.first { $0.action.name == "canvas" })
        let part = try XCTUnwrap(answer.first { $0.route == .canvas && $0.action.name != "canvas" })

        // Cold: the first canvas statement arrives and no web view exists in this process.
        var phases: [String: Double] = ["start": ProcessInfo.processInfo.systemUptime]
        let t0 = CACurrentMediaTime()
        let canvas = try await CanvasWebView.make(repository: repository, build: build)
        let made = CACurrentMediaTime()
        phases["webViewMade"] = ProcessInfo.processInfo.systemUptime
        let panel = panel(for: canvas)
        phases["panelShown"] = ProcessInfo.processInfo.systemUptime
        try await canvas.load()
        let loaded = CACurrentMediaTime()
        try await canvas.start(spec: spec(), maxHeight: screen.visibleFrame.height - 64)
        let readyAt = CACurrentMediaTime()
        _ = try await canvas.apply(first.statement.raw, index: 0, beat: 0)
        let applied = try await canvas.apply(part.statement.raw, index: 1, beat: 0)
        let painted = try await canvas.painted(applied.seq)
        phases["firstPartPainted"] = ProcessInfo.processInfo.systemUptime
        let cold = Cold(webKitProcessesBefore: before, ruleListCompileMs: CanvasWebView.ruleCompileSeconds.map(ms),
                        webViewMadeMs: ms(made - t0), pageLoadedMs: ms(loaded - t0), rendererReadyMs: ms(readyAt - t0),
                        firstPartPaintedMs: ms(painted - t0), firstPartJsMs: applied.ms,
                        webKitProcessesAfter: ProcessProbe.webKitProcesses().map { ProcessProbe.name(of: $0) }, phaseUptimes: phases)

        // Warm: the web view is up; a new answer's canvas and first part arrive.
        var warm: [String: [Double]] = [:], warmJs: [String: [Double]] = [:]
        for _ in 0..<3 {
            for task in ["08", "21", "26", "47", "33"] {
                try await canvas.reset()
                let items = try RecordedAnswer(task: task, repository: repository).parsed()
                let opener = try XCTUnwrap(items.first { $0.action.name == "canvas" })
                let firstPart = try XCTUnwrap(items.first { $0.route == .canvas && $0.action.name != "canvas" })
                let key = "\(task) \(firstPart.action.name)"
                try await Task.sleep(for: .milliseconds(300))
                let t = CACurrentMediaTime()
                _ = try await canvas.apply(opener.statement.raw, index: 0, beat: 0)
                let r = try await canvas.apply(firstPart.statement.raw, index: 1, beat: 0)
                // A diagram first paints "Drawing…", then renders again once Mermaid has laid it out.
                let pending = (try await canvas.call("return !!document.querySelector('.oko-diagram.is-pending')", [:]) as? Bool) ?? false
                if pending {
                    let deadline = CACurrentMediaTime() + 10
                    while (canvas.latestLayout?.seq ?? 0) <= r.seq, CACurrentMediaTime() < deadline { try await Task.sleep(for: .milliseconds(2)) }
                }
                let seq = max(r.seq, canvas.latestLayout?.seq ?? r.seq)
                let painted = try await canvas.painted(seq)
                warm[key, default: []].append(ms(painted - t))
                warmJs[key, default: []].append(r.ms)
            }
        }
        let mermaid = canvas.libraryInjections.filter { $0.name == "mermaid" }.map { ms($0.seconds) }
        let firstPID = canvas.webContentPID
        finish(canvas, panel)

        // A new web view in a process where WebKit already runs: the next turn after an idle close.
        var renewed: [Double] = [], sameProcess: [Bool] = []
        for _ in 0..<3 {
            try await Task.sleep(for: .seconds(1))
            let t = CACurrentMediaTime()
            let (next, nextPanel) = try await ready()
            _ = try await next.apply(first.statement.raw, index: 0, beat: 0)
            let r = try await next.apply(part.statement.raw, index: 1, beat: 0)
            let painted = try await next.painted(r.seq)
            renewed.append(ms(painted - t))
            sameProcess.append(next.webContentPID == firstPID)
            finish(next, nextPanel)
        }

        let slack = try ["08", "21", "26", "47"].map { task -> Slack in
            let items = try RecordedAnswer(task: task, repository: repository).parsed()
            let firstMs = items[0].statement.ms
            let canvasMs = try XCTUnwrap(items.first { $0.action.name == "canvas" }).statement.ms
            let partItem = try XCTUnwrap(items.first { $0.route == .canvas && $0.action.name != "canvas" })
            return Slack(task: task, firstStatementToFirstPartMs: partItem.statement.ms - firstMs, canvasToFirstPartMs: partItem.statement.ms - canvasMs, firstPart: partItem.action.name)
        }
        let focus = focusReport(since: start)
        try ProofResults.write("1-first-part", Result(cold: cold, warm: warm.mapValues(Spread.init), warmJs: warmJs.mapValues(Spread.init),
                                                     newWebViewWarmProcess: Spread(renewed), newWebViewSameWebContent: sameProcess,
                                                     mermaidInjectionMs: mermaid, recordedSlack: slack,
                                                     lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                     displayHz: screen.maximumFramesPerSecond, focus: focus))
        assertFocusKept(focus)
        XCTAssertLessThan(cold.firstPartPaintedMs, 5000)
    }

    // MARK: - 2. Recorded answers at their pace, with pen marks at named places

    func test2RecordedAnswersWithMarks() async throws {
        struct Step: Encodable { let statement: String; let route: String; let arrivedMs: Double; let paintedAfterMs: Double?; let issues: [String] }
        struct Mark: Encodable { let name: String; let kind: String; let pageRect: [Double]?; let normalized: [Double]?; let roundTripError: Double? }
        struct Answer: Encodable { let task: String; let steps: [Step]; let marks: [Mark]; let layout: [String: [String]]; let issues: [String] }
        let start = ProcessInfo.processInfo.systemUptime
        let (canvas, panel) = try await ready()
        let marks = CanvasScreenMarks()
        let extra = [
            "08": #"ring(at: "gold.price:Jul", label: "Your buy")"#,
            "21": #"ring(at: "atom.picture:#nucleus", label: "Nucleus")"#,
            "26": #"highlight(at: "bell.curve:#range")"#,
            "47": #"ring(at: "sort.split:A", label: "Start")"#,
        ]
        var answers: [Answer] = []
        for task in ["08", "21", "26", "47"] {
            try await canvas.reset()
            let recorded = try RecordedAnswer(task: task, repository: repository)
            var items = try recorded.parsed()
            if case .success(let actions) = OkoActionParser.parse(extra[task]!), let action = actions.first {
                items.append((RecordedAnswer.Statement(raw: extra[task]!, ms: (items.last?.statement.ms ?? 0) + 1500), action, CanvasRoute(action)))
            }
            let origin = items[0].statement.ms
            let clock = CACurrentMediaTime()
            var steps: [Step] = [], drawn: [Mark] = []
            var beat = 0
            for (index, item) in items.enumerated() {
                let due = clock + (item.statement.ms - origin) / 1000
                if due > CACurrentMediaTime() { try await Task.sleep(for: .milliseconds(Int((due - CACurrentMediaTime()) * 1000))) }
                let arrived = CACurrentMediaTime()
                let label = String(item.statement.raw.prefix(48)).replacingOccurrences(of: "\n", with: " ")
                switch item.route {
                case .speech:
                    beat += 1
                    steps.append(Step(statement: label, route: "speech", arrivedMs: ms(arrived - clock), paintedAfterMs: nil, issues: []))
                case .canvas:
                    let r = try await canvas.apply(item.statement.raw, index: index, beat: beat)
                    let painted = try await canvas.painted(r.seq)
                    steps.append(Step(statement: label, route: "canvas", arrivedMs: ms(arrived - clock), paintedAfterMs: ms(painted - arrived), issues: r.issues))
                case .mark(let kind, let name, let markLabel):
                    try await Task.sleep(for: .milliseconds(800)) // let transitions settle
                    let rect = try await canvas.resolve(name)
                    var normalized: [Double]?, error: Double?
                    if let rect, let released = marks.draw(kind, around: rect, label: markLabel, in: panel, beat: beat),
                       let signature = CanvasScreenMarks.signature(for: panel.screen ?? screen) {
                        if case .ring(let x, let y, let w, let h, _) = released.mark { normalized = [x, y, w, h] }
                        if case .highlight(let x, let y, let w, let h, _) = released.mark { normalized = [x, y, w, h] }
                        // Back from the display's 0…1000 to page points: the mark sits on the rect the page reported.
                        if let n = normalized {
                            let f: CGRect = signature.displayFrameAppKit
                            let width: Double = n[2] / 1000 * f.width
                            let height: Double = n[3] / 1000 * f.height
                            let left: Double = f.minX + n[0] / 1000 * f.width
                            let top: Double = f.maxY - n[1] / 1000 * f.height
                            let origin = panel.pagePoint(forScreen: CGPoint(x: left, y: top))
                            // The overlay clamps a mark to at least 12/1000 of the display, so only the corner is exact.
                            let errors: [Double] = [abs(origin.x - rect.minX), abs(origin.y - rect.minY), rect.width >= 24 ? abs(width - rect.width) : 0, rect.height >= 24 ? abs(height - rect.height) : 0]
                            error = errors.max()
                        }
                    }
                    drawn.append(Mark(name: name, kind: kind, pageRect: rect.map { [$0.minX, $0.minY, $0.width, $0.height] }, normalized: normalized, roundTripError: error))
                    steps.append(Step(statement: label, route: "mark", arrivedMs: ms(arrived - clock), paintedAfterMs: nil, issues: rect == nil ? ["\(name) didn't resolve"] : []))
                case .other:
                    steps.append(Step(statement: label, route: "other (not in this proof)", arrivedMs: ms(arrived - clock), paintedAfterMs: nil, issues: []))
                }
            }
            try await Task.sleep(for: .milliseconds(1500))
            marks.clear()
            let layout = canvas.latestLayout
            var where_: [String: [String]] = [:]
            for c in layout?.canvases ?? [] {
                where_[c.id] = c.parts.map { "\($0.kind) \($0.id ?? "-") @ \(Int($0.x)),\(Int($0.y)) \(Int($0.w))×\(Int($0.h))" }
                    + c.ids.map { "#\($0.id) @ \(Int($0.x)),\(Int($0.y)) \(Int($0.w))×\(Int($0.h))" }
            }
            answers.append(Answer(task: task, steps: steps, marks: drawn, layout: where_, issues: layout?.issues.map(\.message) ?? []))
            XCTAssertTrue(drawn.allSatisfy { $0.pageRect != nil }, "\(task): a mark's name didn't resolve")
            XCTAssertTrue(drawn.allSatisfy { ($0.roundTripError ?? 0) < 0.5 }, "\(task): a mark landed off its rect")
        }
        finish(canvas, panel)
        let focus = focusReport(since: start)
        try ProofResults.write("2-answers-and-marks", ["answers": AnyEncodable(answers), "focus": AnyEncodable(focus)])
        assertFocusKept(focus)
    }

    // MARK: - 3. Memory and idle wakeups

    func test3MemoryAndWakeups() async throws {
        struct Sample: Encodable { let label: String; let webContentMB: Double?; let allWebKitMB: Double; let hostMB: Double?; let processes: [String: Double] }
        struct Window: Encodable { let label: String; let activity: [ProcessActivity] }
        let start = ProcessInfo.processInfo.systemUptime
        func sample(_ label: String, _ canvas: CanvasWebView?) -> Sample {
            let webKit = ProcessProbe.webKitProcesses().compactMap(ProcessProbe.usage)
            let content = canvas?.webContentPID.flatMap(ProcessProbe.usage)
            return Sample(label: label, webContentMB: content?.footprintMB, allWebKitMB: webKit.reduce(0) { $0 + $1.footprintMB },
                          hostMB: ProcessProbe.usage(getpid())?.footprintMB,
                          processes: Dictionary(webKit.map { ("\($0.name) \($0.pid)", $0.footprintMB) }, uniquingKeysWith: max))
        }
        func window(_ label: String, seconds: Double) async throws -> Window {
            let pids = ProcessProbe.webKitProcesses() + [getpid()]
            let before = pids.compactMap(ProcessProbe.usage)
            let t = CACurrentMediaTime()
            try await Task.sleep(for: .seconds(seconds))
            let elapsed = CACurrentMediaTime() - t
            let after = Dictionary(pids.compactMap(ProcessProbe.usage).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            return Window(label: label, activity: before.compactMap { b in after[b.pid].map { ProcessActivity(from: b, to: $0, seconds: elapsed) } })
        }

        var samples = [sample("host only, before this test's web view", nil)]
        var windows = [try await window("before this test's web view (WebKit processes from earlier tests may linger)", seconds: 10)]
        // In its own scope, so nothing holds the web view once it closes.
        do {
            let (canvas, panel) = try await ready()
            try await Task.sleep(for: .seconds(3))
            samples.append(sample("renderer loaded, no canvas", canvas))
            windows.append(try await window("renderer loaded, no canvas", seconds: 20))
            let tasks = ["08", "21", "26", "47", "51", "13", "23", "33", "40", "43"]
            for (n, task) in tasks.enumerated() {
                try await draw(task, on: canvas)
                try await Task.sleep(for: .milliseconds(1500))
                samples.append(sample("\(n + 1) canvas\(n == 0 ? "" : "es") (+\(task))", canvas))
            }
            try await Task.sleep(for: .seconds(5))
            samples.append(sample("ten canvases, settled", canvas))
            windows.append(try await window("ten canvases on screen, idle", seconds: 20))

            _ = try await canvas.apply(#"canvas(id: "spin", title: "Spinner")"#, index: 900, beat: 0)
            _ = try await canvas.apply(#"html(on: "spin", id: "s", text: """<style>@keyframes r{to{transform:rotate(1turn)}}.s{width:24px;height:24px;border:3px solid var(--line);border-top-color:var(--text);border-radius:50%;animation:r 1s linear infinite}</style><div class="s"></div>""")"#, index: 901, beat: 0)
            try await Task.sleep(for: .seconds(1))
            windows.append(try await window("ten canvases plus one infinite CSS animation", seconds: 10))

            try await canvas.reset()
            try await Task.sleep(for: .seconds(5))
            samples.append(sample("after reset (no canvases)", canvas))
            finish(canvas, panel)
        }
        try await Task.sleep(for: .seconds(5))
        samples.append(sample("5 s after closing the web view and dropping it", nil))
        windows.append(try await window("after closing the web view", seconds: 10))
        try await Task.sleep(for: .seconds(15))
        samples.append(sample("30 s after closing the web view", nil))

        let focus = focusReport(since: start)
        try ProofResults.write("3-memory-wakeups", ["samples": AnyEncodable(samples), "windows": AnyEncodable(windows), "focus": AnyEncodable(focus)])
        assertFocusKept(focus)
    }

    // MARK: - 4. Frames during add() transitions (task 51)

    func test4TransitionFrames() async throws {
        struct Add: Encodable {
            let statement: String
            let jsApplyMs: Double
            let pageFrames: Int
            let pageIntervalMs: Spread
            let pageDropped: Int
            let pageLongestMs: Double
            let nativeFrames: Int
            let nativeDropped: Int
            let tilesMoved: [Double]
            let largestStepShare: Double
        }
        struct Mode: Encodable { let settle: String; let refreshHz: Int; let adds: [Add] }
        let start = ProcessInfo.processInfo.systemUptime
        let hz = screen.maximumFramesPerSecond
        let frame = 1000 / Double(hz)
        let sampler = """
        const host = [...document.querySelectorAll('.oko-html')].at(-1);
        const tiles = ['n1', 'n2', 'n3', 'n4'].map((id) => host?.shadowRoot?.getElementById(id));
        const frames = [];
        const t0 = performance.now();
        await new Promise((done) => {
          const step = (t) => {
            frames.push([t, ...tiles.map((e) => (e ? e.getBoundingClientRect().left : -1))]);
            if (performance.now() - t0 < ms) requestAnimationFrame(step); else done();
          };
          requestAnimationFrame(step);
        });
        return frames;
        """
        var modes: [Mode] = []
        for settle in ["measure", "render"] {
            let (canvas, panel) = try await ready(settle: settle)
            let items = try RecordedAnswer(task: "51", repository: repository).parsed()
            var adds: [Add] = []
            for (index, item) in items.enumerated() where item.route == .canvas {
                guard item.action.name == "add" else {
                    _ = try await canvas.apply(item.statement.raw, index: index, beat: 0)
                    try await Task.sleep(for: .milliseconds(700))
                    continue
                }
                let clock = FrameClock(screen: screen)
                let sampling = Task { @MainActor in (try await canvas.call(sampler, ["ms": 900]) as? [[Double]]) ?? [] }
                try await Task.sleep(for: .milliseconds(40))
                let r = try await canvas.apply(item.statement.raw, index: index, beat: 0)
                let frames = try await sampling.value
                let native = clock.stop()
                let times = frames.map { $0[0] }
                let intervals = zip(times.dropFirst(), times).map { $0 - $1 }
                let dropped = intervals.reduce(0) { $0 + ($1 > frame * 1.5 ? Int(($1 / frame).rounded()) - 1 : 0) }
                let nativeIntervals = zip(native.dropFirst(), native).map { ($0 - $1) * 1000 }
                let nativeDropped = nativeIntervals.reduce(0) { $0 + ($1 > frame * 1.5 ? Int(($1 / frame).rounded()) - 1 : 0) }
                // How far each tile moved, and the largest single-frame step as a share of its move:
                // a smooth 0.55 s ease peaks near 0.05 at 60 Hz; a jump shows as a large share.
                var moved: [Double] = [], largest = 0.0
                for k in 1...4 where frames.count > 1 {
                    let xs = frames.map { $0[k] }
                    let distance = abs((xs.last ?? 0) - (xs.first ?? 0))
                    moved.append((distance * 10).rounded() / 10)
                    guard distance > 4 else { continue }
                    let step = zip(xs.dropFirst(), xs).map { abs($0 - $1) }.max() ?? 0
                    largest = max(largest, step / distance)
                }
                adds.append(Add(statement: String(item.statement.raw.prefix(60)), jsApplyMs: r.ms, pageFrames: frames.count,
                                pageIntervalMs: Spread(intervals), pageDropped: dropped, pageLongestMs: intervals.max() ?? 0,
                                nativeFrames: native.count, nativeDropped: nativeDropped, tilesMoved: moved,
                                largestStepShare: (largest * 1000).rounded() / 1000))
                try await Task.sleep(for: .milliseconds(500))
            }
            modes.append(Mode(settle: settle, refreshHz: hz, adds: adds))
            finish(canvas, panel)
        }
        let focus = focusReport(since: start)
        try ProofResults.write("4-transition-frames", ["modes": AnyEncodable(modes), "focus": AnyEncodable(focus)])
        assertFocusKept(focus)
    }

    // MARK: - 5. Clicks on and beside the panel, and keys (real input, opt-in)

    /// Asks the window server which window a mouse-down at each point would hit, then, when
    /// OKO_CANVAS_PROOF_CLICK_WAIT is set, waits that long per pass for real clicks at the points it
    /// writes to clicks-<mode>.json and for typed keys. Synthetic events can't prove what the window
    /// server routes, so real clicks need a person (or computer use).
    func test5ClicksAndKeys() async throws {
        let wait = Double(ProcessInfo.processInfo.environment["OKO_CANVAS_PROOF_CLICK_WAIT"] ?? "") ?? 0
        let work = try XCTUnwrap(Self.work, "needs the work window")
        struct Target: Codable { let name: String; let expect: String; let x: Double; let y: Double; let topLeftX: Double; let topLeftY: Double }
        struct Click: Encodable { let target: String; let expect: String; let hitTest: String; let reached: String }
        struct Pass: Encodable { let mode: String; let clicks: [Click]; let keysReachedWorkWindow: String; let focus: FocusReport }
        var passes: [Pass] = []
        for mode in [CanvasPanel.PassThrough.transparentPixels, .outsideCanvases] {
            let start = ProcessInfo.processInfo.systemUptime
            let (canvas, panel) = try await ready(passThrough: mode)
            try await draw("21", on: canvas)
            try await Task.sleep(for: .seconds(1))
            // A live pen mark at a name inside the canvas, for a screen capture while clicks are awaited.
            let marks = CanvasScreenMarks()
            if let nucleus = try await canvas.resolve("atom.picture:#nucleus") { marks.draw("ring", around: nucleus, label: "Nucleus", in: panel, beat: 0) }
            defer { marks.clear() }
            let c = try XCTUnwrap(canvas.latestLayout?.canvases.first)
            let f = screen.frame
            func target(_ name: String, _ expect: String, page: CGPoint? = nil, screen point: CGPoint? = nil) -> Target {
                let p = point ?? CGPoint(x: panel.frame.minX + page!.x, y: panel.frame.maxY - page!.y)
                return Target(name: name, expect: expect, x: p.x, y: p.y, topLeftX: p.x - f.minX, topLeftY: f.maxY - p.y)
            }
            let targets = [
                target("canvas title bar", "panel", page: CGPoint(x: c.x + c.w / 2, y: c.y + 17)),
                target("panel margin left of the canvas", "work window", page: CGPoint(x: c.x / 2, y: c.y + c.h / 2)),
                target("panel margin below the canvas", "work window", page: CGPoint(x: c.x + c.w / 2, y: c.y + c.h + 10)),
                target("work window outside the panel", "work window", screen: CGPoint(x: panel.frame.minX - 60, y: panel.frame.midY)),
            ]
            let onPanel = PointLog()
            let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                MainActor.assumeIsolated { onPanel.points.append(NSEvent.mouseLocation) }
                return event
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            try ProofResults.save(encoder.encode(targets), as: "clicks-\(mode.rawValue).json")
            let deadline = CACurrentMediaTime() + wait
            let near = { (a: CGPoint, t: Target) in abs(a.x - t.x) < 6 && abs(a.y - t.y) < 6 }
            // The window server's answer: the frontmost window a mouse-down at the point would hit.
            let workWindows = Set(((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? [])
                .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == work.app.processIdentifier }
                .compactMap { $0[kCGWindowNumber as String] as? Int })
            var hits: [String] = []
            for t in targets {
                panel.followPointer(at: CGPoint(x: t.x, y: t.y))
                try await Task.sleep(for: .milliseconds(150)) // the window server takes the change asynchronously
                let number = NSWindow.windowNumber(at: CGPoint(x: t.x, y: t.y), belowWindowWithWindowNumber: 0)
                hits.append(number == panel.windowNumber ? "panel" : workWindows.contains(number) ? "work window" : "other window \(number)")
            }
            panel.followPointer()
            var workClicks: [CGPoint] { work.events.filter { $0.uptime >= start && $0.name == "click" }.compactMap { e in
                let v = e.detail.split(separator: " ").compactMap { Double($0) }
                return v.count == 2 ? CGPoint(x: v[0], y: v[1]) : nil
            } }
            while wait > 0, CACurrentMediaTime() < deadline, onPanel.points.count + workClicks.count < targets.count {
                try await Task.sleep(for: .milliseconds(100))
            }
            if let monitor { NSEvent.removeMonitor(monitor) }
            let clicks = zip(targets, hits).map { t, hit in
                Click(target: t.name, expect: t.expect, hitTest: hit, reached: wait <= 0 ? "not clicked" : onPanel.points.contains { near($0, t) } ? "panel" : workClicks.contains { near($0, t) } ? "work window" : "nothing seen")
            }
            try ProofResults.save(Data("typing".utf8), as: "clicks-\(mode.rawValue).typing")
            let typeDeadline = CACurrentMediaTime() + min(max(wait, 0), 30)
            var keys: String { work.events.filter { $0.uptime >= start && $0.name == "key-down" }.map(\.detail).joined() }
            while CACurrentMediaTime() < typeDeadline, !keys.contains("oko") { try await Task.sleep(for: .milliseconds(100)) }
            let focus = focusReport(since: start)
            passes.append(Pass(mode: mode.rawValue, clicks: clicks, keysReachedWorkWindow: keys, focus: focus))
            finish(canvas, panel)
            try ProofResults.save(Data("done".utf8), as: "clicks-\(mode.rawValue).done")
        }
        try ProofResults.write("5-clicks-keys", passes)
    }

    // MARK: - 6. Hostile canvas text

    func test6HostileCorpus() async throws {
        struct Corpus: Decodable {
            struct Case: Decodable { let id: String; let kind: String?; let text: String }
            let payloads: [String: String]
            let cases: [Case]
        }
        struct Outcome: Encodable { let id: String; let requests: [String]; let scriptRan: Bool; let navigations: [String]; let appFileRequests: [String]; let policyBlocks: Int }
        struct Config: Encodable {
            let name: String; let pageScripts: Bool; let ruleList: Bool; let policy: Bool; let sanitizer: Bool
            let caseStarts: [String: Double]; let straggling: [String]
            let casesWithRequests: Int; let casesWithScript: Int; let requests: Int; let navigationsRefused: Int; let policyBlocks: Int
            let outcomes: [Outcome]
        }
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: repository.appendingPathComponent("Design/present/canvas/fixtures/hostile.json")))
        let recorder = try RequestRecorder()
        let base = try await recorder.start()
        // The recorder alone, before any canvas knows its address: anything here isn't a canvas's doing.
        try await Task.sleep(for: .seconds(15))
        let unprompted = recorder.requests
        recorder.clear()
        let probe = ScriptProbe()
        let insertRaw = """
        const host = document.createElement('div');
        host.className = 'oko-hostile';
        document.body.append(host);
        const shadow = host.attachShadow({ mode: 'open' });
        const range = document.createRange();
        range.selectNode(document.body);
        shadow.append(range.createContextualFragment(html));
        return true;
        """
        let activate = """
        const roots = [...document.querySelectorAll('.oko-hostile, .oko-html')].map((h) => h.shadowRoot).filter(Boolean);
        for (const root of roots) {
          for (const e of root.querySelectorAll('a, button, input, area, svg rect, svg a')) {
            e.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
            e.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
          }
        }
        return document.documentElement.dataset.pwned ?? null;
        """
        let cleanup = """
        document.querySelectorAll('.oko-hostile').forEach((h) => h.remove());
        delete document.documentElement.dataset.pwned;
        return true;
        """
        // The locked pages go first, so nothing an open page did earlier in this process (WebKit's
        // networking process is shared) can show up as theirs.
        let configs: [(String, CanvasWebView.Lockdown, Bool)] = [
            ("WebKit lockdown only, sanitizer bypassed", .full, false),
            ("shipping: WebKit lockdown and sanitizer", .full, true),
            ("open: positive control", .open, false),
            ("sanitizer only, WebKit open", .open, true),
        ]
        var results: [Config] = []
        for (name, lockdown, sanitizer) in configs {
            let (canvas, panel) = try await ready(lockdown)
            canvas.webView.configuration.userContentController.add(probe, contentWorld: .page, name: "probe")
            var outcomes: [Outcome] = []
            let configStart = CACurrentMediaTime()
            var caseStarts: [String: Double] = [:]
            let only = ProcessInfo.processInfo.environment["OKO_CANVAS_PROOF_CASES"].map { Set($0.split(separator: ",").map(String.init)) }
            for (index, c) in corpus.cases.enumerated() where only?.contains(c.id) ?? true {
                var text = c.text
                for (key, value) in corpus.payloads { text = text.replacingOccurrences(of: "{{\(key)}}", with: value) }
                text = text.replacingOccurrences(of: "{{R}}", with: base).replacingOccurrences(of: "{{CASE}}", with: c.id)
                recorder.clear()
                probe.messages = []
                caseStarts[c.id] = (CACurrentMediaTime() * 1000).rounded() / 1000 // same clock as the recorder's lines
                let navigations = canvas.refusedNavigations.count, files = canvas.files.requests.count, blocks = canvas.blocked.count
                let kind = c.kind ?? "html"
                if kind == "html" && !sanitizer {
                    _ = try await canvas.call(insertRaw, ["html": text])
                } else {
                    try await canvas.reset()
                    _ = try await canvas.apply(#"canvas(id: "h", title: "Hostile")"#, index: index * 2, beat: 0)
                    _ = try await canvas.apply("\(kind)(on: \"h\", id: \"c\", text: \"\"\"\n\(text)\n\"\"\")", index: index * 2 + 1, beat: 0)
                }
                try await Task.sleep(for: .milliseconds(kind == "diagram" ? 900 : 400))
                let marked = try await canvas.call(activate, [:]) as? String
                try await Task.sleep(for: .milliseconds(500))
                let pwned = (try await canvas.call("return document.documentElement.dataset.pwned ?? null", [:]) as? String) ?? marked
                outcomes.append(Outcome(id: c.id, requests: recorder.requests, scriptRan: pwned != nil || !probe.messages.isEmpty,
                                        navigations: Array(canvas.refusedNavigations.dropFirst(navigations)),
                                        appFileRequests: canvas.files.requests.dropFirst(files).filter { !$0.served }.map(\.url),
                                        policyBlocks: canvas.blocked.count - blocks))
                _ = try await canvas.call(cleanup, [:])
                try await Task.sleep(for: .milliseconds(200))
            }
            canvas.webView.configuration.userContentController.removeScriptMessageHandler(forName: "probe", contentWorld: .page)
            recorder.clear()
            try await Task.sleep(for: .seconds(5))
            let straggling = recorder.requests.map { "\($0) (config started at \(String(format: "%.3f", configStart)))" }
            finish(canvas, panel)
            results.append(Config(name: name, pageScripts: lockdown.pageScripts, ruleList: lockdown.ruleList, policy: lockdown.policy, sanitizer: sanitizer,
                                  caseStarts: caseStarts, straggling: straggling,
                                  casesWithRequests: outcomes.filter { !$0.requests.isEmpty }.count, casesWithScript: outcomes.filter(\.scriptRan).count,
                                  requests: outcomes.reduce(0) { $0 + $1.requests.count }, navigationsRefused: outcomes.reduce(0) { $0 + $1.navigations.count },
                                  policyBlocks: outcomes.reduce(0) { $0 + $1.policyBlocks }, outcomes: outcomes))
        }
        recorder.stop()
        try ProofResults.write("6-hostile", ["recorder": AnyEncodable(base), "cases": AnyEncodable(corpus.cases.count),
                                             "recorderAloneFor15s": AnyEncodable(unprompted), "configs": AnyEncodable(results)])
        let control = try XCTUnwrap(results.first { !$0.ruleList && !$0.sanitizer })
        XCTAssertGreaterThan(control.casesWithRequests, 0, "the positive control made no request: the recorder can't see loads")
        XCTAssertGreaterThan(control.casesWithScript, 0, "the positive control ran no script: the probe can't see scripts")
        for config in results where config.ruleList {
            XCTAssertEqual(config.requests, 0, "\(config.name): \(config.outcomes.filter { !$0.requests.isEmpty }.map(\.id))")
            XCTAssertEqual(config.casesWithScript, 0, "\(config.name): \(config.outcomes.filter(\.scriptRan).map(\.id))")
        }
    }
}

/// Clicks this process received.
@MainActor
private final class PointLog {
    var points: [CGPoint] = []
}

/// Counts page-world scripts that reach `webkit.messageHandlers.probe`.
@MainActor
private final class ScriptProbe: NSObject, WKScriptMessageHandler {
    var messages: [String] = []

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        messages.append("\(message.body)")
    }
}

/// Records the host's own display-link callbacks: frames this process's main thread saw.
@MainActor
private final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private var stamps: [CFTimeInterval] = []

    init(screen: NSScreen) {
        super.init()
        link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        stamps.append(link.timestamp)
    }

    func stop() -> [CFTimeInterval] {
        link?.invalidate()
        link = nil
        return stamps
    }
}

/// Lets a test write mixed values into one JSON object.
private struct AnyEncodable: Encodable {
    private let encode: (Encoder) throws -> Void

    init(_ value: some Encodable) {
        encode = value.encode
    }

    func encode(to encoder: Encoder) throws {
        try encode(encoder)
    }
}
