import SwiftUI
import XCTest
@testable import Oko

@MainActor
final class SetupStepsPanelTests: XCTestCase {
    private let steps = [PrivacySettings.macOS(27, 3).controlSteps(for: "Oko")!, PrivacySettings.macOS(27, 3).screenRecordingSteps(for: "Oko")!]

    /// AppKit's coordinates: y goes up. System Settings is 740 × 668 on macOS 27, its file picker
    /// about 880 wide and centred, its warnings 540 wide and as tall as the screen.
    func testTheStepsStandClearOfSystemSettingsAndItsFilePicker() {
        for (screen, settings) in [
            (CGRect(x: 0, y: 0, width: 1280, height: 803), CGRect(x: 439, y: 40, width: 740, height: 668)),   // 13-inch Air
            (CGRect(x: 0, y: 0, width: 1280, height: 803), CGRect(x: 270, y: 60, width: 740, height: 668)),
            (CGRect(x: 0, y: 0, width: 1512, height: 944), CGRect(x: 386, y: 150, width: 740, height: 668)),  // 14-inch Pro
            (CGRect(x: 0, y: 0, width: 1512, height: 944), CGRect(x: 0, y: 150, width: 740, height: 668)),    // pushed to the left
            (CGRect(x: 1280, y: -200, width: 2560, height: 1415), CGRect(x: 2200, y: 300, width: 740, height: 668)) // a second display
        ] {
            for steps in steps {
                let size = Self.size(steps)
                let place = CGRect(origin: SetupStepsPanel.origin(for: size, beside: settings, on: screen), size: size)
                let picker = CGRect(x: screen.midX - 440, y: screen.midY - 250, width: 880, height: 500)
                let warnings = CGRect(x: settings.midX - 270, y: screen.minY, width: 540, height: screen.height)
                XCTAssertTrue(screen.contains(place), "\(place) is not on \(screen)")
                for (name, window) in [("Settings", settings), ("the warnings", warnings)] {
                    XCTAssertFalse(place.intersects(window), "\(place) covers \(name) at \(window)")
                }
                XCTAssertLessThanOrEqual(place.intersection(picker).width, 8, "\(place) covers the picker at \(picker)")
            }
        }
    }

    /// With no room at either side the steps cover the sidebar, never the list, the + or the buttons.
    func testWithoutRoomTheStepsCoverOnlyTheSidebar() {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 640), settings = CGRect(x: 100, y: 0, width: 740, height: 620)
        let size = Self.size(steps[0])
        let place = CGRect(origin: SetupStepsPanel.origin(for: size, beside: settings, on: screen), size: size)
        XCTAssertTrue(screen.contains(place))
        XCTAssertLessThan(place.maxX, settings.minX + 215, "The sidebar is 215 points wide")
        // No window found yet: a place on the screen all the same.
        XCTAssertTrue(screen.contains(CGRect(origin: SetupStepsPanel.origin(for: size, beside: nil, on: screen), size: size)))
    }

    func testTheMainWindowIsFoundAmongItsSheetsAndOtherApps() {
        func row(_ process: Int, _ layer: Int, _ width: CGFloat, _ height: CGFloat) -> [String: Any] {
            [kCGWindowOwnerPID as String: process, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: CGRect(x: 10, y: 20, width: width, height: height).dictionaryRepresentation]
        }
        let rows = [row(7, 0, 540, 937), row(7, 0, 740, 668), row(7, 25, 1280, 29), row(7, 0, 1280, 29), row(8, 0, 1200, 800)]
        XCTAssertEqual(SetupStepsPanel.window(of: 7, in: rows), CGRect(x: 10, y: 20, width: 740, height: 668))
        XCTAssertNil(SetupStepsPanel.window(of: 7, in: [row(7, 0, 76, 115)]), "Stage Manager's small picture is not the window")
        XCTAssertNil(SetupStepsPanel.window(of: 7, in: []))
    }

    private static func size(_ steps: PrivacySettings.Steps) -> CGSize {
        NSHostingView(rootView: SetupStepsView(steps: steps) {}).fittingSize
    }
}
