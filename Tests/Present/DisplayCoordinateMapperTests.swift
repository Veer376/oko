import XCTest
@testable import Oko

final class DisplayCoordinateMapperTests: XCTestCase {
    private func makeSnapshot(displayID: UInt32 = 1,
                              boundsCG: CGRect = CGRect(x: 0, y: 0, width: 1512, height: 982),
                              frameAppKit: CGRect = CGRect(x: 0, y: 0, width: 1512, height: 982),
                              scale: CGFloat = 2.0,
                              frontPID: Int32? = 42,
                              frontBundle: String? = "com.apple.systempreferences",
                              windowID: UInt32? = 99,
                              windowBounds: CGRect? = CGRect(x: 100, y: 80, width: 700, height: 500)) -> DisplaySnapshot {
        DisplaySnapshot(
            invokedAt: Date(timeIntervalSince1970: 1000),
            capturedAt: Date(timeIntervalSince1970: 1001),
            signature: .init(
                displayID: displayID,
                displayBoundsCG: boundsCG,
                displayFrameAppKit: frameAppKit,
                backingScaleFactor: scale,
                frontmostPID: frontPID,
                frontmostBundleID: frontBundle,
                frontmostWindowID: windowID,
                frontmostWindowBounds: windowBounds
            ),
            encodedWidth: 1280,
            encodedHeight: 831,
            imagePath: "/tmp/display.png"
        )
    }

    func testMapsPrimaryDisplayAndNegativeOriginSecondaryDisplay() throws {
        // Secondary display positioned to the left of primary with negative X origin
        let secondary = makeSnapshot(
            displayID: 2,
            boundsCG: CGRect(x: -1920, y: -120, width: 1920, height: 1080),
            frameAppKit: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            scale: 1.0
        )
        let mapped = try XCTUnwrap(DisplayCoordinateMapper.map(normalizedX: 500, normalizedY: 250, signature: secondary.signature))
        XCTAssertEqual(mapped.localPoint.x, 960, accuracy: 0.01)
        XCTAssertEqual(mapped.localPoint.y, 270, accuracy: 0.01)
        XCTAssertEqual(mapped.quartzPoint.x, -960, accuracy: 0.01)
        XCTAssertEqual(mapped.quartzPoint.y, 150, accuracy: 0.01)
        XCTAssertEqual(mapped.appKitPoint.x, -960, accuracy: 0.01)
        XCTAssertEqual(mapped.appKitPoint.y, 810, accuracy: 0.01)
    }

    func testQuadrantClampingFlipsNearEdges() {
        let size = CGSize(width: 1440, height: 900)
        XCTAssertEqual(DisplayCoordinateMapper.quadrant(for: CGPoint(x: 200, y: 200), in: size, companionWidth: 180), .bottomRight)
        XCTAssertEqual(DisplayCoordinateMapper.quadrant(for: CGPoint(x: 1380, y: 200), in: size, companionWidth: 180), .bottomLeft)
        XCTAssertEqual(DisplayCoordinateMapper.quadrant(for: CGPoint(x: 200, y: 880), in: size, companionWidth: 180), .topRight)
        XCTAssertEqual(DisplayCoordinateMapper.quadrant(for: CGPoint(x: 1380, y: 880), in: size, companionWidth: 180), .topLeft)
    }

    func testVerifierEnforcesSignatureCoordinatesAndStaleScene() {
        let snap = makeSnapshot()
        let verifier = DisplaySignatureVerifier(strictWindowBoundsCheck: true)
        let matchingLive = LiveDisplayEnvironment(
            onlineDisplays: [1: .init(boundsCG: snap.signature.displayBoundsCG, scale: 2.0)],
            frontmostPID: 42,
            frontmostBundleID: "com.apple.systempreferences",
            frontmostWindowBounds: CGRect(x: 102, y: 81, width: 700, height: 500) // within 8pt tolerance
        )

        // Valid
        XCTAssertNotNil(try? verifier.verify(x: 500, y: 500, requestedSnapshotID: snap.shortID, snapshot: snap, live: matchingLive).get())

        // Out-of-range coordinates
        XCTAssertEqual(verifier.verify(x: 1001, y: 500, requestedSnapshotID: nil, snapshot: snap, live: matchingLive), .failure(.invalidCoordinates))
        XCTAssertEqual(verifier.verify(x: -1, y: 500, requestedSnapshotID: nil, snapshot: snap, live: matchingLive), .failure(.invalidCoordinates))

        // Snapshot ID mismatch
        XCTAssertEqual(verifier.verify(x: 500, y: 500, requestedSnapshotID: "deadbeef", snapshot: snap, live: matchingLive), .failure(.snapshotMismatch))

        // Display changed
        var changedDisplay = matchingLive
        changedDisplay.onlineDisplays[1] = .init(boundsCG: CGRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2.0)
        XCTAssertEqual(verifier.verify(x: 500, y: 500, requestedSnapshotID: nil, snapshot: snap, live: changedDisplay), .failure(.displayChanged))

        // Frontmost window moved beyond 8pt tolerance -> staleScene
        var movedWindow = matchingLive
        movedWindow.frontmostWindowBounds = CGRect(x: 250, y: 80, width: 700, height: 500)
        XCTAssertEqual(verifier.verify(x: 500, y: 500, requestedSnapshotID: nil, snapshot: snap, live: movedWindow), .failure(.staleScene))

        // Menu-bar exemption (y <= 32pt) still succeeds even if window moved
        XCTAssertNotNil(try? verifier.verify(x: 500, y: 15, requestedSnapshotID: nil, snapshot: snap, live: movedWindow).get())

        // App switched -> staleScene
        var switchedApp = matchingLive
        switchedApp.frontmostPID = 999
        switchedApp.frontmostBundleID = "com.apple.Safari"
        XCTAssertEqual(verifier.verify(x: 500, y: 500, requestedSnapshotID: nil, snapshot: snap, live: switchedApp), .failure(.staleScene))
    }
}
