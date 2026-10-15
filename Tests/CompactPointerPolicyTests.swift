import AppKit
import XCTest
@testable import MacVoiceCompanion

final class CompactPointerPolicyTests: XCTestCase {
    private let card = NSRect(x: 120, y: 200, width: 360, height: 168)
    private let pill = NSRect(x: 120, y: 375, width: 56, height: 30)
    private func sample(_ policy: inout CompactPointerPolicy, _ point: NSPoint, _ time: Double = 0,
                        buttons: Bool = false, preview: Bool = false) -> Bool {
        policy.sample(point, card: card, pill: pill, buttons: buttons, preview: preview, now: time)
    }
    func testApproachAndJitterAreProtectedButMovementElsewhereDismisses() {
        var policy = CompactPointerPolicy(origin: .init(x: 100, y: 425))
        XCTAssertFalse(sample(&policy, .init(x: 90, y: 432)))
        XCTAssertFalse(sample(&policy, .init(x: 110, y: 410)))
        XCTAssertFalse(sample(&policy, .init(x: 300, y: 360)))
        XCTAssertTrue(policy.isProtected)
        var away = CompactPointerPolicy(origin: .init(x: 100, y: 425))
        XCTAssertTrue(sample(&away, .init(x: 60, y: 460)))
    }
    func testHoverExitGraceReentryAndGap() {
        var policy = CompactPointerPolicy(origin: .init(x: 100, y: 425))
        XCTAssertFalse(sample(&policy, .init(x: 200, y: 300)))
        XCTAssertFalse(sample(&policy, .init(x: 130, y: 372)))
        XCTAssertFalse(sample(&policy, .init(x: 500, y: 300), 1))
        XCTAssertFalse(sample(&policy, .init(x: 500, y: 300), 1.14))
        XCTAssertFalse(sample(&policy, .init(x: 450, y: 300), 1.145))
        XCTAssertFalse(sample(&policy, .init(x: 500, y: 300), 2))
        XCTAssertTrue(sample(&policy, .init(x: 500, y: 300), 2.151))
    }
    func testSelectionAndPreviewSuspendDismissalUntilRelease() {
        var policy = CompactPointerPolicy(origin: .init(x: 100, y: 425))
        XCTAssertFalse(sample(&policy, .init(x: 200, y: 300), buttons: true))
        XCTAssertFalse(sample(&policy, .init(x: 900, y: 300), 10, buttons: true))
        XCTAssertTrue(policy.isProtected)
        XCTAssertFalse(sample(&policy, .init(x: 900, y: 300), 11, preview: true))
        XCTAssertFalse(sample(&policy, .init(x: 900, y: 300), 12))
        XCTAssertTrue(sample(&policy, .init(x: 900, y: 300), 12.151))
    }
    func testApproachWorksForFlippedNegativeDisplayCoordinates() {
        let card = NSRect(x: -500, y: -300, width: 360, height: 168)
        let pill = NSRect(x: -500, y: -125, width: 56, height: 30)
        var policy = CompactPointerPolicy(origin: .init(x: -120, y: -80))
        XCTAssertFalse(policy.sample(.init(x: -160, y: -140), card: card, pill: pill, buttons: false, preview: false, now: 0))
        XCTAssertFalse(policy.sample(.init(x: -300, y: -220), card: card, pill: pill, buttons: false, preview: false, now: 1))
        XCTAssertTrue(policy.isProtected)
    }
}
