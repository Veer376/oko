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
// Weight, taper, halo, head and nib come from `env.pen` (see pen.js), so the lab and the board
// draw with the same numbers.
import { makeArrow, arrowSize } from '../../cursor/arrow.js';
import { PEN_DEFAULTS } from './pen.js';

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

/** The pen's hand loop around a centre, shaped by the pen's overshoot, grow, lean and squareness. */
export function handLoop(cx, cy, rx, ry, pen = PEN_DEFAULTS, opts = {}) {
  return loop(cx, cy, rx, ry, {
    sweep: Math.PI * 2 + (pen.overshoot * Math.PI) / 180,
    grow: pen.grow,
    tilt: (pen.lean * Math.PI) / 180,
    n: pen.squareness,
    ...opts,
  });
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

/** Pen pressure along the stroke: rises over the first 10%, eases off over the last 16%. */
const taperAt = (f, pen) =>
  Math.min(pen.taperStart + (1 - pen.taperStart) * clamp01(f / 0.1), 1 - (1 - pen.taperEnd) * clamp01((f - 0.84) / 0.16));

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
  const pen = env.pen || PEN_DEFAULTS;
  // Ideas name weights against the default pen; a tuned pen scales them all together.
  width *= pen.width / PEN_DEFAULTS.width;
  const widthAt = (s) => (taper ? width * taperAt(s / total, pen) : width);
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
    if (pen.halo > 0 && pen.haloStrength > 0) {
      ctx.save();
      ctx.globalAlpha *= pen.haloStrength;
      ctx.strokeStyle = env.counter;
      ctx.lineWidth = width + pen.halo;
      ctx.stroke();
      ctx.restore();
    }
    ctx.strokeStyle = ink;
    ctx.lineWidth = width;
    ctx.stroke();
    ctx.setLineDash([]);
  } else {
    for (const pass of ['halo', 'ink']) {
      if (pass === 'halo' && !(pen.halo > 0 && pen.haloStrength > 0)) continue;
      ctx.save();
      if (pass === 'halo') ctx.globalAlpha *= pen.haloStrength;
      ctx.strokeStyle = pass === 'halo' ? env.counter : ink;
      for (const p of parts) {
        ctx.lineWidth = widthAt(p.s) + (pass === 'halo' ? pen.halo : 0);
        ctx.beginPath();
        ctx.moveTo(...p.p0);
        ctx.lineTo(...p.p1);
        ctx.stroke();
      }
      ctx.restore();
    }
  }

  if (glow > 0.01 && pen.headLength > 0) {
    const headLen = head === undefined ? Math.min(pen.headLength, (b - a) * 0.6) : Math.min(head, b - a);
    const headStart = b - headLen;
    ctx.shadowBlur = pen.headGlow;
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
  }
  if (glow > 0.01 && tip && to < 1) {
    const end = parts[parts.length - 1].p1;
    penTip(ctx, end[0], end[1], env, glow);
  }
  ctx.restore();
}

/** The light at the end of the pen: a palette glow around a white core. */
export function penTip(ctx, x, y, env, strength = 1) {
  const size = (env.pen || PEN_DEFAULTS).nibSize;
  if (size <= 0.05 || strength <= 0.01) return;
  const last = env.palette.colors[env.palette.colors.length - 1];
  ctx.save();
  ctx.globalAlpha *= strength;
  ctx.fillStyle = paletteAt(env.palette.colors, 0.85, 0.9);
  ctx.shadowColor = last;
  ctx.shadowBlur = size * 3;
  ctx.beginPath();
  ctx.arc(x, y, size, 0, Math.PI * 2);
  ctx.fill();
  ctx.shadowBlur = 0;
  ctx.fillStyle = '#ffffff';
  ctx.beginPath();
  ctx.arc(x, y, size * 0.42, 0, Math.PI * 2);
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

/** Left offset and width of each character, measured once per font and text. */
const glyphCache = new Map();
function glyphs(ctx, text) {
  const key = `${ctx.font}|${text}`;
  if (!glyphCache.has(key)) {
    const list = [];
    for (let i = 0; i < text.length; i++) {
      const x = ctx.measureText(text.slice(0, i)).width;
      list.push({ ch: text[i], x, w: ctx.measureText(text.slice(0, i + 1)).width - x });
    }
    glyphCache.set(key, { list, width: ctx.measureText(text).width });
  }
  return glyphCache.get(key);
}

/** A capsule traced clockwise from its top-left, running `over` past where it began, as a hand closes it. */
function capsule(left, top, w, h, over) {
  const r = h / 2;
  const pts = [[left + r + over * 0.35, top + 0.35], [left + w - r, top]];
  for (let i = 1; i <= 20; i++) {
    const a = -Math.PI / 2 + (Math.PI * i) / 20;
    pts.push([left + w - r + r * Math.cos(a), top + r + r * Math.sin(a)]);
  }
  pts.push([left + r, top + h]);
  for (let i = 1; i <= 20; i++) {
    const a = Math.PI / 2 + (Math.PI * i) / 20;
    pts.push([left + r + r * Math.cos(a), top + r + r * Math.sin(a)]);
  }
  pts.push([left + r + over, top - over * 0.03]);
  return pts;
}

/**
 * Words written by the pen: text(x, y, text, style).
 *
 *   letters   settle in left to right behind the writing edge, rising 0.3 em as they land
 *   light     letters within pen.headLength of the edge carry the palette, then cool with `glow`
 *   plain     bare ink on a soft counter shadow
 *   pill      glass, and a capsule the pen draws around the words; the edge rides the nib
 *             along the capsule's top, so the words are written as the pen crosses them
 *
 * `x, y` is the anchor: the centre by default, as in text(x, y, text); `align` 'left' | 'right' for labels.
 */
export function inkText(ctx, text, x, y, env, { reveal = 1, glow = 0, size = 12, style = 'plain', alpha = 1, align = 'center' } = {}) {
  if (alpha <= 0.01 || reveal <= 0) return;
  const pen = env.pen || PEN_DEFAULTS;
  const isPill = style === 'pill';
  ctx.save();
  ctx.globalAlpha *= alpha;
  ctx.font = `500 ${size}px Geist, system-ui, sans-serif`;
  ctx.textBaseline = 'middle';
  ctx.textAlign = 'left';
  const { list, width } = glyphs(ctx, text);
  const padX = isPill ? size * 0.95 : 0;
  const boxW = width + padX * 2;
  const left = align === 'center' ? x - boxW / 2 : align === 'right' ? x - boxW : x;
  const textLeft = left + padX;
  const feather = size * 1.6;
  const r = clamp01(reveal);
  let edge = textLeft + (width + feather) * r;

  if (isPill) {
    const h = size * 2;
    const top = y - h / 2;
    const path = capsule(left, top, boxW, h, Math.min(h * 0.9, boxW * 0.2));
    const cum = arcLengths(path);
    const outline = r;
    edge = path[0][0] + outline * cum[cum.length - 1];
    ctx.save();
    ctx.globalAlpha *= easeOut(clamp01(r / 0.4));
    ctx.fillStyle = env.glass || 'rgba(18, 19, 23, 0.66)';
    ctx.beginPath();
    ctx.roundRect(left, top, boxW, h, h / 2);
    ctx.fill();
    ctx.restore();
    stroke(ctx, path, env, { to: outline, width: 0.8, taper: true, glow });
  }

  const head = Math.max(size * 2, Math.min(pen.headLength, width * 0.9));
  const pixels = Math.hypot(ctx.getTransform().a, ctx.getTransform().b) || 1; // shadowBlur ignores the transform
  const passes = isPill ? ['ink', 'light'] : ['halo', 'ink', 'light'];
  for (const pass of passes) {
    if (pass === 'halo' && !(pen.halo > 0 && pen.haloStrength > 0)) continue;
    if (pass === 'light' && glow <= 0.01) continue;
    for (const g of list) {
      const gx = textLeft + g.x;
      const k = clamp01((edge - gx) / feather);
      if (k <= 0) break;
      if (g.ch === ' ') continue;
      const landed = easeOut(k);
      const gy = y + 0.5 + (1 - landed) * size * 0.3;
      ctx.save();
      if (pass === 'halo') {
        // A soft shadow, not a traced outline: an outline makes words read as stickers.
        ctx.globalAlpha *= landed * pen.haloStrength;
        ctx.fillStyle = env.counter;
        ctx.shadowColor = env.counter;
        ctx.shadowBlur = pen.halo * 1.6 * pixels;
        ctx.fillText(g.ch, gx, gy);
        ctx.fillText(g.ch, gx, gy);
      } else if (pass === 'ink') {
        ctx.globalAlpha *= landed;
        ctx.fillStyle = env.ink;
        ctx.fillText(g.ch, gx, gy);
      } else {
        const lit = Math.min(1, 1 - (edge - (gx + g.w / 2)) / head);
        if (lit > 0) {
          const color = paletteAt(env.palette.colors, lit, Math.pow(lit, 1.1) * glow * landed);
          ctx.fillStyle = color;
          ctx.shadowColor = color;
          ctx.shadowBlur = pen.headGlow;
          ctx.fillText(g.ch, gx, gy);
        }
      }
      ctx.restore();
    }
  }
  ctx.restore();
}

/**
 * A label: the same glass capsule and ink as a text pill, already written. `mono` is the board's
 * own annotation tag (not one of Oko's marks) and stays a smoked chip.
 */
export function pill(ctx, text, x, y, env, { alpha = 1, align = 'left', mono = false } = {}) {
  if (alpha <= 0.01) return;
  if (!mono) {
    inkText(ctx, text, x, y, env, { size: 10 * env.u, style: 'pill', alpha, align });
    return;
  }
  const u = env.u;
  ctx.save();
  ctx.globalAlpha *= alpha;
  ctx.font = `500 ${8.5 * u}px "Geist Mono", ui-monospace, monospace`;
  const w = ctx.measureText(text).width + 14 * u;
  const h = 15 * u;
  const left = align === 'center' ? x - w / 2 : align === 'right' ? x - w : x;
  ctx.beginPath();
  ctx.roundRect(left, y - h / 2, w, h, h / 2);
  ctx.fillStyle = 'rgba(17, 18, 21, 0.84)';
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
  ctx.lineWidth = 0.75;
  ctx.stroke();
  ctx.fillStyle = 'rgba(244, 243, 238, 0.72)';
  ctx.textBaseline = 'middle';
  ctx.fillText(text, left + 7 * u, y + 0.5);
  ctx.restore();
}

/** One keycap; `press` sinks it, `lit` rings it with the palette (a key the user is holding). */
export function keycap(ctx, glyph, x, y, size, env, { alpha = 1, press = 0, lit = 0 } = {}) {
  if (alpha <= 0.01) return;
  const top = y + press * size * 0.08;
  ctx.save();
  ctx.globalAlpha *= alpha;
  ctx.shadowColor = 'rgba(0,0,0,0.45)';
  ctx.shadowBlur = (1 - press) * size * 0.22;
  ctx.shadowOffsetY = (1 - press) * size * 0.08;
  ctx.fillStyle = 'rgba(20, 21, 25, 0.94)';
  ctx.beginPath();
  ctx.roundRect(x, top, size, size, size * 0.23);
  ctx.fill();
  ctx.shadowColor = 'transparent';
  ctx.strokeStyle = lit > 0.01 ? paletteAt(env.palette.colors, 0.6, 0.35 + 0.65 * lit) : 'rgba(255,255,255,0.14)';
  ctx.lineWidth = lit > 0.01 ? 1.2 : 0.75;
  ctx.stroke();
  ctx.fillStyle = '#F4F3EE';
  ctx.font = `500 ${size * (glyph.length > 1 ? 0.32 : 0.48)}px Geist, system-ui, sans-serif`;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(glyph, x + size / 2, top + size / 2 + 0.5);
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
