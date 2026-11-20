import Foundation
import XCTest
@testable import Oko

/// The live benchmark is opt-in through scripts/benchmark-harness-tasks.py. Everything else here runs offline.
@MainActor
final class HarnessTaskBenchmarkTests: XCTestCase {
    func testTaskBenchmark() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["OKO_TASK_BENCHMARK"], ["live", "fixture"].contains(mode) else {
            throw XCTSkip("Use scripts/benchmark-harness-tasks.py --live or --fixture.")
        }
        var benchmark = try HarnessTaskBenchmark(options: .init(environment: env))
        do {
            try await benchmark.run()
        } catch let stop as HarnessTaskBenchmarkStop {
            XCTFail("The benchmark stopped early: \(stop.reason). See results.json.")
        } catch {
            XCTFail("The benchmark failed: \(HarnessTaskBenchmark.describe(error)). See results.json.")
        }
    }

    func testTasksScreensAndFilesAreWhatTheChecksAssume() throws {
        let catalog = try HarnessTaskBenchmark.Catalog(root: HarnessTaskBenchmark.Options(output: FileManager.default.temporaryDirectory).tasks)
        XCTAssertEqual(catalog.tasks.map(\.id), ["Q1", "Q2", "Q3", "Q4", "T1", "T2", "T3", "T4", "C1", "C2", "C3", "C4"])
        XCTAssertEqual(catalog.tasks.reduce(0) { $0 + $1.turns.count }, 28)
        for turn in catalog.tasks.flatMap(\.turns) {
            let screen = try XCTUnwrap(catalog.screens[turn.screen], turn.screen)
            let png = try Data(contentsOf: catalog.image(turn.screen))
            // Oko captures a window at the display's pixel scale; these match a 2x display.
            XCTAssertEqual(png.subdata(in: 16..<24), Self.size(screen.width * 2, screen.height * 2), turn.screen)
        }
        let manager = FileManager.default
        let files = try manager.contentsOfDirectory(atPath: catalog.files.path)
        XCTAssertEqual(files.count, 20)
        XCTAssertEqual(files.filter { $0.hasSuffix(".pdf") }.count, 7)
        let sizes = try files.map { ($0, try manager.attributesOfItem(atPath: catalog.files.appendingPathComponent($0).path)[.size] as? Int ?? 0) }
        XCTAssertEqual(sizes.max { $0.1 < $1.1 }?.0, "sales-2026.csv")
        XCTAssertEqual(catalog.modified.keys.sorted(), ["*", "meeting-notes.txt"])
        XCTAssertTrue(try String(contentsOf: catalog.files.appendingPathComponent("backup.sh"), encoding: .utf8).contains("$DESTINATON/"))
    }

    func testFinishedAnswerBlocksAreKeptForGrading() {
        let log = TurnEventLog()
        func event(_ stage: AgentBlockEvent.Stage, _ source: AgentBlockSource, _ body: String) -> CodexClientEvent {
            .block(.init(turnID: "turn", itemID: "item", position: 0, stage: stage, source: source,
                         block: .init(kind: "insert_here", body: body)))
        }
        log.record(event(.opened, .answer, ""))
        log.record(event(.finished, .answer, "Hi Priya, Thursday works."))
        log.record(event(.finished, .commentary, "Not something the app acts on."))
        XCTAssertEqual(log.blocks, ["Hi Priya, Thursday works."])
    }

    func testSetupsTakeTurnsGoingFirst() {
        let setups = HarnessTaskBenchmark.Setup.allCases
        XCTAssertEqual(Set((0..<3).map { HarnessTaskBenchmark.order(setups, round: 1, index: $0).first }), Set(setups))
        XCTAssertEqual(HarnessTaskBenchmark.order(setups, round: 2, index: 0), HarnessTaskBenchmark.order(setups, round: 1, index: 1))
        XCTAssertEqual(HarnessTaskBenchmark.order([.codex], round: 4, index: 7), [.codex])
    }

    func testRunStopsOnUsageLimitSignInFailedWarmUpAndRepeatedFailures() {
        func row(_ outcome: String, failure: CodexFailureCategory? = nil, round: Int = 1) -> HarnessTaskBenchmark.TurnRow {
            var turn = CodexTurnDiagnostic(); turn.failure = failure
            var value = HarnessTaskBenchmark.TurnRow(setup: .harnessSocket, task: "Q1", kind: "question", round: round, turn: 1, say: "Hi!", screen: "plain-window")
            value.outcome = outcome; value.summary = .init(outcome: outcome == "completed" ? .completed : .failed, durationMS: 1, turn: turn)
            return value
        }
        XCTAssertEqual(HarnessTaskBenchmark.stopReason([row("failed", failure: .usageLimitExceeded)]), "usageLimit")
        XCTAssertEqual(HarnessTaskBenchmark.stopReason([row("failed", failure: .unauthorized)]), "signIn")
        XCTAssertEqual(HarnessTaskBenchmark.stopReason([row("completed", round: 0), row("failed", round: 0)]), "warmUpFailed")
        XCTAssertNil(HarnessTaskBenchmark.stopReason([row("completed", round: 0)]))
        XCTAssertNil(HarnessTaskBenchmark.stopReason(Array(repeating: row("failed", failure: .rateLimitExceeded), count: 5)))
        XCTAssertEqual(HarnessTaskBenchmark.stopReason(Array(repeating: row("failed"), count: 6)), "repeatedFailures")
        XCTAssertNil(HarnessTaskBenchmark.stopReason(Array(repeating: row("failed"), count: 5) + [row("completed")]))
    }

    func testFixtureRunRecordsEveryCallTurnAndTimingOffline() async throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("oko-task-benchmark-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        var options = HarnessTaskBenchmark.Options(output: output)
        options.only = ["Q1", "T1", "C1"]
        options.rounds = 1; options.conversationRounds = 1; options.holdMS = 20; options.gapMS = 0
        var benchmark = try HarnessTaskBenchmark(options: options)
        try await benchmark.run()
        let rows = benchmark.results.turns

        // Round 0 warms each setup with the first task. Round 1 runs every turn of every task on every setup.
        XCTAssertEqual(rows.filter { $0.round == 0 }.count, 3)
        XCTAssertEqual(rows.filter { $0.round == 1 }.count, 3 * (1 + 1 + 3))
        XCTAssertEqual(rows.filter { $0.outcome != "completed" }.map { "\($0.setup.rawValue) \($0.task): \($0.error ?? "")" }, [])
        for row in rows where row.setup != .codex {
            let label = "\(row.setup.rawValue) \(row.task) \(row.turn)"
            XCTAssertEqual(row.calls.count, row.task == "T1" ? 2 : 1, label)
            XCTAssertNotNil(row.summary?.turn.tokens, label)
            XCTAssertEqual(row.summary?.turn.harness?.images?.first?.width, 2560, label)
            XCTAssertNotNil(row.summary?.codex?.model, label)
            XCTAssertTrue(row.calls.allSatisfy { $0.call.startedAtTurnMS != nil }, label)
            XCTAssertNotNil(row.timing.firstWordMS, label)
            XCTAssertEqual(Set(row.calls.compactMap { $0.call.connection?.transport }), [row.setup == .harnessSocket ? .socket : .http], label)
            XCTAssertTrue(row.timeline.contains { $0.event == "harnessModelCall" }, label)
        }
        let tool = try XCTUnwrap(rows.first { $0.setup == .harnessHTTP && $0.task == "T1" && $0.round == 1 })
        XCTAssertEqual(tool.summary?.turn.tools.command, 1)
        XCTAssertEqual(tool.items["commandExecution"], 1)
        let followUp = try XCTUnwrap(rows.first { $0.setup == .harnessSocket && $0.task == "C1" && $0.turn == 3 })
        XCTAssertEqual(followUp.calls.first?.call.inputItems, 6) // Developer prefix plus the complete earlier turns.
        XCTAssertEqual(followUp.calls.first?.call.images, 3)
        XCTAssertGreaterThan(followUp.calls.first?.call.tokens?.cachedInput ?? 0, 0)
        for row in rows where row.setup == .codex { XCTAssertNotNil(row.summary, "codex \(row.task) \(row.turn)") }

        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: output.appendingPathComponent("results.json"))) as? [String: Any]
        XCTAssertEqual((saved?["turns"] as? [Any])?.count, rows.count)
        XCTAssertNotNil(saved?["finishedAt"])
    }

    private static func size(_ width: Int, _ height: Int) -> Data {
        var bytes = Data()
        for value in [UInt32(width), UInt32(height)] { withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) } }
        return bytes
    }
}
