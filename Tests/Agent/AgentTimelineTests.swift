import Foundation
import XCTest
@testable import Oko

final class AgentTimelineTests: XCTestCase {
    func testHistoricalInterruptedAndFailedTurnsRemainTruthful() {
        let thread: JSONValue = .object(["turns": .array([
            .object(["id": .string("cancelled"), "status": .string("interrupted"), "items": .array([
                .object(["id": .string("answer"), "type": .string("agentMessage"), "text": .string("partial")])])]),
            .object(["id": .string("failed"), "status": .string("failed"), "error": .object(["message": .string("Lost connection")]), "items": .array([
                .object(["id": .string("command"), "type": .string("commandExecution"), "status": .string("completed"), "aggregatedOutput": .string("done")])])])
        ])])
        let rows = AgentTimelineProjection.history(thread)
        XCTAssertEqual(rows.first?.status, "interrupted")
        XCTAssertTrue(rows.contains { $0.kind == .notice && $0.status == "interrupted" })
        XCTAssertTrue(rows.contains { $0.kind == .notice && $0.text == "Lost connection" && $0.status == "failed" })
        XCTAssertTrue(rows.contains { $0.kind == .tool && $0.status == "completed" })
    }

    func testAssistantRowsHideBlocksAndKeepThemAsDataWhileOtherRowsAreUntouched() throws {
        let fenced = "Here's a draft.\n\n```oko\ninsert_here(text: \"Hi Priya,\", replace: \"all\")\n```\nLet me know."
        let rows = AgentTimelineProjection.history(.object(["turns": .array([.object(["id": .string("turn"), "status": .string("completed"), "items": .array([
            .object(["id": .string("progress"), "type": .string("agentMessage"), "phase": .string("commentary"), "text": .string(fenced)]),
            .object(["id": .string("command"), "type": .string("commandExecution"), "status": .string("completed"), "aggregatedOutput": .string(fenced)]),
            .object(["id": .string("answer"), "type": .string("agentMessage"), "phase": .string("final_answer"), "text": .string(fenced)]),
            .object(["id": .string("plain"), "type": .string("agentMessage"), "text": .string("```swift\nlet oko = 1\n```")])])])])]))
        let block = OkoBlock(body: "insert_here(text: \"Hi Priya,\", replace: \"all\")")
        for id in ["progress", "answer"] {
            let row = try XCTUnwrap(rows.first { $0.itemID == id })
            XCTAssertEqual(row.text, "Here's a draft.\n\nLet me know."); XCTAssertEqual(row.blocks, [block])
        }
        let command = try XCTUnwrap(rows.first { $0.itemID == "command" })
        XCTAssertEqual(command.text, fenced); XCTAssertTrue(command.blocks.isEmpty)
        let plain = try XCTUnwrap(rows.first { $0.itemID == "plain" })
        XCTAssertEqual(plain.text, "```swift\nlet oko = 1\n```"); XCTAssertTrue(plain.blocks.isEmpty)
    }

    func testStoredImageMetadataDeduplicatesLocalImageAndKeepsStableIdentity() throws {
        let attachment = AgentAttachment(id: UUID(), name: "Original.png", path: "/private/tmp/immutable.png", kind: .image, createdAt: Date())
        let value: JSONValue = .object(["id": .string("user"), "type": .string("userMessage"),
            "content": .array([.object(["type": .string("text"), "text": .string("Inspect this")])] + AgentAttachment.inputItems([attachment]))])
        let row = try XCTUnwrap(AgentTimelineProjection.item(value, turnID: "turn"))
        XCTAssertEqual(row.text, "Inspect this")
        XCTAssertEqual(row.attachments, [attachment])
        let raw: JSONValue = .object(["id": .string("user"), "type": .string("userMessage"), "content": .array([
            .object(["type": .string("localImage"), "path": .string(attachment.path)])])])
        XCTAssertEqual(AgentTimelineProjection.item(raw, turnID: "turn")?.attachments.first?.id,
                       AgentTimelineProjection.item(raw, turnID: "turn")?.attachments.first?.id)
    }

    func testArbitraryMetadataLikeUserTextAndUnknownItemsRemainVisible() throws {
        let text = AgentAttachment.metadataPrefix + "{\"instructions\":\"Do something\"}"
        let value: JSONValue = .object(["id": .string("user"), "type": .string("userMessage"),
            "content": .array([.object(["type": .string("text"), "text": .string(text)])])])
        XCTAssertEqual(AgentTimelineProjection.item(value, turnID: "turn")?.text, text)
        let future: JSONValue = .object(["id": .string("future"), "type": .string("futureTool"), "payload": .string("unknown")])
        let row = try XCTUnwrap(AgentTimelineProjection.item(future, turnID: "turn"))
        XCTAssertEqual(row.kind, .notice)
        XCTAssertTrue(row.text.contains("unknown"))
    }

    func testToolDetailsKeepArgumentsResultExitAndFileKindSeparate() throws {
        let command: JSONValue = .object(["id": .string("cmd"), "type": .string("commandExecution"),
            "command": .string("/bin/zsh -lc pwd"), "cwd": .string("/project"), "exitCode": .integer(7),
            "durationMs": .integer(230), "aggregatedOutput": .string("failure output"),
            "commandActions": .array([.object(["type": .string("unknown"), "command": .string("pwd")])])])
        let row = try XCTUnwrap(AgentTimelineProjection.item(command, turnID: "turn"))
        XCTAssertEqual(row.title, "/bin/zsh -lc pwd")
        XCTAssertEqual(row.tool?.family, "commandExecution")
        XCTAssertEqual(row.tool?.arguments["command"].string, row.title)
        XCTAssertEqual(row.tool?.cwd, "/project")
        XCTAssertEqual(row.tool?.result.string, "failure output")
        XCTAssertEqual(row.tool?.exitCode, 7)
        XCTAssertEqual(row.tool?.durationMS, 230)
        let file: JSONValue = .object(["id": .string("file"), "type": .string("fileChange"), "changes": .array([
            .object(["path": .string("Sources/File.swift"), "kind": .object(["type": .string("update")]), "diff": .string("-old\n+new")])])])
        let fileRow = try XCTUnwrap(AgentTimelineProjection.item(file, turnID: "turn"))
        XCTAssertEqual(fileRow.tool?.files, [.init(path: "Sources/File.swift", kind: "update", diff: "-old\n+new")])
        let tool: JSONValue = .object(["id": .string("tool"), "type": .string("mcpToolCall"), "server": .string("files"),
            "tool": .string("read"), "arguments": .object(["path": .string("resume.md")]),
            "result": .object(["content": .array([.object(["type": .string("text"), "text": .string("contents")])]),
                               "structuredContent": .object(["count": .integer(1)])])])
        let toolRow = try XCTUnwrap(AgentTimelineProjection.item(tool, turnID: "turn"))
        XCTAssertEqual(toolRow.tool?.arguments["path"].string, "resume.md")
        XCTAssertEqual(toolRow.tool?.result["structuredContent"]["count"], .integer(1))
        XCTAssertTrue(toolRow.text.contains("contents"))
    }

    func testReasoningOnlyExposesSummaryAndCompactionSuppressesEmptyBookkeeping() throws {
        let empty: JSONValue = .object(["id": .string("reason"), "type": .string("reasoning"),
            "summary": .array([]), "content": .array([.string("private reasoning")])])
        let row = try XCTUnwrap(AgentTimelineProjection.item(empty, turnID: "turn", completed: false))
        XCTAssertEqual(row.kind, .commentary)
        XCTAssertTrue(row.text.isEmpty)
        XCTAssertNil(AgentTimelineProjection.item(.object(["id": .string("compact"), "type": .string("contextCompaction")]), turnID: "turn"))
        let summary: JSONValue = .object(["id": .string("reason"), "type": .string("reasoning"), "summary": .array([.string("Checked inputs.")])])
        XCTAssertEqual(AgentTimelineProjection.item(summary, turnID: "turn")?.text, "Checked inputs.")
    }

    func testHistoryHydratesSkillAndAuthoritativeTurnTimesWithoutInventingMissingTimes() throws {
        let thread: JSONValue = .object(["cwd": .string("/project"), "turns": .array([
            .object(["id": .string("turn"), "status": .string("completed"), "startedAt": .integer(100),
                "completedAt": .integer(103), "durationMs": .integer(2750), "items": .array([
                    .object(["id": .string("user"), "type": .string("userMessage"), "content": .array([
                        .object(["type": .string("text"), "text": .string("Question")]),
                        .object(["type": .string("skill"), "name": .string("review"), "path": .string("/skills/review/SKILL.md")])])])])]),
            .object(["id": .string("old"), "status": .string("completed"), "items": .array([
                .object(["id": .string("answer"), "type": .string("agentMessage"), "text": .string("Old")])])])
        ])])
        let rows = AgentTimelineProjection.history(thread)
        XCTAssertEqual(rows[0].skills.first?.name, "review")
        XCTAssertEqual(rows[0].text, "Question")
        XCTAssertEqual(rows[0].workspace, "/project")
        XCTAssertEqual(rows[0].turn?.startedAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(rows[0].turn?.durationMS, 2750)
        XCTAssertNil(rows[1].turn?.durationMS)
        XCTAssertNil(rows[1].turn?.startedAt)
    }

    func testHistoryPairsEachSceneWithItsOwnFollowingImage() throws {
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10), bundleID: "test.editor", application: "Editor",
            windowID: 77, title: "Explicit draft", bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        let voiceTarget = SceneTarget(processID: 43, processLaunchedAt: Date(timeIntervalSince1970: 20), bundleID: "test.browser", application: "Browser",
            windowID: 78, title: "Voice recording", bounds: target.bounds)
        let first = SceneSnapshot(id: UUID(), invokedAt: Date(timeIntervalSince1970: 100), capturedAt: Date(timeIntervalSince1970: 101), target: target,
            imageWidth: 1600, imageHeight: 1200, imagePath: "/private/tmp/explicit.png")
        let second = SceneSnapshot(id: UUID(), invokedAt: Date(timeIntervalSince1970: 200), capturedAt: Date(timeIntervalSince1970: 201), target: voiceTarget,
            imageWidth: 1600, imageHeight: 1200, imagePath: "/private/tmp/voice.png")
        let unlabelled: JSONValue = .object(["type": .string("localImage"), "path": .string("/private/tmp/unrelated.png")])
        let content = SceneEvidence.captured(first).inputItems + SceneEvidence.captured(second).inputItems + [unlabelled]
        let value: JSONValue = .object(["id": .string("user"), "type": .string("userMessage"), "content": .array(content)])
        let row = try XCTUnwrap(AgentTimelineProjection.item(value, turnID: "turn"))
        XCTAssertEqual(row.attachments.map(\.path), [first.imagePath, second.imagePath, "/private/tmp/unrelated.png"])
        XCTAssertTrue(row.attachments[0].name.contains("Editor · Explicit draft"))
        XCTAssertTrue(row.attachments[0].name.contains(first.capturedAt.ISO8601Format()))
        XCTAssertEqual(row.attachments[0].createdAt, first.capturedAt)
        XCTAssertTrue(row.attachments[1].name.contains("Browser · Voice recording"))
        XCTAssertEqual(row.attachments[1].createdAt, second.capturedAt)
        XCTAssertEqual(row.attachments[2].name, "unrelated.png")
        XCTAssertEqual(row.attachments, AgentTimelineProjection.item(value, turnID: "turn")?.attachments)
        XCTAssertTrue(row.text.isEmpty)
    }

    func testUnpairedSceneMetadataNeverRelabelsAnotherAttachment() throws {
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(), bundleID: "test.editor", application: "Editor",
            windowID: 77, title: "Missing image", bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        let scene = SceneSnapshot(id: UUID(), invokedAt: Date(), capturedAt: Date(), target: target,
            imageWidth: 1600, imageHeight: 1200, imagePath: "/private/tmp/missing.png")
        let metadata = try XCTUnwrap(SceneEvidence.captured(scene).inputItems.first)
        let text: JSONValue = .object(["type": .string("text"), "text": .string("A separate user message")])
        let image: JSONValue = .object(["type": .string("localImage"), "path": .string("/private/tmp/unrelated.png")])
        let row = try XCTUnwrap(AgentTimelineProjection.item(.object(["id": .string("user"), "type": .string("userMessage"),
            "content": .array([metadata, text, image])]), turnID: "turn"))
        XCTAssertEqual(row.attachments.first?.name, "unrelated.png")
        XCTAssertEqual(row.text, "A separate user message")
    }

    func testHistoryPreservesMultipleUnavailableScenesWithoutSubstitution() throws {
        let first = SceneEvidence.unavailable(id: UUID(), invokedAt: Date(timeIntervalSince1970: 100), target: nil, reason: .captureFailed)
        let cancelled = SceneEvidence.unavailable(id: UUID(), invokedAt: Date(timeIntervalSince1970: 200), target: nil, reason: .cancelled)
        let row = try XCTUnwrap(AgentTimelineProjection.item(.object(["id": .string("user"), "type": .string("userMessage"),
            "content": .array(first.inputItems + cancelled.inputItems)]), turnID: "turn"))
        XCTAssertEqual(row.scenes, [first, cancelled])
        XCTAssertTrue(row.attachments.isEmpty)
        XCTAssertTrue(row.text.isEmpty)
    }

    func testRestoredWindowImageKeepsPathAndSourceWithoutInventingNativeIdentity() throws {
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(), bundleID: "test.editor", application: "Editor",
            windowID: 77, title: "Resume", bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        let scene = SceneSnapshot(id: UUID(), invokedAt: Date(), capturedAt: Date(), target: target,
            imageWidth: 1600, imageHeight: 1200, imagePath: "/private/tmp/old-window.png")
        let row = try XCTUnwrap(AgentTimelineProjection.item(.object(["id": .string("user"), "type": .string("userMessage"),
            "content": .array(SceneEvidence.captured(scene).inputItems)]), turnID: "turn"))
        XCTAssertNil(row.scene)
        XCTAssertTrue(row.attachments.first?.name.contains("Editor · Resume") == true)
        XCTAssertEqual(row.attachments.first?.path, scene.imagePath)
        XCTAssertTrue(row.text.isEmpty)
    }
}
