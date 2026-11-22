// The one hand every idea draws with: warm ink at rest, gradient light only at the pen head.
//
//   stroke(ctx, pts, env, { from: 0, to: 0.6, glow: 1, taper: true })
//
//   pts ──densify──► 3 px segments ──slice [from, to] of arc length──► halo pass (counter tone)
//                                                                    ► ink pass  (ink tone, tapered)
//                                                                    ► head pass (last ~70 px, palette gradient × glow)
//                                                                    ► tip dot   (only while to < 1)
//
// Geometry helpers return plain [x, y] polylines in CSS pixels so every mark slices the same way.
import { makeArrow, arrowSize } from '../../cursor/arrow.js';

export const clamp01 = (v) => Math.max(0, Math.min(1, v));
export const lerp = (a, b, t) => a + (b - a) * t;
export const seg = (t, a, b) => clamp01((t - a) / (b - a));
export const easeOut = (t) => 1 - Math.pow(1 - clamp01(t), 3);
export const easeInOut = (t) => {
  const u = clamp01(t);
  return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2;
};
/** 0 → 1 over [a, b], holds, then 1 → 0 over [c, d]. */
export const envelope = (t, a, b, c, d) => Math.min(seg(t, a, b), 1 - seg(t, c, d));

// ── Geometry ────────────────────────────────────────────────────────────────

/** Superellipse loop. n = 2 is an ellipse; n ≈ 2.6 hugs a rounded control. Overshoot + grow = a hand closing a circle. */
export function loop(cx, cy, rx, ry, { start = -2.55, sweep = Math.PI * 2 + 0.55, grow = 0.08, tilt = -0.052, n = 2.6, steps = 140 } = {}) {
  const pts = [];
  const cosT = Math.cos(tilt);
  const sinT = Math.sin(tilt);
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

/** Plain ellipse from 12 o'clock, clockwise: today's ring. */
export function ellipse(cx, cy, rx, ry, steps = 120) {
  return loop(cx, cy, rx, ry, { start: -Math.PI / 2, sweep: Math.PI * 2, grow: 0, tilt: 0, n: 2, steps });
}

/** Rounded rectangle starting just right of the top-left corner, clockwise. */
export function roundRect(x, y, w, h, r) {
  const pts = [];
  const arc = (cx, cy, a0) => {
    for (let i = 0; i <= 8; i++) {
      const a = a0 + (Math.PI / 2) * (i / 8);
      pts.push([cx + Math.cos(a) * r, cy + Math.sin(a) * r]);
    }
  };
  pts.push([x + r, y]);
  arc(x + w - r, y + r, -Math.PI / 2);
  arc(x + w - r, y + h - r, 0);
  arc(x + r, y + h - r, Math.PI / 2);
  arc(x + r, y + r, Math.PI);
  return pts;
}

/** Quadratic curve p0 → p1 bent by `bend` pixels to the left of travel. */
export function curve(p0, p1, bend = 0, steps = 48) {
  const dx = p1[0] - p0[0];
  const dy = p1[1] - p0[1];
  const len = Math.hypot(dx, dy) || 1;
  const c = [(p0[0] + p1[0]) / 2 - (dy / len) * bend, (p0[1] + p1[1]) / 2 + (dx / len) * bend];
  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const t = i / steps;
    const m = 1 - t;
    pts.push([m * m * p0[0] + 2 * m * t * c[0] + t * t * p1[0], m * m * p0[1] + 2 * m * t * c[1] + t * t * p1[1]]);
  }
  return pts;
}

function densify(pts, step = 3) {
  const out = [pts[0]];
  for (let i = 1; i < pts.length; i++) {
    const [x0, y0] = pts[i - 1];
    const [x1, y1] = pts[i];
    const n = Math.max(1, Math.ceil(Math.hypot(x1 - x0, y1 - y0) / step));
    for (let k = 1; k <= n; k++) out.push([lerp(x0, x1, k / n), lerp(y0, y1, k / n)]);
  }
  return out;
}

function arcLengths(pts) {
  const cum = [0];
  for (let i = 1; i < pts.length; i++) {
    cum.push(cum[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
  }
  return cum;
}

/** Point and heading at a 0..1 share of the path's length. */
export function pointAt(pts, f) {
  const cum = arcLengths(pts);
  const target = clamp01(f) * cum[cum.length - 1];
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
  return { x: last[0], y: last[1], angle: 0 };
}

// ── Color ───────────────────────────────────────────────────────────────────

const rgbCache = new Map();
function rgb(hex) {
  if (!rgbCache.has(hex)) {
    const v = parseInt(hex.slice(1), 16);
    rgbCache.set(hex, [(v >> 16) & 255, (v >> 8) & 255, v & 255]);
  }
  return rgbCache.get(hex);
}

/** Color at 0..1 across the palette's stops. */
export function paletteAt(colors, f, alpha = 1) {
  const x = clamp01(f) * (colors.length - 1);
  const i = Math.min(colors.length - 2, Math.floor(x));
  const a = rgb(colors[i]);
  const b = rgb(colors[i + 1]);
  const k = x - i;
  return `rgba(${Math.round(lerp(a[0], b[0], k))},${Math.round(lerp(a[1], b[1], k))},${Math.round(lerp(a[2], b[2], k))},${alpha})`;
}

// ── The stroke ──────────────────────────────────────────────────────────────

const taperAt = (f) => Math.min(0.45 + 0.55 * clamp01(f / 0.1), 1 - 0.45 * clamp01((f - 0.84) / 0.16));

/**
 * Draws [from, to] of the path. `glow` (0..1) lights the head with the palette;
 * `taper` thins both ends like pen pressure; `tone` 'ink' | 'muted' picks the rest color.
 */
export function stroke(ctx, rawPts, env, { from = 0, to = 1, width = 1.6, glow = 0, taper = false, tone = 'ink', dash = null, tip = true, head } = {}) {
  if (to <= from || rawPts.length < 2) return;
  const pts = densify(rawPts);
  const cum = arcLengths(pts);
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
  const widthAt = (s) => (taper ? width * taperAt(s / total) : width);
  const ink = tone === 'muted' ? env.muted : env.ink;

  ctx.save();
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  if (dash || !taper) {
    // One continuous path keeps dashes and joins clean.
    ctx.setLineDash(dash || []);
    ctx.beginPath();
    ctx.moveTo(...parts[0].p0);
    for (const p of parts) ctx.lineTo(...p.p1);
    ctx.strokeStyle = env.counter;
    ctx.lineWidth = width + 2.2;
    ctx.stroke();
    ctx.strokeStyle = ink;
    ctx.lineWidth = width;
    ctx.stroke();
    ctx.setLineDash([]);
  } else {
    for (const pass of ['halo', 'ink']) {
      ctx.strokeStyle = pass === 'halo' ? env.counter : ink;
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
    const headLen = head === undefined ? Math.min(72, (b - a) * 0.6) : Math.min(head, b - a);
    const headStart = b - headLen;
    ctx.shadowBlur = 6;
    for (const p of parts) {
      if (p.s < headStart) continue;
      const k = (p.s - headStart) / (headLen || 1);
      const color = paletteAt(env.palette.colors, k, Math.pow(k, 1.1) * glow);
      ctx.strokeStyle = color;
      ctx.shadowColor = color;
      ctx.lineWidth = widthAt(p.s) + 0.5;
      ctx.beginPath();
      ctx.moveTo(...p.p0);
      ctx.lineTo(...p.p1);
      ctx.stroke();
    }
    ctx.shadowBlur = 0;
    if (tip && to < 1) {
      const end = parts[parts.length - 1].p1;
      penTip(ctx, end[0], end[1], env, glow);
    }
  }
  ctx.restore();
}

/** The light at the end of the pen: a palette glow around a white core. */
export function penTip(ctx, x, y, env, strength = 1) {
  const last = env.palette.colors[env.palette.colors.length - 1];
  ctx.save();
  ctx.globalAlpha *= strength;
  ctx.fillStyle = paletteAt(env.palette.colors, 0.85, 0.9);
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

/** Glow fades out over `fade` seconds once the stroke is finished at `done`. */
export function glowFor(t, start, done, fade = 0.55) {
  if (t < start) return 0;
  if (t <= done) return 1;
  return 1 - clamp01((t - done) / fade);
}

// ── Labels and pointers ─────────────────────────────────────────────────────

/** Smoked label pill. Anchor is its left edge (or centre) at the pill's vertical middle. */
export function pill(ctx, text, x, y, env, { alpha = 1, align = 'left', dot = true, mono = false } = {}) {
  if (alpha <= 0.01) return;
  const u = env.u;
  ctx.save();
  ctx.globalAlpha *= alpha;
  ctx.font = mono ? `500 ${8.5 * u}px "Geist Mono", ui-monospace, monospace` : `500 ${10 * u}px Geist, system-ui, sans-serif`;
  const textW = ctx.measureText(text).width;
  const padX = 7 * u;
  const dotW = dot ? 9 * u : 0;
  const w = textW + padX * 2 + dotW;
  const h = (mono ? 15 : 19) * u;
  const left = align === 'center' ? x - w / 2 : align === 'right' ? x - w : x;
  const top = y - h / 2;
  ctx.beginPath();
  ctx.roundRect(left, top, w, h, h / 2);
  ctx.fillStyle = 'rgba(17, 18, 21, 0.84)';
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
  ctx.lineWidth = 0.75;
  ctx.stroke();
  if (dot) {
    ctx.fillStyle = env.palette.single;
    ctx.beginPath();
    ctx.arc(left + padX + 2.5 * u, y, 2.4 * u, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.fillStyle = mono ? 'rgba(244, 243, 238, 0.72)' : '#F4F3EE';
  ctx.textBaseline = 'middle';
  ctx.fillText(text, left + padX + dotW, y + 0.5);
  ctx.restore();
}

/** The user's own system pointer (black arrow, white rim), not Oko's. */
export function userPointer(ctx, x, y, { pressed = false } = {}) {
  const s = pressed ? 0.88 : 1;
  ctx.save();
  ctx.translate(x, y);
  ctx.scale(s, s);
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.lineTo(0, 15.5);
  ctx.lineTo(3.7, 12);
  ctx.lineTo(6.3, 17.8);
  ctx.lineTo(8.8, 16.7);
  ctx.lineTo(6.2, 11);
  ctx.lineTo(11.2, 11);
  ctx.closePath();
  ctx.shadowColor = 'rgba(0,0,0,0.35)';
  ctx.shadowBlur = 3;
  ctx.shadowOffsetY = 1;
  ctx.fillStyle = '#000';
  ctx.fill();
  ctx.shadowColor = 'transparent';
  ctx.strokeStyle = '#fff';
  ctx.lineWidth = 1.1;
  ctx.lineJoin = 'round';
  ctx.stroke();
  ctx.restore();
}

let okoArrow = null;
/** Oko's signature pointer from Design/cursor, tip at (x, y). */
export function okoPointer(ctx, x, y, env, { alpha = 1, phase = 0 } = {}) {
  if (alpha <= 0.01) return;
  if (!okoArrow) {
    const canvas = document.createElement('canvas');
    okoArrow = { canvas, draw: makeArrow(canvas) };
  }
  okoArrow.draw({ colors: env.palette.colors, finish: 'full' }, arrowSize, phase);
  const scale = arrowSize / 24;
  const css = 34 * scale;
  ctx.save();
  ctx.globalAlpha *= alpha;
  ctx.drawImage(okoArrow.canvas, x - 5 * scale, y - 5 * scale, css, css);
  ctx.restore();
}
