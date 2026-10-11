import Foundation
import XCTest
@testable import MacVoiceCompanion

final class CodexProtocolTests: XCTestCase {
    func testLineFramerHandlesSplitUTF8AndMultipleJSONLines() throws {
        let first = try CodexWire.encode(["id": 1, "result": ["status": "done"]])
        let second = try CodexWire.encode([
            "method": "item/agentMessage/delta",
            "params": ["threadId": "t", "turnId": "v", "delta": "नमस्ते"]
        ])
        let combined = first + second
        var framer = CodexLineFramer()
        var frames = [Data]()
        for offset in stride(from: 0, to: combined.count, by: 3) {
            frames += try framer.append(combined.subdata(
                in: offset..<min(offset + 3, combined.count)
            ))
        }
        XCTAssertEqual(frames.count, 2)
        XCTAssertTrue(framer.pending.isEmpty)
        guard case .delta(let thread, let turn, let text) = try CodexWire.parse(frames[1]) else {
            return XCTFail("Expected agent delta")
        }
        XCTAssertEqual(thread, "t")
        XCTAssertEqual(turn, "v")
        XCTAssertEqual(text, "नमस्ते")
    }

    func testResponseAndServerRequestAreDistinguished() throws {
        let response = try CodexWire.encode(["id": 4, "result": ["thread": ["id": "thread-1"]]])
        if case .response(let id, let result, let error) = try CodexWire.parse(response) {
            XCTAssertEqual(id, 4)
            XCTAssertEqual((result?["thread"] as? [String: Any])?["id"] as? String, "thread-1")
            XCTAssertNil(error)
        } else { XCTFail("Expected client response") }
        let request = try CodexWire.encode(["id": 8, "method": "item/commandExecution/requestApproval", "params": [:]])
        if case .serverRequest(let id, let method) = try CodexWire.parse(request) {
            XCTAssertEqual(id, 8)
            XCTAssertEqual(method, "item/commandExecution/requestApproval")
        } else { XCTFail("Expected server-originated request") }
    }

    func testCompletionStateAndFailureAreNotConflated() throws {
        let sample = try CodexWire.encode([
            "method": "turn/completed",
            "params": [
                "threadId": "thread-1",
                "turn": [
                    "id": "turn-1",
                    "status": "failed",
                    "error": ["message": "authentication expired"]
                ]
            ]
        ])
        guard case .turnCompleted(let thread, let turn, let status, let error) =
                try CodexWire.parse(sample) else {
            return XCTFail("Missing turn failure")
        }
        XCTAssertEqual(thread, "thread-1")
        XCTAssertEqual(turn, "turn-1")
        XCTAssertEqual(status, "failed")
        XCTAssertEqual(error, "authentication expired")
    }

    func testAgentMessageFinalFallbackParsesWithoutDeltas() throws {
        let message = try CodexWire.encode([
            "method": "item/completed",
            "params": [
                "threadId": "thread-1", "turnId": "turn-1",
                "item": ["type": "agentMessage", "text": "The answer is four."]
            ]
        ])
        guard case .messageCompleted(_, _, let text) = try CodexWire.parse(message) else {
            return XCTFail("Expected completed agent message")
        }
        XCTAssertEqual(text, "The answer is four.")
    }

    func testUnexpectedToolItemIsRejectedBeforeDisplayingOutput() throws {
        let payload = try CodexWire.encode([
            "method": "item/started",
            "params": [
                "threadId": "thread", "turnId": "turn",
                "item": ["id": "tool-1", "type": "commandExecution", "command": "cat /private/file"]
            ]
        ])
        guard case .forbiddenTool(let thread, let turn, let type) =
                try CodexWire.parse(payload) else {
            return XCTFail("A tool start must be detected")
        }
        XCTAssertEqual(thread, "thread")
        XCTAssertEqual(turn, "turn")
        XCTAssertEqual(type, "commandExecution")
    }

    func testOversizedLineFailsInsteadOfGrowingWithoutLimit() {
        var framer = CodexLineFramer()
        XCTAssertThrowsError(try framer.append(Data(repeating: 65, count: CodexLineFramer.maximumLineLength + 1)))
    }

    @MainActor
    func testReadOnlyConfigurationAndVisibleErrorStates() {
        XCTAssertTrue(CodexAppServer.instructions.contains("Do not"))
        XCTAssertEqual(CodexAgentDisplay(phase: .working).heading, "Codex responding")
        XCTAssertTrue(CodexAgentDisplay(phase: .failed).isVisible)
        XCTAssertFalse(CodexAgentDisplay().isVisible)
        XCTAssertTrue(CodexAgentError.interrupted.userMessage.contains("interrupted"))
    }

    @MainActor
    func testAnswerPanelSizingPreservesNonactivatingPassiveSurface() {
        let controller = PillPanelController()
        let properties = controller.safetyProperties()
        XCTAssertTrue(properties.clickThrough)
        XCTAssertFalse(properties.canBecomeKey)
        XCTAssertFalse(properties.canBecomeMain)
        let agent = CodexAgentDisplay(phase: .working, question: "Explain a race", answer: "Race conditions occur when...")
        let content = CompanionContentSelector.select(voice: .init(phase: .ready), agent: agent)
        XCTAssertEqual(content?.kind, .response)
        XCTAssertNotNil(content)
        XCTAssertEqual(CompanionContentMetrics.width, 360)
        XCTAssertTrue(controller.contentSafetyProperties().scrollEnabled)
    }
}

@MainActor
final class CodexLiveSmokeTests: XCTestCase {
    func testAuthenticatedReadOnlyCodexAndThreadFollowUp() async throws {
        guard ProcessInfo.processInfo.environment["COMPANION_RUN_LIVE_CODEX_TEST"] == "1" else {
            throw XCTSkip("Set COMPANION_RUN_LIVE_CODEX_TEST=1 to run the real Codex network/auth probe")
        }
        let first = CodexAppServer()
        var deltas = ""
        let result = try await first.run(
            prompt: "Remember the code word constellation. Respond only with: Ready.",
            threadID: nil
        ) { deltas += $0 }
        XCTAssertFalse(deltas.isEmpty, "Expected live streamed text deltas")
        XCTAssertFalse(result.text.isEmpty)
        XCTAssertFalse(result.threadID.isEmpty)
        first.stop()

        let second = CodexAppServer()
        let followUp = try await second.run(
            prompt: "What was the code word from my last message? Answer in one word.",
            threadID: result.threadID
        ) { _ in }
        XCTAssertTrue(followUp.text.lowercased().contains("constellation"))
        XCTAssertEqual(followUp.threadID, result.threadID)
        second.stop()
    }
}
