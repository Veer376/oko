import Carbon.HIToolbox
import CoreGraphics
import XCTest
@testable import Oko

final class KeyComboParserTests: XCTestCase {
    func testParsesCommandShortcutAndAliases() throws {
        let cmdK = try XCTUnwrap(KeyComboParser.parse("cmd+k"))
        XCTAssertEqual(cmdK.keyCode, CGKeyCode(kVK_ANSI_K))
        XCTAssertEqual(cmdK.flags, .maskCommand)
        XCTAssertEqual(cmdK.displayLabel, "⌘K")

        let palette = try XCTUnwrap(KeyComboParser.parse("Command + Shift + P"))
        XCTAssertEqual(palette.keyCode, CGKeyCode(kVK_ANSI_P))
        XCTAssertEqual(palette.flags, [.maskCommand, .maskShift])
        XCTAssertEqual(palette.displayLabel, "⇧⌘P")

        let optTab = try XCTUnwrap(KeyComboParser.parse("alt+tab"))
        XCTAssertEqual(optTab.keyCode, CGKeyCode(kVK_Tab))
        XCTAssertEqual(optTab.flags, .maskAlternate)
        XCTAssertEqual(optTab.displayLabel, "⌥Tab")
    }

    func testParsesBareNamedKeys() throws {
        let ret = try XCTUnwrap(KeyComboParser.parse("enter"))
        XCTAssertEqual(ret.keyCode, CGKeyCode(kVK_Return))
        XCTAssertEqual(ret.flags, [])
        XCTAssertEqual(ret.displayLabel, "Return")

        let esc = try XCTUnwrap(KeyComboParser.parse("esc"))
        XCTAssertEqual(esc.keyCode, CGKeyCode(kVK_Escape))
        XCTAssertEqual(esc.flags, [])
        XCTAssertEqual(esc.displayLabel, "Esc")
    }

    func testRejectsMalformedAndModifierOnlyCombos() {
        XCTAssertNil(KeyComboParser.parse(""))
        XCTAssertNil(KeyComboParser.parse("   "))
        XCTAssertNil(KeyComboParser.parse("cmd"))
        XCTAssertNil(KeyComboParser.parse("cmd+shift"))
        XCTAssertNil(KeyComboParser.parse("cmd+a+b"))
        XCTAssertNil(KeyComboParser.parse("cmd+"))
        XCTAssertNil(KeyComboParser.parse("cmd+unknownkey"))
    }
}
