import XCTest
@testable import MacVoiceCompanion

final class SidePanelPrimaryActionTests: XCTestCase {
    func testWorkUsesOneActionAndPreservesForceStop() {
        XCTAssertEqual(SidePanelPrimaryAction.resolve(hasDraftInput: false, canStop: true, stopping: false, working: true), .stop)
        XCTAssertEqual(SidePanelPrimaryAction.resolve(hasDraftInput: true, canStop: true, stopping: false, working: true), .steer)
        XCTAssertEqual(SidePanelPrimaryAction.resolve(hasDraftInput: true, canStop: true, stopping: true, working: true), .forceStop)
        XCTAssertEqual(SidePanelPrimaryAction.resolve(hasDraftInput: false, canStop: false, stopping: false, working: false), .send)
        XCTAssertEqual(SidePanelPrimaryAction.resolve(hasDraftInput: true, canStop: false, stopping: false, working: false), .send)
    }
}
