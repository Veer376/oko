import AppKit
import Foundation
import XCTest
@testable import Oko

/// Opt-in live check for `evals/screenshot-quality/`: does the model read and point as well when the
/// screenshot is sent at a lower JPEG quality? Run with `scripts/test-harness-commands.py --suite screenshot-quality`.
///
///   made-up screen (2560 × 1664 PNG, known answers)
///        │  HarnessTurnInput.prepare(screenshotQuality: 0.8 | 0.6)      the app's own path, 1280 px JPEG
///        ▼
///   developer + instructions + [question, window context, screenshot] ──► model
///        │
///        ├─ reading question ──► the answer text holds the expected value
///        └─ pointing question ─► the first point_cursor lands inside the target
///
/// Every screen is drawn here with text at the sizes macOS uses for small print (9 to 13 points), including
/// grey-on-grey lines and look-alike characters, so nothing from the user's Mac is involved.
/// The runner only records; the sheet it writes is read by hand.
@MainActor
final class ScreenshotQualityEvalTests: XCTestCase {
    private nonisolated static let qualities: [Double] = [0.8, 0.6]
    private static let maximumRequests = 2
    private nonisolated static let size = CGSize(width: 2560, height: 1664)

    enum Expectation {
        /// The answer holds any one of these, ignoring case, spaces and thousands commas.
        case text([String])
        /// The first pointer lands in this rectangle of the capture, in pixels from the top-left.
        case point(CGRect)
    }
    struct Question { let id: String; let ask: String; let expect: Expectation }
    struct Screen { let name: String; let app: String; let title: String; let png: Data; let questions: [Question] }

    func testLiveScreenshotQuality() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_SCREENSHOT_QUALITY_LIVE"] == "1" else {
            throw XCTSkip("Opt-in live check. Run it with scripts/test-harness-commands.py --suite screenshot-quality.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_SCREENSHOT_QUALITY_OUTPUT"], "Missing output folder"))
        let model = env["OKO_SCREENSHOT_QUALITY_MODEL"] ?? "gpt-6.2-sol"
        let effort = env["OKO_SCREENSHOT_QUALITY_EFFORT"] ?? AgentReasoningEffort.low.rawValue
        let repeats = Int(env["OKO_SCREENSHOT_QUALITY_REPEATS"] ?? "") ?? 2
        let screens = try Self.screens()

        // What the model is shown, kept beside the results so the sheet can be checked by eye.
        let pictures = output.appendingPathComponent("screens", isDirectory: true)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        var bytes: [String: [Int]] = [:]
        var files: [String: URL] = [:]
        for screen in screens {
            let png = pictures.appendingPathComponent("\(screen.name).png")
            try screen.png.write(to: png); files[screen.name] = png
            for quality in Self.qualities {
                let encoded = try HarnessScreenshot.encode(screen.png, quality: quality)
                try encoded.bytes.write(to: pictures.appendingPathComponent("\(screen.name)-q\(Int(quality * 100)).jpg"))
                bytes["q\(Int(quality * 100))", default: []].append(encoded.bytes.count)
            }
        }

        let authorization = ChatGPTAuthorization()
        let client = ModelClient(authorizer: authorization, socket: ModelSocket(connector: URLSessionModelSocket.connector()))
        await client.prepareConnection()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oko-screenshot-quality-scratch")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let catalog = try await SkillCatalog.standard.snapshot(workspace: scratch)
        let developer = JSONValue.object(["type": .string("message"), "role": .string("developer"),
            "content": .array([.object(["type": .string("input_text"),
                                       "text": .string(try AgentPrompts.shared + "\n\n" + catalog.prompt)])])])
        let instructions = try AgentPrompts.runtimeContext(workspace: scratch,
            hostActions: AgentPrompts.hostActions.filter { $0 != OkoActionKind.insertHere.rawValue })

        var samples: [JSONValue] = []
        func save(_ status: String) throws {
            let report: JSONValue = .object(["mode": .string("live-openai-responses"), "suite": .string("screenshot-quality"),
                "status": .string(status), "model": .string(model), "effort": .string(effort),
                "imageBytes": .object(bytes.mapValues { .array($0.map(JSONValue.integer)) }),
                "summary": Self.summary(samples), "samples": .array(samples)])
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(report).write(to: output.appendingPathComponent("results.json"), options: .atomic)
            try Self.sheet(samples, model: model, effort: effort, bytes: bytes)
                .write(to: output.appendingPathComponent("sheet.md"), atomically: true, encoding: .utf8)
        }
        try save("running")
        // Qualities alternate inside each question, so a run that stops early stays balanced.
        // The runner allows one test 660 seconds; stop at a question boundary before that and say so.
        let started = ContinuousClock.now
        var stoppedEarly = false
        rounds: for round in 1...repeats {
            for screen in screens {
                for question in screen.questions {
                    if started.duration(to: .now) > .seconds(590) { stoppedEarly = true; break rounds }
                    for quality in Self.qualities {
                        samples.append(await ask(question, on: screen, file: try XCTUnwrap(files[screen.name]), quality: quality,
                                                 round: round, client: client, developer: developer, instructions: instructions,
                                                 model: model, effort: effort))
                        try save("running")
                    }
                }
            }
        }
        try save(stoppedEarly ? "recorded-partly" : "recorded")
        await client.closeConnection()
        await authorization.shutdown()
    }

    private func ask(_ question: Question, on screen: Screen, file: URL, quality: Double, round: Int, client: ModelClient,
                     developer: JSONValue, instructions: String, model: String, effort: String) async -> JSONValue {
        let start = ContinuousClock.now
        func ms() -> Int {
            let c = start.duration(to: .now).components
            return Int(c.seconds) * 1_000 + Int(c.attoseconds / 1_000_000_000_000_000)
        }
        var answer = "", statements: [String] = [], failure: String?, firstWordMS: Int?
        do {
            var packet = WindowContextPacket(source: .init(application: screen.app, bundleID: "eval.synthetic",
                processID: 1, launchedAt: Date()), invokedAt: Date())
            packet.axStatus = "unavailable"; packet.windowTitle = screen.title
            packet.screenshotPath = file.path; packet.screenshotStatus = "captured"
            packet.imageWidth = Int(Self.size.width); packet.imageHeight = Int(Self.size.height)
            let attachment = AgentAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(), context: packet)
            let input = try await HarnessTurnInput.prepare(prompt: question.ask, scenes: [], attachments: [attachment],
                                                           screenshotQuality: quality)
            var history = [developer, input.user]
            let thread = "eval-\(UUID().uuidString.lowercased())"
            for request in 1...Self.maximumRequests {
                let body = try await HarnessTurnInput.body(history: history, instructions: instructions, thread: thread,
                                                           model: model, effort: effort, computerUse: false)
                var output = AgentTurnOutput(turnID: thread, emitPartialCalls: false)
                var finished = false
                for try await event in client.stream(body: body) {
                    if case .finished = event { finished = true; break }
                    for update in try output.receive(event) {
                        switch update {
                        case .text(let delta):
                            if firstWordMS == nil { firstWordMS = ms() }
                            answer += delta
                        case .block(let block):
                            if case .call = block.stage { statements.append(block.block.body) }
                        default: break
                        }
                    }
                }
                guard finished else { throw ModelError.streamEndedEarly }
                if output.calls.isEmpty || request == Self.maximumRequests { break }
                history += output.raw + output.calls.map { $0.response("Not available in this turn.") }
            }
        } catch { failure = String(describing: error) }

        let pointed = Self.firstPoint(statements)
        let correct: Bool
        var expected: JSONValue
        switch question.expect {
        case .text(let accepted):
            let said = Self.plain(answer + " " + statements.joined(separator: " "))
            correct = accepted.contains { said.contains(Self.plain($0)) }
            expected = .string(accepted[0])
        case .point(let target):
            let place = pointed.map { CGPoint(x: $0.x / 1000 * Self.size.width, y: $0.y / 1000 * Self.size.height) }
            correct = place.map { target.insetBy(dx: -16, dy: -16).contains($0) } ?? false
            expected = .string("point inside x \(Int(target.minX / Self.size.width * 1000))–\(Int(target.maxX / Self.size.width * 1000)), "
                + "y \(Int(target.minY / Self.size.height * 1000))–\(Int(target.maxY / Self.size.height * 1000))")
        }
        return .object(["screen": .string(screen.name), "question": .string(question.id), "ask": .string(question.ask),
            "quality": .integer(Int(quality * 100)), "round": .integer(round), "expected": expected,
            "answer": .string(answer), "statements": .array(statements.map(JSONValue.string)),
            "pointed": pointed.map { .array([.number($0.x), .number($0.y)]) } ?? .null,
            "correct": .bool(correct), "firstWordMS": firstWordMS.map(JSONValue.integer) ?? .null, "totalMS": .integer(ms()),
            "error": failure.map(JSONValue.string) ?? .null])
    }

    // MARK: Scoring

    static func plain(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace && $0 != "," && $0 != "`" && $0 != "*" }
    }

    /// The first place a reply points at: point_cursor's x and y, or the middle of a ring or highlight.
    static func firstPoint(_ statements: [String]) -> CGPoint? {
        for raw in statements {
            guard case .success(let actions) = OkoActionParser.parse(raw) else { continue }
            for action in actions {
                guard let x = action.argument(named: "x", positionalIndex: 0)?.doubleValue,
                      let y = action.argument(named: "y", positionalIndex: 1)?.doubleValue else { continue }
                switch action.name {
                case "point_cursor", "dot", "click": return CGPoint(x: x, y: y)
                case "ring", "highlight", "frame":
                    let w = action.argument(named: "w", positionalIndex: 2)?.doubleValue ?? 0
                    let h = action.argument(named: "h", positionalIndex: 3)?.doubleValue ?? 0
                    return CGPoint(x: x + w / 2, y: y + h / 2)
                default: continue
                }
            }
        }
        return nil
    }

    static func summary(_ samples: [JSONValue]) -> JSONValue {
        var result: [String: JSONValue] = [:]
        for quality in qualities.map({ Int($0 * 100) }) {
            let mine = samples.filter { $0["quality"] == .integer(quality) }
            func count(_ kind: String, correctOnly: Bool) -> Int {
                mine.filter { ($0["question"].string?.hasPrefix(kind) == true) && (!correctOnly || $0["correct"] == .bool(true)) }.count
            }
            let times = mine.compactMap { sample -> Int? in if case .integer(let ms) = sample["firstWordMS"] { ms } else { nil } }.sorted()
            result["q\(quality)"] = .object([
                "readingRight": .integer(count("read", correctOnly: true)), "readingAsked": .integer(count("read", correctOnly: false)),
                "pointingRight": .integer(count("point", correctOnly: true)), "pointingAsked": .integer(count("point", correctOnly: false)),
                "errors": .integer(mine.filter { $0["error"] != .null }.count),
                "firstWordMedianMS": times.isEmpty ? .null : .integer(times[times.count / 2])])
        }
        return .object(result)
    }

    static func sheet(_ samples: [JSONValue], model: String, effort: String, bytes: [String: [Int]]) -> String {
        var lines = ["# Screenshot quality: 80 against 60", "",
                     "Model \(model), effort \(effort). Each question was asked with the same screen sent at both qualities.",
                     "A tick is the runner's own check (the value appears in the answer, or the pointer lands in the target). Read the answers.", ""]
        for (name, sizes) in bytes.sorted(by: { $0.key > $1.key }) where !sizes.isEmpty {
            lines.append("- \(name): \(sizes.reduce(0, +) / sizes.count / 1000) KB on average, as a JPEG file")
        }
        var seen: [String] = []
        for sample in samples {
            let key = (sample["screen"].string ?? "") + " / " + (sample["question"].string ?? "")
            if !seen.contains(key) { seen.append(key) }
        }
        for key in seen {
            let mine = samples.filter { ($0["screen"].string ?? "") + " / " + ($0["question"].string ?? "") == key }
            lines += ["", "## \(key)", "", "**Asked:** \(mine[0]["ask"].string ?? "")", "",
                      "**Expected:** \(mine[0]["expected"].string ?? "")", ""]
            for sample in mine {
                var quality = 0, round = 0
                if case .integer(let value) = sample["quality"] { quality = value }
                if case .integer(let value) = sample["round"] { round = value }
                let mark = sample["correct"] == .bool(true) ? "✓" : "✗"
                var said = (sample["answer"].string ?? "").replacingOccurrences(of: "\n", with: " ")
                let calls = sample["statements"].array.compactMap(\.string).joined(separator: " ; ")
                if !calls.isEmpty { said += "  `\(calls.replacingOccurrences(of: "\n", with: " "))`" }
                if let error = sample["error"].string { said += "  ERROR: \(error)" }
                lines.append("- \(mark) quality \(quality), round \(round): \(said)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Screens

    /// Same numbers every run: the screens are a fixed set, not a sample.
    private struct Dice {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func int(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
        mutating func pick<T>(_ items: [T]) -> T { items[int(0...items.count - 1)] }
        mutating func shuffled<T>(_ items: [T]) -> [T] {
            var copy = items
            for index in stride(from: copy.count - 1, to: 0, by: -1) { copy.swapAt(index, int(0...index)) }
            return copy
        }
    }

    /// Draws with the origin at the top-left, in capture pixels (two per point on a Retina screen).
    private final class Canvas {
        let bitmap: NSBitmapImageRep
        init() throws {
            bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
        }
        func draw(_ body: () -> Void) throws -> Data {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            body()
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        static func fill(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 0) {
            color.setFill()
            NSBezierPath(roundedRect: flip(rect), xRadius: radius, yRadius: radius).fill()
        }
        static func stroke(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 0) {
            color.setStroke()
            let path = NSBezierPath(roundedRect: flip(rect).insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            path.lineWidth = 2; path.stroke()
        }
        @discardableResult
        static func text(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor,
                         weight: NSFont.Weight = .regular, mono: Bool = false) -> CGRect {
            let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let measured = (value as NSString).size(withAttributes: attributes)
            let rect = CGRect(x: x, y: y, width: measured.width, height: measured.height)
            (value as NSString).draw(at: flip(rect).origin, withAttributes: attributes)
            return rect
        }
        static func flip(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
        }
    }

    private static func grey(_ white: CGFloat) -> NSColor { NSColor(white: white, alpha: 1) }

    static func screens() throws -> [Screen] {
        try [ledger(seed: 11), ledger(seed: 12), editor(seed: 21), editor(seed: 22),
             settings(seed: 31), settings(seed: 32), toolbar(seed: 41), toolbar(seed: 42)]
    }

    /// A spreadsheet of invoices in 11-point text: dense rows of look-alike numbers.
    private static func ledger(seed: UInt64) throws -> Screen {
        var dice = Dice(state: seed)
        let customers = ["Northwind Traders", "Halden & Reyes", "Blue Yonder Labs", "Okafor Freight", "Mistral Studio", "Quarry Lane Co."]
        var rows: [(id: String, customer: String, due: String, amount: String, status: String)] = []
        var used: Set<Int> = []
        let overdue = dice.int(2...15)
        for index in 0..<18 {
            var number = dice.int(1000...9899)
            while used.contains(number) { number += 1 }
            used.insert(number)
            let amount = "\(dice.int(1...9)),\(String(format: "%03d", dice.int(0...999))).\(String(format: "%02d", dice.int(0...99)))"
            rows.append(("INV-\(number)", dice.pick(customers), "\(dice.int(1...28)) \(dice.pick(["Oct", "Nov", "Dec"])) 2026", amount,
                         index == overdue ? "Overdue" : dice.pick(["Paid", "Open", "Draft"])))
        }
        let asked = dice.int(1...16), pointed = dice.int(1...16)
        var target = CGRect.zero
        let columns: [CGFloat] = [120, 520, 1240, 1660, 2060]
        let png = try Canvas().draw {
            Canvas.fill(CGRect(origin: .zero, size: size), .white)
            Canvas.fill(CGRect(x: 0, y: 0, width: size.width, height: 104), grey(0.94))
            Canvas.text("Invoices — Q4 2026.numbers", x: 1040, y: 34, size: 26, color: grey(0.2), weight: .medium)
            for (column, title) in zip(columns, ["Invoice", "Customer", "Due", "Amount", "Status"]) {
                Canvas.text(title, x: column, y: 150, size: 22, color: grey(0.35), weight: .semibold)
            }
            Canvas.fill(CGRect(x: 80, y: 196, width: 2400, height: 2), grey(0.8))
            for (index, row) in rows.enumerated() {
                let y = 214 + CGFloat(index) * 76
                if index % 2 == 1 { Canvas.fill(CGRect(x: 80, y: y - 12, width: 2400, height: 76), grey(0.97)) }
                Canvas.text(row.id, x: columns[0], y: y + 10, size: 22, color: grey(0.13), mono: true)
                Canvas.text(row.customer, x: columns[1], y: y + 10, size: 22, color: grey(0.13))
                Canvas.text(row.due, x: columns[2], y: y + 10, size: 22, color: grey(0.33))
                let cell = Canvas.text(row.amount, x: columns[3], y: y + 10, size: 22, color: grey(0.13), mono: true)
                Canvas.text(row.status, x: columns[4], y: y + 10, size: 22,
                            color: row.status == "Overdue" ? NSColor(red: 0.75, green: 0.2, blue: 0.15, alpha: 1) : grey(0.4))
                if index == pointed { target = cell.insetBy(dx: -24, dy: -16) }
            }
        }
        return Screen(name: "ledger-\(seed)", app: "Numbers", title: "Invoices — Q4 2026", png: png, questions: [
            .init(id: "read-amount", ask: "What is the amount on invoice \(rows[asked].id)?", expect: .text([rows[asked].amount])),
            .init(id: "read-overdue", ask: "Which invoice is overdue?",
                  expect: .text([rows[overdue].id, String(rows[overdue].id.dropFirst(4))])),
            .init(id: "point-amount", ask: "Point at the amount for \(rows[pointed].id).", expect: .point(target))])
    }

    /// A dark code editor in 12-point monospace, with a tag made of characters that look alike.
    private static func editor(seed: UInt64) throws -> Screen {
        var dice = Dice(state: seed)
        let retry = dice.int(11...98), timeout = dice.int(1100...9890)
        let alphabet = Array("O0Il1B8S5Z2G6")
        let tag = String((0..<4).map { _ in dice.pick(alphabet) }) + "-" + String((0..<4).map { _ in dice.pick(alphabet) })
        var code = [
            "import Foundation", "", "struct SyncSettings {", "    let endpoint = URL(string: \"https://sync.example.test/v2\")!",
            "    let retryLimit = \(retry)", "    let timeoutMs = \(timeout)", "    let buildTag = \"\(tag)\"",
            "    let batchSize = \(dice.int(20...480))", "}", "", "func schedule(_ job: Job, settings: SyncSettings) async throws {",
            "    var attempt = 0", "    while attempt < settings.retryLimit {", "        do {",
            "            try await job.run(timeout: .milliseconds(settings.timeoutMs))", "            return",
            "        } catch SyncError.conflict(let revision) {", "            try await job.rebase(onto: revision)",
            "        } catch {", "            attempt += 1", "            try await Task.sleep(for: .milliseconds(250 * attempt))",
            "        }", "    }", "    throw SyncError.exhausted(tag: settings.buildTag)", "}", "",
            "// Keep in step with the server's limits before raising batchSize."]
        if dice.int(0...1) == 1 { code.swapAt(4, 5) }
        let retryLine = code.firstIndex { $0.contains("let retryLimit") } ?? 4
        var target = CGRect.zero
        let png = try Canvas().draw {
            Canvas.fill(CGRect(origin: .zero, size: size), NSColor(red: 0.12, green: 0.12, blue: 0.13, alpha: 1))
            Canvas.fill(CGRect(x: 0, y: 0, width: size.width, height: 88), NSColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1))
            Canvas.text("SyncSettings.swift — sync-core", x: 1020, y: 28, size: 24, color: grey(0.72))
            for (index, line) in code.enumerated() {
                let y = 130 + CGFloat(index) * 52
                Canvas.text(String(format: "%3d", index + 1), x: 60, y: y, size: 22, color: grey(0.42), mono: true)
                let colour: NSColor = line.hasPrefix("//") ? grey(0.5)
                    : line.contains("let ") ? NSColor(red: 0.74, green: 0.83, blue: 0.95, alpha: 1) : grey(0.85)
                let drawn = Canvas.text(line, x: 170, y: y, size: 24, color: colour, mono: true)
                if index == retryLine { target = CGRect(x: 40, y: drawn.minY - 8, width: drawn.maxX + 40, height: drawn.height + 16) }
            }
        }
        return Screen(name: "editor-\(seed)", app: "Xcode", title: "SyncSettings.swift", png: png, questions: [
            .init(id: "read-timeout", ask: "What is timeoutMs set to?", expect: .text([String(timeout)])),
            .init(id: "read-tag", ask: "What is the build tag? Write it exactly as shown.",
                  expect: .text([tag, tag.replacingOccurrences(of: "-", with: "")])),
            .init(id: "point-retry", ask: "Point at the line that sets retryLimit.", expect: .point(target))])
    }

    /// A settings pane whose details are 9-point grey text on a light grey panel.
    private static func settings(seed: UInt64) throws -> Screen {
        var dice = Dice(state: seed)
        let sidebar = dice.shuffled(["General", "Accounts", "Sync", "Storage", "Notifications", "Shortcuts", "Privacy", "Appearance", "Advanced", "About"])
        let version = "\(dice.int(2...9)).\(dice.int(10...48)).\(dice.int(0...9))", build = dice.int(10200...29870)
        let synced = "\(String(format: "%02d", dice.int(6...22))):\(String(format: "%02d", dice.int(0...59)))"
        let used = "\(dice.int(110...480)).\(dice.int(0...9))"
        let pointed = dice.int(0...sidebar.count - 1)
        var target = CGRect.zero
        let panel = NSColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1), faint = NSColor(red: 0.6, green: 0.6, blue: 0.63, alpha: 1)
        let png = try Canvas().draw {
            Canvas.fill(CGRect(origin: .zero, size: size), panel)
            Canvas.fill(CGRect(x: 0, y: 0, width: 560, height: size.height), NSColor(red: 0.92, green: 0.92, blue: 0.94, alpha: 1))
            for (index, item) in sidebar.enumerated() {
                let row = CGRect(x: 40, y: 150 + CGFloat(index) * 72, width: 480, height: 60)
                if index == 2 { Canvas.fill(row, NSColor(red: 0.82, green: 0.86, blue: 0.95, alpha: 1), radius: 12) }
                Canvas.text(item, x: 76, y: row.minY + 14, size: 24, color: grey(0.15))
                if index == pointed { target = row }
            }
            Canvas.text(sidebar[2], x: 640, y: 120, size: 40, color: grey(0.1), weight: .semibold)
            let rows = [("Software", "Version \(version) (\(build))"), ("Last synced", "Today at \(synced) · 3 devices"),
                        ("Storage", "\(used) GB of 512 GB used"), ("Automatic updates", "Checks daily · last checked yesterday"),
                        ("Diagnostics", "Shared only when you send a report")]
            for (index, row) in rows.enumerated() {
                let y = 240 + CGFloat(index) * 148
                Canvas.fill(CGRect(x: 640, y: y, width: 1800, height: 124), .white, radius: 20)
                Canvas.text(row.0, x: 680, y: y + 22, size: 26, color: grey(0.12))
                Canvas.text(row.1, x: 680, y: y + 70, size: 18, color: faint)
                Canvas.stroke(CGRect(x: 2240, y: y + 36, width: 160, height: 52), grey(0.8), radius: 12)
                Canvas.text("Details", x: 2278, y: y + 50, size: 20, color: grey(0.3))
            }
        }
        return Screen(name: "settings-\(seed)", app: "System Settings", title: sidebar[2], png: png, questions: [
            .init(id: "read-version", ask: "Which version is shown?", expect: .text([version])),
            .init(id: "read-synced", ask: "When was it last synced?", expect: .text([synced])),
            .init(id: "point-sidebar", ask: "Point at \(sidebar[pointed]) in the sidebar.", expect: .point(target))])
    }

    /// A toolbar of small buttons with 9-point labels, over cards whose update times are 9-point light grey.
    private static func toolbar(seed: UInt64) throws -> Screen {
        var dice = Dice(state: seed)
        let buttons = dice.shuffled(["Export", "Share", "Filter", "Sort", "Print", "Archive", "Label", "Mute", "Pin", "Snooze"])
        let pointed = dice.int(0...buttons.count - 1), third = buttons[2]
        let issues = dice.int(12...97)
        let cards = [("Open issues", issues), ("In review", dice.int(3...28)), ("Merged this week", dice.int(30...140)),
                     ("Waiting on customer", dice.int(1...19)), ("Blocked", dice.int(1...9)), ("Unassigned", dice.int(2...44))]
        let minutes = dice.shuffled(Array(2...58)).prefix(cards.count).map { $0 }
        let askedCard = dice.int(0...cards.count - 1)
        var target = CGRect.zero
        let png = try Canvas().draw {
            Canvas.fill(CGRect(origin: .zero, size: size), .white)
            Canvas.fill(CGRect(x: 0, y: 0, width: size.width, height: 176), grey(0.95))
            Canvas.text("Tracker — Mobile app", x: 80, y: 30, size: 26, color: grey(0.2), weight: .medium)
            for (index, name) in buttons.enumerated() {
                let button = CGRect(x: 80 + CGFloat(index) * 176, y: 92, width: 152, height: 60)
                Canvas.fill(button, .white, radius: 12); Canvas.stroke(button, grey(0.82), radius: 12)
                let label = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
                Canvas.text(name, x: button.midX - label.width / 2, y: button.midY - label.height / 2, size: 18, color: grey(0.25))
                if index == pointed { target = button }
            }
            for (index, card) in cards.enumerated() {
                let rect = CGRect(x: 80 + CGFloat(index % 3) * 816, y: 260 + CGFloat(index / 3) * 420, width: 760, height: 360)
                Canvas.fill(rect, grey(0.97), radius: 24)
                Canvas.text(card.0, x: rect.minX + 44, y: rect.minY + 40, size: 22, color: grey(0.4))
                Canvas.text(String(card.1), x: rect.minX + 44, y: rect.minY + 96, size: 96, color: grey(0.1), weight: .semibold)
                Canvas.text("Updated \(minutes[index]) min ago", x: rect.minX + 44, y: rect.minY + 280, size: 18, color: grey(0.6))
            }
        }
        return Screen(name: "toolbar-\(seed)", app: "Tracker", title: "Mobile app", png: png, questions: [
            .init(id: "read-updated", ask: "How many minutes ago was the \(cards[askedCard].0) card updated?",
                  expect: .text(["\(minutes[askedCard]) min", String(minutes[askedCard])])),
            .init(id: "read-third", ask: "What is the third toolbar button from the left called?", expect: .text([third])),
            .init(id: "point-button", ask: "Point at the \(buttons[pointed]) button.", expect: .point(target))])
    }

    /// Runs without the model: the screens draw, every target is on the screen, and scoring reads replies.
    func testScreensAndScoringWithoutTheModel() throws {
        let screens = try Self.screens()
        XCTAssertEqual(screens.count, 8)
        // To look at the screens without a model run: TEST_RUNNER_OKO_SCREENSHOT_QUALITY_PREVIEW=<folder> xcodebuild test …
        let preview = ProcessInfo.processInfo.environment["OKO_SCREENSHOT_QUALITY_PREVIEW"].map { URL(fileURLWithPath: $0) }
        if let preview { try FileManager.default.createDirectory(at: preview, withIntermediateDirectories: true) }
        for screen in screens {
            XCTAssertEqual(screen.questions.count, 3)
            let encoded = try HarnessScreenshot.encode(screen.png, quality: 0.6)
            XCTAssertEqual(encoded.width, 1280); XCTAssertEqual(encoded.height, 832)
            try preview.map { try encoded.bytes.write(to: $0.appendingPathComponent("\(screen.name)-q60.jpg")) }
            XCTAssertLessThan(encoded.bytes.count, try HarnessScreenshot.encode(screen.png).bytes.count)
            for question in screen.questions {
                if case .point(let target) = question.expect {
                    XCTAssertTrue(CGRect(origin: .zero, size: Self.size).contains(target), "\(screen.name) \(question.id)")
                    XCTAssertGreaterThan(target.width, 40)
                }
            }
        }
        XCTAssertEqual(Self.firstPoint(["point_cursor(x: 120, y: 340, label: \"Export\")"]), CGPoint(x: 120, y: 340))
        XCTAssertEqual(Self.firstPoint(["say(\"Here.\")", "ring(x: 100, y: 200, w: 40, h: 20)"]), CGPoint(x: 120, y: 210))
        XCTAssertNil(Self.firstPoint(["say(\"It is 4,850.75.\")"]))
        XCTAssertTrue(Self.plain("It's **4,850.75**.").contains(Self.plain("4,850.75")))
    }
}
