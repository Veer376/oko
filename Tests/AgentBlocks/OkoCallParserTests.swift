import XCTest
@testable import Oko

final class OkoCallParserTests: XCTestCase {
    func testParsesNamedPointOnScreenCall() throws {
        let calls = try OkoCallParser.parse("""
            point_on_screen(x: 420, y: 310, label: "Enable Screen Access")
            """).get()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].name, "point_on_screen")
        XCTAssertEqual(calls[0].argument(named: "x", positionalIndex: 0)?.intValue, 420)
        XCTAssertEqual(calls[0].argument(named: "y", positionalIndex: 1)?.intValue, 310)
        XCTAssertEqual(calls[0].argument(named: "label", positionalIndex: 2)?.stringValue, "Enable Screen Access")
    }

    func testParsesPositionalAndEscapedQuotesAndComments() throws {
        let calls = try OkoCallParser.parse("""
            // point to the button
            point_on_screen(880, 120, "Click \\"Save\\"")
            """).get()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].argument(named: "x", positionalIndex: 0)?.intValue, 880)
        XCTAssertEqual(calls[0].argument(named: "y", positionalIndex: 1)?.intValue, 120)
        XCTAssertEqual(calls[0].argument(named: "label", positionalIndex: 2)?.stringValue, "Click \"Save\"")
    }

    func testParsesOptionalSnapshotIDAndMultipleCalls() throws {
        let calls = try OkoCallParser.parse("""
            point_on_screen(x: 10, y: 20, id: "a1b2c3d4")
            point_on_screen(x: 500, y: 500, label: "Center")
            """).get()
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].argument(named: "id")?.stringValue, "a1b2c3d4")
        XCTAssertNil(calls[0].argument(named: "label"))
        XCTAssertEqual(calls[1].argument(named: "label")?.stringValue, "Center")
    }

    func testRejectsEmptyOrMalformedCalls() {
        XCTAssertEqual(OkoCallParser.parse("   \n// only comment\n"), .failure(.emptyBlock))
        if case .success = OkoCallParser.parse("point_on_screen(x: 420, y: )") {
            XCTFail("Expected syntax error")
        }
        if case .success = OkoCallParser.parse("point_on_screen(x: 420, y: 310") {
            XCTFail("Expected missing closing paren error")
        }
        if case .success = OkoCallParser.parse("not a call") {
            XCTFail("Expected syntax error")
        }
    }

    func testAgentBlockScannerSeparatesBareOkoBlockFromLegacyBlocks() {
        let message = """
            Click here to enable access.

            ```oko
            point_on_screen(x: 420, y: 310, label: "Enable")
            ```
            """
        let scanned = AgentBlockScanner.scan(message)
        XCTAssertEqual(scanned.visible.trimmingCharacters(in: .whitespacesAndNewlines), "Click here to enable access.")
        XCTAssertEqual(scanned.blocks.count, 1)
        XCTAssertEqual(scanned.blocks[0].kind, "")
        XCTAssertTrue(scanned.blocks[0].closed)
        XCTAssertEqual(scanned.blocks[0].body, "point_on_screen(x: 420, y: 310, label: \"Enable\")")
    }
}
