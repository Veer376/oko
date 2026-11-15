import Foundation

// The eye rig: the product's mark and its state interface.
//
// This is a line-for-line port of Design/eyes/engine.js, which is where the
// motion is designed and reviewed. The two are kept identical on purpose:
// SignatureEyesParityTests replays frames exported from the JavaScript rig and
// fails if this file drifts. Change the behaviour there first, then here.
//
// At notch size one eye is about 7 x 14 pt, so an eye changes shape class
// instead of only its lid: pill, round, slit, dot, arc, chevron. Each eye is a
// thick curve (a spine with round ends), so every shape morphs into every other.
//
// Layering per simulated step (1/120 s, seeded, replayable):
//   state pose -> act or gesture override -> offsets -> springs -> projection
// A state never writes geometry directly; it moves spring targets, so any
// interruption continues from the current pose.

public enum SignatureEyeState: String, CaseIterable, Sendable {
    case idle, sleep, perk, listening, transcribing, loading, working, speaking, access, question, stopping, drowsy, failing
}

/// What the hands are doing while working. The running tool picks one; with no tool it thinks.
public enum SignatureEyeGesture: String, CaseIterable, Sendable {
    case think, read, search, type, point, write, run, compare
}

/// Things that happen once: an outcome or an acknowledgement, played over the current state.
public enum SignatureEyeAct: String, CaseIterable, Sendable {
    case wake, done, interrupted, approved, denied, lookDown, steer, found
}

/// The two signals. Amber means the user is needed, red means a real failure.
public enum SignatureEyeSignal: String, CaseIterable, Sendable { case attention, failure }

/// Under about 20 points the eyes are drawn heavier, with flatter lids.
public enum SignatureEyeOptical: Sendable { case display, micro }

public struct SignatureEyeGeometry: Equatable, Sendable {
    public var ratio, gap, tilt, slant: Double
    public init(ratio: Double = IslandDesignTokens.eyeRatio, gap: Double = IslandDesignTokens.eyeGap,
                tilt: Double = IslandDesignTokens.eyeTilt, slant: Double = IslandDesignTokens.eyeSlant) {
        self.ratio = ratio; self.gap = gap; self.tilt = tilt; self.slant = slant
    }
}

public struct SignatureEyePoint: Equatable, Sendable { public var x, y: Double }

/// One closed piece of an eye's outline. A round loop is drawn as a curve
/// through the midpoints of its points; the others are straight polygons.
public struct SignatureEyeLoop: Equatable, Sendable {
    public var points: [SignatureEyePoint]
    public var round: Bool
}

/// One eye of a drawn instant: fill every loop with the nonzero rule, at
/// `alpha`, seen through `window` (the lid's clip) when there is one.
public struct SignatureEyeShape: Equatable, Sendable {
    public var loops: [SignatureEyeLoop]
    public var alpha: Double
    public var window: [SignatureEyePoint]?
}

/// A small mark that is not an eye: the z of a doze, as an open stroke.
public struct SignatureEyeMark: Equatable, Sendable {
    public var points: [SignatureEyePoint]
    public var width, alpha: Double
}

/// One drawn instant, in rig units: a resting eye is 100 units tall and the
/// pair is centred on the origin. A nil eye is hidden.
public struct SignatureEyeFrame: Sendable {
    public var eyes: [SignatureEyeShape?] = [nil, nil]
    public var marks: [SignatureEyeMark] = []
}

/// One stop of the signal light's gradient: `at` runs 0...1 down the light's
/// axis; the colour is 0...255 per channel.
public struct SignatureEyeLightStop: Equatable, Sendable { public var at, red, green, blue: Double }

private let step120 = 1.0 / 120
private let unit = 100.0
private let tau = 2 * Double.pi
/// The geometry the shapes are written for (Design/tokens.json, signature.eye).
private enum Rest { static let ratio = 0.43, gap = 0.92, tilt = 3.0 }

private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }
private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func easeInOut(_ u: Double) -> Double { u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2 }
private func smooth(_ value: Double) -> Double { let u = clamp(value, 0, 1); return u * u * (3 - 2 * u) }
/// Envelope that rises over `edge` seconds after `from` and falls before `to`.
private func span(_ s: Double, _ from: Double, _ to: Double, _ edge: Double = 0.12) -> Double {
    smooth((s - from) / edge) * (1 - smooth((s - (to - edge)) / edge))
}

// Signal colour is light behind the eyes, not paint on them: one slow field of
// colour fixed to the notch and seen through both eyes, so an eye that moves,
// hops or looks down passes through it. Each signal stays inside one hue family.
private typealias RGB = (Double, Double, Double)
private func blend(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (lerp(a.0, b.0, t), lerp(a.1, b.1, t), lerp(a.2, b.2, t)) }
private let ink: RGB = (244, 243, 238)
private enum Light {
    static let top = -1.3 * unit, bottom = 1.3 * unit, band = 0.9 * unit, lean = 16 * Double.pi / 180, reach = 0.8 * unit
}
/// `colors` repeat down the field one band apart. `drift` is bands per second, negative rises.
private struct Tone { let colors: [RGB], drift: Double, rises: Bool }
private func palette(_ signal: SignatureEyeSignal) -> Tone {
    switch signal {
    case .attention: Tone(colors: [(255, 224, 143), (245, 176, 76), (255, 139, 74), (245, 176, 76)], drift: -0.4, rises: true)
    case .failure: Tone(colors: [(255, 164, 140), (255, 90, 98), (238, 68, 104), (255, 90, 98)], drift: 0.22, rises: false)
    }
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
/// voice; given one (capture or playback, 0...1) the same events come from that.
private struct Voice {
    struct Out { var env = 0.0, speaking = false, syllable = false, stressed = false, phraseEnd = false, phraseStart = false }
    var clock = 0.0, env = 0.0, speaking = false, until = 0.25, nextSyllable = 0.0, attackUntil = 0.0, peak = 0.0
    var silence = 0.0, previous = 0.0
    mutating func reset() { self = Voice() }
    mutating func step(_ dt: Double, level: Double?, _ rng: inout Seeded) -> Out {
        var out = Out()
        clock += dt
        if let level {
            silence = level > (speaking ? 0.05 : 0.12) ? 0 : silence + dt
            if !speaking && silence == 0 { speaking = true; out.phraseStart = true }
            else if speaking && silence > 0.35 { speaking = false; out.phraseEnd = true }
            if speaking && level - previous > 0.1 && clock >= nextSyllable {
                out.syllable = true; out.stressed = level > 0.7; nextSyllable = clock + 0.12
            }
            previous = level
            env += (level - env) * (1 - exp(-dt / (level > env ? 0.022 : 0.11)))
            out.env = env; out.speaking = speaking
            return out
        }
        if clock >= until {
            speaking.toggle()
            if speaking { until = clock + 1.3 + rng.next() * (3.2 - 1.3); nextSyllable = clock; out.phraseStart = true }
            else { until = clock + 0.45 + rng.next() * (0.95 - 0.45); out.phraseEnd = true }
        }
        if speaking && clock >= nextSyllable {
            out.syllable = true
            out.stressed = rng.next() < 0.24
            peak = out.stressed ? 1 : 0.5 + rng.next() * (0.82 - 0.5)
            attackUntil = clock + 0.045
            nextSyllable = clock + 0.15 + rng.next() * (0.27 - 0.15)
        }
        let target = clock < attackUntil ? peak : 0
        env += (target - env) * (1 - exp(-dt / (target > env ? 0.022 : 0.11)))
        out.env = env; out.speaking = speaking
        return out
    }
}

private typealias Pt = SignatureEyePoint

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

// One eye. `rot`, `bend` and `dx` are mirrored between the two eyes:
// rot > 0 leans the top outward, bend > 0 points a tall eye's corner at the
// centre (or lifts a wide eye into an arch), dx > 0 moves outward.
private struct Pose {
    var h = 1.0, w = Rest.ratio, rot = Rest.tilt, bend = 0.0, kink = 0.0, lid = 0.0, slant = 0.0, dx = 0.0, dy = 0.0
}

/// The expressions. Each one is a different silhouette at 14 pt, not a
/// different lid on the same pill.
private enum Expression {
    static let neutral = Pose()
    static let wide = Pose(h: 1.16, w: 0.5, rot: 1)                              // alert, taking it in
    static let round = Pose(h: 0.76, w: 0.76, rot: 0)                            // open, receiving
    static let dot = Pose(h: 0.34, w: 0.34, rot: 0)                              // not a face right now: busy
    static let slit = Pose(h: 0.3, w: 0.58, rot: 0)                              // narrowed to the line being read
    static let closed = Pose(h: 0.09, w: 0.54, rot: 0)
    static let happy = Pose(h: 0.2, w: 0.68, rot: 0, bend: 0.44)                 // arches
    static let wince = Pose(h: 0.76, w: 0.2, rot: 0, bend: 0.44, kink: 1)        // > <
    static let sad = Pose(h: 0.84, rot: -14, lid: 0.2, slant: -0.6, dy: 0.1)     // tops fall inward
    static let fierce = Pose(h: 0.96, rot: 8, lid: 0.3, slant: 1)                // the signature frown, as a visit
    static let pause = Pose(h: 0.94, w: 0.36, rot: 0)                            // two upright bars: stopped
    static let startled = Pose(h: 1.22, w: 0.52, rot: 0)
}
private func pair(_ pose: Pose) -> [Pose?] { [pose, pose] }

private final class EyeSprings {
    let h = Spring(1, 21, 0.55), w: Spring, rot: Spring, bend = Spring(0, 19, 0.7), kink = Spring(0, 19, 1)
    let lid = Spring(0, 14, 1), slant = Spring(0, 10, 0.9), dx = Spring(0, 16, 0.65), dy = Spring(0, 16, 0.65), open = Spring(1, 24, 1)
    init(_ geometry: SignatureEyeGeometry) { w = Spring(geometry.ratio, 21, 0.55); rot = Spring(geometry.tilt, 12, 0.7) }
    var all: [Spring] { [h, w, rot, bend, kink, lid, slant, dx, dy, open] }
}

private struct Offsets {
    struct Eye { var h = 0.0, w = 0.0, rot = 0.0, bend = 0.0, lid = 0.0, dx = 0.0, dy = 0.0, alpha = 0.0 }
    var h = 0.0, w = 0.0, rot = 0.0, lid = 0.0, slant = 0.0, px = 0.0, py = 0.0, roll = 0.0, scale = 0.0, gap = 0.0, dim = 0.0
    var eye = [Eye(), Eye()]
}

/// What a gesture, an act or an idle bit remembers while it plays.
private final class Beat {
    let start: Double
    var done = Set<String>()
    var dir = 0.0, side = 0.0, flip = 0.0, next = 0.0, from = 0.0, ping = 0.0, until = 0.0
    var i = 0, line = 0, count = 0
    var phase = "aim", aimed = false
    var index: Int?, lean: Double?
    init(start: Double) { self.start = start }
    func once(_ key: String, _ body: () -> Void) { if done.insert(key).inserted { body() } }
}

private enum IdleBit: CaseIterable { case focus, doubt, around, stretch, tilt }

private struct Doze {
    enum Phase { case heavy, going, gone, jolt }
    var phase = Phase.heavy, from = 0.0, wait = 1300.0, side = 0.0
    var done = Set<String>()
    mutating func once(_ key: String, _ body: () -> Void) { if done.insert(key).inserted { body() } }
}

public final class SignatureEyesEngine {
    public var geometry: SignatureEyeGeometry
    /// How far a glance may travel; the wordmark keeps its eyes clear of the k.
    public var reach = 1.0
    /// Rest plays a small bit every several seconds.
    public var idleBits = true
    /// 0.25 for slow-motion review.
    public var rate = 1.0
    /// A failure recovers to idle on its own.
    public var autoRecover = true
    public var onState: ((SignatureEyeState) -> Void)?
    public var onAct: ((SignatureEyeAct?) -> Void)?
    public private(set) var state = SignatureEyeState.idle
    public private(set) var reduced = false
    public private(set) var tool: SignatureEyeGesture?
    public private(set) var signal: SignatureEyeSignal?
    /// The act playing over the state, if any.
    public var act: SignatureEyeAct? { playing?.name }
    /// Simulated milliseconds.
    public private(set) var t = 0.0

    private var rng: Seeded
    private var voice = Voice()
    private var level: Double?
    private var epoch = 0, entries = 0
    private var queue: [(at: Double, epoch: Int?, run: (SignatureEyesEngine) -> Void)] = []
    private let gx = Spring(0, 24, 0.8), gy = Spring(0, 24, 0.8), px = Spring(0, 16, 0.58), py = Spring(0, 16, 0.58)
    private let roll = Spring(0, 11, 0.7), scale = Spring(1, 18, 0.5), gap = Spring(1, 14, 0.8), dim = Spring(1, 7, 1)
    private let orbit = Spring(0, 12, 1), yaw = Spring(0, 11, 0.85), dive = Spring(0, 14, 0.75)
    private var global: [Spring] { [gx, gy, px, py, roll, scale, gap, dim, orbit, yaw, dive] }
    private var eye: [EyeSprings]
    private var openTarget = [1.0, 1.0], openRate = [46.0, 24.0] // lids close faster than they open
    private var add = Offsets()
    /// Offsets that skip the springs: fast periodic motion (keys, syllables, a shake) that a spring would smear.
    private var raw = Offsets()
    private var override: [Pose?] = [nil, nil]
    private var pointer = (x: 0.0, y: 0.0, at: -1e9, active: false)
    private var theta = 0.0, lean = 0.0, lag = 0.0
    private var shakeAt: Double?
    private var alerting = false
    private var zs: [Double] = []
    private var nextBlink = 0.0, nextGaze = 0.0, nextBit = 0.0, from = 0.0, cycle = 0.0, flip = 0.0, side = 0.0, orbFrom = 0.0
    private var down = false
    private var doze = Doze()
    private var work: (name: SignatureEyeGesture, beat: Beat)?
    private var playing: (name: SignatureEyeAct, beat: Beat)?
    private var bit: (name: IdleBit, beat: Beat)?
    private var field = (phase: 0.0, levels: [Spring(0, 8, 1), Spring(0, 8, 1)])
    private var frames: [SignatureEyeFrame] = [SignatureEyeFrame(), SignatureEyeFrame()]
    private var clock: TimeInterval?
    private var carry = 0.0

    public init(seed: UInt32 = 7, geometry: SignatureEyeGeometry = SignatureEyeGeometry()) {
        self.geometry = geometry
        rng = Seeded(a: seed)
        eye = [EyeSprings(geometry), EyeSprings(geometry)]
        apply(.idle, silent: true)
        render() // drawable before the first step
    }

    // MARK: Public surface

    public func setState(_ name: SignatureEyeState) {
        if name == state && name != .failing && playing == nil { return } // a failure can be struck again
        enter(name)
    }

    /// Play a one-shot act over the current state.
    public func play(_ name: SignatureEyeAct) {
        let then = Self.leaves(name)
        if reduced { if let then { setState(then) }; return }
        endAct(); settle()
        if let then, then != state { // the act plays over the state it leaves behind
            epoch += 1; exitBehavior(state); override = [nil, nil]; alerting = false
            apply(then, silent: true)
        }
        let beat = Beat(start: t)
        playing = (name, beat)
        bit = nil
        enterAct(name)
        pop(0.45)
        onAct?(name)
    }

    /// The running tool, or nil. Working picks its gesture from it.
    public func setTool(_ name: SignatureEyeGesture?) { tool = name }
    /// Light the eyes for something the state does not say itself: a warning
    /// beside an otherwise calm state. It wins over the state's own signal.
    public func setSignal(_ name: SignatureEyeSignal?) { signal = name }
    /// A real 0...1 level from capture or playback, or nil to use the stand-in voice.
    public func setLevel(_ level: Double?) { self.level = level.map { clamp($0, 0, 1) } }
    public func setPointer(x: Double, y: Double) { pointer = (clamp(x, -1, 1), clamp(y, -1, 1), t, true) }
    public func clearPointer() { pointer.active = false }
    public func poke() { blink(hold: 70, depth: 0.22); scale.v -= 1.5 }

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
        render()
    }

    /// Deterministic review and tests: advance exact simulated time.
    public func advance(_ seconds: Double) {
        var left = seconds
        while left > 1e-9 { step(min(step120, left)); left -= step120 }
        render()
    }

    public func frame(_ optical: SignatureEyeOptical) -> SignatureEyeFrame { frames[optical == .display ? 0 : 1] }

    /// The line the signal light runs along, in rig units.
    public static let lightAxis: (from: SignatureEyePoint, to: SignatureEyePoint) = (
        Pt(x: Light.top * sin(Light.lean), y: Light.top * cos(Light.lean)),
        Pt(x: Light.bottom * sin(Light.lean), y: Light.bottom * cos(Light.lean)))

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
        let far = hypot(x * reach - gx.target, y * reach - gy.target) > 0.5
        gx.target = x * reach; gy.target = y * reach
        if mayBlink && far && chance(0.4) { blink(hold: 15) }
    }

    private func blink(hold: Double = 40, depth: Double = 0, slow: Bool = false) {
        if reduced { return }
        openTarget = [depth, depth]
        openRate = slow ? [15, 8] : [46, 24]
        at((slow ? 150 : 65) + hold, scoped: false) { $0.openTarget = [1, 1] }
        if slow { at(900 + hold, scoped: false) { $0.openRate = [46, 24] } }
    }

    /// One z, drifting up from a doze.
    private func z() { if !reduced { zs.append(t) } }
    private func hop(_ k: Double) { if !reduced { py.v -= k } }
    private func nod(_ k: Double) { if !reduced { py.v += k } }
    private func pop(_ k: Double) { if !reduced { scale.v += k } }

    /// The jump that asks for you: up, wide and round for a moment.
    private func alert() {
        if reduced { return }
        alerting = true; override = pair(Expression.round); hop(1.7); pop(0.9); look(0, 0, false)
        at(300) { $0.alerting = false; $0.override = [nil, nil] }
    }

    /// A gesture can be cut off anywhere: unwind a turn the short way and surface from a dive.
    private func settle() {
        yaw.x = atan2(sin(yaw.x), cos(yaw.x)); yaw.target = 0
        dive.target = 0
    }

    /// The voice the eyes react to: the real level when the host has it.
    private func hear(_ dt: Double) -> Voice.Out { voice.step(dt, level: level, &rng) }

    private func playBit(_ name: IdleBit) { if state == .idle { bit = (name, Beat(start: t)) } }

    // MARK: Working gestures
    // Each loops until the tool changes, and each has its own silhouette and its
    // own path through space, so two tools never look alike.

    private func gesture(_ name: SignatureEyeGesture) {
        settle(); override = [nil, nil]
        let w = Beat(start: t)
        work = (name, w)
        switch name {
        case .think: w.dir = sign(); w.flip = t + range(2200, 3400)
        case .read: w.i = 0; w.line = 0; w.next = t + 120
        case .search: w.side = sign(); w.from = t; w.ping = range(0.3, 0.8)
        case .type, .write: w.from = t
        case .point: w.phase = "aim"; w.until = t; w.count = 0
        case .run: w.from = t; w.dir = sign()
        case .compare: break
        }
    }

    private func tick(_ name: SignatureEyeGesture, _ w: Beat, _ s: Double) {
        switch name {
        case .think: // No tool: looking up and away, one eye smaller, changing its mind now and then.
            let near = Pose(h: 1.04, w: 0.45, rot: 2), far = Pose(h: 0.78, w: 0.38, rot: 2)
            override = w.dir > 0 ? [far, near] : [near, far]
            look(w.dir * 0.62, -0.78, false)
            add.roll += w.dir * 8 + 2 * sin((t / 1000) * (tau / 3.1))
            add.py -= 0.05
            if t >= w.flip { w.dir = -w.dir; w.flip = t + range(2200, 3400); blink(hold: 30); nod(0.5) }

        case .read: // Slits that travel a line in fixations, snap back, and drop to the next line.
            override = pair(Expression.slit)
            add.py += -0.08 + 0.09 * Double(w.line % 3)
            if t < w.next { return }
            let stops = [-1, -0.36, 0.3, 1]
            if w.i < stops.count {
                look(stops[w.i] + range(-0.05, 0.05), 0, false)
                w.next = t + range(170, 250); w.i += 1
            } else {
                w.i = 1; w.line += 1
                look(stops[0], 0, false); blink(hold: 12) // the blink hides the return sweep
                w.next = t + range(260, 340)
            }

        case .search: // One eye shut, the other wide: a lens passed slowly over the ground.
            let lens = Pose(h: 0.9, w: 0.9, rot: 0), shut = Pose(h: 0.1, w: 0.5, rot: 0, dy: 0.04)
            override = w.side > 0 ? [shut, lens] : [lens, shut]
            let u = (t - w.from) / 1500
            look(w.side * lerp(-0.95, 0.95, easeInOut(clamp(u, 0, 1))), 0.1, false)
            add.roll += w.side * 5
            if u > w.ping { w.once("ping") { pop(0.7) } } // something caught its eye
            if u >= 1.12 { w.side = -w.side; w.from = t; w.ping = range(0.3, 0.8); w.done = []; blink(hold: 10) }

        case .type: // The eyes become the prompt: a chevron and a cursor.
            let c = (t - w.from) / 1000, typing = c < 1.05
            override = [Pose(h: 0.62, w: 0.19, rot: 0, bend: 0.72, kink: 1), Pose(h: 0.17, w: 0.5, rot: 0, dy: 0.3)]
            look(0, 0, false)
            if typing { raw.eye[1].dx += 0.05 * (c / 0.15).rounded(.down) }                              // one character at a time
            else if (c - 1.05).truncatingRemainder(dividingBy: 0.5) > 0.28 { add.eye[1].alpha -= 1 }     // a hard blink, like a real cursor
            if !typing { w.once("return") { nod(0.6); pop(0.5) } }
            if c > 2.4 { w.from = t; w.done = [] }

        case .point: // Moves to a place and presses it. Every few presses it goes under, into the window it is driving.
            if w.phase == "under" {
                let u = (t - w.from) / 1000
                if u > 0.1 { w.once("sink") { dive.target = 1.4 } }
                if u > 0.9 { w.once("peek") { dive.target = 0.62; look(-0.6, 0, false) } }
                if u > 1.3 { w.once("right") { look(0.6, 0, false) } }
                if u > 1.7 { w.once("rise") { dive.target = 0; look(0, 0, false) } }
                if u > 2.2 { w.phase = "aim"; w.until = t; w.done = [] }
                return
            }
            if w.phase == "press" {
                let u = (t - w.from) / 1000, press = span(u, 0, 0.16, 0.04)
                raw.h -= 0.42 * press; raw.w += 0.14 * press; raw.py += 0.12 * press
                if u > 0.16 { w.once("release") { pop(0.8) } }
                if u > 0.5 { w.phase = "aim"; w.until = t; w.done = [] }
                return
            }
            if t >= w.until && !w.aimed { // travel to a new place
                look(sign() * range(0.4, 1), range(-0.5, 0.8), false)
                w.aimed = true; w.until = t + range(380, 520)
            } else if t >= w.until {
                w.aimed = false; w.count += 1; w.from = t
                if w.count % 3 == 0 { w.phase = "under"; hop(0.7) } else { w.phase = "press" }
            }

        case .write: // Tilted like a hand holding a pen, drawing loops along a line.
            let u = (t - w.from) / 1700
            override = pair(Pose(h: 0.78, w: 0.42, rot: 0))
            add.roll += 13
            look(lerp(-0.8, 0.8, clamp(u, 0, 1)), 0.4, false)
            let inked = span(u, 0, 1, 0.08)
            raw.px += 0.17 * cos(tau * 3.1 * s) * inked; raw.py += 0.17 * sin(tau * 3.1 * s) * inked
            if u >= 1.1 { w.from = t; blink(hold: 10) }

        case .run: // Something is running. It winds up and goes all the way round, then holds the frown.
            let u = (t - w.from) / 1000, wind = 0.2, spin = 1.1
            override = pair(Expression.fierce)
            if u < wind + spin {
                yaw.x = w.dir * (u < wind ? -0.22 * sin((u / wind) * (.pi / 2)) : lerp(-0.22, tau, (1 - cos(((u - wind) / spin) * .pi)) / 2))
                yaw.target = yaw.x; yaw.v = 0
            } else { w.once("land") { yaw.x = 0; yaw.target = 0; px.v += w.dir * 0.55 } }
            if u > 2.5 { w.from = t; w.dir = sign(); w.done = [] }

        case .compare: // Weighing two things: the eyes are the two pans of a scale.
            let side = Int((s / 0.6).rounded(.down)) % 2 != 0 ? 1.0 : -1.0
            look(side * 0.85, 0, false)
            add.eye[side > 0 ? 1 : 0].dy -= 0.24; add.eye[side > 0 ? 0 : 1].dy += 0.24
            add.roll += side * 5
        }
    }

    // MARK: One-shot acts
    // An act plays over the current state and returns true when finished;
    // `leaves` names the state it leaves behind.

    private static func leaves(_ name: SignatureEyeAct) -> SignatureEyeState? {
        switch name {
        case .wake, .done, .interrupted: .idle
        case .approved, .denied, .lookDown, .steer, .found: nil
        }
    }

    private func enterAct(_ name: SignatureEyeAct) {
        switch name {
        case .wake: override = pair(Expression.closed); look(0, 0, false)
        case .interrupted: override = pair(Expression.pause); look(0, 0, false); hop(0.6); settle()
        default: break
        }
    }

    private func tick(_ name: SignatureEyeAct, _ w: Beat, _ s: Double) -> Bool {
        switch name {
        case .wake: // Closed, a failed try, then it is suddenly here: wide, a double blink, a look to each side, and it finds you.
            if s < 0.5 { add.py += 0.1 }
            if s > 0.14 { w.once("try") { override = pair(Pose(h: 0.3, w: 0.52, rot: 0)) } }
            if s > 0.32 { w.once("fall") { override = pair(Expression.closed) } }
            if s > 0.52 { w.once("open") { override = pair(Pose(h: 1.24, w: 0.54, rot: 0)); hop(1.6); pop(0.9) } }
            if s > 0.98 { w.once("b1") { blink(hold: 12) } }
            if s > 1.2 { w.once("b2") { blink(hold: 12) } }
            if s > 1.3 { w.once("ease") { override = [nil, nil]; look(-0.85, 0, false) } }
            if s > 1.72 { w.once("right") { look(0.85, -0.05, false) } }
            if s > 2.14 { w.once("you") { look(0, 0, false); nod(0.8); pop(0.5) } }
            return s >= 2.5

        case .done: // Finished. A crouch, a jump, and the eyes smile on the way up.
            let crouch = span(s, 0, 0.14, 0.05)
            raw.py += 0.1 * crouch; raw.h -= 0.18 * crouch
            if s > 0.13 { w.once("up") { override = pair(Expression.happy); hop(1.9); look(0, 0, false) } }
            if s > 0.95 { w.once("land") { override = [nil, nil]; blink(hold: 25) } }
            return s >= 1.35

        case .interrupted: // You stopped it. Not a failure and not red: two upright bars, dead still, then back to you.
            add.gap -= 0.07 * span(s, 0, 1.0, 0.1); add.dim -= 0.2 * span(s, 0, 1.0, 0.1)
            if s > 1.0 { w.once("back") { override = [nil, nil]; blink(hold: 110, slow: true) } }
            return s >= 1.7

        case .approved: // Allowed: two quick nods, smiling through them, straight back to work.
            override = s < 0.62 ? pair(Expression.happy) : [nil, nil]
            raw.py += 0.24 * max(0, sin(tau * (s / 0.34))) * (s < 0.68 ? 1 : 0)
            return s >= 0.85

        case .denied: // Not now: a small shake with lowered eyes. It accepts it and moves on.
            override = s < 0.7 ? pair(Pose(h: 0.6, w: 0.46, rot: 0, dy: 0.08)) : [nil, nil]
            raw.px += 0.24 * sin(tau * 3.6 * s) * exp(-s / 0.3)
            return s >= 0.95

        case .lookDown: // It leans over the edge of the notch and looks down at the Mac: at what it just placed, opened or changed.
            w.once("lift") { hop(0.45) }
            if s > 0.1 { w.once("down") { look(-0.3, 1.1, false) } }
            add.py += 0.1 * span(s, 0.1, 1.05, 0.16)
            if s > 0.58 { w.once("across") { look(0.3, 1.1, false) } }
            if s > 1.05 { w.once("up") { look(0, 0, false); hop(0.8); blink(hold: 20) } }
            return s >= 1.5

        case .steer: // A new instruction arrived mid-task: a double-take at it, a nod, back to work.
            w.once("see") { look(-0.5, 0.8, false); override = pair(Expression.round); pop(0.8) }
            if s > 0.42 { w.once("nod") { override = [nil, nil]; nod(1.1) } }
            if s > 0.8 { w.once("back") { look(0, 0, false) } }
            return s >= 1.0

        case .found: // Found it: one bright wide moment in the middle of the work.
            w.once("pop") { override = pair(Expression.round); hop(1.1); pop(1) }
            if s > 0.5 { w.once("b") { override = [nil, nil]; blink(hold: 10) } }
            return s >= 0.8
        }
    }

    /// Small things idle does between glances, so rest is alive without being busy.
    private func tick(_ name: IdleBit, _ w: Beat, _ s: Double) -> Bool {
        switch name {
        case .focus:
            let k = span(s, 0, 1.2, 0.16); add.lid += 0.3 * k; add.slant += k; add.rot += 5 * k
            return s >= 1.2
        case .doubt:
            if w.index == nil { w.index = sign() > 0 ? 1 : 0 }
            let k = span(s, 0, 1.3, 0.16), i = w.index ?? 0
            add.eye[i].h -= 0.5 * k; add.eye[i].w += 0.08 * k; add.eye[1 - i].h += 0.1 * k; add.roll += (i == 1 ? -7 : 7) * k
            return s >= 1.3
        case .around:
            w.once("l") { look(-0.85, -0.05) }
            if s > 0.7 { w.once("r") { look(0.85, -0.05) } }
            if s > 1.4 { w.once("c") { look(0, 0) } }
            return s >= 1.7
        case .stretch:
            let k = span(s, 0, 0.7, 0.2); add.h += 0.2 * k; add.w -= 0.04 * k; add.py -= 0.06 * k
            if s > 0.7 { w.once("b") { blink(hold: 60) } }
            return s >= 1.0
        case .tilt:
            if w.lean == nil { w.lean = sign() }
            add.roll += (w.lean ?? 1) * 10 * span(s, 0, 1.4, 0.3)
            return s >= 1.4
        }
    }

    // MARK: States

    private func pose(_ name: SignatureEyeState) -> [Pose?] {
        switch name {
        case .idle, .working, .question, .drowsy: pair(Expression.neutral)
        case .sleep: pair(Expression.closed)
        case .perk: pair(Pose(h: 0.44, w: 0.44, rot: 0))
        case .listening: pair(Expression.round)
        case .transcribing, .loading: pair(Expression.dot)
        case .speaking: pair(Pose(h: 0.92, w: 0.45, rot: 2))
        case .access: pair(Expression.wide)
        case .stopping: pair(Expression.pause)
        case .failing: [Pose(h: 0.84, rot: -14, lid: 0.2, slant: -0.6, dy: 0.15), Expression.sad]
        }
    }

    private func blinkRange(_ name: SignatureEyeState) -> (Double, Double)? {
        switch name {
        case .idle: (2600, 6200)
        case .listening: (5200, 9000)
        case .working: (5200, 9500)
        case .speaking: (3800, 7000)
        case .access, .question: (4200, 7600)
        case .sleep, .perk, .transcribing, .loading, .stopping, .drowsy, .failing: nil
        }
    }

    private func ownSignal(_ name: SignatureEyeState) -> SignatureEyeSignal? {
        switch name {
        case .access, .question: .attention
        case .failing: .failure
        default: nil
        }
    }

    private func brightness(_ name: SignatureEyeState) -> Double {
        switch name {
        case .sleep: 0.5
        case .failing: 0.66
        default: 1
        }
    }

    private func enterBehavior(_ name: SignatureEyeState) {
        switch name {
        case .idle: // Rest. Whole eyes, uneven blinks, glances, the pointer, and one small bit every several seconds.
            nextGaze = t + range(900, 2200); nextBit = t + range(3800, 6500); bit = nil
        case .sleep: break
        case .perk: from = t; look(0, 0, false)
        case .listening: voice.reset(); lean = 0; hop(0.8); look(0, 0, false)
        case .transcribing, .stopping: look(0, 0, false)
        case .loading: orbFrom = t + 160; theta = 0; look(0, 0, false)
        case .working: gesture(tool ?? .think)
        case .speaking: voice.reset(); lag = 0; look(0, 0, false)
        case .access: alert(); cycle = t + 1100; down = false
        case .question: alert(); side = sign(); flip = t + range(3200, 4600)
        case .drowsy:
            doze = Doze(phase: .heavy, from: t, wait: 1300, side: sign())
            look(0, 0, false)
        case .failing: // A flinch, a wince, then the drop. One look back up at you.
            at(4400) { if $0.autoRecover { $0.setState(.idle) } }
            if reduced { return }
            override = pair(Expression.startled); hop(1.3); look(0, 0, false)
            at(120) { $0.override = pair(Expression.wince); $0.shakeAt = $0.t }
            at(700) { $0.override = [nil, Expression.wince]; $0.look(0, 0.5, false) } // the left eye gives up first
            at(820) { $0.override = [nil, nil] }
            at(1750) { $0.blink(hold: 150, slow: true) }
            at(2600) { $0.look(0, -0.25, false); $0.at(650) { $0.look(0, 0.45, false) } }
        }
    }

    private func tickBehavior(_ name: SignatureEyeState, _ dt: Double) {
        switch name {
        case .idle:
            let breath = sin((t / 1000) * (tau / 4.8))
            add.h += 0.02 * breath; add.py -= 0.008 * breath
            if let current = bit {
                if tick(current.name, current.beat, (t - current.beat.start) / 1000) { bit = nil; nextBit = t + range(4500, 8500) }
                return
            }
            if pointerFresh {
                look(pointer.x * 0.9, pointer.y * 0.8, false)
                nextGaze = t + range(1200, 2400)
            } else if t >= nextGaze {
                if chance(0.24) {
                    let x = sign() * range(0.5, 0.85), y = range(-0.3, 0.15)
                    look(x, y)
                    at(range(520, 950)) { $0.look(0, 0) }
                    nextGaze = t + range(2600, 5200)
                } else {
                    let x = range(-0.16, 0.16), y = range(-0.1, 0.08)
                    look(x, y, false)
                    nextGaze = t + range(1400, 3600)
                }
            }
            if idleBits && t >= nextBit {
                let all = IdleBit.allCases
                playBit(all[Int((rng.next() * Double(all.count)).rounded(.down))])
            }

        case .sleep: // Asleep: two lines, low and dim, breathing.
            let b = sin((t / 1000) * (tau / 5)); add.w += 0.05 * b; add.py += 0.1 + 0.02 * b

        case .perk: // The microphone is opening: the eyes close to a point and open like an aperture.
            let u = (t - from) / 1000, wide = 0.22 * smooth((u - 0.12) / 0.7)
            let pulse = 0.03 * sin(u * tau * 1.6)
            add.h += wide; add.w += wide; raw.h += pulse; raw.w += pulse
            add.py -= 0.03

        case .listening: // Round means receiving. The rounds open with your voice, lean in while you talk, and nod when you pause.
            let v = hear(dt)
            lean += ((v.speaking ? 1 : 0) - lean) * (1 - exp(-dt / 0.4))
            let swell = 0.2 * v.env + 0.04 * lean
            raw.h += swell; raw.w += swell
            add.gap += 0.12 * lean // they part as they open, so two rounds never merge into one
            add.py -= 0.04 + 0.05 * lean
            add.roll += 5 * sin((t / 1000) * (tau / 6.5))
            if v.phraseEnd { nod(1); if chance(0.6) { at(150) { $0.blink() } } }
            if pointerFresh { look(pointer.x * 0.25, pointer.y * 0.2, false) } else { look(0, 0, false) }

        case .transcribing: // Your words are being written down: two dots hopping in turn.
            for i in 0..<2 {
                let phase = ((t / 1000) * 2.5 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                let up = phase < 0.6 ? sin((phase / 0.6) * .pi) : 0
                let land = phase >= 0.6 && phase < 0.78 ? sin(((phase - 0.6) / 0.18) * .pi) : 0
                raw.eye[i].dy -= 0.46 * up; raw.eye[i].h += 0.12 * up - 0.12 * land; raw.eye[i].w += 0.14 * land
            }

        case .loading: // Connecting, preparing: the dots trade places once per beat.
            let beat = 0.8, u = max(0, (t - orbFrom) / 1000)
            let lap = (u / beat).rounded(.down), within = clamp((u - lap * beat) / 0.56, 0, 1)
            theta = (lap + easeInOut(within)) * .pi
            if within >= 1 { add.h += 0.2; add.w -= 0.12 } // the face is glimpsed between swaps

        case .working: // The running tool picks the gesture; with no tool it thinks.
            let want = tool ?? .think
            if work?.name != want { gesture(want) }
            if let current = work { tick(current.name, current.beat, (t - current.beat.start) / 1000) }

        case .speaking: // The eyes carry the voice: every syllable is a stretch, the right eye a beat behind the left.
            let v = hear(dt)
            lag += (v.env - lag) * (1 - exp(-dt / 0.03))
            raw.eye[0].h += 0.5 * v.env; raw.eye[1].h += 0.46 * lag; raw.eye[0].w -= 0.1 * v.env; raw.eye[1].w -= 0.09 * lag
            raw.py -= 0.05 * v.env
            add.roll += 2.4 * sin((t / 1000) * (tau / 3.7))
            if v.syllable && v.stressed { pop(0.4) }
            if v.phraseEnd { if chance(0.65) { blink() }; if chance(0.3) { look(sign() * 0.5, -0.2, false) } }
            if v.phraseStart { look(0, 0, false) }

        case .access: // It needs permission: it looks down at what it wants, and back up at you.
            add.gap -= 0.05
            if t >= cycle {
                down.toggle()
                if down { look(0, 0.95, false); cycle = t + range(800, 1050) }
                else { look(0, -0.1, false); hop(0.7); cycle = t + range(2200, 3000) }
            }
            if down { add.h -= 0.16; add.py += 0.06 }

        case .question: // It has a question: the tilted head with one eye larger, changing sides while it waits.
            let big = Pose(h: 1.14, w: 0.47, rot: 0), small = Pose(h: 0.78, w: 0.41, rot: 0)
            if !alerting { override = side > 0 ? [small, big] : [big, small] }
            add.roll -= side * 15 + 1.5 * sin((t / 1000) * (tau / 5.2))
            if t >= flip { side = -side; flip = t + range(3200, 4600); blink(hold: 25); hop(0.5) }
            if pointerFresh { look(pointer.x * 0.6, pointer.y * 0.5, false) } else { look(0, 0, false) }

        case .stopping: // Stop was pressed and it has not let go yet: the bars, pulsing.
            let k = 0.5 + 0.5 * sin((t / 1000) * tau * 1.3)
            for i in 0..<2 { add.eye[i].alpha -= 0.5 * k }

        case .drowsy:
            // Waiting on you for a long time, like someone asleep on a bus: heavy lids,
            // the head slides down and to one side, a z or two, then it jolts awake,
            // looks both ways, and pretends nothing happened. Then it starts again.
            let u = (t - doze.from) / 1000
            switch doze.phase {
            case .heavy: // still up, barely
                add.lid += 0.24; add.py += 0.03
                if u * 1000 >= doze.wait { doze.phase = .going; doze.from = t; doze.side = sign() }
            case .going: // the lids, then the whole head
                let k = smooth(u / 2)
                add.lid += 0.24 + 0.46 * k; add.py += 0.03 + 0.2 * k; add.roll += doze.side * 10 * k
                if u > 2 { doze.phase = .gone; doze.from = t; at(200) { $0.z() }; at(1150) { $0.z() } }
            case .gone: // asleep: two lines and a z
                let breath = sin(u * (tau / 2.6))
                override = pair(Expression.closed)
                add.py += 0.24 + 0.02 * breath; add.roll += doze.side * 10; add.w += 0.04 * breath; add.dim -= 0.25
                if u > 2.7 {
                    doze.phase = .jolt; doze.from = t; doze.done = []; zs = []
                    override = pair(Expression.startled); hop(1.9); pop(0.9)
                }
            case .jolt: // awake, all at once
                if u > 0.3 { doze.once("left") { look(-0.85, 0, false) } }
                if u > 0.62 { doze.once("right") { look(0.85, 0, false) } }
                if u > 0.96 { doze.once("you") { look(0, 0, false); override = [nil, nil]; blink(hold: 15) } }
                if u > 1.22 { doze.once("again") { blink(hold: 15) } }
                if u > 1.6 { doze.phase = .heavy; doze.from = t; doze.wait = range(2400, 3600) }
            }

        case .failing:
            if let began = shakeAt {
                let s = (t - began) / 1000
                if s < 0.6 { raw.px += 0.2 * sin(tau * 6 * s) * exp(-s / 0.2) } else { shakeAt = nil }
            }
            add.py += 0.12
        }
    }

    private func exitBehavior(_ name: SignatureEyeState) {
        switch name {
        case .loading: // the dots are identical: whichever is on the left becomes the left eye, and the rest of the swap eases out
            theta = atan2(sin(theta), cos(theta))
            if abs(theta) > .pi / 2 { eye.reverse(); theta -= (theta < 0 ? -1 : 1) * .pi }
        case .working: settle(); work = nil
        case .drowsy: zs = []
        case .failing: shakeAt = nil
        default: break
        }
    }

    // MARK: State machine

    private func endAct() { if playing != nil { playing = nil; override = [nil, nil]; settle() } }

    private func enter(_ name: SignatureEyeState) {
        let previous = state
        epoch += 1
        endAct()
        exitBehavior(previous)
        override = [nil, nil]; alerting = false
        apply(name)
    }

    private func apply(_ name: SignatureEyeState, silent: Bool = false) {
        state = name; entries += 1
        onState?(name)
        enterBehavior(name)
        if !silent { pop(0.45) } // every state change is acknowledged
        if let (lo, hi) = blinkRange(name) { nextBlink = t + range(lo, hi) }
    }

    private func step(_ dt: Double) {
        t += dt * 1000
        while let job = queue.first, job.at <= t {
            queue.removeFirst()
            if job.epoch == nil || job.epoch == epoch { job.run(self) }
        }
        if let born = zs.first, t - born >= 1900 { zs.removeFirst() }
        // The light eases in and out with the signal. While it arrives the field
        // runs ahead, so the colour sweeps through the eyes and then settles to a drift.
        let lit = signal ?? ownSignal(state)
        for (index, name) in SignatureEyeSignal.allCases.enumerated() {
            let level = field.levels[index], was = level.x, tone = palette(name)
            level.target = lit == name ? 1 : 0; level.step(dt)
            if !reduced { field.phase += tone.drift * clamp(level.x, 0, 1) * dt + (tone.drift < 0 ? -1 : 1) * 1.0 * max(0, level.x - was) }
        }
        add = Offsets(); raw = Offsets()

        let b = state
        if let act = playing {
            if tick(act.name, act.beat, (t - act.beat.start) / 1000) {
                playing = nil; override = [nil, nil]
                onAct?(nil)
                if Self.leaves(act.name) != nil { epoch += 1; enterBehavior(b) } // fresh timers for the state it left behind
            }
        } else if !reduced || b == .loading {
            let entered = entries
            tickBehavior(b, dt)
            if entries != entered { return }
            if let (lo, hi) = blinkRange(b), t >= nextBlink, !reduced {
                blink()
                if chance(0.16) { at(230) { $0.blink(hold: 20) } }
                nextBlink = t + range(lo, hi)
            }
        }
        if reduced { gx.target = 0; gy.target = 0 }

        let base = pose(b), wide = geometry.ratio / Rest.ratio, tilted = geometry.tilt / Rest.tilt
        for i in 0..<2 {
            let p = override[i] ?? base[i] ?? Expression.neutral, e = eye[i], a = add.eye[i]
            e.h.target = p.h + add.h + a.h
            e.w.target = p.w * wide + add.w + a.w
            e.rot.target = p.rot * tilted + add.rot + a.rot
            e.bend.target = p.bend + a.bend
            e.kink.target = p.kink
            e.lid.target = p.lid + add.lid + a.lid
            e.slant.target = p.slant + add.slant
            e.dx.target = p.dx + a.dx
            e.dy.target = p.dy + a.dy
            e.open.target = openTarget[i]
            e.open.omega = openRate[e.open.target < e.open.x ? 0 : 1]
            for spring in e.all { spring.step(dt) }
        }
        px.target = add.px; py.target = add.py; roll.target = add.roll
        scale.target = 1 + add.scale; gap.target = 1 + add.gap
        dim.target = (playing != nil ? 1 : brightness(b)) + add.dim
        orbit.target = b == .loading && !reduced && playing == nil ? 1 : 0
        if b != .loading { theta *= exp(-dt / 0.07) }
        for spring in global { spring.step(dt) }
    }

    // MARK: Projection

    private func build(_ optical: SignatureEyeOptical) -> SignatureEyeFrame {
        let micro = optical == .micro
        // Small views get heavier eyes and flatter lids; a slanted cut on a 7 pt eye is mush.
        let weight = micro ? 1.2 : 1.0, slantK = micro ? 0.5 : 1.0
        let geo = geometry
        let orbiting = clamp(orbit.x, 0, 1), scaled = scale.x
        let rolled = (roll.x * .pi) / 180, cr = cos(rolled), sr = sin(rolled)
        // The eyes are drawn on a ball. A glance turns the ball, so the eye on the
        // side being looked at slides to the rim and thins, the other crosses the
        // middle and fattens, and a look down flattens both against the bottom
        // edge. Turn it far enough and they pass behind and return from the far
        // side. At rest the ball does nothing: the mark is exactly the flat mark.
        // The ball grows with the spacing and turns less, so a wider mark (the
        // name) travels as far as the agent does and bends less on the way.
        let spread = geo.gap / Rest.gap
        let ball = unit * 0.95 * spread, rim = 0.97 * ball
        // A glance turns the ball and carries the eyes a little way with it.
        let turnX = (gx.x * (micro ? 0.4 : 0.432)) / spread + yaw.x, turnY = (gy.x * (micro ? 0.416 : 0.464)) / spread
        let slideX = gx.x * (micro ? 0.06 : 0.068) * unit, slideY = gy.x * (micro ? 0.04 : 0.044) * unit
        let turning = abs(turnX) > 1e-3 || abs(turnY) > 1e-3
        let cyw = cos(turnX), syw = sin(turnX), cp = cos(turnY), sp = sin(turnY)
        /// Where a point of the resting face goes when the ball turns: x, y, and how much it faces us.
        func turn(_ x: Double, _ y: Double) -> (x: Double, y: Double, facing: Double) {
            if !turning { return (x, y, 1) }
            let d = hypot(x, y), k = d > rim ? rim / d : 1, qx = x * k, qy = y * k
            let z = (ball * ball - qx * qx - qy * qy).squareRoot()
            let y1 = qy * cp + z * sp, z1 = -qy * sp + z * cp          // nod
            var x2 = qx * cyw + z1 * syw; let z2 = -qx * syw + z1 * cyw // then turn
            var y2 = y1
            if z2 < 0 { let m = hypot(x2, y2), length = m == 0 ? 1 : m; x2 *= ball / length; y2 *= ball / length } // past the edge it lies on the rim
            return (x + x2 - qx, y + y2 - qy, z2 / ball)
        }
        let half = (geo.gap * gap.x * unit) / 2
        let floor = 0.6 * unit, diving = dive.x > 0.002
        var out = SignatureEyeFrame()
        for i in 0..<2 {
            let s = i == 1 ? 1.0 : -1.0, e = eye[i], r = raw.eye[i]
            let open = clamp(e.open.x, 0, 1.08)
            let depth = lerp(1, 1 + s * 0.14 * sin(theta), orbiting) // the lower dot passes in front
            var h = unit * max(0.04, e.h.x + raw.h + r.h) * (0.07 + 0.93 * open) * depth
            var w = unit * max(0.04, e.w.x + raw.w + r.w) * (1 + 0.16 * (1 - open)) * depth
            // Heavier at small sizes: thicken the thin dimension, never past a circle.
            if h >= w { w = min(h, w * weight) } else { h = min(w, h * weight) }

            // Where the eye sits on the face, and how it gets from its own frame to the screen.
            var hx = s * (half + (e.dx.x + r.dx) * unit), hy = e.dy.x * unit
            hx = lerp(hx, s * cos(theta) * half, orbiting)
            hy = lerp(hy, s * sin(theta) * half * 0.6, orbiting)
            if turn(hx, hy).facing <= 0.03 { continue }
            let angle = ((s * e.rot.x * .pi) / 180) * (1 - orbiting), ca = cos(angle), sa = sin(angle)
            let after = r.dy * unit + 0.1 * unit * e.h.x * (1 - open) + dive.x * unit // lids meet below centre
            let offsetX = (px.x + raw.px) * unit, offsetY = (py.x + raw.py) * unit
            func place(_ x: Double, _ y: Double) -> Pt {
                let turned = turn(hx + x * ca - y * sa, hy + x * sa + y * ca)
                let fx = turned.x + slideX, fy = turned.y + slideY + after
                return Pt(x: (fx * cr - fy * sr) * scaled + offsetX, y: (fx * sr + fy * cr) * scaled + offsetY)
            }

            // The spine runs along the long dimension, bent or kinked sideways.
            let tall = h >= w, radius = (tall ? w : h) / 2, a = abs(h - w) / 2
            let offset = e.bend.x * 2 * a, kink = clamp(e.kink.x, 0, 1)
            let bent = abs(offset) > 0.05, n = a < 0.01 ? 0 : bent ? 12 : 8
            var spine: [(Double, Double)] = []
            for k in 0...n {
                let u = n > 0 ? -1 + (2 * Double(k)) / Double(n) : 0
                let bulge = offset * lerp(1 - u * u, 1 - abs(u), kink)
                spine.append(tall ? (-s * bulge, a * u) : (a * u, -bulge))
            }
            // The outline is a union of discs and slabs, each carried through the
            // turn point by point, so the ball reshapes the eye and not only moves it.
            // Discs are round loops, with more points the larger they are, so a
            // round eye has a smooth rim at hero size and after the ball has bent it.
            var loops: [SignatureEyeLoop] = []
            let points = Int(clamp((radius * 0.6).rounded(.up) + 12, 20, 48))
            func disc(_ c: (Double, Double)) {
                var pts: [Pt] = []
                pts.reserveCapacity(points)
                for k in 0..<points { let angle = (Double(k) / Double(points)) * tau; pts.append(place(c.0 + radius * cos(angle), c.1 + radius * sin(angle))) }
                loops.append(.init(points: pts, round: true))
            }
            for k in 0...n {
                if k == 0 || k == n || bent { disc(spine[k]) }
                if k == n { break }
                let p = spine[k], q = spine[k + 1], length = hypot(q.0 - p.0, q.1 - p.1)
                if length < 1e-3 { continue }
                let nx = (-(q.1 - p.1) / length) * radius, ny = ((q.0 - p.0) / length) * radius
                loops.append(.init(points: [place(p.0 - nx, p.1 - ny), place(q.0 - nx, q.1 - ny), place(q.0 + nx, q.1 + ny), place(p.0 + nx, p.1 + ny)], round: false)) // wound like the discs
            }

            // Lid and floor: one convex window the eye is seen through, in the eye's own (linearised) frame.
            let lid = clamp(e.lid.x, 0, 0.9)
            var opening: [Pt]?
            if lid > 0.004 || diving {
                let far = 4 * unit, c = place(0, 0), ex = place(1, 0), ey = place(0, 1)
                var poly = [Pt(x: -far, y: -far), Pt(x: far, y: -far), Pt(x: far, y: far), Pt(x: -far, y: far)]
                if lid > 0.004 {
                    let slope = tan((geo.slant * e.slant.x * slantK * .pi) / 180)
                    let top = -h / 2 - abs(slope) * (w / 2) + lid * (h + abs(slope) * w)
                    poly = clip(poly) { $0.y - (top - slope * $0.x * s) }
                }
                poly = poly.map { Pt(x: c.x + $0.x * (ex.x - c.x) + $0.y * (ey.x - c.x), y: c.y + $0.x * (ex.y - c.y) + $0.y * (ey.y - c.y)) }
                if diving { poly = clip(poly) { floor - $0.y } }
                if poly.count < 3 { continue } // wholly under the lid or the floor
                opening = poly
            }
            out.eyes[i] = .init(loops: loops, alpha: clamp(dim.x + add.eye[i].alpha, 0.05, 1), window: opening)
        }

        // Small marks that are not eyes: the z of a doze, drifting up and away.
        out.marks = zs.map { born in
            let u = (t - born) / 1900, size = unit * lerp(0.08, 0.17, u)
            let x = unit * (0.45 + 0.7 * u + 0.03 * sin(u * 7)), y = unit * (-0.38 - 0.72 * u)
            return .init(points: [Pt(x: x - size, y: y - size), Pt(x: x + size, y: y - size), Pt(x: x - size, y: y + size), Pt(x: x + size, y: y + size)],
                         width: unit * (micro ? 0.11 : 0.075), alpha: 0.8 * span(u, 0, 1, 0.22))
        }
        return out
    }

    /// The signal light as gradient stops down its axis, or nil when the eyes are plain ink.
    public func light() -> [SignatureEyeLightStop]? {
        let levels = SignatureEyeSignal.allCases.enumerated()
            .map { (palette($0.element), clamp(field.levels[$0.offset].x, 0, 1)) }.filter { $0.1 > 0.003 }
        if levels.isEmpty { return nil }
        let shift = field.phase.rounded(.down), frac = field.phase - shift, length = Light.bottom - Light.top
        // Band k sits at `place(k)`; its colour is the ink, taken over by each signal
        // that is on. A signal arrives as a front: amber rises from below, red falls from above.
        func place(_ k: Int) -> Double { Light.top + (Double(k) - 1 + frac) * Light.band }
        func color(_ k: Int) -> RGB {
            let y = place(k), across = clamp((y + Light.reach) / (2 * Light.reach), 0, 1)
            var c = ink
            for (tone, level) in levels {
                let local = reduced ? level : smooth((level * 1.7 - (tone.rises ? 1 - across : across)) / 0.7)
                c = blend(c, tone.colors[(((k - Int(shift)) % 4) + 4) % 4], local)
            }
            return c
        }
        func stop(_ y: Double, _ c: RGB) -> SignatureEyeLightStop { .init(at: (y - Light.top) / length, red: c.0, green: c.1, blue: c.2) }
        let last = Int((length / Light.band).rounded(.up)) + 1
        var stops: [SignatureEyeLightStop] = []
        for k in 0...last {
            let y = place(k)
            if y <= Light.top {
                if place(k + 1) > Light.top { stops.append(stop(Light.top, blend(color(k), color(k + 1), (Light.top - y) / Light.band))) }
            } else if y < Light.bottom { stops.append(stop(y, color(k))) } else {
                stops.append(stop(Light.bottom, blend(color(k - 1), color(k), (Light.bottom - place(k - 1)) / Light.band)))
                break
            }
        }
        return stops
    }

    private func render() { frames = [build(.display), build(.micro)] }
}
