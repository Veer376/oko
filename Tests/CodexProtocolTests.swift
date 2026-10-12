import Foundation
import XCTest
@testable import MacVoiceCompanion

final class CodexProtocolTests: XCTestCase {
    func testLineFramerHandlesSplitUTF8AndMultipleJSONLines() throws {
        let first = try CodexPacket(id: .integer(1), result: .object(["status": .string("done")])).framed()
        let second = try CodexPacket(method: "item/agentMessage/delta", params: .object(["delta": .string("नमस्ते")])).framed()
        let combined = first + second
        var framer = CodexLineFramer(), frames = [Data]()
        for offset in stride(from: 0, to: combined.count, by: 3) {
            frames += try framer.append(combined.subdata(in: offset..<min(offset + 3, combined.count)))
        }
        XCTAssertEqual(frames.count, 2)
        XCTAssertTrue(framer.pending.isEmpty)
        let packet = try JSONDecoder().decode(CodexPacket.self, from: frames[1])
        XCTAssertEqual(packet.params?["delta"].string, "नमस्ते")
    }

    func testResponseAndStringIDServerRequestAreDistinguished() throws {
        let response = CodexPacket(id: .integer(4), result: .object(["thread": .object(["id": .string("thread-1")])]))
        let request = CodexPacket(id: .string("approval-8"), method: "item/commandExecution/requestApproval", params: .object([:]))
        let decoded = try JSONDecoder().decode(CodexPacket.self, from: request.framed())
        XCTAssertEqual(decoded.id, .string("approval-8"))
        XCTAssertNotNil(decoded.method)
        XCTAssertNil(response.method)
        XCTAssertEqual(response.result?["thread"]["id"].string, "thread-1")
    }

    func testJSONPreservesBooleansNumbersUnknownFieldsAndNull() throws {
        let json: CodexJSON = .object(["bool": .bool(true), "integer": .integer(1), "number": .number(1.25), "future": .array([.null])])
        XCTAssertEqual(try JSONDecoder().decode(CodexJSON.self, from: JSONEncoder().encode(json)), json)
        let packet = try JSONDecoder().decode(CodexPacket.self, from: Data("{\"method\":\"future/event\",\"params\":{\"futureField\":true}}".utf8))
        XCTAssertEqual(packet.params?["futureField"], .bool(true))
    }

    func testOversizedLineFailsInsteadOfGrowingWithoutLimit() {
        var framer = CodexLineFramer()
        XCTAssertThrowsError(try framer.append(Data(repeating: 65, count: CodexLineFramer.maximumLineLength + 1)))
    }

    func testNullResultRemainsDistinctFromMissingResultAndInvalidIDsFail() throws {
        let decoder = JSONDecoder()
        let null = try decoder.decode(CodexPacket.self, from: Data("{\"id\":1,\"result\":null}".utf8))
        XCTAssertEqual(null.result, .null)
        XCTAssertThrowsError(try decoder.decode(CodexPacket.self, from: Data("{\"id\":true,\"result\":{}}".utf8)))
        XCTAssertThrowsError(try decoder.decode(CodexPacket.self, from: Data("{\"jsonrpc\":\"1.0\",\"method\":\"future/event\"}".utf8)))
    }

    @MainActor
    func testStoppingIsVisibleAndPanelRemainsPassive() {
        XCTAssertEqual(CodexAgentDisplay(phase: .stopping).heading, "Stopping Codex")
        let controller = PillPanelController()
        XCTAssertTrue(controller.safetyProperties().clickThrough)
        XCTAssertFalse(controller.safetyProperties().canBecomeKey)
        XCTAssertFalse(controller.safetyProperties().canBecomeMain)
    }
}
