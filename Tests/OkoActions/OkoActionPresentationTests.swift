import XCTest
import IslandCore
@testable import Oko

@MainActor
final class OkoActionPresentationTests: XCTestCase {
    func testCanvasStatementsCoalesceIntoSingleRowPerCanvasID() {
        let ledger = OkoTimelineLedger()
        ledger.beginTurn("turn-1")

        let open = ReleasedCanvasStatement(
            index: 0, beat: 0, actionName: "canvas",
            rawText: #"canvas(id="q4", title="Q4 Revenue", keep=true)"#,
            canvasID: "q4", keep: true, title: "Q4 Revenue"
        )
        let chart = ReleasedCanvasStatement(
            index: 1, beat: 0, actionName: "chart",
            rawText: #"chart(on="q4", type="bar")"#,
            canvasID: "q4", keep: nil, title: nil
        )
        let card = ReleasedCanvasStatement(
            index: 2, beat: 1, actionName: "card",
            rawText: #"card(on="q4", title="ARR")"#,
            canvasID: "q4", keep: nil, title: nil
        )

        for stmt in [open, chart, card] {
            let pres = OkoActionPresentation.forCanvasStatement(stmt)
            ledger.recordStep(turnKey: "turn-1", id: "stage:canvas:q4", presentation: pres)
        }
        ledger.recordKeptCanvas(turnKey: "turn-1", id: "q4", title: "Q4 Revenue")

        let block = ledger.blocksByTurn()["turn-1"]
        XCTAssertNotNil(block)
        XCTAssertEqual(block?.items.count, 1, "Multiple canvas statements for the same canvas must coalesce into one row")
        XCTAssertEqual(block?.items.first?.symbol, "rectangle.3.group")
        XCTAssertEqual(block?.items.first?.title, "Presenting Q4 Revenue")
        XCTAssertEqual(block?.activeTitle, "Presenting")
        XCTAssertEqual(block?.settledTitle, "Presented")
        XCTAssertEqual(ledger.keptCanvasesByTurn()["turn-1"], [IslandCanvasRef(id: "q4", title: "Q4 Revenue")])
    }

    func testStrictSingleInProgressStepAndSettleFreezesAll() {
        let ledger = OkoTimelineLedger()
        ledger.beginTurn("turn-2")

        let ring = OkoActionPresentation.forStageMark(.ring(x: 500, y: 500, w: 100, h: 40, label: "Save"))
        let highlight = OkoActionPresentation.forStageMark(.highlight(x: 400, y: 300, w: 120, h: 30, label: "Export"))
        let wait = OkoActionPresentation.forWaitSpec(StageWaitSpec(event: .click, id: "w1", region: CGRect(x: 500, y: 500, width: 80, height: 32), timeout: 30, label: "Click Save"))

        ledger.recordStep(turnKey: "turn-2", id: "s1", presentation: ring)
        ledger.recordStep(turnKey: "turn-2", id: "s2", presentation: highlight)
        ledger.recordStep(turnKey: "turn-2", id: "s3", presentation: wait)

        let liveBlock = ledger.blocksByTurn()["turn-2"]!
        XCTAssertEqual(liveBlock.items.count, 3)
        XCTAssertEqual(liveBlock.items.map(\.status), ["completed", "completed", "inProgress"])
        XCTAssertEqual(liveBlock.items[0].title, "Circled Save")
        XCTAssertEqual(liveBlock.items[1].title, "Highlighted Export")
        XCTAssertEqual(liveBlock.items[2].title, "Waiting for Click Save")
        XCTAssertEqual(liveBlock.activeTitle, "Guiding")
        XCTAssertEqual(liveBlock.settledTitle, "Guided")

        ledger.settleTurn("turn-2", status: .completed)
        let settledBlock = ledger.blocksByTurn()["turn-2"]!
        XCTAssertEqual(settledBlock.status, .completed)
        XCTAssertTrue(settledBlock.items.allSatisfy { $0.status == "completed" })
    }

    func testDualWorkingBlocksKeptCanvasAndUserActionEchoProjection() {
        let ledger = OkoTimelineLedger()
        ledger.beginTurn("t1")
        ledger.recordStep(
            turnKey: "t1",
            id: "stage:canvas:q4",
            presentation: OkoActionPresentation.forCanvasStatement(
                ReleasedCanvasStatement(index: 0, beat: 0, actionName: "canvas", rawText: "canvas(id=\"q4\", title=\"Q4 Revenue\", keep=true)", canvasID: "q4", keep: true, title: "Q4 Revenue")
            )
        )
        ledger.recordKeptCanvas(turnKey: "t1", id: "q4", title: "Q4 Revenue")
        ledger.settleTurn("t1", status: .completed)

        let eventOrigin = HostEventOrigin(id: UUID(), kind: .stepWatch, summary: "Clicked Save", speakResponse: false)
        let hostRaw = """
        <host_event kind="step_watch" id="w1" source="stage">
        {"app":"com.apple.Preview","event":"click","label":"Save","status":"matched"}
        </host_event>
        """

        let items: [AgentTimelineItem] = [
            AgentTimelineItem(id: "u1", turnID: "t1", itemID: "u1", kind: .user, text: "Walk me through Q4", status: "completed"),
            AgentTimelineItem(id: "tool1", turnID: "t1", itemID: "tool1", kind: .tool, text: "Reading Q4-metrics.csv", status: "completed"),
            AgentTimelineItem(id: "a1", turnID: "t1", itemID: "a1", kind: .assistant, text: "Here is the Q4 breakdown.", status: "completed"),
            AgentTimelineItem(id: "u2", turnID: "t2", itemID: "u2", kind: .user, text: hostRaw, status: "completed", origin: .hostEvent(eventOrigin))
        ]
        let turns = [
            AgentTurnInfo(id: "t1", status: "completed"),
            AgentTurnInfo(id: "t2", status: "completed")
        ]

        let projected = IslandConversationProjection.conversation(
            items,
            turns: turns,
            okoBlocks: ledger.blocksByTurn(),
            keptCanvases: ledger.keptCanvasesByTurn()
        )

        XCTAssertEqual(projected.map(\.kind), [.user, .activity, .assistant, .activity, .userAction])
        XCTAssertEqual(projected[1].activity?.settledTitle, nil) // Working Block 1 defaults to "Worked"
        XCTAssertEqual(projected[2].keptCanvases, [IslandCanvasRef(id: "q4", title: "Q4 Revenue")])
        XCTAssertEqual(projected[3].activity?.settledTitle, "Presented") // Working Block 2 below prose
        XCTAssertEqual(projected[4].userAction, IslandUserAction(verb: "Clicked", target: "Save", appName: "Preview"))
    }

    func testSilentActionsAreOmittedFromWorkingBlock() {
        let ledger = OkoTimelineLedger()
        ledger.beginTurn("t-silent")
        ledger.recordStep(turnKey: "t-silent", id: "c1", presentation: OkoActionPresentation.forStageMark(.clear))
        ledger.recordStep(turnKey: "t-silent", id: "i1", presentation: OkoActionPresentation.forDesktopAction(.insertHere, action: nil))
        ledger.recordStep(turnKey: "t-silent", id: "s1", presentation: OkoActionPresentation.forDesktopAction(.say, action: nil))
        XCTAssertTrue(ledger.blocksByTurn().isEmpty)
    }

    func testFinishedBackgroundCommandEchoesOnOkosSideWithItsOutcome() throws {
        var job = BackgroundCommandJob(id: 4, conversation: UUID(), command: "swift build", description: "Building the app")
        job.status = .timedOut
        let one = try XCTUnwrap(HostEventEnvelope.commandFinished([job]))
        XCTAssertTrue(one.speakResponse)
        let echo = OkoActionPresentation.userAction(from: one.makeOrigin(), rawText: one.renderedMessage)
        XCTAssertEqual(echo, IslandUserAction(verb: "Timed out", target: "Building the app", origin: .command))
        // A restored row has no origin; the header alone marks it as a command.
        XCTAssertEqual(OkoActionPresentation.userAction(fromRawHostEvent: one.renderedMessage, fallbackSummary: "x"), echo)

        var other = BackgroundCommandJob(id: 5, conversation: job.conversation, command: "curl -O x", description: "Downloading the file")
        other.status = .finished
        let both = try XCTUnwrap(HostEventEnvelope.commandFinished([job, other]))
        let batch = OkoActionPresentation.userAction(from: both.makeOrigin(), rawText: both.renderedMessage)
        XCTAssertEqual(batch.origin, .command)
        XCTAssertEqual(batch.verb, both.summary)

        let step = HostEventOrigin(id: UUID(), kind: .stepWatch, summary: "Clicked Save", speakResponse: false)
        XCTAssertEqual(OkoActionPresentation.userAction(from: step, rawText: "").origin, .desktop)
    }
}
