// Oko live presentation mark renderer: ring(), frame(), arrow(), point()
// Canonical Oko Present finish:
//   - frame: 0.70px rounded perimeter (14px radius, 52% naturalness, 4% wash) + 1.30px highlighted rounded corners
//   - ring:  clean organic ellipse (52% naturalness, 4% wash, no target ticks)
//   - arrow: 3.5px/3px dotted hairline + open chevron + post-draw light bead that glides once and rests at the tip
//   - pills: clean text-only smoked-glass pills (no dot)

import { makeArrow, arrowSize } from '../cursor/arrow.js';

export const FINISHES = [
  {
    id: 'baseline',
    name: 'Baseline',
    tag: 'Current locked design',
    summary: 'Rounded highlighted corners, clean organic ring, dotted arrow with resting focus dot.',
  },
  {
    id: 'nib',
    name: 'Nib Light',
    tag: 'Light at the nib, ink at rest',
    summary: 'One tapered hand stroke: palette gradient glides at the pen head while drawing, then cools into pure ink.',
  },
];

export const DEFAULT_TUNING = {
  borderWidth: 0.70,   // 0.5 .. 2.2 px perimeter hairline
  cornerWidth: 1.30,   // 1.0 .. 3.0 px highlighted rounded corners
  radius: 14,          // 4 .. 20 px
  dotLen: 3.5,         // 1 .. 6 px dash dot length
  dotGap: 3,           // 2 .. 10 px dash dot gap
  naturalness: 0.52,   // 0 (pure geometric) .. 1 (organic hand-drawn)
  wash: 0.04,          // 0 .. 0.12 interior tint
};

export const DEFAULT_NIB_TUNING = {
  strokeWidth: 1.75,   // 1.0 .. 2.8 px base stroke weight
  headLen: 72,         // 24 .. 140 px gliding gradient head length
  glowFade: 0.65,      // 0.2 .. 1.4 s cool-down fade after draw completes
  overshoot: 1.0,      // 0 .. 1.5 multiplier on hand-loop overshoot & growth
  taper: true,         // pen-pressure taper on stroke ends
};

export const PALETTES = {
  glacier: { name: 'Cobalt', colors: ['#5067ff', '#1598ff', '#00d9ff'], single: '#2E8BFF' },
  amber: { name: 'Amber', colors: ['#f2b25c', '#ff8c42'], single: '#F2B25C' },
  vermilion: { name: 'Vermilion', colors: ['#ff5a36', '#ff349d'], single: '#FF5A36' },
  jade: { name: 'Jade', colors: ['#2dd48f', '#21d9ef'], single: '#2DD48F' },
  orchid: { name: 'Orchid', colors: ['#9747ff', '#d449ff'], single: '#B968FF' },
};

function isLightBackdrop(backdrop) {
  return backdrop === 'settings' || backdrop === 'paper' || backdrop === 'white';
}

function adaptiveTone(backdrop) {
  if (isLightBackdrop(backdrop)) {
    return {
      ink: '#111216',
      inkRGB: '17, 18, 22',
      inkMuted: 'rgba(17, 18, 22, 0.34)',
      nibMuted: 'rgba(17, 18, 22, 0.38)',
      counter: 'rgba(255, 255, 255, 0.72)',
      nibCounter: 'rgba(255, 255, 255, 0.78)',
      isSplit: false,
    };
  }
  if (backdrop === 'split') {
    return {
      ink: '#F4F3EE',
      inkRGB: '244, 243, 238',
      inkMuted: 'rgba(244, 243, 238, 0.56)',
      nibMuted: 'rgba(244, 243, 238, 0.56)',
      counter: 'rgba(10, 11, 14, 0.74)',
      nibCounter: 'rgba(0, 0, 0, 0.74)',
      isSplit: true,
    };
  }
  return {
    ink: '#F4F3EE',
    inkRGB: '244, 243, 238',
    inkMuted: 'rgba(244, 243, 238, 0.36)',
    nibMuted: 'rgba(244, 243, 238, 0.42)',
    counter: 'rgba(10, 11, 14, 0.45)',
    nibCounter: 'rgba(0, 0, 0, 0.55)',
    isSplit: false,
  };
}

// ── Nib Light ("One Hand") primitives — ported from Design/present/ideas/hand.js ──

const clamp01 = (v) => Math.max(0, Math.min(1, v));
const lerp = (a, b, t) => a + (b - a) * t;
const easeInOutCubic = (t) => {
  const u = clamp01(t);
  return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2;
};
const nibRgbCache = new Map();
function nibRgb(hex) {
  if (!nibRgbCache.has(hex)) {
    const v = parseInt(hex.slice(1), 16);
    nibRgbCache.set(hex, [(v >> 16) & 255, (v >> 8) & 255, v & 255]);
  }
  return nibRgbCache.get(hex);
}
function paletteAt(colors, f, alpha = 1) {
  const x = clamp01(f) * (colors.length - 1);
  const i = Math.min(colors.length - 2, Math.floor(x));
  const a = nibRgb(colors[i]);
  const b = nibRgb(colors[i + 1]);
  const k = x - i;
  return `rgba(${Math.round(lerp(a[0], b[0], k))},${Math.round(lerp(a[1], b[1], k))},${Math.round(lerp(a[2], b[2], k))},${alpha})`;
}

function nibDensify(pts, step = 3) {
  if (!pts.length) return [];
  const out = [pts[0]];
  for (let i = 1; i < pts.length; i++) {
    const [x0, y0] = pts[i - 1];
    const [x1, y1] = pts[i];
    const n = Math.max(1, Math.ceil(Math.hypot(x1 - x0, y1 - y0) / step));
    for (let k = 1; k <= n; k++) out.push([lerp(x0, x1, k / n), lerp(y0, y1, k / n)]);
  }
  return out;
}

function nibArcLengths(pts) {
  const cum = [0];
  for (let i = 1; i < pts.length; i++) {
    cum.push(cum[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
  }
  return cum;
}

function nibPointAt(pts, f) {
  const cum = nibArcLengths(pts);
  const target = clamp01(f) * (cum[cum.length - 1] || 1);
  for (let i = 1; i < pts.length; i++) {
    if (cum[i] >= target) {
      const k = (target - cum[i - 1]) / (cum[i] - cum[i - 1] || 1);
      return {
        x: lerp(pts[i - 1][0], pts[i][0], k),
        y: lerp(pts[i - 1][1], pts[i][1], k),
        angle: Math.atan2(pts[i][1] - pts[i - 1][1], pts[i][0] - pts[i - 1][0]),
      };
    }
  }
  const last = pts[pts.length - 1];
  const prev = pts[Math.max(0, pts.length - 2)];
  return { x: last[0], y: last[1], angle: Math.atan2(last[1] - prev[1], last[0] - prev[0]) };
}

/** Superellipse hand loop: hugs rounded controls, overshoots start & lifts off, leans -3 deg like Oko's eyes. */
function buildHandLoop(cx, cy, rx, ry, overshootScale = 1.0, steps = 140) {
  const start = -2.55;
  const sweep = Math.PI * 2 + 0.55 * overshootScale;
  const grow = 0.08 * overshootScale;
  const tilt = -0.052;
  const n = 2.6;
  const cosT = Math.cos(tilt);
  const sinT = Math.sin(tilt);
  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const f = i / steps;
    const a = start + sweep * f;
    const scale = 1 - grow / 2 + grow * f;
    const c = Math.cos(a);
    const s = Math.sin(a);
    const x = rx * scale * Math.sign(c) * Math.pow(Math.abs(c), 2 / n);
    const y = ry * scale * Math.sign(s) * Math.pow(Math.abs(s), 2 / n);
    pts.push([cx + x * cosT - y * sinT, cy + x * sinT + y * cosT]);
  }
  return pts;
}

/** Rounded rectangle starting just right of the top-left corner, clockwise. */
function buildHandRoundRect(x, y, w, h, r) {
  const rad = Math.max(4, Math.min(r, w / 2, h / 2));
  const pts = [];
  const arc = (cx, cy, a0) => {
    for (let i = 0; i <= 8; i++) {
      const a = a0 + (Math.PI / 2) * (i / 8);
      pts.push([cx + Math.cos(a) * rad, cy + Math.sin(a) * rad]);
    }
  };
  pts.push([x + rad, y]);
  arc(x + w - rad, y + rad, -Math.PI / 2);
  arc(x + w - rad, y + h - rad, 0);
  arc(x + rad, y + h - rad, Math.PI / 2);
  arc(x + rad, y + rad, Math.PI);
  return pts;
}

function buildHandCurve(p0, p1, bend = 0, steps = 48) {
  const dx = p1[0] - p0[0];
  const dy = p1[1] - p0[1];
  const len = Math.hypot(dx, dy) || 1;
  const c = [(p0[0] + p1[0]) / 2 - (dy / len) * bend, (p0[1] + p1[1]) / 2 + (dx / len) * bend];
  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const t = i / steps;
    const m = 1 - t;
    pts.push([
      m * m * p0[0] + 2 * m * t * c[0] + t * t * p1[0],
      m * m * p0[1] + 2 * m * t * c[1] + t * t * p1[1],
    ]);
  }
  return pts;
}

const nibTaperAt = (f) => Math.min(0.45 + 0.55 * clamp01(f / 0.1), 1 - 0.45 * clamp01((f - 0.84) / 0.16));

function drawNibPenTip(ctx, x, y, palette, strength = 1) {
  const last = palette.colors[palette.colors.length - 1];
  ctx.save();
  ctx.globalAlpha *= strength;
  ctx.fillStyle = paletteAt(palette.colors, 0.85, 0.9);
  ctx.shadowColor = last;
  ctx.shadowBlur = 9;
  ctx.beginPath();
  ctx.arc(x, y, 3, 0, Math.PI * 2);
  ctx.fill();
  ctx.shadowBlur = 0;
  ctx.fillStyle = '#ffffff';
  ctx.beginPath();
  ctx.arc(x, y, 1.25, 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();
}

function drawNibStroke(ctx, rawPts, tone, palette, {
  from = 0,
  to = 1,
  width = 1.75,
  glow = 0,
  taper = false,
  muted = false,
  tip = true,
  headLenMax = 72,
} = {}) {
  if (to <= from || rawPts.length < 2) return;
  const pts = nibDensify(rawPts, 3);
  const cum = nibArcLengths(pts);
  const total = cum[cum.length - 1] || 1;
  const a = from * total;
  const b = to * total;
  const parts = [];
  for (let i = 1; i < pts.length; i++) {
    if (cum[i] <= a || cum[i - 1] >= b) continue;
    const len = cum[i] - cum[i - 1] || 1;
    const f0 = Math.max(0, (a - cum[i - 1]) / len);
    const f1 = Math.min(1, (b - cum[i - 1]) / len);
    parts.push({
      p0: [lerp(pts[i - 1][0], pts[i][0], f0), lerp(pts[i - 1][1], pts[i][1], f0)],
      p1: [lerp(pts[i - 1][0], pts[i][0], f1), lerp(pts[i - 1][1], pts[i][1], f1)],
      s: (cum[i - 1] + cum[i]) / 2,
    });
  }
  if (!parts.length) return;
  const widthAt = (s) => (taper ? width * nibTaperAt(s / total) : width);
  const ink = muted ? tone.nibMuted : tone.ink;

  ctx.save();
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  if (!taper) {
    ctx.beginPath();
    ctx.moveTo(...parts[0].p0);
    for (const p of parts) ctx.lineTo(...p.p1);
    ctx.strokeStyle = tone.nibCounter;
    ctx.lineWidth = width + 2.2;
    ctx.stroke();
    ctx.strokeStyle = ink;
    ctx.lineWidth = width;
    ctx.stroke();
  } else {
    for (const pass of ['halo', 'ink']) {
      ctx.strokeStyle = pass === 'halo' ? tone.nibCounter : ink;
      for (const p of parts) {
        ctx.lineWidth = widthAt(p.s) + (pass === 'halo' ? 2.2 : 0);
        ctx.beginPath();
        ctx.moveTo(...p.p0);
        ctx.lineTo(...p.p1);
        ctx.stroke();
      }
    }
  }

  if (glow > 0.01) {
    const headLen = Math.min(headLenMax, (b - a) * 0.6);
    const headStart = b - headLen;
    ctx.shadowBlur = 6;
    for (const p of parts) {
      if (p.s < headStart) continue;
      const k = (p.s - headStart) / (headLen || 1);
      const color = paletteAt(palette.colors, k, Math.pow(k, 1.1) * glow);
      ctx.strokeStyle = color;
      ctx.shadowColor = color;
      ctx.lineWidth = widthAt(p.s) + 0.5;
      ctx.beginPath();
      ctx.moveTo(...p.p0);
      ctx.lineTo(...p.p1);
      ctx.stroke();
    }
    ctx.shadowBlur = 0;
    if (tip && to < 0.995) {
      const end = parts[parts.length - 1].p1;
      drawNibPenTip(ctx, end[0], end[1], palette, glow);
    }
  }
  ctx.restore();
}

function nibGlowFor(elapsed, drawDuration, fade = 0.65) {
  if (elapsed < 0) return 0;
  if (elapsed <= drawDuration) return 1;
  return 1 - clamp01((elapsed - drawDuration) / Math.max(0.05, fade));
}

function mulberry32(seed) {
  let a = seed >>> 0;
  return () => {
    a |= 0;
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function easeOutCubic(t) {
  const u = Math.max(0, Math.min(1, t));
  return 1 - Math.pow(1 - u, 3);
}

function easeOutBack(t) {
  const u = Math.max(0, Math.min(1, t));
  const c1 = 1.35;
  const c3 = c1 + 1;
  return 1 + c3 * Math.pow(u - 1, 3) + c1 * Math.pow(u - 1, 2);
}

function buildRingPoints(cx, cy, rx, ry, seed, naturalness, steps = 104) {
  const rand = mulberry32(seed);
  const startAngle = -Math.PI * 0.5 - naturalness * 0.6 + (rand() - 0.5) * 0.25 * naturalness;
  const totalSweep = Math.PI * 2 + naturalness * 0.46;
  const p1 = rand() * Math.PI * 2;
  const p2 = rand() * Math.PI * 2;
  const tilt = (rand() - 0.5) * 0.08 * naturalness;
  const cosT = Math.cos(tilt);
  const sinT = Math.sin(tilt);

  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const u = i / steps;
    const angle = startAngle + u * totalSweep;
    const wobble = 1
      + naturalness * (0.032 * Math.sin(2 * angle + p1) + 0.020 * Math.cos(3 * angle + p2) + 0.022 * (u - 0.48));
    const lx = Math.cos(angle) * rx * wobble;
    const ly = Math.sin(angle) * ry * wobble;
    pts.push([
      cx + lx * cosT - ly * sinT,
      cy + lx * sinT + ly * cosT,
    ]);
  }
  return pts;
}

function buildFramePoints(x, y, w, h, radius, seed, naturalness, stepsPerSide = 22) {
  const r = Math.min(radius, w / 2, h / 2);
  const rand = mulberry32(seed);
  const p1 = rand() * Math.PI * 2;
  const p2 = rand() * Math.PI * 2;
  const bow = naturalness * 3.2;

  const pts = [];
  const pushEdge = (x0, y0, x1, y1, nx, ny, phase) => {
    for (let i = 0; i <= stepsPerSide; i++) {
      const u = i / stepsPerSide;
      const arch = Math.sin(u * Math.PI) * bow * Math.sin(phase + u * 2.1);
      pts.push([
        x0 + (x1 - x0) * u + nx * arch,
        y0 + (y1 - y0) * u + ny * arch,
      ]);
    }
  };
  const pushArc = (cx, cy, a0, a1) => {
    const segs = 10;
    for (let i = 1; i <= segs; i++) {
      const a = a0 + (a1 - a0) * (i / segs);
      const j = 1 + naturalness * 0.04 * Math.sin(a * 3 + p1);
      pts.push([cx + Math.cos(a) * r * j, cy + Math.sin(a) * r * j]);
    }
  };

  pushEdge(x + r, y, x + w - r, y, 0, -1, p1);
  pushArc(x + w - r, y + r, -Math.PI * 0.5, 0);
  pushEdge(x + w, y + r, x + w, y + h - r, 1, 0, p2);
  pushArc(x + w - r, y + h - r, 0, Math.PI * 0.5);
  pushEdge(x + w - r, y + h, x + r, y + h, 0, 1, p1 + 1.4);
  pushArc(x + r, y + h - r, Math.PI * 0.5, Math.PI);
  pushEdge(x, y + h - r, x, y + r, -1, 0, p2 + 1.7);
  pushArc(x + r, y + r, Math.PI, Math.PI * 1.5);

  if (naturalness > 0.08) {
    const over = Math.min(24, w * 0.08 * naturalness);
    pts.push([x + r + over, y + (rand() - 0.5) * 1.8 * naturalness]);
  }
  return pts;
}

function buildArrowPoints(x0, y0, x1, y1, seed, customCurve, naturalness = 0.52, steps = 56) {
  const dx = x1 - x0;
  const dy = y1 - y0;
  const len = Math.hypot(dx, dy) || 1;
  const nx = -dy / len;
  const ny = dx / len;
  const rand = mulberry32(seed);
  const curveScale = 0.07 + naturalness * 0.10;
  const defaultBend = Math.min(44, Math.max(8, len * curveScale)) * (rand() > 0.5 ? 1 : -1);
  const bend = customCurve !== undefined ? customCurve : defaultBend;
  const cx = (x0 + x1) * 0.5 + nx * bend;
  const cy = (y0 + y1) * 0.5 + ny * bend;
  const phase = rand() * Math.PI * 2;

  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const t = i / steps;
    const mt = 1 - t;
    const micro = naturalness * 1.6 * Math.sin(t * Math.PI * 2 + phase) * Math.sin(t * Math.PI);
    pts.push([
      mt * mt * x0 + 2 * mt * t * cx + t * t * x1 + nx * micro,
      mt * mt * y0 + 2 * mt * t * cy + t * t * y1 + ny * micro,
    ]);
  }
  return { pts, cx, cy };
}

function slicePolyline(pts, progress) {
  if (progress <= 0 || pts.length < 2) return [];
  if (progress >= 1) return pts;
  const cum = [0];
  let total = 0;
  for (let i = 1; i < pts.length; i++) {
    total += Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]);
    cum.push(total);
  }
  const target = total * progress;
  const out = [pts[0]];
  for (let i = 1; i < pts.length; i++) {
    if (cum[i] >= target) {
      const segLen = cum[i] - cum[i - 1] || 1;
      const f = (target - cum[i - 1]) / segLen;
      out.push([
        pts[i - 1][0] + (pts[i][0] - pts[i - 1][0]) * f,
        pts[i - 1][1] + (pts[i][1] - pts[i - 1][1]) * f,
      ]);
      break;
    }
    out.push(pts[i]);
  }
  return out;
}

function pointAndAngleAt(pts, frac) {
  if (pts.length < 2) return { x: 0, y: 0, angle: 0 };
  const u = Math.max(0, Math.min(1, frac));
  const idx = u * (pts.length - 1);
  const i0 = Math.floor(idx);
  const i1 = Math.min(pts.length - 1, i0 + 1);
  const f = idx - i0;
  const x = pts[i0][0] + (pts[i1][0] - pts[i0][0]) * f;
  const y = pts[i0][1] + (pts[i1][1] - pts[i0][1]) * f;
  const pPrev = pts[Math.max(0, i0 - 1)];
  const pNext = pts[Math.min(pts.length - 1, i1 + 1)];
  const angle = Math.atan2(pNext[1] - pPrev[1], pNext[0] - pPrev[0]);
  return { x, y, angle };
}

function tracePolyline(ctx, pts) {
  if (pts.length < 2) return;
  ctx.beginPath();
  ctx.moveTo(pts[0][0], pts[0][1]);
  for (let i = 1; i < pts.length; i++) {
    ctx.lineTo(pts[i][0], pts[i][1]);
  }
}

export class PresentationRenderer {
  constructor(canvas, overlayLayer) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.layer = document.createElement('canvas');
    this.layerCtx = this.layer.getContext('2d');
    this.overlayLayer = overlayLayer;
    this.labelPool = new Map();
    this.pointerPool = new Map();
  }

  resize(width, height) {
    const dpr = window.devicePixelRatio || 1;
    const pw = Math.max(1, Math.round(width * dpr));
    const ph = Math.max(1, Math.round(height * dpr));
    if (this.canvas.width !== pw || this.canvas.height !== ph) {
      this.canvas.width = pw;
      this.canvas.height = ph;
    }
    if (this.layer.width !== pw || this.layer.height !== ph) {
      this.layer.width = pw;
      this.layer.height = ph;
    }
    this.width = width;
    this.height = height;
    this.dpr = dpr;
  }

  #drawLayered(ctx, alpha, drawFn) {
    if (alpha <= 0.005) return;
    const lctx = this.layerCtx;
    lctx.setTransform(1, 0, 0, 1, 0, 0);
    lctx.clearRect(0, 0, this.layer.width, this.layer.height);
    lctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    drawFn(lctx);
    ctx.save();
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalAlpha = Math.min(1, alpha);
    ctx.drawImage(this.layer, 0, 0);
    ctx.restore();
  }

  render(state, config) {
    const ctx = this.ctx;
    const W = this.width || this.canvas.clientWidth;
    const H = this.height || this.canvas.clientHeight;
    if (!W || !H) return;

    this.resize(W, H);
    ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    ctx.clearRect(0, 0, W, H);

    const finish = config.finish || 'baseline';
    const palette = PALETTES[config.palette] || PALETTES.glacier;
    const tone = adaptiveTone(config.backdrop || 'editor');
    const tuning = { ...DEFAULT_TUNING, ...(config.tuning || {}) };
    const nibTuning = { ...DEFAULT_NIB_TUNING, ...(config.nibTuning || {}) };
    const activeIds = new Set();
    const activePointerIds = new Set();

    const toX = (nx) => (nx / 1000) * W;
    const toY = (ny) => (ny / 1000) * H;
    const toW = (nw) => (nw / 1000) * W;
    const toH = (nh) => (nh / 1000) * H;

    for (const item of state.visibleMarks) {
      const { mark, isActiveBeat, age = 0, drawProgress, rawProgress = drawProgress, drawDuration = 0.45, labelProgress, opacity, elapsed } = item;
      ctx.save();
      ctx.globalAlpha = opacity;

      let labelAnchor = null;

      if (mark.type === 'ring') {
        const x = toX(mark.x);
        const y = toY(mark.y);
        const w = toW(mark.w);
        const h = toH(mark.h);
        const cx = x + w / 2;
        const cy = y + h / 2;
        const rx = w * 0.52;
        const ry = h * 0.54;

        if (finish === 'nib') {
          this.#drawNibRing(ctx, cx, cy, w, h, opacity, rawProgress, elapsed, drawDuration, age, tone, palette, nibTuning, config.reducedMotion);
        } else {
          this.#drawRing(ctx, cx, cy, rx, ry, mark.seed, drawProgress, isActiveBeat, tone, tuning);
        }
        labelAnchor = { x: cx, y: cy - ry - 12, altY: cy + ry + 12, align: 'center' };
      }

      if (mark.type === 'frame') {
        const x = toX(mark.x);
        const y = toY(mark.y);
        const w = toW(mark.w);
        const h = toH(mark.h);

        if (finish === 'nib') {
          this.#drawNibFrame(ctx, x, y, w, h, opacity, rawProgress, elapsed, drawDuration, age, tone, palette, nibTuning, config.reducedMotion);
        } else {
          this.#drawFrame(ctx, x, y, w, h, mark.seed, drawProgress, isActiveBeat, tone, tuning, config.reducedMotion);
        }
        labelAnchor = { x: x + 10, y: y - 12, altY: y + h + 12, align: 'left' };
      }

      if (mark.type === 'arrow') {
        const x0 = toX(mark.from[0]);
        const y0 = toY(mark.from[1]);
        const x1 = toX(mark.to[0]);
        const y1 = toY(mark.to[1]);

        if (finish === 'nib') {
          this.#drawNibArrow(ctx, x0, y0, x1, y1, mark.seed, mark.curve, opacity, rawProgress, elapsed, drawDuration, age, tone, palette, nibTuning, config.reducedMotion);
        } else {
          this.#drawArrow(ctx, x0, y0, x1, y1, mark.seed, mark.curve, drawProgress, elapsed, isActiveBeat, tone, palette, tuning, config.reducedMotion);
        }
        labelAnchor = { x: (x0 + x1) * 0.5, y: (y0 + y1) * 0.5 - 14, altY: (y0 + y1) * 0.5 + 18, align: 'center' };
      }

      if (mark.type === 'point') {
        const px = toX(mark.x);
        const py = toY(mark.y);
        activePointerIds.add(mark.id);
        this.#renderPointer(mark.id, px, py, palette, tone, opacity, drawProgress, elapsed, isActiveBeat, config.reducedMotion, finish);
        labelAnchor = { x: px + 26, y: py + 24, altY: py - 34, align: 'left' };
      }

      ctx.restore();

      if (mark.label && labelAnchor) {
        activeIds.add(mark.id);
        this.#updateLabel(mark.id, mark.label, labelAnchor, opacity * labelProgress, labelProgress, W, H, config.glassStyle);
      }
    }

    for (const [id, el] of this.labelPool.entries()) {
      if (!activeIds.has(id)) el.hidden = true;
    }
    for (const [id, entry] of this.pointerPool.entries()) {
      if (!activePointerIds.has(id)) entry.wrap.hidden = true;
    }
  }

  #drawNibRing(ctx, cx, cy, w, h, opacity, rawProgress, elapsed, drawDuration, age, tone, palette, nt, reducedMotion) {
    const to = reducedMotion ? 1 : easeInOutCubic(rawProgress);
    const glow = reducedMotion ? 0 : nibGlowFor(elapsed, drawDuration, nt.glowFade);
    const rx = w * 0.52;
    const ry = h * 0.54;
    const pts = buildHandLoop(cx, cy, rx, ry, nt.overshoot);
    const quiet = age >= 1;
    const width = quiet ? Math.max(1.0, nt.strokeWidth - 0.45) : nt.strokeWidth + 0.1;

    this.#drawLayered(ctx, opacity, (c) => {
      drawNibStroke(c, pts, tone, palette, {
        to,
        width,
        glow,
        taper: nt.taper,
        muted: quiet,
        tip: true,
        headLenMax: nt.headLen,
      });
    });
  }

  #drawNibFrame(ctx, x, y, w, h, opacity, rawProgress, elapsed, drawDuration, age, tone, palette, nt, reducedMotion) {
    const to = reducedMotion ? 1 : easeInOutCubic(rawProgress);
    const glow = reducedMotion ? 0 : nibGlowFor(elapsed, drawDuration, nt.glowFade + 0.15);
    const r = Math.max(6, Math.min(12, Math.min(w, h) * 0.18));
    const pts = buildHandRoundRect(x, y, w, h, r);
    const quiet = age >= 1;
    const width = quiet ? Math.max(1.0, nt.strokeWidth - 0.45) : Math.max(1.2, nt.strokeWidth - 0.1);

    this.#drawLayered(ctx, opacity, (c) => {
      drawNibStroke(c, pts, tone, palette, {
        to,
        width,
        glow,
        taper: false,
        muted: quiet,
        tip: true,
        headLenMax: nt.headLen,
      });
    });
  }

  #drawNibArrow(ctx, x0, y0, x1, y1, seed, customCurve, opacity, rawProgress, elapsed, drawDuration, age, tone, palette, nt, reducedMotion) {
    const dx = x1 - x0;
    const dy = y1 - y0;
    const len = Math.hypot(dx, dy) || 1;
    const rand = mulberry32(seed);
    const defaultBend = Math.min(44, Math.max(12, len * 0.12)) * (rand() > 0.5 ? 1 : -1);
    const bend = customCurve !== undefined ? customCurve : defaultBend;
    const pts = buildHandCurve([x0, y0], [x1, y1], bend, 56);

    const shaftTo = reducedMotion ? 1 : easeInOutCubic(rawProgress);
    const glow = reducedMotion ? 0 : nibGlowFor(elapsed, drawDuration, nt.glowFade);
    const quiet = age >= 1;
    const width = quiet ? Math.max(1.0, nt.strokeWidth - 0.45) : nt.strokeWidth;

    // Chevron draws in cleanly as the shaft lands (last 22% of draw).
    const chevRaw = reducedMotion ? 1 : clamp01((rawProgress - 0.78) / 0.22);
    const chevTo = easeInOutCubic(chevRaw);
    const tip = nibPointAt(pts, 1);
    const headSize = 11;
    const arm = (side) => [
      tip.x - Math.cos(tip.angle + side * 0.55) * headSize,
      tip.y - Math.sin(tip.angle + side * 0.55) * headSize,
    ];
    const chevPts = [arm(-1), [tip.x, tip.y], arm(1)];

    this.#drawLayered(ctx, opacity, (c) => {
      drawNibStroke(c, pts, tone, palette, {
        to: shaftTo,
        width,
        glow,
        taper: nt.taper,
        muted: quiet,
        tip: chevRaw <= 0.05,
        headLenMax: nt.headLen,
      });
      if (chevTo > 0.01) {
        drawNibStroke(c, chevPts, tone, palette, {
          to: chevTo,
          width: Math.max(1.1, width - 0.1),
          glow: glow * 0.9,
          taper: false,
          muted: quiet,
          tip: chevTo < 0.99,
          headLenMax: 32,
        });
      }
    });
  }

  #strokeCrispHairline(ctx, tone, width) {
    if (tone.isSplit) {
      ctx.save();
      ctx.strokeStyle = tone.counter;
      ctx.lineWidth = width + 1.4;
      ctx.stroke();
      ctx.restore();
    }
    ctx.strokeStyle = tone.ink;
    ctx.lineWidth = width;
    ctx.stroke();
  }

  #drawFrame(ctx, x, y, w, h, seed, progress, isActive, tone, t, reducedMotion) {
    const p = reducedMotion ? 1 : easeOutBack(progress);
    const snapOffset = (1 - Math.min(1.05, p)) * 10;
    const bx = x - snapOffset;
    const by = y - snapOffset;
    const bw = w + snapOffset * 2;
    const bh = h + snapOffset * 2;
    const r = Math.max(4, Math.min(t.radius, Math.min(bw, bh) * 0.25));
    const arm = Math.max(9, Math.min(18, Math.min(bw, bh) * 0.15));

    ctx.save();
    if (t.wash > 0.002) {
      this.#roundRectPath(ctx, bx, by, bw, bh, r);
      ctx.fillStyle = `rgba(${tone.inkRGB}, ${(t.wash * Math.min(1, progress * 1.3)).toFixed(3)})`;
      ctx.fill();
    }

    if (t.naturalness <= 0.02) {
      this.#roundRectPath(ctx, bx, by, bw, bh, r);
      ctx.strokeStyle = tone.inkMuted;
      ctx.lineWidth = t.borderWidth;
      ctx.stroke();
    } else {
      const fPts = buildFramePoints(bx, by, bw, bh, r, seed, t.naturalness);
      tracePolyline(ctx, fPts);
      ctx.strokeStyle = tone.inkMuted;
      ctx.lineWidth = t.borderWidth;
      ctx.stroke();
    }

    // Highlighted smoothly rounded corner brackets
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(bx, by + r + arm); ctx.lineTo(bx, by + r); ctx.quadraticCurveTo(bx, by, bx + r, by); ctx.lineTo(bx + r + arm, by);
    ctx.moveTo(bx + bw - r - arm, by); ctx.lineTo(bx + bw - r, by); ctx.quadraticCurveTo(bx + bw, by, bx + bw, by + r); ctx.lineTo(bx + bw, by + r + arm);
    ctx.moveTo(bx + bw, by + bh - r - arm); ctx.lineTo(bx + bw, by + bh - r); ctx.quadraticCurveTo(bx + bw, by + bh, bx + bw - r, by + bh); ctx.lineTo(bx + bw - r - arm, by + bh);
    ctx.moveTo(bx + r + arm, by + bh); ctx.lineTo(bx + r, by + bh); ctx.quadraticCurveTo(bx, by + bh, bx, by + bh - r); ctx.lineTo(bx, by + bh - r - arm);
    this.#strokeCrispHairline(ctx, tone, isActive ? t.cornerWidth : t.cornerWidth * 0.72);
    ctx.restore();
  }

  #drawRing(ctx, cx, cy, rx, ry, seed, progress, isActive, tone, t) {
    const p = easeOutCubic(progress);
    ctx.save();
    if (t.wash > 0.002) {
      ctx.beginPath();
      ctx.ellipse(cx, cy, rx * 0.98, ry * 0.98, 0, 0, Math.PI * 2);
      ctx.fillStyle = `rgba(${tone.inkRGB}, ${(t.wash * Math.min(1, p * 1.3)).toFixed(3)})`;
      ctx.fill();
    }

    ctx.lineCap = 'round';
    if (t.naturalness <= 0.02) {
      ctx.beginPath();
      ctx.ellipse(cx, cy, rx, ry, 0, -Math.PI * 0.5, -Math.PI * 0.5 + Math.PI * 2 * p);
      this.#strokeCrispHairline(ctx, tone, isActive ? Math.max(1.2, t.cornerWidth * 0.85) : t.borderWidth);
    } else {
      const rPts = buildRingPoints(cx, cy, rx, ry, seed, t.naturalness);
      tracePolyline(ctx, slicePolyline(rPts, p));
      this.#strokeCrispHairline(ctx, tone, isActive ? Math.max(1.2, t.cornerWidth * 0.85) : t.borderWidth);
    }
    ctx.restore();
  }

  #drawArrow(ctx, x0, y0, x1, y1, seed, customCurve, progress, elapsed, isActive, tone, palette, t, reducedMotion) {
    const { pts } = buildArrowPoints(x0, y0, x1, y1, seed, customCurve, t.naturalness);
    const vis = slicePolyline(pts, progress);
    if (vis.length < 2) return;

    ctx.save();
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.setLineDash([t.dotLen, t.dotGap]);
    tracePolyline(ctx, vis);
    this.#strokeCrispHairline(ctx, tone, Math.max(0.85, t.borderWidth * 1.25));
    ctx.setLineDash([]);

    const { x: tx, y: ty, angle: ang } = pointAndAngleAt(vis, 1);
    const head = 8.5 * Math.min(1, progress * 2);
    ctx.beginPath();
    ctx.moveTo(tx - Math.cos(ang - 0.52) * head, ty - Math.sin(ang - 0.52) * head);
    ctx.lineTo(tx, ty);
    ctx.lineTo(tx - Math.cos(ang + 0.52) * head, ty - Math.sin(ang + 0.52) * head);
    this.#strokeCrispHairline(ctx, tone, Math.max(1.1, t.cornerWidth * 0.82));

    // Post-draw focus dot: waits until the arrow finishes drawing (progress >= 0.99),
    // glides once smoothly from origin to tip, and stays resting at the tip.
    if (progress >= 0.99) {
      if (reducedMotion) {
        const end = pts[pts.length - 1];
        this.#drawArrowDot(ctx, end[0], end[1], palette.single, 1);
      } else {
        const drawFinishTime = 0.44;
        const postDelay = 0.08;
        const glideDur = 0.65;
        const rawU = (elapsed - (drawFinishTime + postDelay)) / glideDur;
        if (rawU >= 0) {
          const u = Math.min(1, rawU);
          const entryFade = Math.min(1, rawU / 0.12);
          const { x: bx, y: by } = pointAndAngleAt(pts, easeOutCubic(u));
          this.#drawArrowDot(ctx, bx, by, palette.single, entryFade);
        }
      }
    }
    ctx.restore();
  }

  #drawArrowDot(ctx, x, y, accentColor, alpha) {
    ctx.save();
    ctx.globalAlpha *= alpha;
    ctx.beginPath();
    ctx.arc(x, y, 3.2, 0, Math.PI * 2);
    ctx.fillStyle = accentColor;
    ctx.shadowColor = accentColor;
    ctx.shadowBlur = 7;
    ctx.fill();
    ctx.beginPath();
    ctx.arc(x, y, 1.3, 0, Math.PI * 2);
    ctx.fillStyle = '#ffffff';
    ctx.shadowBlur = 0;
    ctx.fill();
    ctx.restore();
  }

  #roundRectPath(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.lineTo(x + w - r, y);
    ctx.quadraticCurveTo(x + w, y, x + w, y + r);
    ctx.lineTo(x + w, y + h - r);
    ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
    ctx.lineTo(x + r, y + h);
    ctx.quadraticCurveTo(x, y + h, x, y + h - r);
    ctx.lineTo(x, y + r);
    ctx.quadraticCurveTo(x, y, x + r, y);
    ctx.closePath();
  }

  #renderPointer(id, x, y, palette, tone, opacity, drawProgress, elapsed, isActive, reducedMotion, finish = 'baseline') {
    let entry = this.pointerPool.get(id);
    if (!entry) {
      const wrap = document.createElement('div');
      wrap.className = 'present-pointer';
      const canvas = document.createElement('canvas');
      wrap.appendChild(canvas);
      this.overlayLayer.appendChild(wrap);
      entry = { wrap, canvas, draw: makeArrow(canvas) };
      this.pointerPool.set(id, entry);
    }

    entry.wrap.hidden = false;
    const travel = reducedMotion ? 0 : (1 - drawProgress) * 18;
    const scale = reducedMotion ? 1 : 0.86 + 0.14 * drawProgress;
    entry.wrap.style.opacity = opacity.toFixed(3);
    entry.wrap.style.transform = `translate3d(${(x + travel).toFixed(1)}px, ${(y + travel).toFixed(1)}px, 0) scale(${scale.toFixed(3)})`;

    if (finish === 'nib') {
      const phase = isActive ? (elapsed % 3.2) / 3.2 : 0;
      entry.draw({ colors: palette.colors, finish: 'full' }, arrowSize, phase);
    } else {
      const sweepPhase = isActive ? (elapsed % 2.4) / 1.15 : 0;
      entry.draw({ colors: [tone.ink, '#ffffff', palette.single], finish: 'sweep' }, arrowSize, Math.min(1, sweepPhase));
    }
  }

  #updateLabel(id, text, anchor, opacity, progress, stageW, stageH, glassStyle) {
    let el = this.labelPool.get(id);
    if (!el) {
      el = document.createElement('div');
      el.className = 'present-pill';
      el.innerHTML = '<span></span>';
      this.overlayLayer.appendChild(el);
      this.labelPool.set(id, el);
    }

    el.hidden = false;
    el.dataset.glass = glassStyle || 'smoke';
    const span = el.firstElementChild;
    if (span.textContent !== text) span.textContent = text;

    const pillW = el.offsetWidth || Math.min(220, text.length * 7.5 + 24);
    const pillH = el.offsetHeight || 28;
    const margin = 12;

    let lx = anchor.align === 'center' ? anchor.x - pillW / 2 : anchor.x;
    let ly = anchor.y - pillH;

    if (ly < margin) ly = anchor.altY;
    const bottomLimit = stageH - pillH - 64;
    lx = Math.max(margin, Math.min(stageW - pillW - margin, lx));
    ly = Math.max(margin, Math.min(Math.max(margin, bottomLimit), ly));

    const lift = (1 - progress) * 5;
    const scale = 0.95 + 0.05 * progress;
    el.style.opacity = opacity.toFixed(3);
    el.style.transform = `translate3d(${lx.toFixed(1)}px, ${(ly + lift).toFixed(1)}px, 0) scale(${scale.toFixed(3)})`;
  }
}
