import Foundation

// The eye rig: the product's mark and its state interface.
//
// This is a line-for-line port of Website/eyes/engine.js, which is where the
// motion was designed and reviewed. The two are kept identical on purpose:
// SignatureEyesParityTests replays frames exported from the JavaScript rig and
// fails if this file drifts. Change the behaviour there first, then here.
//
// Layering per simulated step (1/120 s, seeded, replayable):
//   state pose -> behaviour offsets -> springs -> contour -> lids -> projection
// A state never writes geometry directly; it only moves spring targets, so any
// interruption continues from the current pose instead of popping.

public enum SignatureEyeState: String, CaseIterable, Sendable {
    case idle, loading, working, listening, speaking, asking, failing
}

/// Short breaks from reading while working. The running tool picks one.
public enum SignatureEyeGesture: String, CaseIterable, Sendable {
    case read, turn, sweep, think, doubleTake, type, compare, dive, crunch
}

/// Under about 20 points the eyes are drawn heavier, with calmer lids and no smear.
public enum SignatureEyeOptical: Sendable { case display, micro }

public enum SignatureListening: String, Sendable { case auto, still, ear }

public struct SignatureEyeGeometry: Equatable, Sendable {
    public var ratio, gap, tilt, brow, slant, round: Double
    public init(ratio: Double = IslandDesignTokens.eyeRatio, gap: Double = IslandDesignTokens.eyeGap,
                tilt: Double = IslandDesignTokens.eyeTilt, brow: Double = IslandDesignTokens.eyeBrow,
                slant: Double = IslandDesignTokens.eyeSlant, round: Double = IslandDesignTokens.eyeRound) {
        self.ratio = ratio; self.gap = gap; self.tilt = tilt; self.brow = brow; self.slant = slant; self.round = round
    }
}

public struct SignatureEyePoint: Equatable, Sendable { public var x, y: Double }

/// One drawn instant, in rig units: a resting eye is 100 units tall and the
/// pair is centred on the origin. An empty outline means that eye is hidden.
public struct SignatureEyeFrame: Sendable {
    public var outlines: [[SignatureEyePoint]] = [[], []]
    public var alpha: [Double] = [1, 1]
    var centres: [SignatureEyePoint?] = [nil, nil]
}

private let step120 = 1.0 / 120
private let unit = 100.0
private let orbitMove = 0.56, orbitDwell = 0.24

private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }
private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func easeInOut(_ u: Double) -> Double { u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2 }
private func smooth(_ value: Double) -> Double { let u = clamp(value, 0, 1); return u * u * (3 - 2 * u) }
/// Envelope that rises over `edge` seconds after `from` and falls before `to`.
private func window(_ s: Double, _ from: Double, _ to: Double, _ edge: Double = 0.16) -> Double {
    smooth((s - from) / edge) * (1 - smooth((s - (to - edge)) / edge))
}

private struct Seeded {
    var a: UInt32
    mutating func next() -> Double {
        a = a &+ 0x6d2b79f5
        var t = (a ^ (a >> 15)) &* (1 | a)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4294967296
    }
}

private final class Spring {
    var x: Double, v = 0.0, target: Double, omega: Double, zeta: Double
    var rest: Double?
    init(_ x: Double, _ omega: Double, _ zeta: Double) { self.x = x; target = x; self.omega = omega; self.zeta = zeta }
    func step(_ dt: Double) {
        v += (-2 * zeta * omega * v - omega * omega * (x - target)) * dt
        x += v * dt
        if !(x + v).isFinite { x = target; v = 0 }
    }
}

/// Phrases, pauses and stressed syllables. With no real level it simulates a
/// voice (as the website does); `external` feeds it a real capture or playback
/// level instead, and the same events are derived from that.
private struct Voice {
    struct Out { var env = 0.0, syllable = false, stressed = false, phraseEnd = false, phraseStart = false }
    var clock = 0.0, env = 0.0, speaking = false, until = 0.22, nextSyllable = 0.0, attackUntil = 0.0, peak = 0.0
    var external: Double?
    private var silence = 0.0, previous = 0.0
    mutating func reset() { let level = external; self = Voice(); external = level }
    mutating func step(_ dt: Double, _ rng: inout Seeded) -> Out {
        var out = Out()
        clock += dt
        if let level = external {
            silence = level > (speaking ? 0.05 : 0.12) ? 0 : silence + dt
            if !speaking && silence == 0 { speaking = true; out.phraseStart = true }
            else if speaking && silence > 0.35 { speaking = false; out.phraseEnd = true }
            if speaking && level - previous > 0.1 && clock >= nextSyllable {
                out.syllable = true; out.stressed = level > 0.7; nextSyllable = clock + 0.12
            }
            previous = level
            env += (level - env) * (1 - exp(-dt / (level > env ? 0.022 : 0.11)))
            out.env = env
            return out
        }
        if clock >= until {
            speaking.toggle()
            if speaking { until = clock + 1.3 + rng.next() * (3.4 - 1.3); nextSyllable = clock; out.phraseStart = true }
            else { until = clock + 0.42 + rng.next() * (0.95 - 0.42); out.phraseEnd = true }
        }
        if speaking && clock >= nextSyllable {
            out.syllable = true
            out.stressed = rng.next() < 0.22
            peak = out.stressed ? 1 : 0.45 + rng.next() * (0.8 - 0.45)
            attackUntil = clock + 0.04
            nextSyllable = clock + 0.14 + rng.next() * (0.26 - 0.14)
        }
        let target = clock < attackUntil ? peak : 0
        env += (target - env) * (1 - exp(-dt / (target > env ? 0.022 : 0.11)))
        out.env = env
        return out
    }
}

private typealias Pt = SignatureEyePoint

/// Clockwise loop that starts at the top centre. Sampled points (not a rounded
/// rectangle) so lids, foreshortening and motion smear can reshape the outline.
private func contour(_ w: Double, _ h: Double, _ radius: Double) -> [Pt] {
    let hw = w / 2, hh = h / 2
    let r = max(0.01, min(radius, hw, hh))
    let corners: [(Double, Double, Double)] = [(hw - r, -hh + r, -90), (hw - r, hh - r, 0), (-hw + r, hh - r, 90), (-hw + r, -hh + r, 180)]
    var pts: [Pt] = []
    for c in 0..<4 {
        let (cx, cy, a0) = corners[c]
        for i in 0...10 {
            let a = (a0 + 9 * Double(i)) * .pi / 180
            pts.append(Pt(x: cx + r * cos(a), y: cy + r * sin(a)))
        }
        let (nx, ny, na) = corners[(c + 1) % 4]
        let from = pts[pts.count - 1]
        let to = Pt(x: nx + r * cos(na * .pi / 180), y: ny + r * sin(na * .pi / 180))
        for j in 1..<6 { pts.append(Pt(x: lerp(from.x, to.x, Double(j) / 6), y: lerp(from.y, to.y, Double(j) / 6))) }
    }
    return pts
}

/// Keep the part of a convex loop where f(p) >= 0.
private func clip(_ poly: [Pt], _ f: (Pt) -> Double) -> [Pt] {
    var out: [Pt] = []
    for i in poly.indices {
        let a = poly[i], b = poly[(i + 1) % poly.count], fa = f(a), fb = f(b)
        if fa >= 0 { out.append(a) }
        if (fa >= 0) != (fb >= 0) { let t = fa / (fa - fb); out.append(Pt(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t))) }
    }
    return out
}

/// Grow a convex clockwise loop by rho with round joins. Cutting an inset
/// outline and growing it back gives a lid the same soft corner as the rest of
/// the eye, instead of the hard edge a clip shape would leave.
private func inflate(_ poly: [Pt], _ rho: Double) -> [Pt] {
    let loop = poly.indices.compactMap { i -> Pt? in
        let p = poly[i], q = poly[(i + poly.count - 1) % poly.count]
        return hypot(p.x - q.x, p.y - q.y) > 1e-3 ? p : nil
    }
    let n = loop.count
    if n < 3 { return poly }
    let angles = (0..<n).map { i -> Double in let p = loop[i], q = loop[(i + 1) % n]; return atan2(-(q.x - p.x), q.y - p.y) }
    var out: [Pt] = []
    for i in 0..<n {
        let from = angles[(i + n - 1) % n]
        var turn = angles[i] - from
        while turn > .pi { turn -= 2 * .pi }
        while turn < -.pi { turn += 2 * .pi }
        turn = max(0, turn)
        let steps = turn < 0.03 ? 0 : Int((turn / 0.2).rounded(.up))
        for k in 0...steps {
            let a = steps > 0 ? from + (turn * Double(k)) / Double(steps) : from + turn / 2
            out.append(Pt(x: loop[i].x + rho * cos(a), y: loop[i].y + rho * sin(a)))
        }
    }
    return out
}

private struct Pose {
    var tilt = 1.0, brow = 1.0, lid = 0.0, slant = 1.0, h = 1.0, w = 1.0, fy = 0.0, dim = 1.0
    var round: Double?
    var dot = false
}

private final class EyeSprings {
    let h = Spring(1, 20, 0.55), w = Spring(1, 20, 0.55), lid = Spring(0, 14, 1), slant = Spring(1, 10, 0.9)
    let tilt = Spring(1, 9, 0.7), open = Spring(1, 24, 1), dy = Spring(0, 14, 0.7), round: Spring
    init(round value: Double) { round = Spring(value, 14, 1) }
    var all: [Spring] { [h, w, lid, slant, tilt, open, dy, round] }
}

private struct Offsets {
    struct Eye { var h = 0.0, w = 0.0, lid = 0.0, dy = 0.0, alpha = 0.0 }
    var h = 0.0, w = 0.0, lid = 0.0, tilt = 0.0, round = 0.0, fy = 0.0, fr = 0.0, fs = 0.0
    var eye = [Eye(), Eye()]
}

private final class Work {
    let name: SignatureEyeGesture, start: Double
    var done = Set<String>()
    var i = 0, line = 0, every = 3
    var next = 0.0, check = 0.0, until = 0.0, dir = 0.0
    init(name: SignatureEyeGesture, start: Double) { self.name = name; self.start = start }
    func once(_ key: String, _ body: () -> Void) { if done.insert(key).inserted { body() } }
}

public final class SignatureEyesEngine {
    public var geometry: SignatureEyeGeometry
    public var listeningVariant = SignatureListening.auto
    /// 0.25 for slow-motion review.
    public var rate = 1.0
    /// A failure recovers to idle on its own after four seconds.
    public var autoRecover = true
    public var onState: ((SignatureEyeState) -> Void)?
    public var onGesture: ((SignatureEyeGesture?) -> Void)?
    public private(set) var state = SignatureEyeState.idle
    public private(set) var reduced = false
    /// The listening variant in use; `auto` resolves each time listening begins.
    public private(set) var listening = SignatureListening.still
    /// How far idle lids lower, and how often. 1 is the designed amount.
    public var idleLid = (depth: 1.0, pace: 1.0)
    /// Simulated milliseconds.
    public private(set) var t = 0.0

    private var rng: Seeded
    private var voice = Voice()
    private var behavior: SignatureEyeState?
    private var heldPose = Pose()
    private var pending: SignatureEyeState?
    private var epoch = 0
    private var queue: [(at: Double, epoch: Int?, run: (SignatureEyesEngine) -> Void)] = []
    private let gx = Spring(0, 24, 0.8), gy = Spring(0, 24, 0.8), fx = Spring(0, 16, 0.6), fy = Spring(0, 16, 0.6)
    private let fr = Spring(0, 9, 0.8), fs = Spring(1, 18, 0.5), dim = Spring(1, 7, 1), orbit = Spring(0, 12, 1)
    private let yaw = Spring(0, 11, 0.85), dive = Spring(0, 14, 0.75)
    private var global: [Spring] { [gx, gy, fx, fy, fr, fs, dim, orbit, yaw, dive] }
    private var eye: [EyeSprings]
    private var openTarget = [1.0, 1.0], openRate = [46.0, 24.0] // lids close faster than they open
    private var add = Offsets()
    private var override: [Pose?] = [nil, nil]
    private var pointer = (x: 0.0, y: 0.0, at: -1e9, active: false)
    private var theta = 0.0, shake = 0.0, lean = 0.0, lag = 0.0
    private var shakeAt: Double?
    private var last: [Pt?] = [nil, nil]
    private var vel = [Pt(x: 0, y: 0), Pt(x: 0, y: 0)]
    private var nextBlink = 0.0, nextGaze = 0.0, nextLid = 0.0, lidUntil = 0.0, lidSide = 0.0, glanceLid = 0.0, nextNudge = 0.0, glanceUntil = 0.0
    private var orb = (moving: false, u: 0.0, until: 0.0)
    private var work: Work?
    private var request: SignatureEyeGesture?
    private var bag: [SignatureEyeGesture] = []
    private var lastGesture: SignatureEyeGesture?
    private var frames: [SignatureEyeFrame] = [SignatureEyeFrame(), SignatureEyeFrame()]
    private var clock: TimeInterval?
    private var carry = 0.0

    public init(seed: UInt32 = 7, geometry: SignatureEyeGeometry = SignatureEyeGeometry()) {
        self.geometry = geometry
        rng = Seeded(a: seed)
        eye = [EyeSprings(round: geometry.round), EyeSprings(round: geometry.round)]
        apply(.idle, silent: true)
        frames = [build(.display), build(.micro)] // drawable before the first step, without counting as travel
    }

    // MARK: Public surface

    public func setState(_ name: SignatureEyeState) {
        if name == state && name != .failing { return } // a failure can be struck again
        // States that must be truthful on the first frame never wait for a gate.
        let urgent = name == .listening || name == .failing || reduced
        if let current = behavior, current == .loading, orb.moving, !urgent { pending = name; announce(name); return }
        enter(name)
    }

    /// Feed a real capture or playback level (0...1); nil returns to the simulated voice.
    public func setLevel(_ level: Double?) { voice.external = level.map { clamp($0, 0, 1) } }
    public func setPointer(x: Double, y: Double) { pointer = (clamp(x, -1, 1), clamp(y, -1, 1), t, true) }
    public func clearPointer() { pointer.active = false }
    public func poke() { blink(hold: 70, depth: 0.22); fs.v -= 1.5 }
    /// One idle lid gesture now: both lids (focus) or one (doubt). It leaves by itself and the eyes open whole again.
    public func idleGesture() {
        lidSide = chance(0.55) ? 0 : sign()
        lidUntil = t + range(800, 1500)
        nextLid = lidUntil + range(4200, 8200) / idleLid.pace
    }

    /// Play one working gesture now (entering Working if needed).
    public func play(_ gesture: SignatureEyeGesture) {
        request = gesture
        if state != .working { setState(.working) }
    }

    public func setReducedMotion(_ flag: Bool) {
        reduced = flag
        for spring in global + eye.flatMap(\.all) {
            if spring.rest == nil { spring.rest = spring.zeta }
            spring.zeta = flag ? max(1, spring.rest ?? 1) : spring.rest ?? spring.zeta
        }
    }

    /// Advance to a wall-clock time. Call once per displayed frame.
    public func update(at time: TimeInterval) {
        guard let previous = clock else { clock = time; return }
        clock = time
        let real = min(0.066, time - previous)
        guard real > 0 else { return }
        carry += real * rate
        while carry >= step120 { step(step120); carry -= step120 }
        render(max(real * rate, 1e-4))
    }

    /// Deterministic review and tests: advance exact simulated time.
    public func advance(_ seconds: Double) {
        var left = seconds
        while left > 1e-9 {
            let slice = min(1.0 / 60, left)
            var acc = slice
            while acc > 1e-9 { step(min(step120, acc)); acc -= step120 }
            render(slice)
            left -= 1.0 / 60
        }
    }

    public func frame(_ optical: SignatureEyeOptical) -> SignatureEyeFrame { frames[optical == .display ? 0 : 1] }

    // MARK: Helpers used by states

    private func range(_ lo: Double, _ hi: Double) -> Double { lo + rng.next() * (hi - lo) }
    private func chance(_ p: Double) -> Bool { rng.next() < p }
    private func sign() -> Double { rng.next() < 0.5 ? -1 : 1 }
    private var pointerFresh: Bool { pointer.active && t - pointer.at < 1600 }

    /// Scoped jobs die with the state that scheduled them; unscoped ones (a lid
    /// that must reopen) always run. Equal times keep their scheduling order.
    private func at(_ ms: Double, scoped: Bool = true, _ run: @escaping (SignatureEyesEngine) -> Void) {
        let due = t + ms
        let index = queue.firstIndex { $0.at > due } ?? queue.count
        queue.insert((due, scoped ? epoch : nil, run), at: index)
    }

    private func look(_ x: Double, _ y: Double, _ mayBlink: Bool = true) {
        let far = hypot(x - gx.target, y - gy.target) > 0.5
        gx.target = x; gy.target = y
        if mayBlink && far && chance(0.4) { blink(hold: 15) } // people blink across big saccades
    }

    private func blink(hold: Double = 40, depth: Double = 0, slow: Bool = false) {
        if reduced { return }
        openTarget = [depth, depth]
        openRate = slow ? [15, 8] : [46, 24]
        at((slow ? 150 : 65) + hold, scoped: false) { $0.openTarget = [1, 1] }
        if slow { at(900 + hold, scoped: false) { $0.openRate = [46, 24] } }
    }

    private func chooseListening() {
        listening = listeningVariant == .auto ? (chance(0.5) ? .still : .ear) : listeningVariant
    }

    // MARK: Working gestures

    private func gesture(_ name: SignatureEyeGesture) {
        settleGesture()
        let w = Work(name: name, start: t)
        work = w
        switch name {
        case .read: w.i = 0; w.line = 0; w.every = 3; w.next = t + 200; w.check = 0; w.until = t + range(3400, 5400)
        case .turn: w.dir = sign(); look(w.dir * 0.4, 0.06, false)
        case .think: w.dir = sign(); look(w.dir * 0.55, -0.8)
        default: break
        }
        onGesture?(name)
    }

    /// A gesture can be cut off anywhere: unwind the turn the short way round
    /// and surface from a dive, on springs, instead of snapping home.
    private func settleGesture() {
        yaw.x = atan2(sin(yaw.x), cos(yaw.x))
        yaw.target = 0
        dive.target = 0
    }

    /// Shuffled bag: every gesture appears before any repeats, never twice running.
    private func nextGesture() -> SignatureEyeGesture {
        if bag.isEmpty {
            bag = SignatureEyeGesture.allCases.filter { $0 != .read }
            var i = bag.count - 1
            while i > 0 { let j = Int((rng.next() * Double(i + 1)).rounded(.down)); bag.swapAt(i, j); i -= 1 }
            if bag.last == lastGesture { bag.reverse() }
        }
        let next = bag.removeLast()
        lastGesture = next
        return next
    }

    /// Each gesture is a pure function of its own elapsed seconds and returns
    /// true when finished, so it can be replayed, slowed or interrupted mid-way.
    private func tick(_ w: Work, _ s: Double) -> Bool {
        switch w.name {
        case .read: // Home: fixations along a line, a return sweep, a glance up at you.
            let stops = [-0.58, -0.2, 0.18, 0.55]
            if t < w.check { add.lid -= 0.12; add.h += 0.05 }
            if t < w.next { return false }
            if t >= w.until { return true } // only ever leaves on a fixation boundary
            let y = 0.2 + Double(w.line % 2) * 0.1 + range(-0.02, 0.02)
            if w.i < stops.count {
                let x = stops[w.i] + range(-0.05, 0.05)
                look(x, y, false)
                fy.v += 0.22 // each fixation lands with a small nod
                w.next = t + range(190, 340); w.i += 1
            } else if (w.line + 1) % w.every == 0 {
                w.line += 1; w.i = 0; w.every = 3 + Int((rng.next() * 3).rounded(.down))
                look(0, -0.05); w.check = t + range(480, 720); w.next = w.check
            } else {
                w.line += 1; w.i = 1
                look(stops[0], y, false)
                if chance(0.4) { blink(hold: 20) } // blink hides the return sweep
                w.next = t + range(260, 380)
            }
            return false

        case .turn: // Looks round the back of the problem: off one edge, back from the other.
            let wind = 0.2, spin = 1.15
            if s < wind + spin { // wind up against the turn, then go all the way round
                yaw.x = w.dir * (s < wind ? -0.22 * sin((s / wind) * (.pi / 2)) : lerp(-0.22, 2 * .pi, (1 - cos(((s - wind) / spin) * .pi)) / 2))
                yaw.target = yaw.x; yaw.v = 0
            } else { w.once("land") { yaw.x = 0; yaw.target = 0; fx.v += w.dir * 0.55; look(0, 0.2, false) } }
            return s >= wind + spin + 0.3

        case .sweep: // One slow pass through narrowed slits.
            let slit = window(s, 0, 2.4, 0.26)
            add.lid += 0.3 * slit; add.w += 0.3 * slit // wider than tall, or a slit reads as a dot
            look(lerp(-0.85, 0.85, easeInOut(clamp((s - 0.34) / 1.55, 0, 1))), 0.12, false)
            if s > 2.05 { w.once("home") { look(0, 0.2, false) } }
            return s >= 2.5

        case .think: // Away and up, one eye narrowed: recalling something.
            let hold = window(s, 0, 1.6, 0.2), far = w.dir > 0 ? 0 : 1
            add.eye[far].lid += 0.12 * hold; add.eye[1 - far].lid -= 0.1 * hold; add.eye[1 - far].h += 0.04 * hold
            add.fr += w.dir * 3 * hold
            if s > 1.6 { w.once("back") { look(0, 0.2) } }
            return s >= 2

        case .doubleTake: // Reads past something, snaps back, widens: found it.
            w.once("on") { look(0.6, 0.2, false) }
            if s > 0.2 { w.once("past") { look(0.84, 0.22, false) } }
            if s > 0.38 { w.once("snap") { look(0.16, 0.12, false) } }
            let wide = window(s, 0.4, 1.2, 0.1)
            add.lid -= 0.26 * wide; add.h += 0.1 * wide; add.fs += 0.04 * wide
            if s > 0.64 { w.once("blink1") { blink(hold: 10) } }
            if s > 0.9 { w.once("blink2") { blink(hold: 10) } }
            if s > 1.2 { w.once("resume") { look(0.4, 0.2, false) } }
            return s >= 1.45

        case .type: // Two keys: the eyes press down in alternation, in two bursts.
            w.once("down") { look(0, 0.55, false) }
            let burst = max(window(s, 0.2, 0.88, 0.06), window(s, 1.1, 1.72, 0.06))
            for i in 0..<2 {
                let press = max(0, sin(2 * .pi * 6 * s + Double(i) * .pi)) * burst
                add.eye[i].dy += 0.075 * press; add.eye[i].h -= 0.05 * press
            }
            if s > 1.75 { w.once("up") { look(0, 0.2, false) } }
            return s >= 1.95

        case .compare: // Weighs two things: hard left, hard right, twice.
            for (i, x) in [-0.9, 0.9, -0.9, 0.9, 0].enumerated() where s >= Double(i) * 0.44 {
                w.once("stop\(i)") { look(x, 0.1, false); fy.v += 0.3 }
            }
            return s >= 2.1

        case .dive: // Goes under into the work, peeks over the edge, comes back up.
            w.once("hop") { fy.v -= 0.7; look(0, 0.3, false) }
            if s > 0.12 { w.once("sink") { dive.target = 1.4 } }
            if s > 0.95 { w.once("peek") { dive.target = 0.62; look(0, 0, false) } }
            if s > 1.25 { w.once("left") { look(-0.6, 0, false) } }
            if s > 1.62 { w.once("right") { look(0.6, 0, false) } }
            if s > 2.0 { w.once("rise") { dive.target = 0; look(0, 0.2, false) } }
            return s >= 2.55

        case .crunch: // Bears down on something hard, then lets go.
            let grip = window(s, 0, 1.3, 0.14)
            add.lid += 0.33 * grip; add.h -= 0.1 * grip; add.w += 0.2 * grip
            shake = 0.006 * (sin(2 * .pi * 19 * s) + 0.6 * sin(2 * .pi * 31 * s)) * grip
            if s > 1.3 { w.once("release") { fs.v += 0.9 } }
            let relief = window(s, 1.3, 1.75, 0.12)
            add.lid -= 0.15 * relief; add.h += 0.06 * relief
            return s >= 1.9
        }
    }

    // MARK: States

    private func pose(_ name: SignatureEyeState) -> Pose {
        switch name {
        case .idle: Pose() // Resting is still fierce, and whole: no lid sits on the eyes by default.
        case .loading: Pose(tilt: 0, brow: 0, slant: 0, h: 0.34, round: 1, dot: true)
        case .working: Pose(tilt: 1.15, lid: 0.27, slant: 1.2, h: 0.94)
        case .listening: Pose(tilt: 0.25, brow: 0, slant: 0, h: 1.12, w: 1.06, fy: -0.035)
        case .speaking: Pose(tilt: 0.6, brow: 0.35, slant: 0.6)
        case .asking: Pose(tilt: 0.45, brow: 0.35, slant: 0.5, h: 1.05, w: 1.02, fy: -0.02)
        case .failing: Pose(tilt: -0.75, brow: 0, lid: 0.3, slant: -0.9, h: 0.88, fy: 0.09, dim: 0.62)
        }
    }

    private func blinkRange(_ name: SignatureEyeState) -> (Double, Double)? {
        switch name {
        case .idle: (2600, 6200)
        case .working: (5200, 9500)
        case .listening: (6500, 11000)
        case .speaking: (3800, 7000)
        case .asking: (4200, 7600)
        case .loading, .failing: nil
        }
    }

    private func enterBehavior(_ name: SignatureEyeState) {
        switch name {
        case .idle:
            nextGaze = t + range(900, 2200); nextLid = t + range(3200, 5600) / idleLid.pace; lidUntil = 0; lidSide = 0; glanceLid = 0
        case .loading:
            orb = (false, 0, t + 180); theta = 0; look(0, 0, false)
        case .working:
            gesture(.read)
        case .listening:
            voice.reset(); lean = 0; chooseListening()
        case .speaking:
            voice.reset(); lag = 0; look(0, 0, false)
        case .asking:
            nextNudge = t + range(900, 1400); glanceUntil = 0; look(0, 0, false)
        case .failing: // Flinch, shake, drop. Then one look back up at you.
            let flinch = Pose(tilt: 0.4, brow: 0, slant: 0, h: 1.15, w: 1.04, fy: -0.04)
            let brace = Pose(tilt: 0.8, lid: 0.22, h: 0.78, w: 1.06)
            at(4000) { if $0.autoRecover { $0.setState(.idle) } }
            if reduced { return }
            override = [flinch, flinch]
            at(120) { $0.override = [brace, brace]; $0.shakeAt = $0.t }
            at(640) { $0.override[0] = nil; $0.look(0, 0.4, false) } // the left eye gives up first
            at(740) { $0.override[1] = nil }
            at(1500) { $0.blink(hold: 150, slow: true) }
            at(2350) { $0.look(0, -0.08, false); $0.at(560) { $0.look(0, 0.36, false) } }
        }
    }

    private func tickBehavior(_ name: SignatureEyeState, _ dt: Double) {
        switch name {
        case .idle:
            let breath = sin((t / 1000) * ((2 * .pi) / 4.8))
            add.h += 0.014 * breath; add.fy -= 0.006 * breath
            if pointerFresh {
                look(pointer.x * 0.9, pointer.y * 0.8, false)
                nextGaze = t + range(1200, 2400)
            } else if t >= nextGaze {
                if chance(0.24) { // a real glance, then back
                    let hold = range(520, 950)
                    let side = sign(), x = side * range(0.45, 0.8), y = range(-0.3, 0.15)
                    look(x, y)
                    at(hold) { $0.look(0, 0) }
                    glanceLid = t + hold
                    nextGaze = t + range(2600, 5200)
                } else { // fixation drift
                    let x = range(-0.16, 0.16), y = range(-0.1, 0.08)
                    look(x, y, false)
                    nextGaze = t + range(1400, 3600)
                }
            }
            // At rest the eyes are whole. Lids only visit: both lower to focus,
            // one lowers in doubt, both dip while glancing away.
            if t >= nextLid { idleGesture() }
            let depth = idleLid.depth
            if t < glanceLid { add.lid += 0.1 * depth }
            if t < lidUntil {
                if lidSide == 0 { add.lid += 0.2 * depth; add.h -= 0.03 } // focus
                else { // doubt
                    let i = lidSide < 0 ? 0 : 1
                    add.eye[i].lid += 0.26 * depth; add.eye[1 - i].h += 0.05; add.fr += 1.2 * lidSide
                }
            }

        case .loading: // The eyes shed their shape and trade places once per beat.
            if reduced {
                theta = 0
                for i in 0..<2 { add.eye[i].alpha = -0.6 * (0.5 + 0.5 * sin((t / 1000) * 5.2 + Double(i) * .pi)) }
                return
            }
            if !orb.moving {
                add.h += 0.22; add.tilt += 0.5; add.round -= 0.12 // glimpse: dots stand up into eyes
                if let next = pending { enter(next); return }
                if t >= orb.until { orb.moving = true; orb.u = 0 }
            } else {
                orb.u += dt / (orbitMove * (pending != nil ? 0.42 : 1)) // a requested exit finishes the swap, faster
                if orb.u >= 1 { // the dots are identical here: relabel so the left eye is always on the left at rest
                    orb.moving = false; orb.u = 0; orb.until = t + orbitDwell * 1000
                    vel.reverse(); last.reverse()
                }
            }
            theta = orb.moving ? easeInOut(orb.u) * .pi : 0

        case .working: // Reading is home; every few seconds it breaks into one short gesture.
            if let name = request { request = nil; gesture(name) }
            guard let w = work else { return }
            if tick(w, (t - w.start) / 1000) { gesture(w.name == .read ? nextGesture() : .read) }

        case .listening: // Speaking emits, listening receives: the voice never stretches these eyes.
            let v = voice.step(dt, &rng)
            lean += ((voice.speaking ? 1 : 0) - lean) * (1 - exp(-dt / 0.45)) // slow: follows phrases, not syllables
            if v.phraseEnd { fy.v += 0.9; if chance(0.6) { at(120) { $0.blink() } } } // nod on your pause
            if listening == .ear {
                // The head turns left and tips, offering an ear; it leans further in
                // while you talk and eases back when you pause.
                look(-0.52 - 0.33 * lean, -0.04, false)
                add.fr -= 4 + 2.5 * lean; add.fs += 0.015 + 0.035 * lean
                add.eye[1].h += 0.08; add.eye[1].w += 0.03   // the near eye opens
                add.eye[0].h -= 0.07; add.eye[0].lid += 0.14 // the far eye narrows with effort
            } else {
                // Stillness is the signal: wide, locked on, barely breathing.
                add.fs += 0.035 * lean
                add.h += 0.005 * sin((t / 1000) * ((2 * .pi) / 5.5))
                if pointerFresh { look(pointer.x * 0.22, pointer.y * 0.18, false) } else { look(0, 0, false) }
            }

        case .speaking: // The eyes carry the voice: every syllable is a volume-preserving stretch.
            let v = voice.step(dt, &rng)
            lag += (v.env - lag) * (1 - exp(-dt / 0.018)) // the right eye trails by a few ms
            add.eye[0].h += 0.17 * v.env; add.eye[1].h += 0.155 * lag
            add.eye[0].w -= 0.07 * v.env; add.eye[1].w -= 0.065 * lag
            add.fy -= 0.028 * v.env
            add.fr += 1.3 * sin((t / 1000) * ((2 * .pi) / 3.7))
            if v.syllable && v.stressed { fs.v += 0.35; add.lid -= 0.04 }
            if v.phraseEnd {
                if chance(0.65) { blink() }
                if chance(0.3) { look(sign() * 0.5, -0.2, false) } // finding the next words
            }
            if v.phraseStart { look(0, 0, false) }
            if pointerFresh && voice.speaking { look(pointer.x * 0.5, pointer.y * 0.4, false) }

        case .asking: // It needs you: head tipped like a question, watching you.
            add.fr += 4 + 0.8 * sin((t / 1000) * ((2 * .pi) / 5.2))
            if t >= nextNudge {
                look(0.72, 0.04, false); fy.v -= 0.4                       // look at it
                at(560) { $0.look(0, 0, false); $0.fs.v += 0.3 }           // then straight back at you
                glanceUntil = t + 560; nextNudge = t + range(3400, 5200)
            } else if t >= glanceUntil && pointerFresh { look(pointer.x * 0.7, pointer.y * 0.6, false) }

        case .failing:
            if let began = shakeAt {
                let s = (t - began) / 1000
                if s < 0.6 { shake = 0.17 * sin(2 * .pi * 5.4 * s) * exp(-s / 0.17) } else { shakeAt = nil }
            }
            if override[0] == nil { add.eye[0].dy += 0.022; add.eye[0].lid += 0.05 }
        }
    }

    private func exitBehavior(_ name: SignatureEyeState) {
        switch name {
        case .working: settleGesture(); work = nil; onGesture?(nil)
        case .failing: shakeAt = nil
        default: break
        }
    }

    // MARK: State machine

    private func announce(_ name: SignatureEyeState) { state = name; onState?(name) }

    private func enter(_ name: SignatureEyeState) {
        let previous = behavior
        pending = nil
        epoch += 1
        if let previous { exitBehavior(previous) }
        if previous == .loading && theta > .pi / 2 {
            // Interrupted past the halfway point: the dots are identical, so trade
            // their identities instead of letting them cross back through the centre.
            eye.reverse(); vel.reverse(); last.reverse()
            theta -= .pi
        }
        override = [nil, nil]
        announce(name)
        let direct = reduced || name == .listening || name == .failing
        if !direct { // change expression behind closed lids
            if let previous { heldPose = pose(previous) }
            behavior = nil
            blink(hold: 45)
            at(80) { $0.apply(name) }
        } else { apply(name) }
    }

    private func apply(_ name: SignatureEyeState, silent: Bool = false) {
        behavior = name
        enterBehavior(name)
        if !silent && !reduced { fs.v += 0.45 } // every state change is acknowledged
        if let (lo, hi) = blinkRange(name) { nextBlink = t + range(lo, hi) }
    }

    private func step(_ dt: Double) {
        t += dt * 1000
        while let job = queue.first, job.at <= t {
            queue.removeFirst()
            if job.epoch == nil || job.epoch == epoch { job.run(self) }
        }
        add = Offsets()
        shake = 0

        let b = behavior
        if let b {
            if !reduced || b == .loading { tickBehavior(b, dt) }
            if behavior != b { return } // the tick handed over to a pending state
            if let (lo, hi) = blinkRange(b), t >= nextBlink, !reduced {
                blink()
                if chance(0.16) { at(230) { $0.blink(hold: 20) } }
                nextBlink = t + range(lo, hi)
            }
        }
        if reduced { gx.target = 0; gy.target = 0 }

        let base = b.map(pose) ?? heldPose
        for i in 0..<2 {
            let p = override[i] ?? base, e = eye[i], a = add.eye[i]
            e.h.target = p.h + add.h + a.h
            e.w.target = (p.dot ? p.h / geometry.ratio : p.w) + add.w + a.w
            e.lid.target = geometry.brow * p.brow + p.lid + add.lid + a.lid
            e.slant.target = p.slant
            e.tilt.target = p.tilt + add.tilt
            e.dy.target = a.dy
            e.round.target = (p.round ?? geometry.round) + add.round
            e.open.target = openTarget[i]
            e.open.omega = openRate[e.open.target < e.open.x ? 0 : 1]
            for spring in e.all { spring.step(dt) }
        }
        let g = override[0] ?? base
        fy.target = g.fy + add.fy; dim.target = g.dim; fr.target = add.fr; fs.target = 1 + add.fs
        orbit.target = b == .loading && !reduced ? 1 : 0
        for spring in global { spring.step(dt) }
    }

    // MARK: Projection

    private func build(_ optical: SignatureEyeOptical) -> SignatureEyeFrame {
        let micro = optical == .micro
        // Optical sizing: under ~20 pt a slanted lid turns to mush and thin pills
        // vanish, so small views get heavier eyes, calmer lids and no smear.
        let weight = micro ? 1.2 : 1.0, slantK = micro ? 0.6 : 1.0, gazeK = micro ? 0.6 : 1.0
        let geo = geometry
        let gazeX = gx.x, gazeY = gy.x, orbiting = clamp(orbit.x, 0, 1)
        let roll = (fr.x * .pi) / 180, scale = fs.x
        // The eyes sit on an invisible ball. Turning it slides them to its edge,
        // where they thin to nothing, pass behind and return from the far side.
        let ball = unit * (micro ? 0.78 : 1.05)
        let rest = asin(clamp((geo.gap * unit) / (2 * ball), -0.95, 0.95))
        let floor = 0.6 * unit, diving = dive.x > 0.002 // the edge a dive goes under
        var out = SignatureEyeFrame()
        for i in 0..<2 {
            let s = i == 1 ? 1.0 : -1.0, e = eye[i]
            let open = clamp(e.open.x, 0, 1.08)
            let bearing = s * rest + yaw.x, facing = cos(bearing)
            let turned = clamp(facing / cos(rest), 0, 1.25) // 1 at rest, 0 at the edge
            if facing <= 0.03 { continue }
            let toward = gazeX * s // > 0: this eye is on the side being looked at, so it turns away from the viewer
            let fore = lerp(1 - 0.15 * max(0, toward) * gazeK + 0.03 * max(0, -toward) * gazeK, 1, orbiting)
            let depth = lerp(1, 1 + s * 0.14 * sin(theta), orbiting) // the lower dot passes in front
            let h = unit * max(0.04, e.h.x) * (0.07 + 0.93 * open) * (1 - 0.05 * abs(gazeY) * gazeK) * depth * lerp(0.9, 1, min(1, turned))
            let w = unit * geo.ratio * max(0.05, e.w.x) * weight * (1 + 0.16 * (1 - open)) * fore * depth * turned
            let r = (min(w, h) / 2) * clamp(e.round.x, 0, 1)
            let rho = min(r, 0.2 * w, h / 2 - 0.01) // lid corners are tighter than the base corners
            // At lid 0 the line only touches the outline, so the brow enters without a jump.
            let lid = clamp(e.lid.x, 0, 0.9)
            let slope = tan((geo.slant * e.slant.x * slantK * .pi) / 180)
            let top = -h / 2 - abs(slope) * (w / 2) + lid * (h + abs(slope) * w) + rho * (1 + slope * slope).squareRoot()
            let inner = clip(contour(w - 2 * rho, h - 2 * rho, r - rho)) { $0.y - (top - slope * $0.x * s) }
            let pts = inflate(inner.count >= 3 ? inner : contour(0.02, 0.02, 0.01), rho)

            var cx = ball * sin(bearing) * (1 - 0.1 * gazeX * gazeX * gazeK) + gazeX * 30 * gazeK
            var cy = gazeY * 20 * gazeK + e.dy.x * unit + 0.1 * unit * e.h.x * (1 - open) + dive.x * unit // lids meet below centre
            let radius = (geo.gap * unit) / 2
            cx = lerp(cx, s * cos(theta) * radius, orbiting)
            cy = lerp(cy, s * sin(theta) * radius * 0.6, orbiting)
            cx += (fx.x + shake) * unit; cy += fy.x * unit
            let fcx = (cx * cos(roll) - cy * sin(roll)) * scale, fcy = (cx * sin(roll) + cy * cos(roll)) * scale
            out.centres[i] = Pt(x: fcx, y: fcy)

            let angle = ((s * geo.tilt * e.tilt.x * .pi) / 180) + roll
            let ca = cos(angle), sa = sin(angle)
            let speed = hypot(vel[i].x, vel[i].y)
            let stretch = micro ? 1 : 1 + clamp(speed * 0.00035, 0, 0.3) // smear along the direction of travel
            let ux = speed > 1 ? vel[i].x / speed : 1, uy = speed > 1 ? vel[i].y / speed : 0
            let squeeze = 1 / stretch.squareRoot()
            var placed = pts.map { p -> Pt in
                let x = (p.x * ca - p.y * sa) * scale, y = (p.x * sa + p.y * ca) * scale
                let along = x * ux + y * uy, across = -x * uy + y * ux
                return Pt(x: fcx + along * stretch * ux - across * squeeze * uy, y: fcy + along * stretch * uy + across * squeeze * ux)
            }
            if diving { placed = clip(placed) { floor - $0.y } }
            if placed.count >= 3 { out.outlines[i] = placed }
        }
        out.alpha = (0..<2).map { clamp(dim.x + add.eye[$0].alpha, 0.05, 1) }
        return out
    }

    private func render(_ dt: Double) {
        frames = [build(.display), build(.micro)]
        for i in 0..<2 {
            // An eye that went behind the ball reappears elsewhere: that is not travel.
            guard let c = frames[0].centres[i] else { last[i] = nil; vel[i] = Pt(x: 0, y: 0); continue }
            if let prev = last[i] {
                vel[i].x = lerp(vel[i].x, (c.x - prev.x) / dt, 0.5)
                vel[i].y = lerp(vel[i].y, (c.y - prev.y) / dt, 0.5)
            }
            last[i] = c
        }
    }
}
