import Foundation
import XCTest
@testable import MVCIslandUI

/// The eye rig is designed and reviewed on the website (Website/eyes/engine.js)
/// and ported to Swift. These tests replay a seeded script through both and
/// compare every sampled frame, so the two cannot drift apart unnoticed.
final class SignatureEyesParityTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Step: Decodable {
            let set: String?, play: String?, advance: Double?
            let display: [[Double]]?, micro: [[Double]]?
        }
        let steps: [Step]
    }

    func testSwiftRigMatchesJavaScriptRigFrameForFrame() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(signatureEyesParityFixture.utf8))
        let eyes = SignatureEyesEngine(seed: 7, geometry: SignatureEyeGeometry(ratio: 0.38, gap: 0.9, tilt: 8, brow: 0.1, slant: 14, round: 0.8))
        var compared = 0, worst = 0.0
        for (index, step) in fixture.steps.enumerated() {
            if let name = step.set { eyes.setState(try XCTUnwrap(SignatureEyeState(rawValue: name))); continue }
            if let name = step.play { eyes.play(try XCTUnwrap(SignatureEyeGesture(rawValue: name))); continue }
            eyes.advance(try XCTUnwrap(step.advance))
            for (optical, expected) in [(SignatureEyeOptical.display, step.display), (.micro, step.micro)] {
                let frame = eyes.frame(optical)
                for (eye, want) in try XCTUnwrap(expected).enumerated() {
                    let got = Self.summary(frame.outlines[eye], alpha: frame.alpha[eye])
                    XCTAssertEqual(got[0], want[0], "step \(index) \(optical) eye \(eye): point count")
                    for k in 1..<8 {
                        worst = max(worst, abs(got[k] - want[k]))
                        XCTAssertEqual(got[k], want[k], accuracy: 0.05, "step \(index) \(optical) eye \(eye) value \(k)")
                    }
                    compared += 1
                }
            }
        }
        XCTAssertEqual(eyes.state, .idle, "the failure recovers on its own, as on the website")
        XCTAssertGreaterThan(compared, 600)
        print("signature eyes parity: \(compared) outlines compared, worst difference \(worst) units")
    }

    func testReducedMotionStillShowsEveryStateTruthfully() {
        let eyes = SignatureEyesEngine()
        eyes.setReducedMotion(true)
        for state in SignatureEyeState.allCases {
            eyes.setState(state)
            eyes.advance(0.5)
            XCTAssertEqual(eyes.state, state)
            XCTAssertFalse(eyes.frame(.micro).outlines.allSatisfy(\.isEmpty), "\(state) must stay visible")
        }
    }

    func testARealLevelDrivesListeningWithoutTheSimulatedVoice() {
        let eyes = SignatureEyesEngine()
        eyes.listeningVariant = .still
        eyes.setLevel(0)
        eyes.setState(.listening)
        eyes.advance(1)
        let quiet = eyes.frame(.display).outlines[0].map(\.y)
        eyes.setLevel(0.9)
        eyes.advance(1.5)
        let loud = eyes.frame(.display).outlines[0].map(\.y)
        // Still listening leans in (the face grows slightly) only while there is voice.
        XCTAssertGreaterThan((loud.max() ?? 0) - (loud.min() ?? 0), (quiet.max() ?? 0) - (quiet.min() ?? 0))
    }

    private static func summary(_ points: [SignatureEyePoint], alpha: Double) -> [Double] {
        guard !points.isEmpty else { return [0, 0, 0, 0, 0, 0, 0, alpha] }
        let xs = points.map(\.x), ys = points.map(\.y), n = Double(points.count)
        return [n, xs.reduce(0, +) / n, ys.reduce(0, +) / n, xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0, alpha]
    }
}
