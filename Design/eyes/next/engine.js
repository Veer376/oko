// Proposed eye rig. Not the production reference: ../engine.js still is.
//
// Why a second rig: at notch size one eye is about 7 x 14 px. A lid cut, a 3
// degree tilt or a 2 px glance cannot be seen there, so states that differ only
// by those look the same. This rig lets an eye change shape class instead:
// pill, round, slit, dot, arc, chevron. Each eye is a thick curve (a spine with
// round ends), so every shape morphs into every other on springs.
//
// Layering per simulated step (1/120 s, seeded, replayable):
//   state pose -> act or gesture override -> offsets -> springs -> projection
// A state never writes geometry directly; it moves spring targets, so any
// interruption continues from the current pose.

const STEP = 1 / 120;
const UNIT = 100; // one resting eye height in view units
const TAU = 2 * Math.PI;
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
const lerp = (a, b, t) => a + (b - a) * t;
const smooth = (u) => { u = clamp(u, 0, 1); return u * u * (3 - 2 * u); };
const easeInOut = (u) => (u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2);
/// Envelope that rises over `edge` seconds after `from` and falls before `to`.
const span = (s, from, to, edge = 0.12) => smooth((s - from) / edge) * (1 - smooth((s - (to - edge)) / edge));
const once = (w, key, fn) => { if (!w.done[key]) { w.done[key] = true; fn(); } };

function seeded(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

class Spring {
  constructor(x, omega, zeta) { this.x = x; this.v = 0; this.target = x; this.omega = omega; this.zeta = zeta; }
  step(dt) {
    const w = this.omega;
    this.v += (-2 * this.zeta * w * this.v - w * w * (this.x - this.target)) * dt;
    this.x += this.v * dt;
    if (!Number.isFinite(this.x + this.v)) { this.x = this.target; this.v = 0; }
  }
}

/// Stand-in for a real level meter: phrases, pauses and stressed syllables.
class Voice {
  constructor(rand) { this.rand = rand; this.reset(); }
  reset() { this.clock = 0; this.env = 0; this.speaking = false; this.until = 0.25; this.nextSyllable = 0; this.attackUntil = 0; this.peak = 0; }
  step(dt) {
    const r = (lo, hi) => lo + this.rand() * (hi - lo);
    const out = { env: 0, speaking: false, syllable: false, stressed: false, phraseEnd: false, phraseStart: false };
    this.clock += dt;
    if (this.clock >= this.until) {
      this.speaking = !this.speaking;
      if (this.speaking) { this.until = this.clock + r(1.3, 3.2); this.nextSyllable = this.clock; out.phraseStart = true; }
      else { this.until = this.clock + r(0.45, 0.95); out.phraseEnd = true; }
    }
    if (this.speaking && this.clock >= this.nextSyllable) {
      out.syllable = true;
      out.stressed = this.rand() < 0.24;
      this.peak = out.stressed ? 1 : r(0.5, 0.82);
      this.attackUntil = this.clock + 0.045;
      this.nextSyllable = this.clock + r(0.15, 0.27);
    }
    const target = this.clock < this.attackUntil ? this.peak : 0;
    this.env += (target - this.env) * (1 - Math.exp(-dt / (target > this.env ? 0.022 : 0.11)));
    out.env = this.env; out.speaking = this.speaking;
    return out;
  }
}

/// Keep the part of a convex loop where f(p) >= 0.
function clip(poly, f) {
  const out = [];
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i], b = poly[(i + 1) % poly.length], fa = f(a), fb = f(b);
    if (fa >= 0) out.push(a);
    if (fa >= 0 !== fb >= 0) { const t = fa / (fa - fb); out.push([lerp(a[0], b[0], t), lerp(a[1], b[1], t)]); }
  }
  return out;
}

// One eye. `rot`, `bend` and `dx` are mirrored between the two eyes:
// rot > 0 leans the top outward, bend > 0 points a tall eye's corner at the
// centre (or lifts a wide eye into an arch), dx > 0 moves outward.
const EYE = { h: 1, w: 0.43, rot: 3, bend: 0, kink: 0, lid: 0, slant: 0, dx: 0, dy: 0 };

/// The expressions. Each one is a different silhouette at 14 px, not a
/// different lid on the same pill.
export const SHAPES = {
  neutral: {},
  wide: { h: 1.16, w: 0.5, rot: 1 },                          // alert, taking it in
  round: { h: 0.76, w: 0.76, rot: 0 },                        // open, receiving
  dot: { h: 0.34, w: 0.34, rot: 0 },                          // not a face right now: busy
  slit: { h: 0.3, w: 0.58, rot: 0 },                          // narrowed to the line being read
  closed: { h: 0.09, w: 0.54, rot: 0 },
  happy: { h: 0.2, w: 0.68, rot: 0, bend: 0.44 },             // arches
  wince: { h: 0.76, w: 0.2, rot: 0, bend: 0.44, kink: 1 },    // > <
  sad: { h: 0.84, rot: -14, lid: 0.2, slant: -0.6, dy: 0.1 }, // tops fall inward
  fierce: { h: 0.96, rot: 8, lid: 0.3, slant: 1 },            // the signature frown, as a visit
  sleepy: { rot: 0, lid: 0.5, slant: 0, dy: 0.06 },
  pause: { h: 0.94, w: 0.36, rot: 0 },                        // two upright bars: stopped
};
export const SHAPE_NAMES = Object.keys(SHAPES);

const one = (spec) => ({ ...EYE, ...(typeof spec === 'string' ? SHAPES[spec] : spec) });
/// A shape name, one pose for both eyes, or [left, right].
const pair = (spec) => (Array.isArray(spec) ? spec.map(one) : [one(spec), one(spec)]);

// --- working gestures --------------------------------------------------------
// What the hands are doing. Each loops until the tool changes, and each has its
// own silhouette and its own path through space, so two tools never look alike.
const GESTURES = {
  // No tool: looking up and away, one eye smaller, changing its mind now and then.
  think: {
    enter(e, w) { w.dir = e.sign(); w.flip = e.t + e.range(2200, 3400); },
    tick(e, s, w) {
      const near = { h: 1.04, w: 0.45, rot: 2 }, far = { h: 0.78, w: 0.38, rot: 2 };
      e.override = w.dir > 0 ? pair([far, near]) : pair([near, far]);
      e.look(w.dir * 0.62, -0.78, false);
      e.add.roll += w.dir * 8 + 2 * Math.sin((e.t / 1000) * (TAU / 3.1));
      e.add.py -= 0.05;
      if (e.t >= w.flip) { w.dir = -w.dir; w.flip = e.t + e.range(2200, 3400); e.blink({ hold: 30 }); e.nod(0.5); }
    },
  },

  // Slits that travel a line in fixations, snap back, and drop to the next line.
  read: {
    enter(e, w) { w.i = 0; w.line = 0; w.next = e.t + 120; },
    tick(e, s, w) {
      e.override = pair('slit');
      e.add.py += -0.08 + 0.09 * (w.line % 3);
      if (e.t < w.next) return;
      const stops = [-1, -0.36, 0.3, 1];
      if (w.i < stops.length) {
        e.look(stops[w.i] + e.range(-0.05, 0.05), 0, false);
        w.next = e.t + e.range(170, 250); w.i += 1;
      } else {
        w.i = 1; w.line += 1;
        e.look(stops[0], 0, false); e.blink({ hold: 12 }); // the blink hides the return sweep
        w.next = e.t + e.range(260, 340);
      }
    },
  },

  // One eye shut, the other wide: a lens passed slowly over the ground.
  search: {
    enter(e, w) { w.side = e.sign(); w.from = e.t; w.ping = e.range(0.3, 0.8); },
    tick(e, s, w) {
      const lens = { h: 0.9, w: 0.9, rot: 0 }, shut = { h: 0.1, w: 0.5, rot: 0, dy: 0.04 };
      e.override = w.side > 0 ? pair([shut, lens]) : pair([lens, shut]);
      const u = (e.t - w.from) / 1500;
      e.look(w.side * lerp(-0.95, 0.95, easeInOut(clamp(u, 0, 1))), 0.1, false);
      e.add.roll += w.side * 5;
      if (u > w.ping) once(w, 'ping', () => e.pop(0.7)); // something caught its eye
      if (u >= 1.12) { w.side = -w.side; w.from = e.t; w.ping = e.range(0.3, 0.8); w.done = {}; e.blink({ hold: 10 }); }
    },
  },

  // Two keys. The eyes are the fingers: pressed in alternation, in bursts,
  // with a look up at the output between them.
  type: {
    tick(e, s, w) {
      const c = s % 1.3, burst = span(c, 0, 0.85, 0.05);
      e.override = pair({ h: 0.9, w: 0.45, rot: 0 });
      e.look(0, c < 0.88 ? 0.55 : -0.3, false);
      for (let i = 0; i < 2; i++) {
        const press = Math.max(0, Math.sin(TAU * 7 * s + i * Math.PI)) * burst;
        e.raw.eye[i].dy += 0.3 * press; e.raw.eye[i].h -= 0.32 * press; e.raw.eye[i].w += 0.1 * press;
      }
    },
  },

  // Moves to a place and presses it. Every few presses it goes under, into the
  // window it is driving, and comes back up.
  point: {
    enter(e, w) { w.phase = 'aim'; w.until = e.t; w.count = 0; },
    tick(e, s, w) {
      if (w.phase === 'under') {
        const u = (e.t - w.from) / 1000, dive = e.G.dive;
        if (u > 0.1) once(w, 'sink', () => { dive.target = 1.4; });
        if (u > 0.9) once(w, 'peek', () => { dive.target = 0.62; e.look(-0.6, 0, false); });
        if (u > 1.3) once(w, 'right', () => e.look(0.6, 0, false));
        if (u > 1.7) once(w, 'rise', () => { dive.target = 0; e.look(0, 0, false); });
        if (u > 2.2) { w.phase = 'aim'; w.until = e.t; w.done = {}; }
        return;
      }
      if (w.phase === 'press') {
        const u = (e.t - w.from) / 1000, press = span(u, 0, 0.16, 0.04);
        e.raw.h -= 0.42 * press; e.raw.w += 0.14 * press; e.raw.py += 0.12 * press;
        if (u > 0.16) once(w, 'release', () => e.pop(0.8));
        if (u > 0.5) { w.phase = 'aim'; w.until = e.t; w.done = {}; }
        return;
      }
      if (e.t >= w.until && !w.aimed) { // travel to a new place
        e.look(e.sign() * e.range(0.4, 1), e.range(-0.5, 0.8), false);
        w.aimed = true; w.until = e.t + e.range(380, 520);
      } else if (e.t >= w.until) {
        w.aimed = false; w.count += 1; w.from = e.t;
        if (w.count % 3 === 0) { w.phase = 'under'; e.hop(0.7); } else w.phase = 'press';
      }
    },
  },

  // Tilted like a hand holding a pen, drawing loops along a line.
  write: {
    enter(e, w) { w.from = e.t; },
    tick(e, s, w) {
      const u = (e.t - w.from) / 1700;
      e.override = pair({ h: 0.78, w: 0.42, rot: 0 });
      e.add.roll += 13;
      e.look(lerp(-0.8, 0.8, clamp(u, 0, 1)), 0.4, false);
      const ink = span(u, 0, 1, 0.08);
      e.raw.px += 0.17 * Math.cos(TAU * 3.1 * s) * ink; e.raw.py += 0.17 * Math.sin(TAU * 3.1 * s) * ink;
      if (u >= 1.1) { w.from = e.t; e.blink({ hold: 10 }); }
    },
  },

  // Something is running. It winds up and goes all the way round, then holds
  // the frown until the next lap.
  run: {
    enter(e, w) { w.from = e.t; w.dir = e.sign(); },
    tick(e, s, w) {
      const u = (e.t - w.from) / 1000, yaw = e.G.yaw, wind = 0.2, spin = 1.1;
      e.override = pair('fierce');
      if (u < wind + spin) {
        yaw.x = w.dir * (u < wind ? -0.22 * Math.sin((u / wind) * (Math.PI / 2)) : lerp(-0.22, TAU, (1 - Math.cos(((u - wind) / spin) * Math.PI)) / 2));
        yaw.target = yaw.x; yaw.v = 0;
      } else once(w, 'land', () => { yaw.x = yaw.target = 0; e.G.px.v += w.dir * 0.55; });
      if (u > 2.5) { w.from = e.t; w.dir = e.sign(); w.done = {}; }
    },
  },

  // Weighing two things: the eyes are the two pans of a scale.
  compare: {
    tick(e, s, w) {
      const side = Math.floor(s / 0.6) % 2 ? 1 : -1;
      e.look(side * 0.85, 0, false);
      e.add.eye[side > 0 ? 1 : 0].dy -= 0.24; e.add.eye[side > 0 ? 0 : 1].dy += 0.24;
      e.add.roll += side * 5;
    },
  },
};
export const GESTURE_NAMES = Object.keys(GESTURES);

// --- one-shot acts -----------------------------------------------------------
// Things that happen once: an outcome or an acknowledgement. An act plays over
// the current state and returns true when finished; `then` names the state it
// leaves behind.
const ACTS = {
  // Closed, a failed try, then it is suddenly here: wide, a double blink, a
  // look to each side, and it finds you.
  wake: {
    then: 'idle',
    enter(e) { e.override = pair('closed'); e.look(0, 0, false); },
    tick(e, s, w) {
      if (s < 0.5) e.add.py += 0.1;
      if (s > 0.14) once(w, 'try', () => { e.override = pair({ h: 0.3, w: 0.52, rot: 0 }); });
      if (s > 0.32) once(w, 'fall', () => { e.override = pair('closed'); });
      if (s > 0.52) once(w, 'open', () => { e.override = pair({ h: 1.24, w: 0.54, rot: 0 }); e.hop(1.6); e.pop(0.9); });
      if (s > 0.98) once(w, 'b1', () => e.blink({ hold: 12 }));
      if (s > 1.2) once(w, 'b2', () => e.blink({ hold: 12 }));
      if (s > 1.3) once(w, 'ease', () => { e.override = null; e.look(-0.85, 0, false); });
      if (s > 1.72) once(w, 'right', () => e.look(0.85, -0.05, false));
      if (s > 2.14) once(w, 'you', () => { e.look(0, 0, false); e.nod(0.8); e.pop(0.5); });
      return s >= 2.5;
    },
  },

  // Finished. A crouch, a jump, and the eyes smile on the way up.
  done: {
    then: 'idle',
    tick(e, s, w) {
      const crouch = span(s, 0, 0.14, 0.05);
      e.raw.py += 0.1 * crouch; e.raw.h -= 0.18 * crouch;
      if (s > 0.13) once(w, 'up', () => { e.override = pair('happy'); e.hop(1.9); e.look(0, 0, false); });
      if (s > 0.95) once(w, 'land', () => { e.override = null; e.blink({ hold: 25 }); });
      return s >= 1.35;
    },
  },

  // You stopped it. Not a failure and not red: it lets go at once and stands
  // as two upright bars, dead still, then comes back to you.
  interrupted: {
    then: 'idle',
    enter(e) { e.override = pair('pause'); e.look(0, 0, false); e.hop(0.6); e.settle(); },
    tick(e, s, w) {
      e.add.gap -= 0.07 * span(s, 0, 1.0, 0.1); e.add.dim -= 0.2 * span(s, 0, 1.0, 0.1);
      if (s > 1.0) once(w, 'back', () => { e.override = null; e.blink({ hold: 110, slow: true }); });
      return s >= 1.7;
    },
  },

  // Allowed: two quick nods, smiling through them, straight back to work.
  approved: {
    tick(e, s, w) {
      e.override = s < 0.62 ? pair('happy') : null;
      e.raw.py += 0.24 * Math.max(0, Math.sin(TAU * (s / 0.34))) * (s < 0.68 ? 1 : 0);
      return s >= 0.85;
    },
  },

  // Not now: a small shake with lowered eyes. It accepts it and moves on.
  denied: {
    tick(e, s, w) {
      e.override = s < 0.7 ? pair({ h: 0.6, w: 0.46, rot: 0, dy: 0.08 }) : null;
      e.raw.px += 0.24 * Math.sin(TAU * 3.6 * s) * Math.exp(-s / 0.3);
      return s >= 0.95;
    },
  },

  // Text went into another app: it looks down, sets it there, and comes back.
  inserted: {
    tick(e, s, w) {
      once(w, 'down', () => e.look(0, 0.95, false));
      e.raw.py += 0.26 * span(s, 0.05, 0.5, 0.12);
      if (s > 0.5) once(w, 'up', () => { e.look(0, 0, false); e.hop(0.9); e.blink({ hold: 20 }); });
      return s >= 0.95;
    },
  },

  // A new instruction arrived mid-task: a double-take at it, a nod, back to work.
  steer: {
    tick(e, s, w) {
      once(w, 'see', () => { e.look(-0.5, 0.8, false); e.override = pair('round'); e.pop(0.8); });
      if (s > 0.42) once(w, 'nod', () => { e.override = null; e.nod(1.1); });
      if (s > 0.8) once(w, 'back', () => e.look(0, 0, false));
      return s >= 1.0;
    },
  },

  // Found it: one bright wide moment in the middle of the work.
  found: {
    tick(e, s, w) {
      once(w, 'pop', () => { e.override = pair('round'); e.hop(1.1); e.pop(1); });
      if (s > 0.5) once(w, 'b', () => { e.override = null; e.blink({ hold: 10 }); });
      return s >= 0.8;
    },
  },
};
export const ACT_NAMES = Object.keys(ACTS);

// Small things idle does between glances, so rest is alive without being busy.
const IDLE_BITS = {
  focus(e, s) { const k = span(s, 0, 1.2, 0.16); e.add.lid += 0.3 * k; e.add.slant += k; e.add.rot += 5 * k; return s >= 1.2; },
  doubt(e, s, w) {
    w.side ??= e.sign() > 0 ? 1 : 0;
    const k = span(s, 0, 1.3, 0.16), i = w.side;
    e.add.eye[i].h -= 0.5 * k; e.add.eye[i].w += 0.08 * k; e.add.eye[1 - i].h += 0.1 * k; e.add.roll += (i ? -7 : 7) * k;
    return s >= 1.3;
  },
  around(e, s, w) {
    once(w, 'l', () => e.look(-0.85, -0.05));
    if (s > 0.7) once(w, 'r', () => e.look(0.85, -0.05));
    if (s > 1.4) once(w, 'c', () => e.look(0, 0));
    return s >= 1.7;
  },
  stretch(e, s, w) {
    const k = span(s, 0, 0.7, 0.2); e.add.h += 0.2 * k; e.add.w -= 0.04 * k; e.add.py -= 0.06 * k;
    if (s > 0.7) once(w, 'b', () => e.blink({ hold: 60 }));
    return s >= 1.0;
  },
  tilt(e, s, w) { w.dir ??= e.sign(); e.add.roll += w.dir * 10 * span(s, 0, 1.4, 0.3); return s >= 1.4; },
};
const IDLE_BIT_NAMES = Object.keys(IDLE_BITS);

// --- states ------------------------------------------------------------------
const STATES = {
  // Rest. Whole eyes, uneven blinks, glances, the pointer, and one small bit
  // every several seconds.
  idle: {
    pose: 'neutral', blink: [2600, 6200],
    enter(e) { e.nextGaze = e.t + e.range(900, 2200); e.nextBit = e.t + e.range(3800, 6500); e.bit = null; },
    tick(e) {
      const breath = Math.sin((e.t / 1000) * (TAU / 4.8));
      e.add.h += 0.02 * breath; e.add.py -= 0.008 * breath;
      if (e.bit) {
        if (IDLE_BITS[e.bit.name](e, (e.t - e.bit.start) / 1000, e.bit)) { e.bit = null; e.nextBit = e.t + e.range(4500, 8500); }
        return;
      }
      if (e.pointerFresh()) {
        e.look(e.pointer.x * 0.9, e.pointer.y * 0.8, false);
        e.nextGaze = e.t + e.range(1200, 2400);
      } else if (e.t >= e.nextGaze) {
        if (e.chance(0.24)) {
          e.look(e.sign() * e.range(0.5, 0.85), e.range(-0.3, 0.15));
          e.at(e.range(520, 950), () => e.look(0, 0));
          e.nextGaze = e.t + e.range(2600, 5200);
        } else {
          e.look(e.range(-0.16, 0.16), e.range(-0.1, 0.08), false);
          e.nextGaze = e.t + e.range(1400, 3600);
        }
      }
      if (e.t >= e.nextBit) e.playBit(e.pick(IDLE_BIT_NAMES));
    },
  },

  // Asleep: two lines, low and dim, breathing.
  sleep: {
    pose: 'closed', dim: 0.5, blink: null,
    tick(e) { const b = Math.sin((e.t / 1000) * (TAU / 5)); e.add.w += 0.05 * b; e.add.py += 0.1 + 0.02 * b; },
  },

  // The shortcut is down and the microphone is opening. Truthful on the first
  // frame: it stands up tall before it can hear anything.
  perk: {
    pose: { h: 1.2, w: 0.46, rot: 0 }, direct: true, blink: null,
    enter(e) { e.hop(1.1); e.look(0, 0, false); },
    tick(e) {
      e.add.py -= 0.1;
      for (let i = 0; i < 2; i++) e.raw.eye[i].h += 0.07 * Math.sin((e.t / 1000) * TAU * 3 + i * Math.PI);
    },
  },

  // Round means receiving. The rounds open with your voice, lean in while you
  // talk, and nod when you pause. Nothing else in the vocabulary is round and
  // held, so it reads as "I hear you" on the first frame.
  listening: {
    pose: 'round', direct: true, blink: [5200, 9000],
    enter(e) { e.voice.reset(); e.lean = 0; e.hop(0.8); e.look(0, 0, false); },
    tick(e, dt) {
      const v = e.hear(dt);
      e.lean += ((v.speaking ? 1 : 0) - e.lean) * (1 - Math.exp(-dt / 0.4));
      const swell = 0.3 * v.env + 0.05 * e.lean;
      e.raw.h += swell; e.raw.w += swell;
      e.add.py -= 0.04 + 0.05 * e.lean;
      e.add.roll += 5 * Math.sin((e.t / 1000) * (TAU / 6.5));
      if (v.phraseEnd) { e.nod(1); if (e.chance(0.6)) e.at(150, () => e.blink()); }
      if (e.pointerFresh()) e.look(e.pointer.x * 0.25, e.pointer.y * 0.2, false); else e.look(0, 0, false);
    },
  },

  // Your words are being written down: two dots hopping in turn.
  transcribing: {
    pose: 'dot', blink: null,
    enter(e) { e.look(0, 0, false); },
    tick(e) {
      for (let i = 0; i < 2; i++) {
        const phase = ((e.t / 1000) * 2.5 + i * 0.5) % 1;
        const up = phase < 0.6 ? Math.sin((phase / 0.6) * Math.PI) : 0;
        const land = phase >= 0.6 && phase < 0.78 ? Math.sin(((phase - 0.6) / 0.18) * Math.PI) : 0;
        e.raw.eye[i].dy -= 0.46 * up; e.raw.eye[i].h += 0.12 * up - 0.12 * land; e.raw.eye[i].w += 0.14 * land;
      }
    },
  },

  // Connecting, preparing: the dots trade places once per beat.
  loading: {
    pose: 'dot', orbit: true, blink: null,
    enter(e) { e.orb = { from: e.t + 160 }; e.theta = 0; e.look(0, 0, false); },
    tick(e) {
      const beat = 0.8, u = Math.max(0, (e.t - e.orb.from) / 1000);
      const lap = Math.floor(u / beat), within = clamp((u - lap * beat) / 0.56, 0, 1);
      e.theta = (lap + easeInOut(within)) * Math.PI;
      if (within >= 1) { e.add.h += 0.2; e.add.w -= 0.12; } // the face is glimpsed between swaps
    },
    exit(e) { // the dots are identical: whichever is on the left becomes the left eye, and the rest of the swap eases out
      e.theta = Math.atan2(Math.sin(e.theta), Math.cos(e.theta));
      if (Math.abs(e.theta) > Math.PI / 2) { e.E.reverse(); e.theta -= Math.sign(e.theta) * Math.PI; }
    },
  },

  // Working. The running tool picks the gesture; with no tool it thinks.
  working: {
    pose: 'neutral', blink: [5200, 9500],
    enter(e) { e._gesture(e.tool ?? 'think'); },
    tick(e) {
      const want = e.tool ?? 'think';
      if (e.work.name !== want) e._gesture(want);
      GESTURES[e.work.name].tick(e, (e.t - e.work.start) / 1000, e.work);
    },
    exit(e) { e.settle(); e.work = null; },
  },

  // The eyes carry the voice: every syllable is a stretch, the right eye a
  // beat behind the left.
  speaking: {
    pose: { h: 0.92, w: 0.45, rot: 2 }, blink: [3800, 7000],
    enter(e) { e.voice.reset(); e.lag = 0; e.look(0, 0, false); },
    tick(e, dt) {
      const v = e.hear(dt);
      e.lag += (v.env - e.lag) * (1 - Math.exp(-dt / 0.03));
      const [l, r] = e.raw.eye;
      l.h += 0.5 * v.env; r.h += 0.46 * e.lag; l.w -= 0.1 * v.env; r.w -= 0.09 * e.lag;
      e.raw.py -= 0.05 * v.env;
      e.add.roll += 2.4 * Math.sin((e.t / 1000) * (TAU / 3.7));
      if (v.syllable && v.stressed) e.pop(0.4);
      if (v.phraseEnd) { if (e.chance(0.65)) e.blink(); if (e.chance(0.3)) e.look(e.sign() * 0.5, -0.2, false); }
      if (v.phraseStart) e.look(0, 0, false);
    },
  },

  // It needs permission. It jumps to get you, then keeps doing one thing: it
  // looks down at what it wants, and back up at you.
  access: {
    pose: 'wide', tone: 'attention', direct: true, blink: [4200, 7600],
    enter(e) { e.alert(); e.cycle = e.t + 1100; e.down = false; },
    tick(e) {
      e.add.gap -= 0.05;
      if (e.t >= e.cycle) {
        e.down = !e.down;
        if (e.down) { e.look(0, 0.95, false); e.cycle = e.t + e.range(800, 1050); }
        else { e.look(0, -0.1, false); e.hop(0.7); e.cycle = e.t + e.range(2200, 3000); }
      }
      if (e.down) { e.add.h -= 0.16; e.add.py += 0.06; }
    },
  },

  // It has a question. The same jump, then the tilted head with one eye
  // larger, changing sides while it waits.
  question: {
    pose: 'neutral', tone: 'attention', direct: true, blink: [4200, 7600],
    enter(e) { e.alert(); e.side = e.sign(); e.flip = e.t + e.range(3200, 4600); },
    tick(e) {
      const big = { h: 1.14, w: 0.47, rot: 0 }, small = { h: 0.78, w: 0.41, rot: 0 };
      if (!e.alerting) e.override = e.side > 0 ? pair([small, big]) : pair([big, small]);
      e.add.roll -= e.side * 15 + 1.5 * Math.sin((e.t / 1000) * (TAU / 5.2));
      if (e.t >= e.flip) { e.side = -e.side; e.flip = e.t + e.range(3200, 4600); e.blink({ hold: 25 }); e.hop(0.5); }
      if (e.pointerFresh()) e.look(e.pointer.x * 0.6, e.pointer.y * 0.5, false); else e.look(0, 0, false);
    },
  },

  // Stop was pressed and it has not let go yet: the bars, pulsing.
  stopping: {
    pose: 'pause', direct: true, blink: null,
    enter(e) { e.look(0, 0, false); },
    tick(e) { const k = 0.5 + 0.5 * Math.sin((e.t / 1000) * TAU * 1.3); for (const eye of e.add.eye) eye.alpha -= 0.5 * k; },
  },

  // Waiting on you for a long time: it nods off and catches itself.
  drowsy: {
    pose: 'sleepy', blink: null,
    enter(e) { e.sink = e.t; },
    tick(e) {
      const u = (e.t - e.sink) / 1000, k = smooth(u / 3.6);
      e.add.py += 0.26 * k; e.add.lid += 0.26 * k; e.add.roll += 7 * k;
      if (u > 3.9) { // caught itself
        e.sink = e.t + 900; e.hop(1.3);
        e.override = pair('wide'); e.at(380, () => { e.override = null; e.blink({ hold: 20 }); });
        e.at(620, () => e.blink({ hold: 20 }));
      }
    },
  },

  // A flinch, a wince, then the drop. One look back up at you.
  failing: {
    pose: [{ ...SHAPES.sad, dy: 0.15 }, 'sad'], tone: 'failure', dim: 0.66, direct: true, oneShot: true, blink: null,
    enter(e) {
      e.at(4400, () => { if (e.autoRecover) e.setState('idle'); });
      if (e.reduced) return;
      e.override = pair({ h: 1.22, w: 0.52, rot: 0 }); e.hop(1.3); e.look(0, 0, false);
      e.at(120, () => { e.override = pair('wince'); e.shakeAt = e.t; });
      e.at(700, () => { e.override = [null, one('wince')]; e.look(0, 0.5, false); }); // the left eye gives up first
      e.at(820, () => { e.override = null; });
      e.at(1750, () => e.blink({ hold: 150, slow: true }));
      e.at(2600, () => { e.look(0, -0.25, false); e.at(650, () => e.look(0, 0.45, false)); });
    },
    tick(e) {
      if (e.shakeAt != null) {
        const s = (e.t - e.shakeAt) / 1000;
        if (s < 0.6) e.raw.px += 0.2 * Math.sin(TAU * 6 * s) * Math.exp(-s / 0.2); else e.shakeAt = null;
      }
      e.add.py += 0.12;
    },
    exit(e) { e.shakeAt = null; },
  },
};
export const STATE_NAMES = Object.keys(STATES);

export class Eyes {
  constructor({ seed = 7, gap = 0.92, onState, onAct } = {}) {
    this.gap = gap;
    this.rand = seeded(seed);
    this.onState = onState; this.onAct = onAct;
    this.t = 0; this.rate = 1; this.reduced = false; this.autoRecover = true;
    this.tool = null; this.work = null; this.playing = null; this.bit = null; this.level = null;
    const S = (x, w, z) => new Spring(x, w, z);
    this.G = { gx: S(0, 24, 0.8), gy: S(0, 24, 0.8), px: S(0, 16, 0.58), py: S(0, 16, 0.58), roll: S(0, 11, 0.7), scale: S(1, 18, 0.5), gap: S(1, 14, 0.8), dim: S(1, 7, 1), orbit: S(0, 12, 1), yaw: S(0, 11, 0.85), dive: S(0, 14, 0.75) };
    this.E = [0, 1].map(() => ({ h: S(1, 21, 0.55), w: S(EYE.w, 21, 0.55), rot: S(EYE.rot, 12, 0.7), bend: S(0, 19, 0.7), kink: S(0, 19, 1), lid: S(0, 14, 1), slant: S(0, 10, 0.9), dx: S(0, 16, 0.65), dy: S(0, 16, 0.65), open: S(1, 24, 1) }));
    this.openTarget = [1, 1]; this.openRate = [46, 24]; // lids close faster than they open
    const eye = () => ({ h: 0, w: 0, rot: 0, bend: 0, lid: 0, dx: 0, dy: 0, alpha: 0 });
    this.add = { h: 0, w: 0, rot: 0, lid: 0, slant: 0, px: 0, py: 0, roll: 0, scale: 0, gap: 0, dim: 0, eye: [eye(), eye()] };
    // Offsets that skip the springs: fast periodic motion (keys, syllables, a shake) that a spring would smear.
    this.raw = { h: 0, w: 0, px: 0, py: 0, eye: [eye(), eye()] };
    this.queue = []; this.epoch = 0;
    this.pointer = { x: 0, y: 0, at: -1e9, active: false };
    this.voice = new Voice(this.rand);
    this.views = []; this.frames = {};
    this.override = null; this.theta = 0; this.shakeAt = null; this.alerting = false;
    this.state = 'idle'; this.tone = null;
    this._apply('idle', true);
  }

  // --- public surface -----------------------------------------------------
  addView(svg, { optical = 'display' } = {}) {
    const ns = 'http://www.w3.org/2000/svg', id = `eye-clip-${Eyes.serial = (Eyes.serial ?? 0) + 1}`;
    const defs = svg.appendChild(document.createElementNS(ns, 'defs'));
    const eyes = [0, 1].map((i) => {
      const clipNode = defs.appendChild(document.createElementNS(ns, 'clipPath')); clipNode.id = `${id}-${i}`;
      const clipPath = clipNode.appendChild(document.createElementNS(ns, 'path'));
      const path = svg.appendChild(document.createElementNS(ns, 'path'));
      path.setAttribute('fill', 'none'); path.setAttribute('stroke', 'currentColor');
      path.setAttribute('stroke-linecap', 'round'); path.setAttribute('stroke-linejoin', 'round');
      return { path, clipPath, clipRef: `url(#${id}-${i})`, clipped: false };
    });
    this.views.push({ svg, eyes, optical });
  }
  setState(name) {
    if (!STATES[name] || (name === this.state && !STATES[name].oneShot && !this.playing)) return;
    this._enter(name);
  }
  /// Play a one-shot act over the current state.
  act(name) {
    if (!ACTS[name]) return;
    if (this.reduced) { const then = ACTS[name].then; if (then) this.setState(then); return; }
    const then = ACTS[name].then;
    this._endAct(); this.settle();
    if (then && then !== this.state) { // the act plays over the state it leaves behind
      this.epoch += 1; this.behavior.exit?.(this); this.override = null; this.alerting = false;
      this._apply(then, true);
    }
    this.playing = { name, start: this.t, done: {} };
    this.bit = null;
    ACTS[name].enter?.(this, this.playing);
    this.pop(0.45);
    this.onAct?.(name);
  }
  /// The running tool, or null. Working picks its gesture from it.
  setTool(name) { this.tool = GESTURES[name] ? name : null; }
  /// A real 0...1 level from capture or playback, or null to use the stand-in voice.
  setLevel(level) { this.level = level == null ? null : clamp(level, 0, 1); }
  setPointer(x, y) { this.pointer = { x: clamp(x, -1, 1), y: clamp(y, -1, 1), at: this.t, active: true }; }
  clearPointer() { this.pointer.active = false; }
  poke() { this.blink({ hold: 70, depth: 0.22 }); this.G.scale.v -= 1.5; }
  playBit(name) { if (IDLE_BITS[name] && this.state === 'idle') this.bit = { name, start: this.t, done: {} }; }
  setReducedMotion(flag) {
    this.reduced = flag;
    const calm = (s) => { if (s.rest === undefined) s.rest = s.zeta; s.zeta = flag ? Math.max(1, s.rest) : s.rest; };
    Object.values(this.G).forEach(calm); this.E.forEach((e) => Object.values(e).forEach(calm));
  }
  start() {
    let last = performance.now(), acc = 0;
    this._render();
    const loop = (now) => {
      this.raf = requestAnimationFrame(loop);
      if (document.hidden || this.paused) { last = now; return; }
      const real = Math.min(0.066, (now - last) / 1000); last = now;
      acc += real * this.rate;
      while (acc >= STEP) { this._step(STEP); acc -= STEP; }
      this._render();
    };
    this.raf = requestAnimationFrame(loop);
  }
  /// Deterministic review: advance exact simulated time.
  advance(seconds) {
    for (let left = seconds; left > 1e-9; left -= STEP) this._step(Math.min(STEP, left));
    this._render();
  }

  // --- helpers used by states ---------------------------------------------
  range(lo, hi) { return lo + this.rand() * (hi - lo); }
  chance(p) { return this.rand() < p; }
  sign() { return this.rand() < 0.5 ? -1 : 1; }
  pick(list) { return list[Math.floor(this.rand() * list.length)]; }
  pointerFresh() { return this.pointer.active && this.t - this.pointer.at < 1600; }
  /// Scoped jobs die with the state that scheduled them; unscoped ones (a lid that must reopen) always run.
  at(ms, fn, scoped = true) {
    this.queue.push({ at: this.t + ms, fn, epoch: scoped ? this.epoch : null });
    this.queue.sort((a, b) => a.at - b.at);
  }
  look(x, y, mayBlink = true) {
    const far = Math.hypot(x - this.G.gx.target, y - this.G.gy.target) > 0.5;
    this.G.gx.target = x; this.G.gy.target = y;
    if (mayBlink && far && this.chance(0.4)) this.blink({ hold: 15 });
  }
  blink({ hold = 40, depth = 0, slow = false } = {}) {
    if (this.reduced) return;
    this.openTarget = [depth, depth];
    this.openRate = slow ? [15, 8] : [46, 24];
    this.at((slow ? 150 : 65) + hold, () => { this.openTarget = [1, 1]; }, false);
    if (slow) this.at(900 + hold, () => { this.openRate = [46, 24]; }, false);
  }
  hop(k) { if (!this.reduced) this.G.py.v -= k; }
  nod(k) { if (!this.reduced) this.G.py.v += k; }
  pop(k) { if (!this.reduced) this.G.scale.v += k; }
  /// The jump that asks for you: up, wide and round for a moment.
  alert() {
    if (this.reduced) return;
    this.alerting = true; this.override = pair('round'); this.hop(1.7); this.pop(0.9); this.look(0, 0, false);
    this.at(300, () => { this.alerting = false; this.override = null; });
  }
  /// A gesture can be cut off anywhere: unwind a turn the short way and surface from a dive.
  settle() {
    const yaw = this.G.yaw;
    yaw.x = Math.atan2(Math.sin(yaw.x), Math.cos(yaw.x)); yaw.target = 0;
    this.G.dive.target = 0;
  }
  /// The level the eyes react to: the real one when the host has it.
  hear(dt) {
    const v = this.voice.step(dt);
    if (this.level != null) { v.env = this.level; v.speaking = this.level > 0.08; }
    return v;
  }

  // --- state machine ------------------------------------------------------
  _gesture(name) {
    this.settle(); this.override = null;
    this.work = { name, start: this.t, done: {} };
    GESTURES[name].enter?.(this, this.work);
  }
  _endAct() { if (this.playing) { this.playing = null; this.override = null; this.settle(); } }
  _enter(name) {
    const previous = this.behavior;
    this.epoch += 1;
    this._endAct();
    previous?.exit?.(this);
    this.override = null; this.alerting = false;
    this._apply(name);
  }
  _apply(name, silent = false) {
    this.state = name; this.behavior = STATES[name]; this.tone = this.behavior.tone ?? null;
    this.onState?.(name);
    this.behavior.enter?.(this);
    if (!silent) this.pop(0.45); // every state change is acknowledged
    if (this.behavior.blink) this.nextBlink = this.t + this.range(...this.behavior.blink);
  }

  _step(dt) {
    this.t += dt * 1000;
    while (this.queue.length && this.queue[0].at <= this.t) {
      const job = this.queue.shift();
      if (job.epoch === null || job.epoch === this.epoch) job.fn();
    }
    const { add, raw } = this;
    add.h = add.w = add.rot = add.lid = add.slant = add.px = add.py = add.roll = add.scale = add.gap = add.dim = 0;
    raw.h = raw.w = raw.px = raw.py = 0;
    for (const set of [add.eye, raw.eye]) for (const a of set) a.h = a.w = a.rot = a.bend = a.lid = a.dx = a.dy = a.alpha = 0;

    const b = this.behavior;
    if (this.playing) {
      const act = this.playing;
      if (ACTS[act.name].tick(this, (this.t - act.start) / 1000, act)) {
        this.playing = null; this.override = null;
        this.onAct?.(null);
        if (ACTS[act.name].then) { this.epoch += 1; b.enter?.(this); } // fresh timers for the state it left behind
      }
    } else if (!this.reduced || b.orbit) {
      b.tick?.(this, dt);
      if (this.behavior !== b) return;
      if (b.blink && this.t >= this.nextBlink && !this.reduced) {
        this.blink();
        if (this.chance(0.16)) this.at(230, () => this.blink({ hold: 20 }));
        this.nextBlink = this.t + this.range(...b.blink);
      }
    }
    if (this.reduced) { this.G.gx.target = 0; this.G.gy.target = 0; }

    const base = pair(b.pose);
    for (let i = 0; i < 2; i++) {
      const p = this.override?.[i] ?? base[i], E = this.E[i], a = add.eye[i];
      E.h.target = p.h + add.h + a.h;
      E.w.target = p.w + add.w + a.w;
      E.rot.target = p.rot + add.rot + a.rot;
      E.bend.target = p.bend + a.bend;
      E.kink.target = p.kink;
      E.lid.target = p.lid + add.lid + a.lid;
      E.slant.target = p.slant + add.slant;
      E.dx.target = p.dx + a.dx;
      E.dy.target = p.dy + a.dy;
      E.open.target = this.openTarget[i];
      E.open.omega = this.openRate[E.open.target < E.open.x ? 0 : 1];
      for (const key in E) E[key].step(dt);
    }
    const G = this.G;
    G.px.target = add.px; G.py.target = add.py; G.roll.target = add.roll;
    G.scale.target = 1 + add.scale; G.gap.target = 1 + add.gap;
    G.dim.target = (this.playing ? 1 : b.dim ?? 1) + add.dim;
    G.orbit.target = b.orbit && !this.reduced && !this.playing ? 1 : 0;
    if (!b.orbit) this.theta *= Math.exp(-dt / 0.07);
    for (const key in G) G[key].step(dt);
  }

  // --- projection ---------------------------------------------------------
  _build(optical) {
    const micro = optical === 'micro';
    // Small views get heavier strokes and flatter lids; a slanted cut on a 7 px eye is mush.
    const weight = micro ? 1.2 : 1, slantK = micro ? 0.5 : 1;
    const { G, raw } = this;
    const gx = G.gx.x, gy = G.gy.x, orbit = clamp(G.orbit.x, 0, 1), scale = G.scale.x;
    const roll = (G.roll.x * Math.PI) / 180, cr = Math.cos(roll), sr = Math.sin(roll);
    // The eyes sit on an invisible ball. Turning it slides them to its edge,
    // where they thin to nothing, pass behind and return from the far side.
    const ball = UNIT * (micro ? 0.78 : 1.05), half = (this.gap * G.gap.x * UNIT) / 2;
    const rest = Math.asin(clamp(half / ball, -0.95, 0.95));
    const floor = 0.6 * UNIT, diving = G.dive.x > 0.002;
    const out = [];
    for (let i = 0; i < 2; i++) {
      const s = i ? 1 : -1, E = this.E[i], r = raw.eye[i];
      const open = clamp(E.open.x, 0, 1.08);
      const bearing = s * rest + G.yaw.x, facing = Math.cos(bearing);
      if (facing <= 0.03) { out.push(null); continue; }
      const turned = clamp(facing / Math.cos(rest), 0, 1.25);
      const toward = gx * s; // > 0: this eye is on the side being looked at, so it turns away from the viewer
      const fore = lerp(1 - 0.16 * Math.max(0, toward) + 0.03 * Math.max(0, -toward), 1, orbit);
      const depth = lerp(1, 1 + s * 0.14 * Math.sin(this.theta), orbit); // the lower dot passes in front
      let h = UNIT * Math.max(0.04, E.h.x + raw.h + r.h) * (0.07 + 0.93 * open) * depth * lerp(0.9, 1, Math.min(1, turned));
      let w = UNIT * Math.max(0.04, E.w.x + raw.w + r.w) * (1 + 0.16 * (1 - open)) * fore * depth * turned;
      // Heavier at small sizes: thicken the thin dimension, never past a circle.
      if (h >= w) w = Math.min(h, w * weight); else h = Math.min(w, h * weight);

      // The spine: along the long dimension, bent or kinked sideways.
      const tall = h >= w, thick = tall ? w : h, a = Math.abs(h - w) / 2;
      const offset = E.bend.x * 2 * a, kink = clamp(E.kink.x, 0, 1);
      const bent = Math.abs(offset) > 0.05, n = bent ? 12 : 1;
      const local = [];
      for (let k = 0; k <= n; k++) {
        const u = n === 1 ? (k ? 1 : -1) : -1 + (2 * k) / n;
        const side = offset * lerp(1 - u * u, 1 - Math.abs(u), kink);
        local.push(tall ? [-s * side, a * u] : [a * u, -side]);
      }
      if (a < 0.01) local[local.length - 1][1] += 0.02; // a dot still needs a length to draw its caps

      let cx = ball * Math.sin(bearing) + gx * (micro ? 0.3 : 0.34) * UNIT + s * E.dx.x * UNIT;
      let cy = gy * (micro ? 0.2 : 0.22) * UNIT + (E.dy.x + r.dy) * UNIT + 0.1 * UNIT * E.h.x * (1 - open) + G.dive.x * UNIT;
      cx = lerp(cx, s * Math.cos(this.theta) * half, orbit);
      cy = lerp(cy, s * Math.sin(this.theta) * half * 0.6, orbit);
      const fx = (cx * cr - cy * sr) * scale + (G.px.x + raw.px) * UNIT, fy = (cx * sr + cy * cr) * scale + (G.py.x + raw.py) * UNIT;
      const angle = ((s * E.rot.x * Math.PI) / 180) * (1 - orbit) + roll, ca = Math.cos(angle), sa = Math.sin(angle);
      const place = (p) => [fx + (p[0] * ca - p[1] * sa) * scale, fy + (p[0] * sa + p[1] * ca) * scale];

      // Lid and floor: one convex window the stroke is seen through.
      const lid = clamp(E.lid.x, 0, 0.9);
      let windowPoly = null;
      if (lid > 0.004 || diving) {
        const far = 4 * UNIT;
        let poly = [[-far, -far], [far, -far], [far, far], [-far, far]];
        if (lid > 0.004) {
          const tan = Math.tan((30 * E.slant.x * slantK * Math.PI) / 180);
          const top = -h / 2 - Math.abs(tan) * (w / 2) + lid * (h + Math.abs(tan) * w);
          poly = clip(poly, (p) => p[1] - (top - tan * p[0] * s));
        }
        poly = poly.map(place);
        if (diving) poly = clip(poly, (p) => floor - p[1]);
        windowPoly = poly;
      }
      out.push({
        d: local.map(place).map((p, k) => (k ? 'L' : 'M') + p[0].toFixed(2) + ' ' + p[1].toFixed(2)).join(''),
        width: Math.max(0.5, thick * scale),
        alpha: clamp(G.dim.x + this.add.eye[i].alpha, 0.05, 1),
        window: windowPoly && windowPoly.length >= 3 ? windowPoly.map((p, k) => (k ? 'L' : 'M') + p[0].toFixed(2) + ' ' + p[1].toFixed(2)).join('') + 'Z' : windowPoly ? 'M0 0Z' : null,
      });
    }
    return out;
  }

  _render() {
    const built = {};
    for (const view of this.views) {
      const frame = built[view.optical] ?? (built[view.optical] = this._build(view.optical));
      for (let i = 0; i < 2; i++) {
        const eye = frame[i], node = view.eyes[i];
        if (!eye) { node.path.setAttribute('d', ''); continue; }
        node.path.setAttribute('d', eye.d);
        node.path.setAttribute('stroke-width', eye.width.toFixed(2));
        node.path.setAttribute('opacity', eye.alpha.toFixed(3));
        if (eye.window) { node.clipPath.setAttribute('d', eye.window); if (!node.clipped) { node.path.setAttribute('clip-path', node.clipRef); node.clipped = true; } }
        else if (node.clipped) { node.path.removeAttribute('clip-path'); node.clipped = false; }
      }
    }
    this.frames = built;
  }
}

/// Draw one expression, still, into an svg: for the expression sheet.
export function drawStill(svg, shape, optical = 'display') {
  const eyes = new Eyes();
  const poses = pair(shape);
  for (let i = 0; i < 2; i++) for (const key of Object.keys(EYE)) eyes.E[i][key].x = poses[i][key];
  eyes.addView(svg, { optical });
  eyes._render();
}
