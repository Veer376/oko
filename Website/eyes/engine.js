// The eye rig. Original geometry and behaviour: two parametric contours, no
// body, no imported path data. One simulation feeds every view, so a pose is
// always judged at hero, notch and favicon size at the same instant.
//
// Layering per simulated step (1/120 s, seeded, replayable):
//   state pose -> behaviour offsets -> springs -> contour -> lids -> projection
// A state never writes geometry directly; it only moves spring targets, so any
// interruption continues from the current pose instead of popping.

const STEP = 1 / 120;
const UNIT = 100; // one resting eye height in view units
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
const lerp = (a, b, t) => a + (b - a) * t;
const easeInOut = (u) => (u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2);

export const DEFAULT_GEOMETRY = {
  ratio: 0.43, // eye width / height
  gap: 0.92,   // centre-to-centre distance in eye heights
  tilt: 3,     // degrees each eye leans outward at the top: \ /
  brow: 0,     // resting upper-lid cut, share of eye height. At rest the eyes are whole; lids are gestures.
  slant: 30,   // degrees a lid descends toward the centre when it visits
  round: 1,    // 1 = pill, lower = rounded rectangle
};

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
/// The product replaces this with the actual capture/playback envelope.
class Voice {
  constructor(rand) { this.rand = rand; this.reset(); }
  reset() { this.clock = 0; this.env = 0; this.speaking = false; this.until = 0.22; this.nextSyllable = 0; this.attackUntil = 0; this.peak = 0; }
  step(dt) {
    const r = (lo, hi) => lo + this.rand() * (hi - lo);
    const out = { env: 0, syllable: false, stressed: false, phraseEnd: false, phraseStart: false };
    this.clock += dt;
    if (this.clock >= this.until) {
      this.speaking = !this.speaking;
      if (this.speaking) { this.until = this.clock + r(1.3, 3.4); this.nextSyllable = this.clock; out.phraseStart = true; }
      else { this.until = this.clock + r(0.42, 0.95); out.phraseEnd = true; }
    }
    if (this.speaking && this.clock >= this.nextSyllable) {
      out.syllable = true;
      out.stressed = this.rand() < 0.22;
      this.peak = out.stressed ? 1 : r(0.45, 0.8);
      this.attackUntil = this.clock + 0.04;
      this.nextSyllable = this.clock + r(0.14, 0.26);
    }
    const target = this.clock < this.attackUntil ? this.peak : 0;
    this.env += (target - this.env) * (1 - Math.exp(-dt / (target > this.env ? 0.022 : 0.11)));
    out.env = this.env;
    return out;
  }
}

/// Clockwise loop that starts at the top centre. Sampled points (not an SVG
/// rect) so lids, foreshortening and motion smear can reshape the outline.
function contour(w, h, r) {
  const hw = w / 2, hh = h / 2;
  r = Math.max(0.01, Math.min(r, hw, hh));
  const corners = [[hw - r, -hh + r, -90], [hw - r, hh - r, 0], [-hw + r, hh - r, 90], [-hw + r, -hh + r, 180]];
  const pts = [];
  for (let c = 0; c < 4; c++) {
    const [cx, cy, a0] = corners[c];
    for (let i = 0; i <= 10; i++) {
      const a = ((a0 + 9 * i) * Math.PI) / 180;
      pts.push([cx + r * Math.cos(a), cy + r * Math.sin(a)]);
    }
    const [nx, ny, na] = corners[(c + 1) % 4];
    const from = pts[pts.length - 1];
    const to = [nx + r * Math.cos((na * Math.PI) / 180), ny + r * Math.sin((na * Math.PI) / 180)];
    for (let j = 1; j < 6; j++) pts.push([lerp(from[0], to[0], j / 6), lerp(from[1], to[1], j / 6)]);
  }
  return pts;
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

/// Grow a convex clockwise loop by rho with round joins. Cutting an inset
/// outline and growing it back is what gives a lid the same soft corner as the
/// rest of the eye, instead of the hard edge a clip path would leave.
function inflate(poly, rho) {
  const loop = poly.filter((p, i) => { const q = poly[(i + poly.length - 1) % poly.length]; return Math.hypot(p[0] - q[0], p[1] - q[1]) > 1e-3; });
  const n = loop.length;
  if (n < 3) return poly;
  const angles = loop.map((p, i) => { const q = loop[(i + 1) % n]; return Math.atan2(-(q[0] - p[0]), q[1] - p[1]); });
  const out = [];
  for (let i = 0; i < n; i++) {
    const from = angles[(i + n - 1) % n];
    let turn = angles[i] - from;
    while (turn > Math.PI) turn -= 2 * Math.PI;
    while (turn < -Math.PI) turn += 2 * Math.PI;
    turn = Math.max(0, turn);
    const steps = turn < 0.03 ? 0 : Math.ceil(turn / 0.2);
    for (let k = 0; k <= steps; k++) {
      const a = steps ? from + (turn * k) / steps : from + turn / 2;
      out.push([loop[i][0] + rho * Math.cos(a), loop[i][1] + rho * Math.sin(a)]);
    }
  }
  return out;
}

const pose = (p) => ({ tilt: 1, brow: 1, lid: 0, slant: 1, h: 1, w: 1, fy: 0, dim: 1, round: null, dot: false, ...p });

const ORBIT_MOVE = 0.56, ORBIT_DWELL = 0.24;
const smooth = (u) => { u = clamp(u, 0, 1); return u * u * (3 - 2 * u); };
/// Envelope that rises over `edge` seconds after `from` and falls before `to`.
const window_ = (s, from, to, edge = 0.16) => smooth((s - from) / edge) * (1 - smooth((s - (to - edge)) / edge));
const once = (w, key, fn) => { if (!w.done[key]) { w.done[key] = true; fn(); } };

// Working gestures. Each is a pure function of its own elapsed seconds `s`
// and returns true when finished, so any of them can be replayed, slowed or
// interrupted mid-way. In the product the running tool chooses the gesture;
// here a shuffled bag does.
const GESTURES = {
  // Home: fixations along a line, a return sweep, a glance up at you.
  read: {
    enter(e, w) { w.i = 0; w.line = 0; w.every = 3; w.next = e.t + 200; w.check = 0; w.until = e.t + e.range(3400, 5400); },
    tick(e, s, w) {
      const stops = [-0.58, -0.2, 0.18, 0.55];
      if (e.t < w.check) { e.add.lid -= 0.12; e.add.h += 0.05; }
      if (e.t < w.next) return false;
      if (e.t >= w.until) return true; // only ever leaves on a fixation boundary
      const y = 0.2 + (w.line % 2) * 0.1 + e.range(-0.02, 0.02);
      if (w.i < stops.length) {
        e.look(stops[w.i] + e.range(-0.05, 0.05), y, false);
        e.G.fy.v += 0.22; // each fixation lands with a small nod
        w.next = e.t + e.range(190, 340); w.i += 1;
      } else if ((w.line + 1) % w.every === 0) {
        w.line += 1; w.i = 0; w.every = 3 + Math.floor(e.rand() * 3);
        e.look(0, -0.05); w.check = e.t + e.range(480, 720); w.next = w.check;
      } else {
        w.line += 1; w.i = 1;
        e.look(stops[0], y, false);
        if (e.chance(0.4)) e.blink({ hold: 20 }); // blink hides the return sweep
        w.next = e.t + e.range(260, 380);
      }
      return false;
    },
  },

  // Looks round the back of the problem: off one edge, back from the other.
  turn: {
    enter(e, w) { w.dir = e.sign(); e.look(w.dir * 0.4, 0.06, false); },
    tick(e, s, w) {
      const yaw = e.G.yaw, wind = 0.2, spin = 1.15;
      if (s < wind + spin) { // wind up against the turn, then go all the way round
        // Sine easing keeps the eyes travelling the whole time; a steeper curve
        // spends the turn hidden behind the ball.
        yaw.x = w.dir * (s < wind ? -0.22 * Math.sin((s / wind) * (Math.PI / 2)) : lerp(-0.22, 2 * Math.PI, (1 - Math.cos(((s - wind) / spin) * Math.PI)) / 2));
        yaw.target = yaw.x; yaw.v = 0;
      } else once(w, 'land', () => { yaw.x = yaw.target = 0; e.G.fx.v += w.dir * 0.55; e.look(0, 0.2, false); });
      return s >= wind + spin + 0.3;
    },
  },

  // One slow pass through narrowed slits.
  sweep: {
    tick(e, s, w) {
      const slit = window_(s, 0, 2.4, 0.26);
      e.add.lid += 0.3 * slit; e.add.w += 0.3 * slit; // wider than tall, or a slit reads as a dot
      e.look(lerp(-0.85, 0.85, easeInOut(clamp((s - 0.34) / 1.55, 0, 1))), 0.12, false);
      if (s > 2.05) once(w, 'home', () => e.look(0, 0.2, false));
      return s >= 2.5;
    },
  },

  // Away and up, one eye narrowed: recalling something.
  think: {
    enter(e, w) { w.dir = e.sign(); e.look(w.dir * 0.55, -0.8); },
    tick(e, s, w) {
      const hold = window_(s, 0, 1.6, 0.2), far = w.dir > 0 ? 0 : 1;
      e.add.eye[far].lid += 0.12 * hold; e.add.eye[1 - far].lid -= 0.1 * hold; e.add.eye[1 - far].h += 0.04 * hold;
      e.add.fr += w.dir * 3 * hold;
      if (s > 1.6) once(w, 'back', () => e.look(0, 0.2));
      return s >= 2;
    },
  },

  // Reads past something, snaps back, widens: found it.
  doubleTake: {
    tick(e, s, w) {
      once(w, 'on', () => e.look(0.6, 0.2, false));
      if (s > 0.2) once(w, 'past', () => e.look(0.84, 0.22, false));
      if (s > 0.38) once(w, 'snap', () => e.look(0.16, 0.12, false));
      const wide = window_(s, 0.4, 1.2, 0.1);
      e.add.lid -= 0.26 * wide; e.add.h += 0.1 * wide; e.add.fs += 0.04 * wide;
      if (s > 0.64) once(w, 'blink1', () => e.blink({ hold: 10 }));
      if (s > 0.9) once(w, 'blink2', () => e.blink({ hold: 10 }));
      if (s > 1.2) once(w, 'resume', () => e.look(0.4, 0.2, false));
      return s >= 1.45;
    },
  },

  // Two keys: the eyes press down in alternation, in two bursts.
  type: {
    tick(e, s, w) {
      once(w, 'down', () => e.look(0, 0.55, false));
      const burst = Math.max(window_(s, 0.2, 0.88, 0.06), window_(s, 1.1, 1.72, 0.06));
      for (let i = 0; i < 2; i++) {
        const press = Math.max(0, Math.sin(2 * Math.PI * 6 * s + i * Math.PI)) * burst;
        e.add.eye[i].dy += 0.075 * press; e.add.eye[i].h -= 0.05 * press;
      }
      if (s > 1.75) once(w, 'up', () => e.look(0, 0.2, false));
      return s >= 1.95;
    },
  },

  // Weighs two things: hard left, hard right, twice.
  compare: {
    tick(e, s, w) {
      [-0.9, 0.9, -0.9, 0.9, 0].forEach((x, i) => { if (s >= i * 0.44) once(w, `stop${i}`, () => { e.look(x, 0.1, false); e.G.fy.v += 0.3; }); });
      return s >= 2.1;
    },
  },

  // Goes under into the work, peeks over the edge, comes back up.
  dive: {
    tick(e, s, w) {
      const dive = e.G.dive;
      once(w, 'hop', () => { e.G.fy.v -= 0.7; e.look(0, 0.3, false); });
      if (s > 0.12) once(w, 'sink', () => { dive.target = 1.4; });
      if (s > 0.95) once(w, 'peek', () => { dive.target = 0.62; e.look(0, 0, false); });
      if (s > 1.25) once(w, 'left', () => e.look(-0.6, 0, false));
      if (s > 1.62) once(w, 'right', () => e.look(0.6, 0, false));
      if (s > 2.0) once(w, 'rise', () => { dive.target = 0; e.look(0, 0.2, false); });
      return s >= 2.55;
    },
  },

  // Bears down on something hard, then lets go.
  crunch: {
    tick(e, s, w) {
      const grip = window_(s, 0, 1.3, 0.14);
      e.add.lid += 0.33 * grip; e.add.h -= 0.1 * grip; e.add.w += 0.2 * grip;
      e.shake = 0.006 * (Math.sin(2 * Math.PI * 19 * s) + 0.6 * Math.sin(2 * Math.PI * 31 * s)) * grip;
      if (s > 1.3) once(w, 'release', () => { e.G.fs.v += 0.9; });
      const relief = window_(s, 1.3, 1.75, 0.12);
      e.add.lid -= 0.15 * relief; e.add.h += 0.06 * relief;
      return s >= 1.9;
    },
  },
};

export const GESTURE_NAMES = Object.keys(GESTURES);

const STATES = {
  // Resting is still fierce, and whole: no lid sits on the eyes by default.
  // Life comes from uneven timing and from lids that visit and leave: both
  // lower to focus, one lowers in doubt, both dip while glancing away.
  idle: {
    pose: pose({}),
    blink: [2600, 6200],
    enter(e) { e.nextGaze = e.t + e.range(900, 2200); e.nextLid = e.t + e.range(3200, 5600) / e.idleLid.pace; e.lidUntil = 0; e.lidSide = 0; e.glanceLid = 0; },
    tick(e) {
      const breath = Math.sin((e.t / 1000) * ((2 * Math.PI) / 4.8));
      e.add.h += 0.014 * breath; e.add.fy -= 0.006 * breath;
      if (e.pointerFresh()) {
        e.look(e.pointer.x * 0.9, e.pointer.y * 0.8, false);
        e.nextGaze = e.t + e.range(1200, 2400);
      } else if (e.t >= e.nextGaze) {
        if (e.chance(0.24)) { // a real glance, then back
          const hold = e.range(520, 950);
          e.look(e.sign() * e.range(0.45, 0.8), e.range(-0.3, 0.15));
          e.at(hold, () => e.look(0, 0));
          e.glanceLid = e.t + hold;
          e.nextGaze = e.t + e.range(2600, 5200);
        } else {             // fixation drift
          e.look(e.range(-0.16, 0.16), e.range(-0.1, 0.08), false);
          e.nextGaze = e.t + e.range(1400, 3600);
        }
      }
      if (e.t >= e.nextLid) e.idleGesture();
      const depth = e.idleLid.depth;
      if (e.t < e.glanceLid) e.add.lid += 0.1 * depth;
      if (e.t < e.lidUntil) {
        if (e.lidSide === 0) { e.add.lid += 0.2 * depth; e.add.h -= 0.03; }                          // focus
        else { const i = e.lidSide < 0 ? 0 : 1; e.add.eye[i].lid += 0.26 * depth; e.add.eye[1 - i].h += 0.05; e.add.fr += 1.2 * e.lidSide; } // doubt
      }
    },
  },

  // The eyes shed their shape and trade places once per beat. Each swap rests
  // on the eye positions, so the face is glimpsed between moves.
  loading: {
    pose: pose({ tilt: 0, brow: 0, slant: 0, h: 0.34, dot: true, round: 1 }),
    orbit: true,
    enter(e) { e.orb = { moving: false, u: 0, until: e.t + 180 }; e.theta = 0; e.look(0, 0, false); },
    gate: (e) => !e.orb.moving,
    tick(e, dt) {
      const o = e.orb;
      if (e.reduced) { e.theta = 0; for (let i = 0; i < 2; i++) e.add.eye[i].alpha = -0.6 * (0.5 + 0.5 * Math.sin((e.t / 1000) * 5.2 + i * Math.PI)); return; }
      if (!o.moving) {
        e.add.h += 0.22; e.add.tilt += 0.5; e.add.round -= 0.12; // glimpse: dots stand up into eyes
        if (e.pending) { e._enter(e.pending); return; }
        if (e.t >= o.until) { o.moving = true; o.u = 0; }
      } else {
        o.u += dt / (ORBIT_MOVE * (e.pending ? 0.42 : 1)); // a requested exit finishes the swap, faster
        if (o.u >= 1) { // the dots are identical here: relabel so the left eye is always on the left at rest
          o.moving = false; o.u = 0; o.until = e.t + ORBIT_DWELL * 1000;
          e.vel.reverse(); e.last.reverse();
        }
      }
      e.theta = o.moving ? easeInOut(o.u) * Math.PI : 0;
    },
  },

  // Locked in. Reading is home; every few seconds it breaks into one short
  // gesture so a long task never looks like a loop.
  working: {
    pose: pose({ tilt: 1.15, lid: 0.27, slant: 1.2, h: 0.94 }),
    blink: [5200, 9500],
    enter(e) { e._gesture('read'); },
    tick(e) {
      if (e.request) { const name = e.request; e.request = null; e._gesture(name); }
      const w = e.work;
      if (GESTURES[w.name].tick(e, (e.t - w.start) / 1000, w)) e._gesture(w.name === 'read' ? e._nextGesture() : 'read');
    },
    exit(e) { e._settleGesture(); e.work = null; e.onGesture?.(null); },
  },

  // Speaking emits, listening receives: the voice never stretches these eyes.
  // Must read as "I hear you" on the very first frame: no blink in the way.
  listening: {
    pose: pose({ tilt: 0.25, brow: 0, slant: 0, h: 1.12, w: 1.06, fy: -0.035 }),
    via: 'direct',
    blink: [6500, 11000],
    enter(e) { e.voice.reset(); e.lean = 0; e._chooseListening(); },
    tick(e, dt) {
      const v = e.voice.step(dt);
      e.lean += ((e.voice.speaking ? 1 : 0) - e.lean) * (1 - Math.exp(-dt / 0.45)); // slow: follows phrases, not syllables
      if (v.phraseEnd) { e.G.fy.v += 0.9; if (e.chance(0.6)) e.at(120, () => e.blink()); } // nod on your pause
      if (e.listening === 'ear') {
        // The head turns left and tips, offering an ear; it leans further in
        // while you talk and eases back when you pause.
        const [left, right] = e.add.eye;
        e.look(-0.52 - 0.33 * e.lean, -0.04, false);
        e.add.fr -= 4 + 2.5 * e.lean; e.add.fs += 0.015 + 0.035 * e.lean;
        right.h += 0.08; right.w += 0.03;   // the near eye opens
        left.h -= 0.07; left.lid += 0.14;   // the far eye narrows with effort
      } else {
        // Stillness is the signal: wide, locked on, barely breathing.
        e.add.fs += 0.035 * e.lean;
        e.add.h += 0.005 * Math.sin((e.t / 1000) * ((2 * Math.PI) / 5.5));
        if (e.pointerFresh()) e.look(e.pointer.x * 0.22, e.pointer.y * 0.18, false); else e.look(0, 0, false);
      }
    },
  },

  // The eyes carry the voice: every syllable is a volume-preserving stretch.
  speaking: {
    pose: pose({ tilt: 0.6, brow: 0.35, slant: 0.6 }),
    blink: [3800, 7000],
    enter(e) { e.voice.reset(); e.lag = 0; e.look(0, 0, false); },
    tick(e, dt) {
      const v = e.voice.step(dt);
      e.lag += (v.env - e.lag) * (1 - Math.exp(-dt / 0.018)); // the right eye trails by a few ms
      const [l, r] = e.add.eye;
      l.h += 0.17 * v.env; r.h += 0.155 * e.lag;
      l.w -= 0.07 * v.env; r.w -= 0.065 * e.lag;
      e.add.fy -= 0.028 * v.env;
      e.add.fr += 1.3 * Math.sin((e.t / 1000) * ((2 * Math.PI) / 3.7));
      if (v.syllable && v.stressed) { e.G.fs.v += 0.35; e.add.lid -= 0.04; }
      if (v.phraseEnd) {
        if (e.chance(0.65)) e.blink();
        if (e.chance(0.3)) e.look(e.sign() * 0.5, -0.2, false); // finding the next words
      }
      if (v.phraseStart) e.look(0, 0, false);
      if (e.pointerFresh() && e.voice.speaking) e.look(e.pointer.x * 0.5, e.pointer.y * 0.4, false);
    },
  },

  // It needs you. Upright and open, head tipped like a question, watching you.
  // Now and then it glances at the thing it is asking about, then back.
  asking: {
    pose: pose({ tilt: 0.45, brow: 0.35, slant: 0.5, h: 1.05, w: 1.02, fy: -0.02 }),
    blink: [4200, 7600],
    enter(e) { e.nextNudge = e.t + e.range(900, 1400); e.glanceUntil = 0; e.look(0, 0, false); },
    tick(e) {
      e.add.fr += 4 + 0.8 * Math.sin((e.t / 1000) * ((2 * Math.PI) / 5.2));
      if (e.t >= e.nextNudge) {
        e.look(0.72, 0.04, false); e.G.fy.v -= 0.4;                     // look at it
        e.at(560, () => { e.look(0, 0, false); e.G.fs.v += 0.3; });     // then straight back at you
        e.glanceUntil = e.t + 560; e.nextNudge = e.t + e.range(3400, 5200);
      } else if (e.t >= e.glanceUntil && e.pointerFresh()) e.look(e.pointer.x * 0.7, e.pointer.y * 0.6, false);
    },
  },

  // Flinch, shake, drop. Then one look back up at you.
  failing: {
    pose: pose({ tilt: -0.75, brow: 0, lid: 0.3, slant: -0.9, h: 0.88, fy: 0.09, dim: 0.62 }),
    via: 'direct',
    oneShot: true,
    enter(e) {
      const flinch = pose({ tilt: 0.4, brow: 0, slant: 0, h: 1.15, w: 1.04, fy: -0.04 });
      const brace = pose({ tilt: 0.8, lid: 0.22, h: 0.78, w: 1.06 });
      e.at(4000, () => { if (e.autoRecover) e.setState('idle'); });
      if (e.reduced) return;
      e.override = [flinch, flinch];
      e.at(120, () => { e.override = [brace, brace]; e.shakeAt = e.t; });
      e.at(640, () => { e.override[0] = null; e.look(0, 0.4, false); }); // the left eye gives up first
      e.at(740, () => { e.override[1] = null; });
      e.at(1500, () => e.blink({ hold: 150, slow: true }));
      e.at(2350, () => { e.look(0, -0.08, false); e.at(560, () => e.look(0, 0.36, false)); });
    },
    tick(e) {
      if (e.shakeAt != null) {
        const s = (e.t - e.shakeAt) / 1000;
        if (s < 0.6) e.shake = 0.17 * Math.sin(2 * Math.PI * 5.4 * s) * Math.exp(-s / 0.17); else e.shakeAt = null;
      }
      if (!e.override[0]) { e.add.eye[0].dy += 0.022; e.add.eye[0].lid += 0.05; }
    },
    exit(e) { e.shakeAt = null; },
  },
};

export const STATE_NAMES = Object.keys(STATES);

export class Eyes {
  constructor({ seed = 7, geometry = {}, variant = {}, onState, onGesture } = {}) {
    this.geo = { ...DEFAULT_GEOMETRY, ...geometry };
    this.variant = { listening: 'auto', ...variant };
    this.idleLid = { depth: 1, pace: 1 }; // how far idle lids lower, and how often
    this.listening = 'still'; // the variant in use; 'auto' resolves to one each time listening begins
    this.rand = seeded(seed);
    this.onState = onState;
    this.onGesture = onGesture;
    this.work = null; this.request = null; this.bag = []; this.lean = 0;
    this.t = 0;          // simulated milliseconds
    this.rate = 1;       // 0.25 for slow-motion review
    this.reduced = false;
    this.autoRecover = true;
    const S = (x, w, z) => new Spring(x, w, z);
    this.G = { gx: S(0, 24, 0.8), gy: S(0, 24, 0.8), fx: S(0, 16, 0.6), fy: S(0, 16, 0.6), fr: S(0, 9, 0.8), fs: S(1, 18, 0.5), dim: S(1, 7, 1), orbit: S(0, 12, 1), yaw: S(0, 11, 0.85), dive: S(0, 14, 0.75) };
    this.E = [0, 1].map(() => ({ h: S(1, 20, 0.55), w: S(1, 20, 0.55), lid: S(0, 14, 1), slant: S(1, 10, 0.9), tilt: S(1, 9, 0.7), open: S(1, 24, 1), dy: S(0, 14, 0.7), round: S(this.geo.round, 14, 1) }));
    this.openTarget = [1, 1];
    this.openRate = [46, 24]; // lids close faster than they open
    this.add = { h: 0, w: 0, lid: 0, tilt: 0, round: 0, fy: 0, fr: 0, fs: 0, eye: [{ h: 0, w: 0, lid: 0, dy: 0, alpha: 0 }, { h: 0, w: 0, lid: 0, dy: 0, alpha: 0 }] };
    this.queue = [];
    this.epoch = 0;
    this.pointer = { x: 0, y: 0, at: -1e9, active: false };
    this.voice = new Voice(this.rand);
    this.views = [];
    this.override = [null, null];
    this.theta = 0; this.shake = 0; this.shakeAt = null; this.pending = null;
    this.last = [null, null]; this.vel = [[0, 0], [0, 0]];
    this.paths = {};
    this.state = 'idle';
    this.heldPose = STATES.idle.pose;
    this._apply('idle', true);
  }

  // --- public surface -----------------------------------------------------
  addView(svg, { optical = 'display' } = {}) {
    const ns = 'http://www.w3.org/2000/svg';
    const paths = [0, 1].map(() => svg.appendChild(document.createElementNS(ns, 'path')));
    this.views.push({ svg, paths, optical });
  }
  setState(name) {
    if (!STATES[name] || (name === this.state && !STATES[name].oneShot)) return;
    const current = this.behavior;
    // States that must be truthful on the first frame never wait for a gate.
    const urgent = STATES[name].via === 'direct' || this.reduced;
    if (current?.gate && !current.gate(this) && !urgent) { this.pending = name; this._announce(name); return; }
    this._enter(name);
  }
  setPointer(x, y) { this.pointer = { x: clamp(x, -1, 1), y: clamp(y, -1, 1), at: this.t, active: true }; }
  clearPointer() { this.pointer.active = false; }
  poke() { this.blink({ hold: 70, depth: 0.22 }); this.G.fs.v -= 1.5; }
  /// One idle lid gesture now: both lids (focus) or one (doubt). It leaves by itself and the eyes open whole again.
  idleGesture() {
    this.lidSide = this.chance(0.55) ? 0 : this.sign();
    this.lidUntil = this.t + this.range(800, 1500);
    this.nextLid = this.lidUntil + this.range(4200, 8200) / this.idleLid.pace;
  }
  setVariant(state, value) { this.variant[state] = value; if (state === 'listening') this._chooseListening(); }
  _chooseListening() { const v = this.variant.listening; this.listening = v === 'auto' ? (this.chance(0.5) ? 'still' : 'ear') : v; }
  /// Play one working gesture now (entering Working if needed).
  play(name) {
    if (!GESTURES[name]) return;
    this.request = name;
    if (this.state !== 'working') this.setState('working');
  }
  setReducedMotion(flag) {
    this.reduced = flag;
    const calm = (s) => { if (s.rest === undefined) s.rest = s.zeta; s.zeta = flag ? Math.max(1, s.rest) : s.rest; };
    Object.values(this.G).forEach(calm); this.E.forEach((e) => Object.values(e).forEach(calm));
  }
  start() {
    let last = performance.now(), acc = 0;
    this._render(STEP); // the first paint already has eyes, before any frame callback
    const loop = (now) => {
      this.raf = requestAnimationFrame(loop);
      if (document.hidden || this.paused) { last = now; return; }
      const real = Math.min(0.066, (now - last) / 1000); last = now;
      acc += real * this.rate;
      while (acc >= STEP) { this._step(STEP); acc -= STEP; }
      this._render(Math.max(real * this.rate, 1e-4));
    };
    this.raf = requestAnimationFrame(loop);
  }

  /// Deterministic review: pause the clock, then advance exact simulated time.
  advance(seconds) {
    for (let left = seconds; left > 1e-9; left -= 1 / 60) {
      const slice = Math.min(1 / 60, left);
      for (let acc = slice; acc > 1e-9; acc -= STEP) this._step(Math.min(STEP, acc));
      this._render(slice);
    }
  }

  // --- helpers used by states ---------------------------------------------
  range(lo, hi) { return lo + this.rand() * (hi - lo); }
  chance(p) { return this.rand() < p; }
  sign() { return this.rand() < 0.5 ? -1 : 1; }
  pointerFresh() { return this.pointer.active && this.t - this.pointer.at < 1600; }
  /// Scoped jobs die with the state that scheduled them; unscoped ones (a lid
  /// that must reopen) always run.
  at(ms, fn, scoped = true) {
    this.queue.push({ at: this.t + ms, fn, epoch: scoped ? this.epoch : null });
    this.queue.sort((a, b) => a.at - b.at);
  }
  look(x, y, mayBlink = true) {
    const far = Math.hypot(x - this.G.gx.target, y - this.G.gy.target) > 0.5;
    this.G.gx.target = x; this.G.gy.target = y;
    if (mayBlink && far && this.chance(0.4)) this.blink({ hold: 15 }); // people blink across big saccades
  }
  blink({ hold = 40, depth = 0, slow = false } = {}) {
    if (this.reduced) return;
    this.openTarget = [depth, depth];
    this.openRate = slow ? [15, 8] : [46, 24];
    this.at((slow ? 150 : 65) + hold, () => { this.openTarget = [1, 1]; }, false);
    if (slow) this.at(900 + hold, () => { this.openRate = [46, 24]; }, false);
  }

  // --- working gestures ---------------------------------------------------
  _gesture(name) {
    this._settleGesture();
    this.work = { name, start: this.t, done: {} };
    GESTURES[name].enter?.(this, this.work);
    this.onGesture?.(name);
  }
  /// A gesture can be cut off anywhere: unwind the turn the short way round
  /// and surface from a dive, on springs, instead of snapping home.
  _settleGesture() {
    const yaw = this.G.yaw;
    yaw.x = Math.atan2(Math.sin(yaw.x), Math.cos(yaw.x));
    yaw.target = 0;
    this.G.dive.target = 0;
  }
  /// Shuffled bag: every gesture appears before any repeats, never twice running.
  _nextGesture() {
    if (!this.bag.length) {
      this.bag = GESTURE_NAMES.filter((name) => name !== 'read');
      for (let i = this.bag.length - 1; i > 0; i--) { const j = Math.floor(this.rand() * (i + 1)); [this.bag[i], this.bag[j]] = [this.bag[j], this.bag[i]]; }
      if (this.bag[this.bag.length - 1] === this.lastGesture) this.bag.reverse();
    }
    return (this.lastGesture = this.bag.pop());
  }

  // --- state machine ------------------------------------------------------
  _announce(name) { this.state = name; this.onState?.(name); }
  _enter(name) {
    const previous = this.behavior;
    this.pending = null;
    this.epoch += 1;
    previous?.exit?.(this);
    if (previous?.orbit && this.theta > Math.PI / 2) {
      // Interrupted past the halfway point: the dots are identical, so trade
      // their identities instead of letting them cross back through the centre.
      this.E.reverse(); this.vel.reverse(); this.last.reverse();
      this.theta -= Math.PI;
    }
    this.override = [null, null];
    this._announce(name);
    const via = this.reduced ? 'direct' : STATES[name].via ?? 'blink';
    if (via === 'blink') { // change expression behind closed lids
      if (previous) this.heldPose = previous.pose;
      this.behavior = null;
      this.blink({ hold: 45 });
      this.at(80, () => this._apply(name));
    } else this._apply(name);
  }
  _apply(name, silent = false) {
    this.behavior = STATES[name];
    this.behavior.enter?.(this);
    if (!silent && !this.reduced) this.G.fs.v += 0.45; // every state change is acknowledged
    if (this.behavior.blink) this.nextBlink = this.t + this.range(...this.behavior.blink);
  }

  _step(dt) {
    this.t += dt * 1000;
    while (this.queue.length && this.queue[0].at <= this.t) {
      const job = this.queue.shift();
      if (job.epoch === null || job.epoch === this.epoch) job.fn();
    }
    const add = this.add;
    add.h = add.w = add.lid = add.tilt = add.round = add.fy = add.fr = add.fs = 0;
    for (const a of add.eye) a.h = a.w = a.lid = a.dy = a.alpha = 0;
    this.shake = 0;

    const b = this.behavior;
    if (b) {
      if (!this.reduced || b.orbit) b.tick?.(this, dt);
      if (this.behavior !== b) return; // the tick handed over to a pending state
      if (b.blink && this.t >= this.nextBlink && !this.reduced) {
        this.blink();
        if (this.chance(0.16)) this.at(230, () => this.blink({ hold: 20 }));
        this.nextBlink = this.t + this.range(...b.blink);
      }
    }
    if (this.reduced) { this.G.gx.target = 0; this.G.gy.target = 0; }

    const base = b ? b.pose : this.heldPose;
    for (let i = 0; i < 2; i++) {
      const p = this.override[i] ?? base, E = this.E[i], a = add.eye[i];
      E.h.target = p.h + add.h + a.h;
      E.w.target = (p.dot ? p.h / this.geo.ratio : p.w) + add.w + a.w;
      E.lid.target = this.geo.brow * p.brow + p.lid + add.lid + a.lid;
      E.slant.target = p.slant;
      E.tilt.target = p.tilt + add.tilt;
      E.dy.target = a.dy;
      E.round.target = (p.round ?? this.geo.round) + add.round;
      E.open.target = this.openTarget[i];
      E.open.omega = this.openRate[E.open.target < E.open.x ? 0 : 1];
      for (const key in E) E[key].step(dt);
    }
    const g = this.override[0] ?? base, G = this.G;
    G.fy.target = g.fy + add.fy; G.dim.target = g.dim; G.fr.target = add.fr; G.fs.target = 1 + add.fs;
    G.orbit.target = b?.orbit && !this.reduced ? 1 : 0;
    for (const key in G) G[key].step(dt);
  }

  // --- projection ---------------------------------------------------------
  _build(optical) {
    const micro = optical === 'micro';
    // Optical sizing: under ~20 px a slanted lid turns to mush and thin pills
    // vanish, so small views get heavier eyes, calmer lids and no smear.
    const weight = micro ? 1.2 : 1, slantK = micro ? 0.6 : 1, gazeK = micro ? 0.6 : 1;
    const { geo, G } = this;
    const gx = G.gx.x, gy = G.gy.x, orbit = clamp(G.orbit.x, 0, 1);
    const fr = (G.fr.x * Math.PI) / 180, scale = G.fs.x;
    // The eyes sit on an invisible ball. Turning it slides them to its edge,
    // where they thin to nothing, pass behind and return from the far side.
    const ball = UNIT * (micro ? 0.78 : 1.05);
    const rest = Math.asin(clamp((geo.gap * UNIT) / (2 * ball), -0.95, 0.95));
    const floor = 0.6 * UNIT, diving = G.dive.x > 0.002; // the edge a dive goes under
    const d = [], centres = [], hidden = [];
    for (let i = 0; i < 2; i++) {
      const s = i ? 1 : -1, E = this.E[i];
      const open = clamp(E.open.x, 0, 1.08);
      const bearing = s * rest + G.yaw.x, facing = Math.cos(bearing);
      const turned = clamp(facing / Math.cos(rest), 0, 1.25); // 1 at rest, 0 at the edge
      if (facing <= 0.03) { d.push(''); centres.push(null); hidden.push(true); continue; }
      const toward = gx * s; // > 0: this eye is on the side being looked at, so it turns away from the viewer
      const fore = lerp(1 - 0.15 * Math.max(0, toward) * gazeK + 0.03 * Math.max(0, -toward) * gazeK, 1, orbit);
      const depth = lerp(1, 1 + s * 0.14 * Math.sin(this.theta), orbit); // the lower dot passes in front
      const h = UNIT * Math.max(0.04, E.h.x) * (0.07 + 0.93 * open) * (1 - 0.05 * Math.abs(gy) * gazeK) * depth * lerp(0.9, 1, Math.min(1, turned));
      const w = UNIT * geo.ratio * Math.max(0.05, E.w.x) * weight * (1 + 0.16 * (1 - open)) * fore * depth * turned;
      const r = (Math.min(w, h) / 2) * clamp(E.round.x, 0, 1);
      const rho = Math.min(r, 0.2 * w, h / 2 - 0.01); // lid corners are tighter than the base corners
      // At lid 0 the line only touches the outline, so the brow enters without a jump.
      const lid = clamp(E.lid.x, 0, 0.9);
      const tan = Math.tan((geo.slant * E.slant.x * slantK * Math.PI) / 180);
      const top = -h / 2 - Math.abs(tan) * (w / 2) + lid * (h + Math.abs(tan) * w) + rho * Math.sqrt(1 + tan * tan);
      const inner = clip(contour(w - 2 * rho, h - 2 * rho, r - rho), (p) => p[1] - (top - tan * p[0] * s));
      const pts = inflate(inner.length >= 3 ? inner : contour(0.02, 0.02, 0.01), rho);

      let cx = ball * Math.sin(bearing) * (1 - 0.1 * gx * gx * gazeK) + gx * 30 * gazeK;
      let cy = gy * 20 * gazeK + E.dy.x * UNIT + 0.1 * UNIT * E.h.x * (1 - open) + G.dive.x * UNIT; // lids meet below centre
      const radius = (geo.gap * UNIT) / 2;
      cx = lerp(cx, s * Math.cos(this.theta) * radius, orbit);
      cy = lerp(cy, s * Math.sin(this.theta) * radius * 0.6, orbit);
      cx += (G.fx.x + this.shake) * UNIT; cy += G.fy.x * UNIT;
      const fcx = (cx * Math.cos(fr) - cy * Math.sin(fr)) * scale, fcy = (cx * Math.sin(fr) + cy * Math.cos(fr)) * scale;
      centres.push([fcx, fcy]);

      const angle = ((s * geo.tilt * E.tilt.x * Math.PI) / 180) + fr;
      const cos = Math.cos(angle), sin = Math.sin(angle);
      const [vx, vy] = this.vel[i];
      const speed = Math.hypot(vx, vy);
      const stretch = micro ? 1 : 1 + clamp(speed * 0.00035, 0, 0.3); // smear along the direction of travel
      const ux = speed > 1 ? vx / speed : 1, uy = speed > 1 ? vy / speed : 0;
      const squeeze = 1 / Math.sqrt(stretch);
      let placed = pts.map((p) => {
        const x = (p[0] * cos - p[1] * sin) * scale, y = (p[0] * sin + p[1] * cos) * scale;
        const along = x * ux + y * uy, across = -x * uy + y * ux;
        return [fcx + along * stretch * ux - across * squeeze * uy, fcy + along * stretch * uy + across * squeeze * ux];
      });
      if (diving) placed = clip(placed, (p) => floor - p[1]);
      hidden.push(placed.length < 3);
      d.push(placed.length < 3 ? '' : placed.map((p, k) => (k ? 'L' : 'M') + p[0].toFixed(2) + ' ' + p[1].toFixed(2)).join('') + 'Z');
    }
    return { d, centres, hidden, alpha: [0, 1].map((i) => clamp(G.dim.x + this.add.eye[i].alpha, 0.05, 1)) };
  }

  _render(dt) {
    const built = {};
    for (const view of this.views) {
      const frame = built[view.optical] ?? (built[view.optical] = this._build(view.optical));
      for (let i = 0; i < 2; i++) {
        view.paths[i].setAttribute('d', frame.d[i]);
        view.paths[i].setAttribute('opacity', frame.alpha[i].toFixed(3));
      }
    }
    const display = built.display;
    if (display) for (let i = 0; i < 2; i++) {
      const c = display.centres[i], prev = this.last[i];
      // An eye that went behind the ball reappears elsewhere: that is not travel.
      if (!c) { this.last[i] = null; this.vel[i][0] = this.vel[i][1] = 0; continue; }
      if (prev) { this.vel[i][0] = lerp(this.vel[i][0], (c[0] - prev[0]) / dt, 0.5); this.vel[i][1] = lerp(this.vel[i][1], (c[1] - prev[1]) / dt, 0.5); }
      this.last[i] = c;
    }
    this.paths = built;
  }
}
