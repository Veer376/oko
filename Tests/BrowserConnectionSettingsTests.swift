import XCTest
@testable import MacVoiceCompanion

final class BrowserConnectionSettingsTests: XCTestCase {
    func testTokenValidationIsStrictAndDoesNotRequireKeychainAccess() {
        XCTAssertTrue(BrowserConnectionSecretStore.valid("SYNTHETIC_ABC-123"))
        XCTAssertFalse(BrowserConnectionSecretStore.valid(""))
        XCTAssertFalse(BrowserConnectionSecretStore.valid("two words"))
        XCTAssertFalse(BrowserConnectionSecretStore.valid("new\nline"))
        XCTAssertFalse(BrowserConnectionSecretStore.valid(String(repeating: "t", count: 513)))
        XCTAssertEqual(BrowserConnectionSecretStore.canonicalToken("SYNTHETIC_ABC-123"),
                       "SYNTHETIC_ABC-123")
        XCTAssertEqual(BrowserConnectionSecretStore.canonicalToken(
            "PLAYWRIGHT_MCP_EXTENSION_TOKEN=SYNTHETIC_ABC-123\n"),
                       "SYNTHETIC_ABC-123")
        XCTAssertNil(BrowserConnectionSecretStore.canonicalToken("PLAYWRIGHT_MCP_EXTENSION_TOKEN="))
        XCTAssertNil(BrowserConnectionSecretStore.canonicalToken("PLAYWRIGHT_MCP_EXTENSION_TOKEN=two words"))
    }

    func testBrowserSectionIsAvailableInSettingsNavigation() {
        XCTAssertTrue(CompanionSettingsView.Section.allCases.contains(.browser))
        XCTAssertEqual(CompanionSettingsView.Section.browser.rawValue, "Browser")
        XCTAssertEqual(CompanionSettingsView.Section.browser.symbol, "globe")
    }
}
