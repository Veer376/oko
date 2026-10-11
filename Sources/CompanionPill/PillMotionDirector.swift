import Foundation
import SwiftUI

// Agent phases describe meaning, not animation playback positions.
enum PillPhase: String, CaseIterable, Identifiable, Sendable {
    case idle, listening, speaking, error

    var id: Self { self }
    var label: String { rawValue.capitalized }
}

/// Future visual controls can be added without adding agent states.
/// All values are numeric so interruptions can start from the rendered pose.
struct PillVisualChannels: Equatable, Sendable {
    var speakingMorph: Double = 0
    var attention: Double = 0
    var gazeX: Double = 0
    var gazeY: Double = 0
    var eyeOpenness: Double = 1
    var blinkWeight: Double = 1
    var bodyWidth: Double = 58
    var bodyHeight: Double = 27
    var bodyRotation: Double = 0
    var border: PillRGB = .white
    var signalBreak: Double = 0
    var thinkingDecoration: Double = 0
    var errorDecoration: Double = 0
    var mouthOpenness: Double = 0 // Reserved channel; no mouth in this version.

    static func target(for phase: PillPhase) -> Self {
        var pose = Self()
        switch phase {
        case .idle:
            break
        case .listening:
            // Maintain two eyes. The eyes become attentive and subtly react
            // to audio; only speaking uses the four-bar morph.
            pose.eyeOpenness = 1.18
            pose.blinkWeight = 0
            pose.attention = 1
        case .speaking:
            pose.speakingMorph = 1
            pose.blinkWeight = 0
        case .error:
            pose.eyeOpenness = 0.48
            pose.blinkWeight = 0
            pose.border = .errorRed
            pose.signalBreak = 1
            pose.errorDecoration = 1
        }
        return pose
    }

    static func mix(_ from: Self, _ to: Self, _ fraction: Double) -> Self {
        let t = max(0, min(1, fraction))
        func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return Self(
            speakingMorph: between(from.speakingMorph, to.speakingMorph),
            attention: between(from.attention, to.attention),
            gazeX: between(from.gazeX, to.gazeX),
            gazeY: between(from.gazeY, to.gazeY),
            eyeOpenness: between(from.eyeOpenness, to.eyeOpenness),
            blinkWeight: between(from.blinkWeight, to.blinkWeight),
            bodyWidth: between(from.bodyWidth, to.bodyWidth),
            bodyHeight: between(from.bodyHeight, to.bodyHeight),
            bodyRotation: between(from.bodyRotation, to.bodyRotation),
            border: .mix(from.border, to.border, t),
            signalBreak: between(from.signalBreak, to.signalBreak),
            thinkingDecoration: between(from.thinkingDecoration, to.thinkingDecoration),
            errorDecoration: between(from.errorDecoration, to.errorDecoration),
            mouthOpenness: between(from.mouthOpenness, to.mouthOpenness)
        )
    }
}

struct PillRGB: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = Self(red: 247 / 255, green: 247 / 255, blue: 247 / 255)
    static let errorRed = Self(red: 1, green: 0.24, blue: 0.28)

    static func mix(_ a: Self, _ b: Self, _ t: Double) -> Self {
        Self(red: a.red + (b.red - a.red) * t,
             green: a.green + (b.green - a.green) * t,
             blue: a.blue + (b.blue - a.blue) * t)
    }

    var color: Color { Color(red: red, green: green, blue: blue) }
}

/// Pure time-based transition: no detached timers, no frame-to-frame error
/// accumulation, and no animation attached to a replaceable SwiftUI subtree.
struct PillMotion: Sendable {
    let from: PillVisualChannels
    let to: PillVisualChannels
    let started: TimeInterval
    let duration: TimeInterval

    func sample(at time: TimeInterval) -> PillVisualChannels {
        guard duration > 0 else { return to }
        let fraction = max(0, min(1, (time - started) / duration))
        let eased = fraction * fraction * (3 - 2 * fraction)
        return .mix(from, to, eased)
    }
}

@MainActor
final class PillMotionDirector: ObservableObject {
    @Published private(set) var phase: PillPhase
    @Published var signalLevel: Double = 0.25
    @Published var showsDecorations = true

    private var transition: PillMotion?
    private var settledPose: PillVisualChannels

    init(initialPhase: PillPhase = .idle) {
        self.phase = initialPhase
        self.settledPose = PillVisualChannels.target(for: initialPhase)
    }

    /// Retarget using the *currently displayed* geometry, even when a prior
    /// transition is only partway through the liquid stretch or red border fade.
    func setPhase(_ next: PillPhase, at time: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        guard phase != next else { return }
        let visible = channels(at: time)
        let duration: TimeInterval
        if next == .error {
            duration = 0.24 // Urgent attention outranks previous phase's exit.
        } else if next == .speaking {
            duration = 0.48 // Faster than the HTML exploration (~1.13 s).
        } else if phase == .speaking {
            duration = 0.38
        } else if next == .listening {
            duration = 0.25
        } else {
            duration = 0.30
        }
        transition = PillMotion(from: visible, to: .target(for: next),
                                started: time, duration: duration)
        phase = next
    }

    func channels(at time: TimeInterval, reduceMotion: Bool = false) -> PillVisualChannels {
        if reduceMotion { return .target(for: phase) }
        return transition?.sample(at: time) ?? settledPose
    }

    func settle(at time: TimeInterval) {
        guard let transition, time >= transition.started + transition.duration else { return }
        settledPose = transition.to
        self.transition = nil
    }
}

/// Pure geometric eye/morph resolver shared by rendering and unit tests.
struct PillEyeGeometry: Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

enum PillEyeResolver {
    private static func smooth(_ start: Double, _ end: Double, _ v: Double) -> Double {
        let x = max(0, min(1, (v - start) / (end - start)))
        return x * x * (3 - 2 * x)
    }

    /// Original two 6px eyes are represented as four overlapping persistent
    /// shapes. During speaking, they turn into four capsule-shaped bars.
    static func eyes(
        pose: PillVisualChannels,
        at time: TimeInterval,
        signal: Double = 0,
        reduceMotion: Bool = false
    ) -> [PillEyeGeometry] {
        let m = pose.speakingMorph
        let stretch = smooth(0.09, 0.36, m) * (1 - smooth(0.45, 0.81, m))
        let split = smooth(0.41, 0.79, m)
        let vertical = smooth(0.68, 0.97, m)
        let radiusX = (3 + 4.25 * stretch) + (2.15 - (3 + 4.25 * stretch)) * vertical
        let separation = 4.2 * split + 0.33 * sin(.pi * smooth(0.72, 0.96, m)) * smooth(0.72, 0.96, m)
        let isSpeaking = m > 0.985 && !reduceMotion
        let heights = [9.0, 15.0, 12.8, 8.4]
        let cycles = [1.14, 1.68, 1.35, 1.88]
        let blink = blinkFactor(at: time, reduceMotion: reduceMotion)
        let openness = pose.eyeOpenness * (1 - pose.blinkWeight * (1 - blink))
        return (0..<4).map { index in
            let group = index / 2
            let sign = index % 2 == 0 ? -1.0 : 1.0
            let wobble = isSpeaking
                ? sin(time * cycles[index] * 2.2 + Double(index) * 0.92) * 0.68
                    + sin(time * cycles[index] * 1.17 + Double(index) * 0.6) * 0.21
                : 0
            let volume = max(0, min(1, signal))
            let signalHeight = heights[index] + wobble * (0.4 + 2.6 * volume)
            let attentiveLift = pose.attention * (1.1 + 0.9 * volume)
            let listeningResponse = pose.attention * (reduceMotion ? 0 :
                0.48 * volume * sin(time * 8.8 + Double(group) * 0.72))
            let height = ((6 + (signalHeight - 6) * vertical) * openness
                + attentiveLift + listeningResponse)
            // Gaze movement fades as original eyes morph into signal bars.
            let gazeFactor = 1 - smooth(0.06, 0.8, m)
            return PillEyeGeometry(
                x: (group == 0 ? 20.5 : 37.5) + sign * separation + pose.gazeX * gazeFactor,
                y: 13.5 + pose.gazeY * gazeFactor,
                width: radiusX * 2,
                height: max(0.55, height)
            )
        }
    }

    static func bridgeStrength(morph: Double) -> Double {
        1.5 * smooth(0.41, 0.53, morph) * (1 - smooth(0.67, 0.84, morph))
    }

    static func blinkFactor(at time: TimeInterval, reduceMotion: Bool = false) -> Double {
        if reduceMotion { return 1 }
        let cycle = time.truncatingRemainder(dividingBy: 4.75)
        guard (0.12..<0.34).contains(cycle) else { return 1 }
        return 1 - 0.91 * sin(.pi * (cycle - 0.12) / 0.22)
    }
}
