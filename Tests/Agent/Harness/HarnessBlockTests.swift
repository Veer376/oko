import Foundation
import XCTest
@testable import Oko

// Keep these in the existing harness suite so the automated runner exercises the real
// Responses parser, runtime observer and coordinator without operating a native composer.
extension OkoAgentRuntimeTests {
    private struct BlockRun {
        var answer: String
        var events: [AgentClientEvent]
        var rows: [AgentTimelineItem]
        var text: String
        var blocks: [AgentBlockEvent] { events.compactMap { if case .block(let block) = $0 { block } else { nil } } }
        var spoken: String {
            var narration = AgentNarrationAccumulator()
            return (events.flatMap { narration.receive($0) } + narration.finish()).map(\.delta).joined()
        }
    }

    private func blockStream(_ chunks: [String], whole: String? = nil, id: String = "answer",
                             phase: String? = "final_answer", end: Bool = true) throws -> Data {
        var item: [String: JSONValue] = ["type": .string("message"), "id": .string(id), "role": .string("assistant")]
        if let phase { item["phase"] = .string(phase) }
        var events: [JSONValue] = [.object(["type": .string("response.output_item.added"), "item": .object(item)])]
        events += chunks.map { .object(["type": .string("response.output_text.delta"), "item_id": .string(id), "delta": .string($0)]) }
        item["content"] = .array([.object(["type": .string("output_text"), "text": .string(whole ?? chunks.joined())])])
        events.append(.object(["type": .string("response.output_item.done"), "item": .object(item)]))
        var data = try events.reduce(into: Data()) { data, event in
            data.append(ModelStreamParserTests.sse(String(decoding: try JSONEncoder().encode(event), as: UTF8.self)))
        }
        if end { data.append(ModelStreamParserTests.sse(ModelStreamParserTests.completed)) }
        return data
    }

    private func runBlocks(_ data: Data) async throws -> BlockRun {
        let runtime = HarnessTestModel.runtime([.init(body: data)])
        var events: [AgentClientEvent] = [], text = ""
        runtime.observeContent { events.append($0) }
        let result = try await runtime.run(prompt: "Draft a reply", threadID: nil, scene: nil,
            workspace: FileManager.default.temporaryDirectory, onDelta: { text += $0 }, onWorking: {})
        let rows = try await runtime.readHistory(threadID: result.threadID)
        await runtime.shutdown()
        return .init(answer: result.text, events: events, rows: rows, text: text)
    }

    func testHarnessStreamedBlockReportsBothStagesAndKeepsTheDraftAfterCompletion() async throws {
        let body = "Hi Priya,\nThanks — नमस्ते 🌙"
        let run = try await runBlocks(blockStream(["Here's a draft.\n\n``", "`oko insert_", "here replace=all\nHi Priya,\n",
                                                   "Thanks — नमस्ते 🌙\n```\n"]))
        let turn = try XCTUnwrap(run.rows.last?.turnID)
        let draft = AgentBlock(kind: "insert_here", options: ["replace": "all"], body: body)
        XCTAssertEqual(run.blocks, [
            .init(turnID: turn, itemID: "answer", position: 0, stage: .opened, source: .answer,
                  block: .init(kind: "insert_here", options: ["replace": "all"], closed: false)),
            .init(turnID: turn, itemID: "answer", position: 0, stage: .finished, source: .answer, block: draft)
        ])
        XCTAssertEqual(run.answer, "Here's a draft.\n\n")
        XCTAssertEqual(run.text, run.answer); XCTAssertEqual(run.spoken, run.answer)
        XCTAssertEqual(run.rows.last?.text, run.answer); XCTAssertEqual(run.rows.last?.blocks, [draft])
        let completed = try XCTUnwrap(run.events.firstIndex { if case .item(_, let item, true) = $0 { item["id"].string == "answer" } else { false } })
        let finished = try XCTUnwrap(run.events.firstIndex { if case .block(let block) = $0 { block.stage == .finished } else { false } })
        XCTAssertLessThan(finished, completed, "A closing streamed fence is reported before message completion")
    }

    func testHarnessCompletionReportsMissingBlocksWithoutReplayingStreamedPositions() async throws {
        for chunks in [[], ["Intro\n```oko insert_here\noriginal\n```\n"], ["Intro\n```oko insert_here\noriginal\n```"]] {
            let whole = "Final\n```oko insert_here\nrevised\n```\n```oko actions\n[]\n```"
            let run = try await runBlocks(blockStream(chunks, whole: whole))
            let finished = run.blocks.filter { $0.stage == .finished }
            XCTAssertEqual(finished.map(\.position), [0, 1])
            XCTAssertEqual(finished.map(\.block.body), [chunks.last?.hasSuffix("\n") == true ? "original" : "revised", "[]"])
            XCTAssertEqual(run.blocks.filter { $0.stage == .opened }.count, chunks.isEmpty ? 0 : 1)
            XCTAssertEqual(run.answer, "Final\n")
            XCTAssertEqual(run.rows.last?.blocks.map(\.body), ["revised", "[]"])
        }
    }

    func testHarnessBlockPositionsAndSourcesFollowEachMessage() async throws {
        let two = "Intro\n```oko insert_here\none\n```\n```oko actions\n[]\n```\n"
        let data = try blockStream([two], id: "progress", phase: "commentary", end: false)
            + blockStream([two], phase: nil)
        let run = try await runBlocks(data)
        XCTAssertEqual(run.blocks.map(\.stage), [.opened, .finished, .opened, .finished, .opened, .finished, .opened, .finished])
        XCTAssertEqual(run.blocks.map(\.position), [0, 0, 1, 1, 0, 0, 1, 1])
        XCTAssertEqual(run.blocks.map(\.source), Array(repeating: .commentary, count: 4) + Array(repeating: .answer, count: 4))
        XCTAssertEqual(run.blocks.map(\.itemID), Array(repeating: "progress", count: 4) + Array(repeating: "answer", count: 4))
        XCTAssertEqual(run.answer, "Intro\n"); XCTAssertEqual(run.text, run.answer)
        XCTAssertEqual(run.spoken, "Intro\nIntro\n")
    }

    func testHarnessUnterminatedBlockIsReportedUnclosedAndBlockOnlyAnswerIsValid() async throws {
        let incomplete = try await runBlocks(blockStream(["Intro\n```oko insert_here\nunfinished"]))
        XCTAssertEqual(incomplete.blocks.map(\.stage), [.opened, .finished])
        XCTAssertEqual(incomplete.blocks.last?.block, .init(kind: "insert_here", body: "unfinished", closed: false))
        XCTAssertEqual(incomplete.answer, "Intro\n"); XCTAssertEqual(incomplete.spoken, incomplete.answer)
        let only = try await runBlocks(blockStream(["```oko\ninsert_here(text: \"Draft\")\n```\n"]))
        XCTAssertEqual(only.blocks.map(\.stage), [.opened, .finished])
        XCTAssertEqual(only.answer, ""); XCTAssertEqual(only.text, ""); XCTAssertEqual(only.spoken, "")
        XCTAssertEqual(only.rows.last?.draft, "Draft")
    }

    func testHarnessCitationFilteringAndUnknownPhasesDoNotExposeBlocks() async throws {
        let draft = "Intro\u{E200}cite\u{E201}\n```oko\ninsert_here(text: \"Draft\")\n```\n"
        let data = try blockStream([draft], id: "unknown", phase: "future_phase", end: false) + blockStream([draft])
        let run = try await runBlocks(data)
        XCTAssertEqual(run.blocks.map(\.itemID), ["answer", "answer"])
        XCTAssertEqual(run.answer, "Intro\n"); XCTAssertEqual(run.text, run.answer); XCTAssertEqual(run.spoken, run.answer)
        XCTAssertEqual(run.rows.last?.text, run.answer); XCTAssertEqual(run.rows.last?.draft, "Draft")
    }

    func testHarnessBlocksReachTheExistingCoordinatorGateAndRemainOnTheRow() async throws {
        let draft = "Intro\n```oko\ninsert_here(text: \"Draft\")\n```\n"
        let data = try blockStream([draft], id: "progress", phase: "commentary", end: false)
            + blockStream([draft])
        let runtime = HarnessTestModel.runtime([.init(body: data)])
        let agent = AgentCoordinator(defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                        harness: runtime, publish: { _ in })
        let router = AgentBlockRouter(diagnostics: nil), ledger = HostActionLedger()
        let calls = OkoCallBlockHandler(diagnostics: nil)
        calls.register(InsertHereHandler(targets: ComposerTargetStore(), ledger: ledger, diagnostics: nil))
        router.register(calls)
        var outcomes: [HostActionOutcome] = [], forwarded: [AgentBlockEvent] = []
        ledger.onRecord = { _, outcome, _ in outcomes.append(outcome) }
        let done = expectation(description: "harness completed")
        agent.observeExecution { event in
            switch event {
            case .started(let identity, _): router.turnStarted(identity)
            case .block(let identity, let block): forwarded.append(block); router.dispatch(block, identity: identity)
            case .completed: done.fulfill()
            default: break
            }
        }
        agent.submit("Draft a reply", origin: .voice(UUID()))
        await fulfillment(of: [done], timeout: 3)
        XCTAssertEqual(forwarded.map(\.source), [.answer, .answer])
        XCTAssertEqual(outcomes, [.couldNotInsert], "The handler receives the draft, but this fixture captured no native composer")
        XCTAssertEqual(agent.timeline.items.last?.draft, "Draft")
        XCTAssertEqual(agent.display.answer, "Intro\n")
        await agent.shutdown()
    }

    func testHarnessStopDuringBlockOpeningPreventsFinishedDeliveryAndNextTurnRecovers() async throws {
        let data = try blockStream(["Intro\n```oko insert_here\nDraft\n```\n"])
        let runtime = try HarnessTestModel.runtime([.init(body: data), .init(body: HarnessTestModel.recording("text"))])
        var blocks: [AgentBlockEvent] = []
        runtime.observeContent {
            if case .block(let block) = $0 { blocks.append(block); if block.stage == .opened { runtime.stop() } }
        }
        do {
            _ = try await runtime.run(prompt: "Draft", threadID: nil, scene: nil, workspace: FileManager.default.temporaryDirectory,
                                      onDelta: { _ in }, onWorking: {})
            XCTFail("Stop should interrupt the turn")
        } catch { XCTAssertEqual(error as? AgentError, .interrupted) }
        let next = try await runtime.run(prompt: "Next", threadID: nil, scene: nil, workspace: FileManager.default.temporaryDirectory,
                                         onDelta: { _ in }, onWorking: {})
        XCTAssertEqual(blocks.map(\.stage), [.opened])
        XCTAssertEqual(next.text, "Sky.")
        await runtime.shutdown()
    }
}
