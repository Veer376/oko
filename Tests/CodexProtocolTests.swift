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

    func testImageSizedFramesRemainIntactAcrossChunksAndFollowingMessages() throws {
        let image = try CodexPacket(method: "item/completed", params: .object([
            "item": .object(["id": .string("generated"), "type": .string("imageGeneration"),
                "result": .string(String(repeating: "A", count: 3_000_000)), "savedPath": .string("/tmp/generated.png")])
        ])).framed()
        let following = try CodexPacket(id: .integer(9), result: .object([:])).framed()
        let bytes = image + following
        var framer = CodexLineFramer(), frames: [Data] = []
        for offset in stride(from: 0, to: bytes.count, by: 8191) {
            frames += try framer.append(bytes.subdata(in: offset..<min(bytes.count, offset + 8191)))
        }
        XCTAssertTrue(framer.pending.isEmpty)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(try JSONDecoder().decode(CodexPacket.self, from: frames[0]).params?["item"]["result"].string?.count, 3_000_000)
        XCTAssertEqual(try JSONDecoder().decode(CodexPacket.self, from: frames[1]).id, .integer(9))
    }

    func testFramingLimitAppliesPerMessageAtExactBoundary() throws {
        var framer = CodexLineFramer(limit: 3)
        XCTAssertEqual(try framer.append(Data("abc\ndef\ngh".utf8)).map { String(decoding: $0, as: UTF8.self) }, ["abc", "def"])
        XCTAssertEqual(try framer.append(Data("i\n\n".utf8)).map { String(decoding: $0, as: UTF8.self) }, ["ghi"])
        XCTAssertTrue(framer.pending.isEmpty)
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
        var framer = CodexLineFramer(limit: 32)
        XCTAssertThrowsError(try framer.append(Data(repeating: 65, count: 33))) {
            XCTAssertEqual($0 as? CodexAgentError, .responseTooLarge)
        }
        var complete = CodexLineFramer(limit: 32)
        XCTAssertThrowsError(try complete.append(Data(repeating: 65, count: 33) + Data([10]))) {
            XCTAssertEqual($0 as? CodexAgentError, .responseTooLarge)
        }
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
        let value = activityFixture(voice: .init(), agent: .init(phase: .stopping))
        XCTAssertEqual(value.phase, .stopping)
        XCTAssertTrue(value.canStop)
    }
}
