import XCTest
@testable import MacVoiceCompanion

final class BrowserConnectionSettingsTests: XCTestCase {
    func testManualTabApprovalDefaultsOnAndCanBeChanged() {
        let defaults = UserDefaults(suiteName: "BrowserConnectionSettingsTests.manualApproval")!
        defaults.removePersistentDomain(forName: "BrowserConnectionSettingsTests.manualApproval")
        defer { defaults.removePersistentDomain(forName: "BrowserConnectionSettingsTests.manualApproval") }
        XCTAssertTrue(BrowserConnectionSecretStore.requiresTabApproval(defaults: defaults))
        BrowserConnectionSecretStore.setRequiresTabApproval(false, defaults: defaults)
        XCTAssertFalse(BrowserConnectionSecretStore.requiresTabApproval(defaults: defaults))
        BrowserConnectionSecretStore.setRequiresTabApproval(true, defaults: defaults)
        XCTAssertTrue(BrowserConnectionSecretStore.requiresTabApproval(defaults: defaults))
    }

    func testManualApprovalEnablesExtensionWithoutPassingSavedToken() {
        let manual = BrowserConnectionSecretStore.connectionEnvironment(
            runtimeReady: true, requiresApproval: true, token: "SYNTHETIC_ABC-123")
        XCTAssertEqual(manual["COMPANION_OFFICIAL_PLAYWRIGHT_MODE"], "extension")
        XCTAssertEqual(manual["COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME"], "Default")
        XCTAssertNil(manual["COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN"])
        let automatic = BrowserConnectionSecretStore.connectionEnvironment(
            runtimeReady: true, requiresApproval: false, token: "SYNTHETIC_ABC-123")
        XCTAssertEqual(automatic["COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN"], "SYNTHETIC_ABC-123")
        let noToken = BrowserConnectionSecretStore.connectionEnvironment(
            runtimeReady: true, requiresApproval: false, token: nil)
        XCTAssertNil(noToken["COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN"])
        XCTAssertEqual(noToken["COMPANION_OFFICIAL_PLAYWRIGHT_MODE"], "extension")
        XCTAssertTrue(BrowserConnectionSecretStore.connectionEnvironment(
            runtimeReady: false, requiresApproval: true, token: "SYNTHETIC_ABC-123").isEmpty)
    }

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
