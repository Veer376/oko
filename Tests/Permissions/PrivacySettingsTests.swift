import XCTest
@testable import Oko

final class PrivacySettingsTests: XCTestCase {
    func testThePageIsNamedAsEachMacOSNamesIt() {
        for (major, minor, page, byHand) in [
            (15, 7, "Accessibility", false), (26, 5, "Accessibility", false),
            (27, 0, "Device Control and Data Access", false), (27, 2, "Device Control and Data Access", false),
            (27, 3, "System & App Protection Override", true), (27, 10, "System & App Protection Override", true),
            (28, 0, "System & App Protection Override", true)
        ] {
            let privacy = PrivacySettings.macOS(major, minor)
            XCTAssertEqual(privacy.controlPage, page, "macOS \(major).\(minor)")
            XCTAssertEqual(privacy.addsAppsByHand, byHand, "macOS \(major).\(minor)")
        }
    }

    /// Where the request no longer lists Oko, "turn it on" would send the person to a list without it.
    func testTheStepsSayHowOkoGetsOntoTheList() {
        for privacy in [PrivacySettings.macOS(26, 5), .macOS(27, 2)] {
            XCTAssertNil(privacy.controlSteps(for: "Oko"), "One switch is all there is to do")
            XCTAssertNil(privacy.screenRecordingSteps(for: "Oko"))
            XCTAssertNil(privacy.missingFromScreenRecording("Oko"))
        }
        let privacy = PrivacySettings.macOS(27, 3)
        for steps in [privacy.controlSteps(for: "Oko"), privacy.screenRecordingSteps(for: "Oko")] {
            XCTAssertTrue(steps?.steps.first?.hasPrefix("Press + under") == true)
            XCTAssertEqual(steps?.steps.dropFirst().first, "Choose Oko, then press Add.")
        }
        XCTAssertTrue(privacy.screenRecordingSteps(for: "Oko")?.steps.last?.hasPrefix("Keep System Settings open") == true)
        XCTAssertNotNil(privacy.missingFromScreenRecording("Oko"))
    }

    /// Asks System Settings itself, so a macOS that renames the page again fails here first.
    func testTheNameIsTheOneSystemSettingsShows() throws {
        let settings = try XCTUnwrap(Bundle(path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex"))
        let shown = settings.localizedString(forKey: "ACCESSIBILITY", value: "", table: nil)
        try XCTSkipIf(shown.isEmpty, "This macOS keeps the page's name somewhere else")
        XCTAssertEqual(PrivacySettings.current.controlPage, shown)
    }
}

extension PrivacySettings {
    static func macOS(_ major: Int, _ minor: Int) -> PrivacySettings {
        .init(.init(majorVersion: major, minorVersion: minor, patchVersion: 0))
    }
}
