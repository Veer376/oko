import Foundation
import XCTest
@testable import IslandUI

/// The eye rig is designed and reviewed in the design lab (Design/eyes/engine.js)
/// and ported to Swift. These tests replay a seeded script through both and
/// compare every sampled frame, so the two cannot drift apart unnoticed.
final class SignatureEyesParityTests: XCTestCase {
    private struct Fixture: Decodable {
        /// A step tells the rig one thing (possibly `null`, to clear it) or advances the clock.
        struct Step: Decodable {
            enum Told: String, CodingKey, CaseIterable { case state, tool, act, signal, level, pointer }
            enum Sampled: String, CodingKey { case advance, display, micro, light, marks }
            var told: Told?
            var name: String?, level: Double?, pointer: [Double]?
            var advance = 0.0
            var display: [[Double]] = [], micro: [[Double]] = [], light: [[Double]] = [], marks: [[Double]] = []

            init(from decoder: Decoder) throws {
                let told = try decoder.container(keyedBy: Told.self)
                if let key = Told.allCases.first(where: told.contains) {
                    self.told = key
                    switch key {
                    case .level: level = try told.decodeIfPresent(Double.self, forKey: key)
                    case .pointer: pointer = try told.decodeIfPresent([Double].self, forKey: key)
                    default: name = try told.decodeIfPresent(String.self, forKey: key)
                    }
                    return
                }
                let sampled = try decoder.container(keyedBy: Sampled.self)
                advance = try sampled.decode(Double.self, forKey: .advance)
                display = try sampled.decode([[Double]].self, forKey: .display)
                micro = try sampled.decode([[Double]].self, forKey: .micro)
                light = try sampled.decode([[Double]].self, forKey: .light)
                marks = try sampled.decode([[Double]].self, forKey: .marks)
            }
        }
        struct Geometry: Decodable { let ratio, gap, tilt, slant: Double }
        let seed: UInt32
        let geometry: Geometry
        let tolerance: Double
        let steps: [Step]
    }

    func testSwiftRigMatchesJavaScriptRigFrameForFrame() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(signatureEyesParityFixture.utf8))
        let geometry = fixture.geometry, tolerance = fixture.tolerance
        let eyes = SignatureEyesEngine(seed: fixture.seed, geometry: .init(ratio: geometry.ratio, gap: geometry.gap, tilt: geometry.tilt, slant: geometry.slant))
        var compared = 0, lit = 0, marked = 0, worst = 0.0
        func check(_ got: [Double], _ want: [Double], counts: Set<Int> = [], _ place: String) {
            XCTAssertEqual(got.count, want.count, "\(place): value count")
            for (k, value) in got.enumerated() where k < want.count {
                if counts.contains(k) { XCTAssertEqual(value, want[k], "\(place): count \(k)"); continue }
                worst = max(worst, abs(value - want[k]))
                XCTAssertEqual(value, want[k], accuracy: tolerance, "\(place) value \(k)")
            }
        }
        for (index, step) in fixture.steps.enumerated() {
            if let told = step.told {
                switch told {
                case .state: eyes.setState(try XCTUnwrap(SignatureEyeState(rawValue: try XCTUnwrap(step.name))))
                case .act: eyes.play(try XCTUnwrap(SignatureEyeAct(rawValue: try XCTUnwrap(step.name))))
                case .tool: eyes.setTool(try step.name.map { try XCTUnwrap(SignatureEyeGesture(rawValue: $0)) })
                case .signal: eyes.setSignal(try step.name.map { try XCTUnwrap(SignatureEyeSignal(rawValue: $0)) })
                case .level: eyes.setLevel(step.level)
                case .pointer: if let at = step.pointer { eyes.setPointer(x: at[0], y: at[1]) } else { eyes.clearPointer() }
                }
                continue
            }
            eyes.advance(step.advance)
            for (optical, expected) in [(SignatureEyeOptical.display, step.display), (.micro, step.micro)] {
                let frame = eyes.frame(optical)
                XCTAssertEqual(frame.eyes.count, expected.count)
                for (eye, want) in expected.enumerated() {
                    check(Self.summary(frame.eyes[eye]), want, counts: [0, 8], "step \(index) \(optical) eye \(eye)")
                    compared += 1
                }
            }
            let light = eyes.light() ?? []
            XCTAssertEqual(light.count, step.light.count, "step \(index): light stops")
            for (stop, want) in zip(light, step.light) {
                // Colour is 0...255; a tenth of it is on the same footing as the rig's units.
                check([stop.at, stop.red / 10, stop.green / 10, stop.blue / 10], [want[0], want[1] / 10, want[2] / 10, want[3] / 10], "step \(index) light")
                lit += 1
            }
            let marks = eyes.frame(.display).marks
            XCTAssertEqual(marks.count, step.marks.count, "step \(index): marks")
            for (mark, want) in zip(marks, step.marks) {
                let n = Double(mark.points.count)
                check([mark.points.map(\.x).reduce(0, +) / n, mark.points.map(\.y).reduce(0, +) / n, mark.alpha], want, "step \(index) mark")
                marked += 1
            }
        }
        XCTAssertEqual(eyes.state, .idle, "the failure recovers on its own, as on the website")
        XCTAssertGreaterThan(compared, 1500)
        XCTAssertGreaterThan(lit, 100, "the script must light the eyes")
        XCTAssertGreaterThan(marked, 5, "the script must doze")
        print("signature eyes parity: \(compared) outlines, \(lit) light stops, \(marked) marks compared, worst difference \(worst) units")
    }

    func testReducedMotionStillShowsEveryStateTruthfully() {
        let eyes = SignatureEyesEngine()
        eyes.autoRecover = false
        eyes.setReducedMotion(true)
        for state in SignatureEyeState.allCases {
            eyes.setState(state)
            eyes.advance(0.5)
            XCTAssertEqual(eyes.state, state)
            XCTAssertTrue(eyes.frame(.micro).eyes.contains { ($0?.alpha ?? 0) > 0.2 && $0?.loops.isEmpty == false }, "\(state) must stay visible")
        }
        // An act is not acted out; it only leaves the state it would have left.
        eyes.setState(.working)
        eyes.play(.done)
        XCTAssertNil(eyes.act)
        XCTAssertEqual(eyes.state, .idle)
    }

    func testARealLevelDrivesListeningWithoutTheSimulatedVoice() {
        func travel(level: Double) -> Double {
            let eyes = SignatureEyesEngine()
            eyes.setLevel(level)
            eyes.setState(.listening)
            eyes.advance(1.5) // settle into the state
            var low = Double.infinity, high = -Double.infinity
            for _ in 0..<90 {
                eyes.setLevel(level > 0 ? (Int(eyes.t / 180) % 2 == 0 ? level : 0.02) : 0)
                eyes.advance(1.0 / 30)
                let ys = eyes.frame(.display).eyes[0]?.loops.flatMap(\.points).map(\.y) ?? []
                let height = (ys.max() ?? 0) - (ys.min() ?? 0)
                low = min(low, height); high = max(high, height)
            }
            return high - low
        }
        // Silence holds still; a voice moves the eyes, syllable by syllable.
        XCTAssertGreaterThan(travel(level: 0.9), travel(level: 0) + 1)
    }

    func testTheHostsSignalLightsACalmState() throws {
        let eyes = SignatureEyesEngine()
        XCTAssertNil(eyes.light(), "idle is plain ink")
        eyes.setSignal(.attention)
        eyes.advance(1.5)
        let amber = try XCTUnwrap(eyes.light())
        XCTAssertEqual(eyes.state, .idle)
        XCTAssertTrue(amber.contains { $0.red - $0.blue > 60 }, "attention is warm")
        eyes.setSignal(nil)
        eyes.advance(2)
        XCTAssertNil(eyes.light())
    }

    private static func summary(_ eye: SignatureEyeShape?) -> [Double] {
        guard let eye else { return Array(repeating: 0, count: 11) }
        let points = eye.loops.flatMap(\.points), xs = points.map(\.x), ys = points.map(\.y), n = Double(points.count)
        let window = eye.window ?? [], m = Double(max(1, window.count))
        return [n, xs.reduce(0, +) / n, ys.reduce(0, +) / n, xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0, eye.alpha,
                Double(window.count), window.map(\.x).reduce(0, +) / m, window.map(\.y).reduce(0, +) / m]
    }
}
