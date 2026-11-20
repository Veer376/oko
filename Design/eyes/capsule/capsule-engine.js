(() => {
  'use strict';

  // =========================================================================
  // OKO CAPSULE EYE RIG — FULL 3D SPHERE + 120 Hz 2ND-ORDER SPRING ENGINE
  //
  // Faithful architectural port of Design/eyes/engine.js recalibrated
  // microscopically for the short capsule geometry:
  //   ratio = 0.74  (eye width / height, matching Oko wordmark proportion)
  //   gap   = 1.26  (centre-to-centre in eye heights; 0.52 clear inner gap)
  //   tilt  = 0     (calm upright rest; expressive tilts preserved per shape)
  //   slant = 28    (lid slant degrees)
  //   R     = 1.18 * UNIT (spherical ball sized for 0.74 capsule clearance)
  // =========================================================================

  const STEP = 1 / 120;
  const UNIT = 100;
  const TAU = 2 * Math.PI;
  const NS = 'http://www.w3.org/2000/svg';

  const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
  const lerp = (a, b, t) => a + (b - a) * t;
  const smooth = (u) => { u = clamp(u, 0, 1); return u * u * (3 - 2 * u); };
  const easeInOut = (u) => (u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2);
  const span = (s, from, to, edge = 0.12) => smooth((s - from) / edge) * (1 - smooth((s - (to - edge)) / edge));
  const once = (w, key, fn) => { if (!w.done[key]) { w.done[key] = true; fn(); } };

  const CAPSULE_GEOMETRY = {
    ratio: 0.74,
    gap: 1.26,
    tilt: 0,
    slant: 28,
  };

  // Notch-fixed flowing signal light field (identical to engine.js TONES)
  const INK = [244, 243, 238];
  const rgb = (hex) => [1, 3, 5].map((k) => parseInt(hex.slice(k, k + 2), 16));
  const blend = (a, b, t) => [lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t)];
  const LIGHT = { top: -1.35 * UNIT, bottom: 1.35 * UNIT, band: 0.9 * UNIT, lean: (16 * Math.PI) / 180, reach: 0.85 * UNIT };
  const TONES = {
    attention: { colors: ['#FFE08F', '#F5B04C', '#FF8B4A', '#F5B04C'].map(rgb), drift: -0.4, rises: true },
    failure:   { colors: ['#FFA48C', '#FF5A62', '#EE4468', '#FF5A62'].map(rgb), drift: 0.22, rises: false },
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

  class Voice {
    constructor(rand) { this.rand = rand; this.reset(); }
    reset() {
      this.clock = 0; this.env = 0; this.speaking = false; this.until = 0.25;
      this.nextSyllable = 0; this.attackUntil = 0; this.peak = 0; this.silence = 0; this.previous = 0;
    }
    step(dt, level = null) {
      const r = (lo, hi) => lo + this.rand() * (hi - lo);
      const out = { env: 0, speaking: false, syllable: false, stressed: false, phraseEnd: false, phraseStart: false };
      this.clock += dt;
      if (level != null) {
        this.silence = level > (this.speaking ? 0.05 : 0.12) ? 0 : this.silence + dt;
        if (!this.speaking && this.silence === 0) { this.speaking = true; out.phraseStart = true; }
        else if (this.speaking && this.silence > 0.35) { this.speaking = false; out.phraseEnd = true; }
        if (this.speaking && level - this.previous > 0.1 && this.clock >= this.nextSyllable) {
          out.syllable = true; out.stressed = level > 0.7; this.nextSyllable = this.clock + 0.12;
        }
        this.previous = level;
        this.env += (level - this.env) * (1 - Math.exp(-dt / (level > this.env ? 0.022 : 0.11)));
        out.env = this.env; out.speaking = this.speaking;
        return out;
      }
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

  function clip(poly, f) {
    const out = [];
    for (let i = 0; i < poly.length; i++) {
      const a = poly[i], b = poly[(i + 1) % poly.length], fa = f(a), fb = f(b);
      if (fa >= 0) out.push(a);
      if ((fa >= 0) !== (fb >= 0)) {
        const t = fa / (fa - fb);
        out.push([lerp(a[0], b[0], t), lerp(a[1], b[1], t)]);
      }
    }
    return out;
  }

  // Calibrated directly for ratio 0.74, gap 1.26, tilt 0
  const EYE = { h: 1, w: CAPSULE_GEOMETRY.ratio, rot: 0, bend: 0, kink: 0, lid: 0, slant: 0, dx: 0, dy: 0 };

  const SHAPES = {
    neutral: {},
    wide:   { h: 1.14, w: 0.82, rot: 0 },
    round:  { h: 0.84, w: 0.84, rot: 0 },
    dot:    { h: 0.38, w: 0.38, rot: 0 },
    slit:   { h: 0.28, w: 0.78, rot: 0 },
    closed: { h: 0.10, w: 0.72, rot: 0 },
    happy:  { h: 0.24, w: 0.80, rot: 0, bend: 0.44 },
    wince:  { h: 0.76, w: 0.24, rot: 0, bend: 0.46, kink: 1 },
    sad:    { h: 0.84, w: 0.70, rot: -12, lid: 0.22, slant: -0.6, dy: 0.10 },
    fierce: { h: 0.94, w: 0.72, rot: 7, lid: 0.30, slant: 1 },
    sleepy: { h: 0.96, w: 0.74, rot: 0, lid: 0.50, slant: 0, dy: 0.06 },
    pause:  { h: 0.94, w: 0.42, rot: 0 },
  };
  const SHAPE_NAMES = Object.keys(SHAPES);

  const one = (spec) => ({ ...EYE, ...(typeof spec === 'string' ? SHAPES[spec] : spec) });
  const pair = (spec) => (Array.isArray(spec) ? spec.map(one) : [one(spec), one(spec)]);

  // --- Working Gestures (recalibrated for 0.74 capsules) -------------------
  const GESTURES = {
    think: {
      enter(e, w) { w.dir = e.sign(); w.flip = e.t + e.range(2200, 3400); },
      tick(e, s, w) {
        const near = { h: 1.04, w: 0.76, rot: 2 }, far = { h: 0.80, w: 0.62, rot: 2 };
        e.override = w.dir > 0 ? pair([far, near]) : pair([near, far]);
        e.look(w.dir * 0.62, -0.78, false);
        e.add.roll += w.dir * 8 + 2 * Math.sin((e.t / 1000) * (TAU / 3.1));
        e.add.py -= 0.05;
        if (e.t >= w.flip) { w.dir = -w.dir; w.flip = e.t + e.range(2200, 3400); e.blink({ hold: 30 }); e.nod(0.5); }
      },
    },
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
          e.look(stops[0], 0, false); e.blink({ hold: 12 });
          w.next = e.t + e.range(260, 340);
        }
      },
    },
    search: {
      enter(e, w) { w.side = e.sign(); w.from = e.t; w.ping = e.range(0.3, 0.8); },
      tick(e, s, w) {
        const lens = { h: 0.90, w: 0.90, rot: 0 }, shut = { h: 0.12, w: 0.66, rot: 0, dy: 0.04 };
        e.override = w.side > 0 ? pair([shut, lens]) : pair([lens, shut]);
        const u = (e.t - w.from) / 1500;
        e.look(w.side * lerp(-0.95, 0.95, easeInOut(clamp(u, 0, 1))), 0.1, false);
        e.add.roll += w.side * 5;
        if (u > w.ping) once(w, 'ping', () => e.pop(0.7));
        if (u >= 1.12) { w.side = -w.side; w.from = e.t; w.ping = e.range(0.3, 0.8); w.done = {}; e.blink({ hold: 10 }); }
      },
    },
    type: {
      enter(e, w) { w.from = e.t; },
      tick(e, s, w) {
        const c = (e.t - w.from) / 1000, typing = c < 1.05;
        e.override = [one({ h: 0.66, w: 0.22, rot: 0, bend: 0.72, kink: 1 }), one({ h: 0.18, w: 0.64, rot: 0, dy: 0.28 })];
        e.look(0, 0, false);
        if (typing) e.raw.eye[1].dx += 0.05 * Math.floor(c / 0.15);
        else if ((c - 1.05) % 0.5 > 0.28) e.add.eye[1].alpha -= 1;
        if (!typing) once(w, 'return', () => { e.nod(0.6); e.pop(0.5); });
        if (c > 2.4) { w.from = e.t; w.done = {}; }
      },
    },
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
        if (e.t >= w.until && !w.aimed) {
          e.look(e.sign() * e.range(0.4, 1), e.range(-0.5, 0.8), false);
          w.aimed = true; w.until = e.t + e.range(380, 520);
        } else if (e.t >= w.until) {
          w.aimed = false; w.count += 1; w.from = e.t;
          if (w.count % 3 === 0) { w.phase = 'under'; e.hop(0.7); } else w.phase = 'press';
        }
      },
    },
    write: {
      enter(e, w) { w.from = e.t; },
      tick(e, s, w) {
        const u = (e.t - w.from) / 1700;
        e.override = pair({ h: 0.80, w: 0.60, rot: 0 });
        e.add.roll += 13;
        e.look(lerp(-0.8, 0.8, clamp(u, 0, 1)), 0.4, false);
        const ink = span(u, 0, 1, 0.08);
        e.raw.px += 0.17 * Math.cos(TAU * 3.1 * s) * ink; e.raw.py += 0.17 * Math.sin(TAU * 3.1 * s) * ink;
        if (u >= 1.1) { w.from = e.t; e.blink({ hold: 10 }); }
      },
    },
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
    compare: {
      tick(e, s) {
        const side = Math.floor(s / 0.6) % 2 ? 1 : -1;
        e.look(side * 0.85, 0, false);
        e.add.eye[side > 0 ? 1 : 0].dy -= 0.24; e.add.eye[side > 0 ? 0 : 1].dy += 0.24;
        e.add.roll += side * 5;
      },
    },
  };

  // --- One-Shot Acts -------------------------------------------------------
  const ACTS = {
    wake: {
      then: 'idle',
      enter(e) { e.override = pair('closed'); e.look(0, 0, false); },
      tick(e, s, w) {
        if (s < 0.5) e.add.py += 0.1;
        if (s > 0.14) once(w, 'try', () => { e.override = pair({ h: 0.34, w: 0.72, rot: 0 }); });
        if (s > 0.32) once(w, 'fall', () => { e.override = pair('closed'); });
        if (s > 0.52) once(w, 'open', () => { e.override = pair({ h: 1.20, w: 0.84, rot: 0 }); e.hop(1.6); e.pop(0.9); });
        if (s > 0.98) once(w, 'b1', () => e.blink({ hold: 12 }));
        if (s > 1.2) once(w, 'b2', () => e.blink({ hold: 12 }));
        if (s > 1.3) once(w, 'ease', () => { e.override = null; e.look(-0.85, 0, false); });
        if (s > 1.72) once(w, 'right', () => e.look(0.85, -0.05, false));
        if (s > 2.14) once(w, 'you', () => { e.look(0, 0, false); e.nod(0.8); e.pop(0.5); });
        return s >= 2.5;
      },
    },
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
    interrupted: {
      then: 'idle',
      enter(e) { e.override = pair('pause'); e.look(0, 0, false); e.hop(0.6); e.settle(); },
      tick(e, s, w) {
        e.add.gap -= 0.07 * span(s, 0, 1.0, 0.1); e.add.dim -= 0.2 * span(s, 0, 1.0, 0.1);
        if (s > 1.0) once(w, 'back', () => { e.override = null; e.blink({ hold: 110, slow: true }); });
        return s >= 1.7;
      },
    },
    approved: {
      tick(e, s) {
        e.override = s < 0.62 ? pair('happy') : null;
        e.raw.py += 0.24 * Math.max(0, Math.sin(TAU * (s / 0.34))) * (s < 0.68 ? 1 : 0);
        return s >= 0.85;
      },
    },
    denied: {
      tick(e, s) {
        e.override = s < 0.7 ? pair({ h: 0.64, w: 0.70, rot: 0, dy: 0.08 }) : null;
        e.raw.px += 0.24 * Math.sin(TAU * 3.6 * s) * Math.exp(-s / 0.3);
        return s >= 0.95;
      },
    },
    lookDown: {
      tick(e, s, w) {
        once(w, 'lift', () => e.hop(0.45));
        if (s > 0.1) once(w, 'down', () => e.look(-0.3, 1.1, false));
        e.add.py += 0.1 * span(s, 0.1, 1.05, 0.16);
        if (s > 0.58) once(w, 'across', () => e.look(0.3, 1.1, false));
        if (s > 1.05) once(w, 'up', () => { e.look(0, 0, false); e.hop(0.8); e.blink({ hold: 20 }); });
        return s >= 1.5;
      },
    },
    steer: {
      tick(e, s, w) {
        once(w, 'see', () => { e.look(-0.5, 0.8, false); e.override = pair('round'); e.pop(0.8); });
        if (s > 0.42) once(w, 'nod', () => { e.override = null; e.nod(1.1); });
        if (s > 0.8) once(w, 'back', () => e.look(0, 0, false));
        return s >= 1.0;
      },
    },
    found: {
      tick(e, s, w) {
        once(w, 'pop', () => { e.override = pair('round'); e.hop(1.1); e.pop(1); });
        if (s > 0.5) once(w, 'b', () => { e.override = null; e.blink({ hold: 10 }); });
        return s >= 0.8;
      },
    },
  };

  const IDLE_BITS = {
    focus(e, s) { const k = span(s, 0, 1.2, 0.16); e.add.lid += 0.28 * k; e.add.slant += k; e.add.rot += 4 * k; return s >= 1.2; },
    doubt(e, s, w) {
      w.side ??= e.sign() > 0 ? 1 : 0;
      const k = span(s, 0, 1.3, 0.16), i = w.side;
      e.add.eye[i].h -= 0.42 * k; e.add.eye[i].w += 0.06 * k; e.add.eye[1 - i].h += 0.08 * k; e.add.roll += (i ? -7 : 7) * k;
      return s >= 1.3;
    },
    around(e, s, w) {
      once(w, 'l', () => e.look(-0.85, -0.05));
      if (s > 0.7) once(w, 'r', () => e.look(0.85, -0.05));
      if (s > 1.4) once(w, 'c', () => e.look(0, 0));
      return s >= 1.7;
    },
    stretch(e, s, w) {
      const k = span(s, 0, 0.7, 0.2); e.add.h += 0.18 * k; e.add.w -= 0.05 * k; e.add.py -= 0.06 * k;
      if (s > 0.7) once(w, 'b', () => e.blink({ hold: 60 }));
      return s >= 1.0;
    },
    tilt(e, s, w) { w.dir ??= e.sign(); e.add.roll += w.dir * 10 * span(s, 0, 1.4, 0.3); return s >= 1.4; },
  };
  const IDLE_BIT_NAMES = Object.keys(IDLE_BITS);

  // --- States --------------------------------------------------------------
  const STATES = {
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
        if (e.idleBits && e.t >= e.nextBit) e.playBit(e.pick(IDLE_BIT_NAMES));
      },
    },
    sleep: {
      pose: 'closed', dim: 0.5, blink: null,
      tick(e) { const b = Math.sin((e.t / 1000) * (TAU / 5)); e.add.w += 0.05 * b; e.add.py += 0.1 + 0.02 * b; },
    },
    perk: {
      pose: { h: 0.48, w: 0.48, rot: 0 }, direct: true, blink: null,
      enter(e) { e.from = e.t; e.look(0, 0, false); },
      tick(e) {
        const u = (e.t - e.from) / 1000, wide = 0.24 * smooth((u - 0.12) / 0.7);
        const pulse = 0.03 * Math.sin(u * TAU * 1.6);
        e.add.h += wide; e.add.w += wide; e.raw.h += pulse; e.raw.w += pulse;
        e.add.py -= 0.03;
      },
    },
    listening: {
      pose: 'round', direct: true, blink: [5200, 9000],
      enter(e) { e.voice.reset(); e.lean = 0; e.hop(0.8); e.look(0, 0, false); },
      tick(e, dt) {
        const v = e.hear(dt);
        e.lean += ((v.speaking ? 1 : 0) - e.lean) * (1 - Math.exp(-dt / 0.4));
        const swell = 0.18 * v.env + 0.04 * e.lean;
        e.raw.h += swell; e.raw.w += swell;
        e.add.gap += 0.14 * e.lean;
        e.add.py -= 0.04 + 0.05 * e.lean;
        e.add.roll += 5 * Math.sin((e.t / 1000) * (TAU / 6.5));
        if (v.phraseEnd) { e.nod(1); if (e.chance(0.6)) e.at(150, () => e.blink()); }
        if (e.pointerFresh()) e.look(e.pointer.x * 0.25, e.pointer.y * 0.2, false); else e.look(0, 0, false);
      },
    },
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
    loading: {
      pose: 'dot', orbit: true, blink: null,
      enter(e) { e.orb = { from: e.t + 160 }; e.theta = 0; e.look(0, 0, false); },
      tick(e) {
        const beat = 0.8, u = Math.max(0, (e.t - e.orb.from) / 1000);
        const lap = Math.floor(u / beat), within = clamp((u - lap * beat) / 0.56, 0, 1);
        e.theta = (lap + easeInOut(within)) * Math.PI;
        if (within >= 1) { e.add.h += 0.18; e.add.w -= 0.08; }
      },
      exit(e) {
        e.theta = Math.atan2(Math.sin(e.theta), Math.cos(e.theta));
        if (Math.abs(e.theta) > Math.PI / 2) { e.E.reverse(); e.theta -= Math.sign(e.theta) * Math.PI; }
      },
    },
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
    speaking: {
      pose: { h: 0.94, w: 0.72, rot: 0 }, blink: [3800, 7000],
      enter(e) { e.voice.reset(); e.lag = 0; e.look(0, 0, false); },
      tick(e, dt) {
        const v = e.hear(dt);
        e.lag += (v.env - e.lag) * (1 - Math.exp(-dt / 0.03));
        const [l, r] = e.raw.eye;
        l.h += 0.42 * v.env; r.h += 0.38 * e.lag;
        l.w -= 0.12 * v.env; r.w -= 0.11 * e.lag;
        e.raw.py -= 0.05 * v.env;
        e.add.roll += 2.4 * Math.sin((e.t / 1000) * (TAU / 3.7));
        if (v.syllable && v.stressed) e.pop(0.4);
        if (v.phraseEnd) { if (e.chance(0.65)) e.blink(); if (e.chance(0.3)) e.look(e.sign() * 0.5, -0.2, false); }
        if (v.phraseStart) e.look(0, 0, false);
      },
    },
    access: {
      pose: 'wide', tone: 'attention', direct: true, blink: [4200, 7600],
      enter(e) { e.alert(); e.cycle = e.t + 1100; e.down = false; },
      tick(e) {
        e.add.gap -= 0.04;
        if (e.t >= e.cycle) {
          e.down = !e.down;
          if (e.down) { e.look(0, 0.95, false); e.cycle = e.t + e.range(800, 1050); }
          else { e.look(0, -0.1, false); e.hop(0.7); e.cycle = e.t + e.range(2200, 3000); }
        }
        if (e.down) { e.add.h -= 0.16; e.add.py += 0.06; }
      },
    },
    question: {
      pose: 'neutral', tone: 'attention', direct: true, blink: [4200, 7600],
      enter(e) { e.alert(); e.side = e.sign(); e.flip = e.t + e.range(3200, 4600); },
      tick(e) {
        const big = { h: 1.12, w: 0.80, rot: 0 }, small = { h: 0.80, w: 0.64, rot: 0 };
        if (!e.alerting) e.override = e.side > 0 ? pair([small, big]) : pair([big, small]);
        e.add.roll -= e.side * 14 + 1.5 * Math.sin((e.t / 1000) * (TAU / 5.2));
        if (e.t >= e.flip) { e.side = -e.side; e.flip = e.t + e.range(3200, 4600); e.blink({ hold: 25 }); e.hop(0.5); }
        if (e.pointerFresh()) e.look(e.pointer.x * 0.6, e.pointer.y * 0.5, false); else e.look(0, 0, false);
      },
    },
    stopping: {
      pose: 'pause', direct: true, blink: null,
      enter(e) { e.look(0, 0, false); },
      tick(e) { const k = 0.5 + 0.5 * Math.sin((e.t / 1000) * TAU * 1.3); for (const eye of e.add.eye) eye.alpha -= 0.5 * k; },
    },
    drowsy: {
      pose: 'neutral', blink: null,
      enter(e) { e.doze = { phase: 'heavy', from: e.t, wait: 1300, side: e.sign(), done: {} }; e.look(0, 0, false); },
      tick(e) {
        const d = e.doze, u = (e.t - d.from) / 1000;
        if (d.phase === 'heavy') {
          e.add.lid += 0.24; e.add.py += 0.03;
          if (u * 1000 >= d.wait) { d.phase = 'going'; d.from = e.t; d.side = e.sign(); }
        } else if (d.phase === 'going') {
          const k = smooth(u / 2);
          e.add.lid += 0.24 + 0.46 * k; e.add.py += 0.03 + 0.2 * k; e.add.roll += d.side * 10 * k;
          if (u > 2) { d.phase = 'gone'; d.from = e.t; e.at(200, () => e.z()); e.at(1150, () => e.z()); }
        } else if (d.phase === 'gone') {
          const breath = Math.sin(u * (TAU / 2.6));
          e.override = pair('closed');
          e.add.py += 0.24 + 0.02 * breath; e.add.roll += d.side * 10; e.add.w += 0.04 * breath; e.add.dim -= 0.25;
          if (u > 2.7) { d.phase = 'jolt'; d.from = e.t; d.done = {}; e.zs.length = 0; e.override = pair({ h: 1.20, w: 0.84, rot: 0 }); e.hop(1.9); e.pop(0.9); }
        } else {
          if (u > 0.3) once(d, 'left', () => e.look(-0.85, 0, false));
          if (u > 0.62) once(d, 'right', () => e.look(0.85, 0, false));
          if (u > 0.96) once(d, 'you', () => { e.look(0, 0, false); e.override = null; e.blink({ hold: 15 }); });
          if (u > 1.22) once(d, 'again', () => e.blink({ hold: 15 }));
          if (u > 1.6) { d.phase = 'heavy'; d.from = e.t; d.wait = e.range(2400, 3600); }
        }
      },
      exit(e) { e.zs.length = 0; },
    },
    failing: {
      pose: [{ ...SHAPES.sad, dy: 0.15 }, 'sad'], tone: 'failure', dim: 0.66, direct: true, oneShot: true, blink: null,
      enter(e) {
        e.at(4400, () => { if (e.autoRecover) e.setState('idle'); });
        if (e.reduced) return;
        e.override = pair({ h: 1.20, w: 0.84, rot: 0 }); e.hop(1.3); e.look(0, 0, false);
        e.at(120, () => { e.override = pair('wince'); e.shakeAt = e.t; });
        e.at(700, () => { e.override = [null, one('wince')]; e.look(0, 0.5, false); });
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

  // --- Core Rig Class ------------------------------------------------------
  class CapsuleEyes {
    constructor({ seed = 7, geometry = {}, onState, onAct } = {}) {
      this.geo = { ...CAPSULE_GEOMETRY, ...geometry };
      this.reach = 1;
      this.idleBits = true;
      this.showSphereGuide = false;
      this.rand = seeded(seed);
      this.onState = onState; this.onAct = onAct;
      this.t = 0; this.rate = 1; this.reduced = false; this.autoRecover = true;
      this.tool = null; this.work = null; this.playing = null; this.bit = null; this.level = null;
      const S = (x, w, z) => new Spring(x, w, z);
      this.G = {
        gx: S(0, 24, 0.8), gy: S(0, 24, 0.8), px: S(0, 16, 0.58), py: S(0, 16, 0.58),
        roll: S(0, 11, 0.7), scale: S(1, 18, 0.5), gap: S(1, 14, 0.8), dim: S(1, 7, 1),
        orbit: S(0, 12, 1), yaw: S(0, 11, 0.85), dive: S(0, 14, 0.75),
      };
      this.E = [0, 1].map(() => ({
        h: S(1, 21, 0.55), w: S(this.geo.ratio, 21, 0.55), rot: S(this.geo.tilt, 12, 0.7),
        bend: S(0, 19, 0.7), kink: S(0, 19, 1), lid: S(0, 14, 1), slant: S(0, 10, 0.9),
        dx: S(0, 16, 0.65), dy: S(0, 16, 0.65), open: S(1, 24, 1),
      }));
      this.openTarget = [1, 1]; this.openRate = [46, 24];
      const eye = () => ({ h: 0, w: 0, rot: 0, bend: 0, lid: 0, dx: 0, dy: 0, alpha: 0 });
      this.add = { h: 0, w: 0, rot: 0, lid: 0, slant: 0, px: 0, py: 0, roll: 0, scale: 0, gap: 0, dim: 0, eye: [eye(), eye()] };
      this.raw = { h: 0, w: 0, px: 0, py: 0, eye: [eye(), eye()] };
      this.queue = []; this.epoch = 0;
      this.pointer = { x: 0, y: 0, at: -1e9, active: false };
      this.voice = new Voice(this.rand);
      this.views = []; this.frames = {};
      this.override = null; this.theta = 0; this.shakeAt = null; this.alerting = false; this.zs = [];
      this.state = 'idle'; this.signal = null;
      this.field = { phase: 0 }; for (const name in TONES) this.field[name] = S(0, 8, 1);
      this._apply('idle', true);
    }

    addView(svg, { optical = 'display', guide = false } = {}) {
      const id = `cap-clip-${CapsuleEyes.serial = (CapsuleEyes.serial ?? 0) + 1}`;
      const defs = svg.appendChild(document.createElementNS(NS, 'defs'));
      const field = defs.appendChild(document.createElementNS(NS, 'linearGradient')); field.id = `${id}-light`;
      const sin = Math.sin(LIGHT.lean), cos = Math.cos(LIGHT.lean);
      for (const [k, v] of Object.entries({ gradientUnits: 'userSpaceOnUse', x1: LIGHT.top * sin, y1: LIGHT.top * cos, x2: LIGHT.bottom * sin, y2: LIGHT.bottom * cos })) {
        field.setAttribute(k, v);
      }
      const stops = Array.from({ length: Math.ceil((LIGHT.bottom - LIGHT.top) / LIGHT.band) + 2 }, () => field.appendChild(document.createElementNS(NS, 'stop')));
      let guideGroup = null;
      if (guide) {
        guideGroup = svg.appendChild(document.createElementNS(NS, 'g'));
        guideGroup.setAttribute('opacity', '0');
        guideGroup.style.transition = 'opacity 220ms ease';
        const R = UNIT * 1.18;
        const circle = document.createElementNS(NS, 'circle');
        circle.setAttribute('cx', '0'); circle.setAttribute('cy', '0'); circle.setAttribute('r', String(R));
        circle.setAttribute('fill', 'none'); circle.setAttribute('stroke', 'rgba(244,243,238,0.16)');
        circle.setAttribute('stroke-dasharray', '3 5'); circle.setAttribute('stroke-width', '1.2');
        guideGroup.appendChild(circle);
        const eq = document.createElementNS(NS, 'path');
        eq.setAttribute('fill', 'none'); eq.setAttribute('stroke', 'rgba(244,243,238,0.14)');
        eq.setAttribute('stroke-width', '1');
        guideGroup.appendChild(eq);
        const mer = document.createElementNS(NS, 'path');
        mer.setAttribute('fill', 'none'); mer.setAttribute('stroke', 'rgba(244,243,238,0.14)');
        mer.setAttribute('stroke-width', '1');
        guideGroup.appendChild(mer);
        guideGroup._eq = eq;
        guideGroup._mer = mer;
      }
      const eyes = [0, 1].map((i) => {
        const clipNode = defs.appendChild(document.createElementNS(NS, 'clipPath')); clipNode.id = `${id}-${i}`;
        const clipPath = clipNode.appendChild(document.createElementNS(NS, 'path'));
        const path = svg.appendChild(document.createElementNS(NS, 'path'));
        path.setAttribute('fill', 'currentColor');
        return { path, clipPath, clipRef: `url(#${id}-${i})`, clipped: false };
      });
      const marks = [0, 1].map(() => {
        const path = svg.appendChild(document.createElementNS(NS, 'path'));
        path.setAttribute('fill', 'none'); path.setAttribute('stroke', 'currentColor');
        path.setAttribute('stroke-linecap', 'round'); path.setAttribute('stroke-linejoin', 'round');
        return path;
      });
      this.views.push({ svg, eyes, marks, optical, stops, lightRef: `url(#${id}-light)`, lit: false, guideGroup });
    }

    setState(name) {
      if (!STATES[name] || (name === this.state && !STATES[name].oneShot && !this.playing)) return;
      this._enter(name);
    }
    act(name) {
      if (!ACTS[name]) return;
      if (this.reduced) { const then = ACTS[name].then; if (then) this.setState(then); return; }
      const then = ACTS[name].then;
      this._endAct(); this.settle();
      if (then && then !== this.state) {
        this.epoch += 1; this.behavior.exit?.(this); this.override = null; this.alerting = false;
        this._apply(then, true);
      }
      this.playing = { name, start: this.t, done: {} };
      this.bit = null;
      ACTS[name].enter?.(this, this.playing);
      this.pop(0.45);
      this.onAct?.(name);
    }
    setSignal(name) { this.signal = TONES[name] ? name : null; }
    setTool(name) { this.tool = GESTURES[name] ? name : null; }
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
    frame(optical = 'display') { return this._build(optical); }

    range(lo, hi) { return lo + this.rand() * (hi - lo); }
    chance(p) { return this.rand() < p; }
    sign() { return this.rand() < 0.5 ? -1 : 1; }
    pick(list) { return list[Math.floor(this.rand() * list.length)]; }
    pointerFresh() { return this.pointer.active && this.t - this.pointer.at < 1600; }
    at(ms, fn, scoped = true) {
      this.queue.push({ at: this.t + ms, fn, epoch: scoped ? this.epoch : null });
      this.queue.sort((a, b) => a.at - b.at);
    }
    look(x, y, mayBlink = true) {
      const far = Math.hypot(x * this.reach - this.G.gx.target, y * this.reach - this.G.gy.target) > 0.5;
      this.G.gx.target = x * this.reach; this.G.gy.target = y * this.reach;
      if (mayBlink && far && this.chance(0.4)) this.blink({ hold: 15 });
    }
    blink({ hold = 40, depth = 0, slow = false } = {}) {
      if (this.reduced) return;
      this.openTarget = [depth, depth];
      this.openRate = slow ? [15, 8] : [46, 24];
      this.at((slow ? 150 : 65) + hold, () => { this.openTarget = [1, 1]; }, false);
      if (slow) this.at(900 + hold, () => { this.openRate = [46, 24]; }, false);
    }
    z() { if (!this.reduced) this.zs.push({ born: this.t }); }
    hop(k) { if (!this.reduced) this.G.py.v -= k; }
    nod(k) { if (!this.reduced) this.G.py.v += k; }
    pop(k) { if (!this.reduced) this.G.scale.v += k; }
    alert() {
      if (this.reduced) return;
      this.alerting = true; this.override = pair('round'); this.hop(1.7); this.pop(0.9); this.look(0, 0, false);
      this.at(300, () => { this.alerting = false; this.override = null; });
    }
    settle() {
      const yaw = this.G.yaw;
      yaw.x = Math.atan2(Math.sin(yaw.x), Math.cos(yaw.x)); yaw.target = 0;
      this.G.dive.target = 0;
    }
    hear(dt) { return this.voice.step(dt, this.level); }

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
      this.state = name; this.behavior = STATES[name];
      this.onState?.(name);
      this.behavior.enter?.(this);
      if (!silent) this.pop(0.45);
      if (this.behavior.blink) this.nextBlink = this.t + this.range(...this.behavior.blink);
    }

    _step(dt) {
      this.t += dt * 1000;
      while (this.queue.length && this.queue[0].at <= this.t) {
        const job = this.queue.shift();
        if (job.epoch === null || job.epoch === this.epoch) job.fn();
      }
      if (this.zs.length && this.t - this.zs[0].born >= 1900) this.zs.shift();
      const lit = this.signal ?? this.behavior.tone;
      for (const name in TONES) {
        const level = this.field[name], was = level.x, tone = TONES[name];
        level.target = lit === name ? 1 : 0; level.step(dt);
        if (!this.reduced) this.field.phase += tone.drift * clamp(level.x, 0, 1) * dt + Math.sign(tone.drift) * 1.0 * Math.max(0, level.x - was);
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
          if (ACTS[act.name].then) { this.epoch += 1; b.enter?.(this); }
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

    _build(optical) {
      const micro = optical === 'micro';
      const weight = micro ? 1.12 : 1, slantK = micro ? 0.5 : 1;
      const { G, raw, geo } = this;
      const orbit = clamp(G.orbit.x, 0, 1), scale = G.scale.x;
      const roll = (G.roll.x * Math.PI) / 180, cr = Math.cos(roll), sr = Math.sin(roll);

      // True 3D spherical ball projection sized cleanly for 0.74 capsules (gap 1.26)
      const R = UNIT * 1.18, rim = 0.96 * R;
      const yaw = G.gx.x * (micro ? 0.36 : 0.40) + G.yaw.x;
      const pitch = G.gy.x * (micro ? 0.38 : 0.42);
      const slideX = G.gx.x * (micro ? 0.055 : 0.064) * UNIT, slideY = G.gy.x * (micro ? 0.04 : 0.044) * UNIT;
      const turning = Math.abs(yaw) > 1e-3 || Math.abs(pitch) > 1e-3;
      const cyw = Math.cos(yaw), syw = Math.sin(yaw), cp = Math.cos(pitch), sp = Math.sin(pitch);

      const turn = (x, y) => {
        if (!turning) return [x, y, 1];
        const d = Math.hypot(x, y), k = d > rim ? rim / d : 1, qx = x * k, qy = y * k;
        const z = Math.sqrt(R * R - qx * qx - qy * qy);
        const y1 = qy * cp + z * sp, z1 = -qy * sp + z * cp;
        let x2 = qx * cyw + z1 * syw; const z2 = -qx * syw + z1 * cyw;
        let y2 = y1;
        if (z2 < 0) { const m = Math.hypot(x2, y2) || 1; x2 *= R / m; y2 *= R / m; }
        return [x + x2 - qx, y + y2 - qy, z2 / R];
      };

      const half = (geo.gap * G.gap.x * UNIT) / 2;
      const floor = 0.62 * UNIT, diving = G.dive.x > 0.002;
      const eyes = [];

      for (let i = 0; i < 2; i++) {
        const s = i ? 1 : -1, E = this.E[i], r = raw.eye[i];
        const open = clamp(E.open.x, 0, 1.08);
        const depth = lerp(1, 1 + s * 0.14 * Math.sin(this.theta), orbit);
        let h = UNIT * Math.max(0.04, E.h.x + raw.h + r.h) * (0.07 + 0.93 * open) * depth;
        let w = UNIT * Math.max(0.04, E.w.x + raw.w + r.w) * (1 + 0.14 * (1 - open)) * depth;
        if (h >= w) w = Math.min(h, w * weight); else h = Math.min(w, h * weight);

        let hx = s * (half + (E.dx.x + r.dx) * UNIT), hy = E.dy.x * UNIT;
        hx = lerp(hx, s * Math.cos(this.theta) * half, orbit);
        hy = lerp(hy, s * Math.sin(this.theta) * half * 0.6, orbit);
        if (turn(hx, hy)[2] <= 0.03) { eyes.push(null); continue; }

        const angle = ((s * E.rot.x * Math.PI) / 180) * (1 - orbit), ca = Math.cos(angle), sa = Math.sin(angle);
        const after = r.dy * UNIT + 0.1 * UNIT * E.h.x * (1 - open) + G.dive.x * UNIT;
        const place = (p) => {
          const [tx, ty] = turn(hx + p[0] * ca - p[1] * sa, hy + p[0] * sa + p[1] * ca);
          const x = tx + slideX, y = ty + slideY + after;
          return [(x * cr - y * sr) * scale + (G.px.x + raw.px) * UNIT, (x * sr + y * cr) * scale + (G.py.x + raw.py) * UNIT];
        };

        const tall = h >= w, radius = (tall ? w : h) / 2, a = Math.abs(h - w) / 2;
        const offset = E.bend.x * 2 * a, kink = clamp(E.kink.x, 0, 1);
        const bent = Math.abs(offset) > 0.05, n = a < 0.01 ? 0 : bent ? 12 : 8;
        const spine = [];
        for (let k = 0; k <= n; k++) {
          const u = n ? -1 + (2 * k) / n : 0;
          const side = offset * lerp(1 - u * u, 1 - Math.abs(u), kink);
          spine.push(tall ? [-s * side, a * u] : [a * u, -side]);
        }
        const loops = [];
        const points = clamp(Math.ceil(radius * 0.6) + 12, 20, 48);
        const disc = (c) => {
          const pts = [];
          for (let k = 0; k < points; k++) {
            const ang = (k / points) * TAU;
            pts.push(place([c[0] + radius * Math.cos(ang), c[1] + radius * Math.sin(ang)]));
          }
          loops.push({ pts, round: true });
        };
        for (let k = 0; k <= n; k++) {
          if (k === 0 || k === n || bent) disc(spine[k]);
          if (k === n) break;
          const p = spine[k], q = spine[k + 1], len = Math.hypot(q[0] - p[0], q[1] - p[1]);
          if (len < 1e-3) continue;
          const nx = (-(q[1] - p[1]) / len) * radius, ny = ((q[0] - p[0]) / len) * radius;
          loops.push({ pts: [[p[0] - nx, p[1] - ny], [q[0] - nx, q[1] - ny], [q[0] + nx, q[1] + ny], [p[0] + nx, p[1] + ny]].map(place), round: false });
        }

        const lid = clamp(E.lid.x, 0, 0.9);
        let opening = null;
        if (lid > 0.004 || diving) {
          const far = 4 * UNIT, c = place([0, 0]), ex = place([1, 0]), ey = place([0, 1]);
          const linear = (p) => [c[0] + p[0] * (ex[0] - c[0]) + p[1] * (ey[0] - c[0]), c[1] + p[0] * (ex[1] - c[1]) + p[1] * (ey[1] - c[1])];
          let poly = [[-far, -far], [far, -far], [far, far], [-far, far]];
          if (lid > 0.004) {
            const tan = Math.tan((geo.slant * E.slant.x * slantK * Math.PI) / 180);
            const top = -h / 2 - Math.abs(tan) * (w / 2) + lid * (h + Math.abs(tan) * w);
            poly = clip(poly, (p) => p[1] - (top - tan * p[0] * s));
          }
          poly = poly.map(linear);
          if (diving) poly = clip(poly, (p) => floor - p[1]);
          if (poly.length < 3) { eyes.push(null); continue; }
          opening = poly;
        }
        eyes.push({ loops, alpha: clamp(G.dim.x + this.add.eye[i].alpha, 0.05, 1), window: opening });
      }

      const marks = this.zs.map((z) => {
        const u = (this.t - z.born) / 1900, size = UNIT * lerp(0.08, 0.17, u);
        const x = UNIT * (0.55 + 0.7 * u + 0.03 * Math.sin(u * 7)), y = UNIT * (-0.38 - 0.72 * u);
        return {
          pts: [[x - size, y - size], [x + size, y - size], [x - size, y + size], [x + size, y + size]],
          width: UNIT * (micro ? 0.11 : 0.075), alpha: 0.8 * span(u, 0, 1, 0.22),
        };
      });
      return { eyes, marks, yaw, pitch, R };
    }

    _light() {
      const levels = Object.keys(TONES).map((name) => [TONES[name], clamp(this.field[name].x, 0, 1)]).filter(([, level]) => level > 0.003);
      if (!levels.length) return null;
      const shift = Math.floor(this.field.phase), frac = this.field.phase - shift, length = LIGHT.bottom - LIGHT.top;
      const where = (k) => LIGHT.top + (k - 1 + frac) * LIGHT.band;
      const color = (k) => {
        const y = where(k), across = clamp((y + LIGHT.reach) / (2 * LIGHT.reach), 0, 1);
        let c = INK;
        for (const [tone, level] of levels) {
          const local = this.reduced ? level : smooth((level * 1.7 - (tone.rises ? 1 - across : across)) / 0.7);
          c = blend(c, tone.colors[(((k - shift) % 4) + 4) % 4], local);
        }
        return c;
      };
      const stop = (y, c) => ({ at: (y - LIGHT.top) / length, rgb: c });
      const last = Math.ceil(length / LIGHT.band) + 1, stops = [];
      for (let k = 0; k <= last; k++) {
        const y = where(k);
        if (y <= LIGHT.top) { if (where(k + 1) > LIGHT.top) stops.push(stop(LIGHT.top, blend(color(k), color(k + 1), (LIGHT.top - y) / LIGHT.band))); }
        else if (y < LIGHT.bottom) stops.push(stop(y, color(k)));
        else { stops.push(stop(LIGHT.bottom, blend(color(k - 1), color(k), (LIGHT.bottom - where(k - 1)) / LIGHT.band))); break; }
      }
      return stops;
    }

    _render() {
      const built = {}, light = this._light();
      for (const view of this.views) {
        if (!!light !== view.lit) { view.lit = !!light; for (const node of view.eyes) node.path.setAttribute('fill', light ? view.lightRef : 'currentColor'); }
        if (light) view.stops.forEach((node, k) => { const s = light[Math.min(k, light.length - 1)]; node.setAttribute('offset', s.at.toFixed(4)); node.setAttribute('stop-color', `rgb(${s.rgb.map(Math.round).join(' ')})`); });
        const frame = built[view.optical] ?? (built[view.optical] = this._build(view.optical));
        if (view.guideGroup) {
          view.guideGroup.setAttribute('opacity', this.showSphereGuide ? '1' : '0');
          if (this.showSphereGuide) {
            const R = frame.R, cp = Math.sin(frame.pitch) * R * 0.7, cy = Math.sin(frame.yaw) * R * 0.7;
            view.guideGroup._eq.setAttribute('d', `M ${-R} 0 Q 0 ${cp.toFixed(1)} ${R} 0`);
            view.guideGroup._mer.setAttribute('d', `M 0 ${-R} Q ${cy.toFixed(1)} 0 0 ${R}`);
          }
        }
        for (let i = 0; i < 2; i++) {
          const eye = frame.eyes[i], node = view.eyes[i];
          if (!eye) { node.path.setAttribute('d', ''); continue; }
          node.path.setAttribute('d', eyePath(eye));
          node.path.setAttribute('opacity', eye.alpha.toFixed(3));
          if (eye.window) { node.clipPath.setAttribute('d', polygon(eye.window)); if (!node.clipped) { node.path.setAttribute('clip-path', node.clipRef); node.clipped = true; } }
          else if (node.clipped) { node.path.removeAttribute('clip-path'); node.clipped = false; }
        }
        view.marks.forEach((node, k) => {
          const mark = frame.marks[k];
          node.setAttribute('d', mark ? 'M' + mark.pts.map(xy).join('L') : '');
          if (mark) { node.setAttribute('stroke-width', mark.width.toFixed(2)); node.setAttribute('opacity', mark.alpha.toFixed(3)); }
        });
      }
      this.frames = built;
    }
  }

  const xy = (p) => p[0].toFixed(2) + ' ' + p[1].toFixed(2);
  const polygon = (pts) => pts.map((p, k) => (k ? 'L' : 'M') + xy(p)).join('') + 'Z';
  const curve = (pts) => {
    const mid = (a, b) => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], n = pts.length;
    let d = 'M' + xy(mid(pts[n - 1], pts[0]));
    for (let k = 0; k < n; k++) d += 'Q' + xy(pts[k]) + ' ' + xy(mid(pts[k], pts[(k + 1) % n]));
    return d + 'Z';
  };
  const eyePath = (eye) => eye.loops.map((loop) => (loop.round ? curve(loop.pts) : polygon(loop.pts))).join('');

  function drawStill(svg, shape, optical = 'micro') {
    const eyes = new CapsuleEyes();
    const poses = pair(shape);
    for (let i = 0; i < 2; i++) for (const key of Object.keys(EYE)) eyes.E[i][key].x = poses[i][key];
    eyes.addView(svg, { optical });
    eyes._render();
  }

  // =========================================================================
  // SCENE MAP — ALL 28 OKO STATES, TOOL GESTURES & ACTS
  // =========================================================================
  const work = (tool) => (e) => { e.setTool(tool); e.setState('working'); };
  const state = (name) => (e) => e.setState(name);

  const SCENES = [
    { id: 'sleep', group: 'Rest', label: 'Asleep', note: 'Two lines, low and dim, breathing.', go: state('sleep') },
    { id: 'wake', group: 'Rest', label: 'Wake', note: 'It tries, falls back, then it is suddenly here: wide, a double blink, a look each way, and it finds you.', lead: ['sleep', 800], hold: 3200, go: (e) => e.act('wake') },
    { id: 'idle', group: 'Rest', label: 'Idle', note: 'Whole 0.74 capsules on a 3D sphere. Uneven blinks, glances, your pointer, and subtle idle bits.', go: state('idle') },
    { id: 'drowsy', group: 'Rest', label: 'Waited too long', note: 'Heavy lids, the head slides down, a z or two, then it jolts awake, looks both ways, and starts again.', go: state('drowsy') },

    { id: 'perk', group: 'Voice', label: 'Mic opening', note: 'The shortcut is down. The eyes close to a point and open like an aperture; listening is the same motion, finished.', go: state('perk') },
    { id: 'listening', group: 'Voice', label: 'Listening', note: 'Round means receiving. True circles open with your voice, part slightly, lean in, and nod on pauses.', go: state('listening') },
    { id: 'transcribing', group: 'Voice', label: 'Transcribing', note: 'Your words are being written down: two dots hop in turn.', go: state('transcribing') },
    { id: 'speaking', group: 'Voice', label: 'Speaking', note: 'Every syllable stretches vertically with volume conservation, the right eye a beat behind.', go: state('speaking') },

    { id: 'loading', group: 'Work', label: 'Connecting', note: 'The dots trade places across a 3D orbit once per beat.', go: state('loading') },
    { id: 'think', group: 'Work', label: 'Thinking', note: 'No tool yet. Up and away on the sphere, one eye smaller, changing its mind.', go: work(null) },
    { id: 'read', group: 'Work', label: 'Reading', note: 'Slits travel the line in fixations, snap back under a blink, and drop to the next line.', go: work('read') },
    { id: 'search', group: 'Work', label: 'Searching', note: 'One eye shut, the other a round lens sweeping over the sphere; swaps eyes at each end.', go: work('search') },
    { id: 'type', group: 'Work', label: 'Terminal', note: 'A chevron prompt and a cursor bar typing across, Return lands, and it blinks while running.', go: work('type') },
    { id: 'point', group: 'Work', label: 'Pointer', note: 'Moves to a place and presses it. Every third press it dives under the notch floor and peeks back.', go: work('point') },
    { id: 'write', group: 'Work', label: 'Writing', note: 'Tilted like a hand with a pen, drawing continuous loops along a line.', go: work('write') },
    { id: 'run', group: 'Work', label: 'Running', note: 'Winds up and spins a full 360° around the sphere, landing back in a focused brow.', go: work('run') },
    { id: 'compare', group: 'Work', label: 'Comparing', note: 'Weighing two things: the eyes tip like the pans of a scale.', go: work('compare') },

    { id: 'access', group: 'Needs you', label: 'Access', note: 'Jumps to get you, then looks down at what it wants and back up. Rising amber light sweeps through.', go: state('access') },
    { id: 'question', group: 'Needs you', label: 'Question', note: 'Jumps, then tilts with one eye larger, switching sides while waiting under rising amber light.', go: state('question') },

    { id: 'approved', group: 'Outcomes', label: 'Allowed', note: 'Two quick nods, smiling arches through them, straight back to work.', lead: ['access', 1500], go: (e) => { work('type')(e); e.act('approved'); } },
    { id: 'denied', group: 'Outcomes', label: 'Not now', note: 'A small damped shake with lowered eyes. Accepts it and carries on.', lead: ['access', 1500], go: (e) => { work(null)(e); e.act('denied'); } },
    { id: 'found', group: 'Outcomes', label: 'Found it', note: 'One bright wide round pop in the middle of the work.', lead: ['search', 1600], go: (e) => e.act('found') },
    { id: 'steer', group: 'Outcomes', label: 'New direction', note: 'Double-take down-left, acknowledging nod, back to work.', lead: ['type', 1500], go: (e) => e.act('steer') },
    { id: 'lookDown', group: 'Outcomes', label: 'Look down', note: 'Leans over the bottom edge of the sphere and scans across what it just inserted.', lead: ['idle', 800], go: (e) => e.act('lookDown') },
    { id: 'done', group: 'Outcomes', label: 'Done', note: 'A crouch, a spring hop, and smiling arches on the way up.', lead: ['type', 1500], go: (e) => e.act('done') },
    { id: 'stopping', group: 'Outcomes', label: 'Stopping', note: 'Stop was pressed and it has not let go yet: two upright bars, pulsing.', lead: ['run', 1400], hold: 2600, go: state('stopping') },
    { id: 'interrupted', group: 'Outcomes', label: 'Interrupted', note: 'Stopped cleanly. Never red: two upright bars, dead still, then slow blink back.', lead: ['read', 1500], go: (e) => e.act('interrupted') },
    { id: 'failing', group: 'Outcomes', label: 'Failed', note: 'Flinch, wince chevrons, damped shake, one eye gives up first, red sinks from above.', lead: ['think', 1300], hold: 5200, go: state('failing') },
  ];
  const BY_ID = Object.fromEntries(SCENES.map((s) => [s.id, s]));

  const STORY = [
    ['sleep', 0.9], ['wake', 2.7], ['idle', 2.2], ['perk', 0.5], ['listening', 4.2], ['transcribing', 1.4], ['loading', 1.3],
    ['think', 2.6], ['search', 3.3], ['found', 0.9], ['read', 2.8], ['access', 3.8], ['approved', 1.0], ['type', 2.6], ['steer', 1.1],
    ['write', 2.8], ['point', 5.4], ['run', 3.0], ['speaking', 4.6], ['lookDown', 1.6], ['done', 1.6], ['idle', 1.4],
    ['think', 1.6], ['stopping', 1.4], ['interrupted', 1.9], ['idle', 1.2], ['think', 1.6], ['failing', 4.8],
  ];

  // =========================================================================
  // PAGE WIRING
  // =========================================================================
  const $ = (id) => document.getElementById(id);
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const rigs = [];

  function makeRig(seed) {
    const rig = { eyes: new CapsuleEyes({ seed }), timer: 0, loop: 0 };
    rigs.push(rig);
    return rig;
  }

  function show(rig, id, { lead = true } = {}) {
    const scene = BY_ID[id];
    clearTimeout(rig.timer);
    if (lead && scene.lead) {
      BY_ID[scene.lead[0]].go(rig.eyes);
      rig.timer = setTimeout(() => scene.go(rig.eyes), scene.lead[1] / (rig.eyes.rate || 1));
    } else scene.go(rig.eyes);
  }
  const spanMs = (scene) => (scene.lead ? scene.lead[1] : 0) + (scene.hold ?? (scene.lead ? 2400 : 0));

  // Main hero + 4 specimens
  const main = makeRig(7);
  const hero = $('hero');
  main.eyes.addView(hero, { optical: 'display', guide: true });
  for (const id of ['notch-x3', 'notch-true', 'tab-eyes']) main.eyes.addView($(id), { optical: 'micro' });
  main.eyes.addView($('icon-eyes'), { optical: 'display' });

  // Live animated favicon
  const favicon = $('favicon');
  setInterval(() => {
    if (!favicon || document.hidden) return;
    const marks = main.eyes.frame('micro').eyes.map((eye) => (eye ? `<path d="${eyePath(eye)}" fill="#f4f3ee" opacity="${eye.alpha.toFixed(2)}"/>` : '')).join('');
    favicon.href = 'data:image/svg+xml,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="-116 -116 232 232"><rect x="-116" y="-116" width="232" height="232" rx="52"/>${marks}</svg>`);
  }, 180);

  const caption = $('caption');
  let capTimer = 0;
  function showCaption(scene) {
    caption.dataset.swap = '';
    clearTimeout(capTimer);
    capTimer = setTimeout(() => {
      $('scene-name').textContent = scene.label;
      $('scene-note').textContent = scene.note;
      delete caption.dataset.swap;
    }, 150);
  }

  const chips = {};
  function mark(id) { for (const [k, btn] of Object.entries(chips)) btn.setAttribute('aria-pressed', String(k === id)); }
  function select(id, opts) { show(main, id, opts); mark(id); showCaption(BY_ID[id]); }

  const groupsEl = $('groups');
  for (const groupName of [...new Set(SCENES.map((s) => s.group))]) {
    const row = document.createElement('div'); row.className = 'group';
    const title = document.createElement('span'); title.className = 'group__name'; title.textContent = groupName;
    if (groupName === 'Outcomes') { const sm = document.createElement('small'); sm.textContent = 'play once'; title.appendChild(sm); }
    const list = document.createElement('div'); list.className = 'chips';
    for (const scene of SCENES.filter((s) => s.group === groupName)) {
      const btn = document.createElement('button'); btn.type = 'button'; btn.textContent = scene.label;
      btn.addEventListener('click', () => { stopStory(); select(scene.id); });
      list.appendChild(btn);
      chips[scene.id] = btn;
    }
    row.appendChild(title); row.appendChild(list); groupsEl.appendChild(row);
  }
  mark('idle');

  const storyBtn = $('story');
  let storyTimer = 0, storyIdx = -1;
  function stopStory() {
    clearTimeout(storyTimer); storyIdx = -1;
    storyBtn.setAttribute('aria-pressed', 'false'); storyBtn.textContent = 'Play a whole turn';
  }
  function stepStory() {
    storyIdx += 1;
    if (storyIdx >= STORY.length) { stopStory(); select('idle'); return; }
    const [id, secs] = STORY[storyIdx];
    select(id, { lead: false });
    storyTimer = setTimeout(stepStory, (secs * 1000) / main.eyes.rate);
  }
  storyBtn.addEventListener('click', () => {
    if (storyIdx >= 0) { stopStory(); select('idle'); return; }
    storyBtn.setAttribute('aria-pressed', 'true'); storyBtn.textContent = 'Stop';
    stepStory();
  });

  function setSlow(on) {
    for (const r of rigs) r.eyes.rate = on ? 0.25 : 1;
    $('slow').setAttribute('aria-pressed', String(on));
  }
  $('slow').addEventListener('click', () => setSlow(main.eyes.rate === 1));
  addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key.toLowerCase() === 's') setSlow(main.eyes.rate === 1);
  });

  $('sphere-guide').addEventListener('click', () => {
    main.eyes.showSphereGuide = !main.eyes.showSphereGuide;
    $('sphere-guide').setAttribute('aria-pressed', String(main.eyes.showSphereGuide));
  });

  const sigBtns = { none: $('signal-none'), attention: $('signal-amber'), failure: $('signal-red') };
  function setSignal(sig) {
    main.eyes.setSignal(sig === 'none' ? null : sig);
    for (const [k, b] of Object.entries(sigBtns)) b.setAttribute('aria-pressed', String(k === sig));
  }
  sigBtns.none.addEventListener('click', () => setSignal('none'));
  sigBtns.attention.addEventListener('click', () => setSignal('attention'));
  sigBtns.failure.addEventListener('click', () => setSignal('failure'));

  addEventListener('pointermove', (e) => {
    const box = hero.getBoundingClientRect();
    const x = (e.clientX - (box.left + box.width / 2)) / (box.width * 0.9);
    const y = (e.clientY - (box.top + box.height / 2)) / (box.height * 1.1);
    main.eyes.setPointer(x, y);
  });
  document.documentElement.addEventListener('pointerleave', () => main.eyes.clearPointer());
  hero.addEventListener('pointerdown', () => main.eyes.poke());

  // Wall: every state at once
  const makeEyeSvg = () => {
    const svg = document.createElementNS(NS, 'svg');
    svg.setAttribute('class', 'eyes');
    svg.setAttribute('viewBox', '-122 -76 244 152');
    svg.setAttribute('aria-hidden', 'true');
    return svg;
  };

  const wall = $('wall'), wallRigs = [];
  let lastGroup = '';
  SCENES.forEach((scene, idx) => {
    if (scene.group !== lastGroup) {
      lastGroup = scene.group;
      const gLabel = document.createElement('p'); gLabel.className = 'wall__group'; gLabel.textContent = scene.group;
      wall.appendChild(gLabel);
    }
    const fig = document.createElement('figure');
    const shoulder = document.createElement('div'); shoulder.className = 'shoulder';
    const svg = makeEyeSvg(); shoulder.appendChild(svg);
    const cap = document.createElement('figcaption'); cap.textContent = scene.label;
    fig.appendChild(shoulder); fig.appendChild(cap); wall.appendChild(fig);

    const rig = makeRig(31 + idx * 17);
    rig.eyes.addView(svg, { optical: 'micro' });
    rig.eyes.paused = true;
    const loopMs = spanMs(scene);
    const play = () => { show(rig, scene.id); if (loopMs) rig.loop = setTimeout(play, (loopMs + 900) / rig.eyes.rate); };
    rig.play = play; wallRigs.push(rig);

    fig.addEventListener('click', () => {
      stopStory(); select(scene.id);
      hero.scrollIntoView({ behavior: reduce.matches ? 'auto' : 'smooth', block: 'center' });
    });
  });

  new IntersectionObserver((entries) => {
    const visible = entries.some((en) => en.isIntersecting);
    for (const rig of wallRigs) {
      if (visible === !rig.eyes.paused) continue;
      rig.eyes.paused = !visible; clearTimeout(rig.loop); clearTimeout(rig.timer);
      if (visible) rig.play();
    }
  }).observe(wall);

  for (const btn of document.querySelectorAll('[data-wall]')) {
    btn.addEventListener('click', () => {
      wall.dataset.size = btn.dataset.wall;
      for (const other of document.querySelectorAll('[data-wall]')) other.setAttribute('aria-pressed', String(other === btn));
    });
  }

  // Still Expression Sheet (all 12 shapes at 3x and 1x)
  const sheet = $('sheet');
  for (const name of SHAPE_NAMES) {
    const fig = document.createElement('figure');
    const row = document.createElement('div'); row.className = 'shoulders';
    for (const k of [2.3, 1]) {
      const sh = document.createElement('div'); sh.className = 'shoulder'; sh.style.setProperty('--k', k);
      const svg = makeEyeSvg(); sh.appendChild(svg);
      drawStill(svg, name, 'micro');
      row.appendChild(sh);
    }
    const cap = document.createElement('figcaption'); cap.textContent = name;
    fig.appendChild(row); fig.appendChild(cap); sheet.appendChild(fig);
  }

  const applyMotion = () => { for (const r of rigs) r.eyes.setReducedMotion(reduce.matches); };
  reduce.addEventListener('change', applyMotion); applyMotion();
  for (const r of rigs) r.eyes.start();
  window.capsuleStudy = { main, rigs, show, select, SCENES };
})();
